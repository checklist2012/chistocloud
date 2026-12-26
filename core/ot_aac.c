#include "ot_aac.h"

#include <string.h>

static const uint32_t ot_aac_sample_rates[13] = {
    96000, 88200, 64000, 48000, 44100, 32000, 24000,
    22050, 16000, 12000, 11025, 8000, 7350
};

typedef struct {
    const uint8_t *data;
    size_t length;
    size_t bit;
} ot_aac_bits;

static size_t ot_aac_bits_left(const ot_aac_bits *bits)
{
    if (bits->bit >= bits->length * 8) {
        return 0;
    }
    return bits->length * 8 - bits->bit;
}

static int ot_aac_read_bits(ot_aac_bits *bits, unsigned count, uint32_t *value)
{
    uint32_t result;
    unsigned i;

    if (count > 32 || (size_t)count > ot_aac_bits_left(bits)) {
        return 0;
    }
    result = 0;
    for (i = 0; i < count; i++) {
        size_t index;
        unsigned shift;

        index = bits->bit / 8;
        shift = 7u - (unsigned)(bits->bit % 8);
        result = (result << 1) | ((bits->data[index] >> shift) & 1u);
        bits->bit++;
    }
    *value = result;
    return 1;
}

static int ot_aac_channel_count(uint32_t config, uint8_t *channels)
{
    switch (config) {
    case 1:
    case 2:
    case 3:
    case 4:
    case 5:
    case 6:
        *channels = (uint8_t)config;
        return 1;
    case 7:
        *channels = 8;
        return 1;
    default:
        return 0;
    }
}

ot_aac_status ot_aac_parse_asc(const uint8_t *data, size_t length, ot_aac_asc *out)
{
    ot_aac_bits bits;
    uint32_t object_type;
    uint32_t sample_rate_index;
    uint32_t sample_rate;
    uint32_t channel_config;
    uint32_t frame_length_flag;
    uint32_t value;
    size_t left;

    if (out == NULL) {
        return OT_AAC_ERR_ARGUMENT;
    }
    memset(out, 0, sizeof(*out));
    if (data == NULL) {
        return OT_AAC_ERR_ARGUMENT;
    }
    if (length == 0) {
        return OT_AAC_ERR_TRUNCATED;
    }
    if (length > SIZE_MAX / 8) {
        return OT_AAC_ERR_ARGUMENT;
    }

    bits.data = data;
    bits.length = length;
    bits.bit = 0;

    if (!ot_aac_read_bits(&bits, 5, &object_type)) {
        return OT_AAC_ERR_TRUNCATED;
    }
    if (object_type == 31) {
        uint32_t escaped;

        if (!ot_aac_read_bits(&bits, 6, &escaped)) {
            return OT_AAC_ERR_TRUNCATED;
        }
        object_type = 32 + escaped;
    }
    if (object_type == 0) {
        return OT_AAC_ERR_OBJECT_TYPE;
    }
    if (!ot_aac_read_bits(&bits, 4, &sample_rate_index)) {
        return OT_AAC_ERR_TRUNCATED;
    }
    if (sample_rate_index == 15) {
        if (!ot_aac_read_bits(&bits, 24, &sample_rate)) {
            return OT_AAC_ERR_TRUNCATED;
        }
        if (sample_rate == 0) {
            return OT_AAC_ERR_SAMPLE_RATE;
        }
    } else if (sample_rate_index <= 12) {
        sample_rate = ot_aac_sample_rates[sample_rate_index];
    } else {
        return OT_AAC_ERR_SAMPLE_RATE;
    }
    if (!ot_aac_read_bits(&bits, 4, &channel_config)) {
        return OT_AAC_ERR_TRUNCATED;
    }
    if (channel_config == 0) {
        return OT_AAC_ERR_CHANNEL_CONFIG;
    }
    if (channel_config > 7) {
        return OT_AAC_ERR_CHANNEL_CONFIG;
    }
    if (object_type > 4) {
        return OT_AAC_ERR_UNSUPPORTED;
    }

    if (!ot_aac_read_bits(&bits, 1, &frame_length_flag)) {
        return OT_AAC_ERR_TRUNCATED;
    }
    if (!ot_aac_read_bits(&bits, 1, &value)) {
        return OT_AAC_ERR_TRUNCATED;
    }
    if (value != 0) {
        if (!ot_aac_read_bits(&bits, 14, &value)) {
            return OT_AAC_ERR_TRUNCATED;
        }
    }
    if (!ot_aac_read_bits(&bits, 1, &value)) {
        return OT_AAC_ERR_TRUNCATED;
    }

    left = ot_aac_bits_left(&bits);
    if (left >= 16) {
        uint32_t sync_type;

        if (!ot_aac_read_bits(&bits, 11, &sync_type)) {
            return OT_AAC_ERR_TRUNCATED;
        }
        if (sync_type == 0x2B7u) {
            uint32_t extension_object_type;
            uint32_t sbr_present;

            if (!ot_aac_read_bits(&bits, 5, &extension_object_type)) {
                return OT_AAC_ERR_TRUNCATED;
            }
            if (extension_object_type == 5) {
                if (!ot_aac_read_bits(&bits, 1, &sbr_present)) {
                    return OT_AAC_ERR_TRUNCATED;
                }
                if (sbr_present != 0) {
                    return OT_AAC_ERR_UNSUPPORTED;
                }
            }
        }
    }

    out->object_type = (uint8_t)object_type;
    out->sample_rate_index = (uint8_t)sample_rate_index;
    out->sample_rate = sample_rate;
    out->channel_config = (uint8_t)channel_config;
    if (!ot_aac_channel_count(channel_config, &out->channels)) {
        memset(out, 0, sizeof(*out));
        return OT_AAC_ERR_CHANNEL_CONFIG;
    }
    out->frame_length = frame_length_flag ? 960 : 1024;
    out->bytes_used = (uint8_t)((bits.bit + 7u) / 8u);
    return OT_AAC_OK;
}

ot_aac_status ot_aac_adts_parse(const uint8_t *data, size_t length, ot_aac_adts *out)
{
    uint32_t sample_rate_index;
    uint32_t channel_config;
    uint32_t frame_length;
    uint32_t protection_absent;
    uint32_t layer;
    uint8_t header_size;
    uint8_t profile;

    if (out == NULL) {
        return OT_AAC_ERR_ARGUMENT;
    }
    memset(out, 0, sizeof(*out));
    if (data == NULL) {
        return OT_AAC_ERR_ARGUMENT;
    }
    if (length < 7) {
        return OT_AAC_ERR_TRUNCATED;
    }
    if (data[0] != 0xFF || (data[1] & 0xF0u) != 0xF0u) {
        return OT_AAC_ERR_SYNC;
    }
    layer = (uint32_t)((data[1] >> 1) & 0x03u);
    if (layer != 0) {
        return OT_AAC_ERR_LAYER;
    }
    protection_absent = (uint32_t)(data[1] & 1u);
    header_size = protection_absent ? 7 : 9;
    if (length < header_size) {
        return OT_AAC_ERR_TRUNCATED;
    }
    profile = (uint8_t)((data[2] >> 6) & 0x03u);
    sample_rate_index = (uint32_t)((data[2] >> 2) & 0x0Fu);
    if (sample_rate_index >= 13) {
        return OT_AAC_ERR_SAMPLE_RATE;
    }
    channel_config = (uint32_t)(((data[2] & 1u) << 2) | ((data[3] >> 6) & 0x03u));
    if (channel_config == 0 || channel_config > 7) {
        return OT_AAC_ERR_CHANNEL_CONFIG;
    }
    frame_length = ((uint32_t)(data[3] & 0x03u) << 11) |
                   ((uint32_t)data[4] << 3) |
                   ((uint32_t)(data[5] >> 5) & 0x07u);
    if (frame_length < header_size) {
        return OT_AAC_ERR_SIZE;
    }
    if ((size_t)frame_length > length) {
        return OT_AAC_ERR_TRUNCATED;
    }

    out->profile = profile;
    out->object_type = (uint8_t)(profile + 1);
    out->sample_rate_index = (uint8_t)sample_rate_index;
    out->sample_rate = ot_aac_sample_rates[sample_rate_index];
    out->channel_config = (uint8_t)channel_config;
    if (!ot_aac_channel_count(channel_config, &out->channels)) {
        memset(out, 0, sizeof(*out));
        return OT_AAC_ERR_CHANNEL_CONFIG;
    }
    out->frame_length = (uint16_t)frame_length;
    out->payload_length = (uint16_t)(frame_length - header_size);
    out->protection_absent = (uint8_t)protection_absent;
    out->num_raw_data_blocks = (uint8_t)(data[6] & 0x03u);
    out->header_size = header_size;
    return OT_AAC_OK;
}

ot_aac_status ot_aac_adts_write(const ot_aac_asc *config, size_t access_unit_size,
                                uint8_t *header, size_t header_capacity)
{
    size_t frame_length;
    uint8_t profile;

    if (config == NULL || header == NULL) {
        return OT_AAC_ERR_ARGUMENT;
    }
    if (header_capacity < 7) {
        return OT_AAC_ERR_BUFFER;
    }
    if (config->object_type == 0) {
        return OT_AAC_ERR_OBJECT_TYPE;
    }
    if (config->object_type > 4) {
        return OT_AAC_ERR_UNSUPPORTED;
    }
    if (config->sample_rate_index > 12) {
        return OT_AAC_ERR_SAMPLE_RATE;
    }
    if (config->channel_config == 0 || config->channel_config > 7) {
        return OT_AAC_ERR_CHANNEL_CONFIG;
    }
    if (access_unit_size > 8191u - 7u) {
        return OT_AAC_ERR_SIZE;
    }
    frame_length = access_unit_size + 7u;
    profile = (uint8_t)(config->object_type - 1u);

    header[0] = 0xFF;
    header[1] = 0xF1;
    header[2] = (uint8_t)((profile << 6) | ((config->sample_rate_index & 0x0Fu) << 2) |
                          ((config->channel_config >> 2) & 1u));
    header[3] = (uint8_t)(((config->channel_config & 0x03u) << 6) |
                          ((frame_length >> 11) & 0x03u));
    header[4] = (uint8_t)((frame_length >> 3) & 0xFFu);
    header[5] = (uint8_t)(((frame_length & 0x07u) << 5) | 0x1Fu);
    header[6] = 0xFC;
    return OT_AAC_OK;
}
