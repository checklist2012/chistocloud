#include "ot_aac.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int failures;

#define CHECK(condition)                                                       \
    do {                                                                       \
        if (!(condition)) {                                                    \
            fprintf(stderr, "%s:%d: check failed: %s\n", __FILE__, __LINE__,   \
                    #condition);                                               \
            failures++;                                                        \
        }                                                                      \
    } while (0)

#define CHECK_STATUS(expr, expected)                                           \
    do {                                                                       \
        ot_aac_status status_ = (expr);                                        \
        if (status_ != (expected)) {                                           \
            fprintf(stderr, "%s:%d: %s returned %d, expected %d\n", __FILE__,  \
                    __LINE__, #expr, (int)status_, (int)(expected));           \
            failures++;                                                        \
        }                                                                      \
    } while (0)

typedef struct {
    uint8_t data[16];
    size_t bit;
} bit_writer;

static void put_bits(bit_writer *writer, uint32_t value, unsigned count)
{
    unsigned i;

    for (i = 0; i < count; i++) {
        size_t index;
        unsigned shift;

        index = writer->bit / 8;
        shift = 7u - (unsigned)(writer->bit % 8);
        if (((value >> (count - 1u - i)) & 1u) != 0) {
            writer->data[index] |= (uint8_t)(1u << shift);
        } else {
            writer->data[index] &= (uint8_t)~(1u << shift);
        }
        writer->bit++;
    }
}

static size_t written_bytes(const bit_writer *writer)
{
    return (writer->bit + 7u) / 8u;
}

static void build_lc_asc(bit_writer *writer, uint32_t rate_index,
                         uint32_t channel_config, uint32_t frame_length_flag)
{
    memset(writer, 0, sizeof(*writer));
    writer->bit = 0;
    put_bits(writer, 2, 5);
    put_bits(writer, rate_index, 4);
    put_bits(writer, channel_config, 4);
    put_bits(writer, frame_length_flag, 1);
    put_bits(writer, 0, 1);
    put_bits(writer, 0, 1);
}

static void test_asc_known_configs(void)
{
    const uint8_t stereo_44100[] = {0x12, 0x10};
    const uint8_t mono_48000[] = {0x11, 0x88};
    const uint8_t mono_24000[] = {0x13, 0x08};
    ot_aac_asc asc;

    CHECK_STATUS(ot_aac_parse_asc(stereo_44100, sizeof(stereo_44100), &asc), OT_AAC_OK);
    CHECK(asc.object_type == 2);
    CHECK(asc.sample_rate_index == 4);
    CHECK(asc.sample_rate == 44100);
    CHECK(asc.channel_config == 2);
    CHECK(asc.channels == 2);
    CHECK(asc.frame_length == 1024);
    CHECK(asc.bytes_used == 2);

    CHECK_STATUS(ot_aac_parse_asc(mono_48000, sizeof(mono_48000), &asc), OT_AAC_OK);
    CHECK(asc.object_type == 2);
    CHECK(asc.sample_rate_index == 3);
    CHECK(asc.sample_rate == 48000);
    CHECK(asc.channel_config == 1);
    CHECK(asc.channels == 1);

    CHECK_STATUS(ot_aac_parse_asc(mono_24000, sizeof(mono_24000), &asc), OT_AAC_OK);
    CHECK(asc.sample_rate_index == 6);
    CHECK(asc.sample_rate == 24000);
    CHECK(asc.channels == 1);
}

static void test_asc_variants(void)
{
    bit_writer writer;
    ot_aac_asc asc;
    const uint8_t fixture_44100[] = {0x12, 0x10, 0x56, 0xE5, 0x00};

    CHECK_STATUS(ot_aac_parse_asc(fixture_44100, sizeof(fixture_44100), &asc), OT_AAC_OK);
    CHECK(asc.object_type == 2);
    CHECK(asc.sample_rate == 44100);
    CHECK(asc.channels == 2);
    CHECK(asc.frame_length == 1024);

    build_lc_asc(&writer, 4, 2, 1);
    CHECK_STATUS(ot_aac_parse_asc(writer.data, written_bytes(&writer), &asc), OT_AAC_OK);
    CHECK(asc.frame_length == 960);

    memset(&writer, 0, sizeof(writer));
    put_bits(&writer, 2, 5);
    put_bits(&writer, 15, 4);
    put_bits(&writer, 44100, 24);
    put_bits(&writer, 2, 4);
    put_bits(&writer, 0, 1);
    put_bits(&writer, 1, 1);
    put_bits(&writer, 1234, 14);
    put_bits(&writer, 0, 1);
    CHECK_STATUS(ot_aac_parse_asc(writer.data, written_bytes(&writer), &asc), OT_AAC_OK);
    CHECK(asc.sample_rate_index == 15);
    CHECK(asc.sample_rate == 44100);
    CHECK(asc.channels == 2);
    CHECK(asc.frame_length == 1024);
    CHECK(asc.bytes_used == 7);

    build_lc_asc(&writer, 4, 2, 0);
    put_bits(&writer, 0x2B7, 11);
    put_bits(&writer, 5, 5);
    put_bits(&writer, 0, 1);
    CHECK_STATUS(ot_aac_parse_asc(writer.data, written_bytes(&writer), &asc), OT_AAC_OK);
    CHECK(asc.object_type == 2);

    build_lc_asc(&writer, 4, 2, 0);
    put_bits(&writer, 0x2B7, 11);
    put_bits(&writer, 5, 5);
    put_bits(&writer, 1, 1);
    put_bits(&writer, 4, 4);
    CHECK_STATUS(ot_aac_parse_asc(writer.data, written_bytes(&writer), &asc), OT_AAC_ERR_UNSUPPORTED);
}

static void test_asc_rejections(void)
{
    bit_writer writer;
    ot_aac_asc asc;
    uint8_t one_byte = 0x12;

    CHECK_STATUS(ot_aac_parse_asc(NULL, 2, &asc), OT_AAC_ERR_ARGUMENT);
    CHECK_STATUS(ot_aac_parse_asc(&one_byte, 0, &asc), OT_AAC_ERR_TRUNCATED);
    CHECK_STATUS(ot_aac_parse_asc(&one_byte, 1, &asc), OT_AAC_ERR_TRUNCATED);

    memset(&writer, 0, sizeof(writer));
    put_bits(&writer, 0, 5);
    put_bits(&writer, 4, 4);
    put_bits(&writer, 2, 4);
    put_bits(&writer, 0, 3);
    CHECK_STATUS(ot_aac_parse_asc(writer.data, written_bytes(&writer), &asc), OT_AAC_ERR_OBJECT_TYPE);

    build_lc_asc(&writer, 13, 2, 0);
    CHECK_STATUS(ot_aac_parse_asc(writer.data, written_bytes(&writer), &asc), OT_AAC_ERR_SAMPLE_RATE);

    build_lc_asc(&writer, 4, 0, 0);
    CHECK_STATUS(ot_aac_parse_asc(writer.data, written_bytes(&writer), &asc), OT_AAC_ERR_CHANNEL_CONFIG);

    build_lc_asc(&writer, 4, 8, 0);
    CHECK_STATUS(ot_aac_parse_asc(writer.data, written_bytes(&writer), &asc), OT_AAC_ERR_CHANNEL_CONFIG);

    memset(&writer, 0, sizeof(writer));
    put_bits(&writer, 5, 5);
    put_bits(&writer, 4, 4);
    put_bits(&writer, 2, 4);
    put_bits(&writer, 0, 3);
    CHECK_STATUS(ot_aac_parse_asc(writer.data, written_bytes(&writer), &asc), OT_AAC_ERR_UNSUPPORTED);

    memset(&writer, 0, sizeof(writer));
    put_bits(&writer, 31, 5);
    put_bits(&writer, 0, 6);
    put_bits(&writer, 4, 4);
    put_bits(&writer, 2, 4);
    put_bits(&writer, 0, 3);
    CHECK_STATUS(ot_aac_parse_asc(writer.data, written_bytes(&writer), &asc), OT_AAC_ERR_UNSUPPORTED);

    memset(&writer, 0, sizeof(writer));
    put_bits(&writer, 2, 5);
    put_bits(&writer, 15, 4);
    put_bits(&writer, 0, 24);
    put_bits(&writer, 2, 4);
    put_bits(&writer, 0, 3);
    CHECK_STATUS(ot_aac_parse_asc(writer.data, written_bytes(&writer), &asc), OT_AAC_ERR_SAMPLE_RATE);

    CHECK_STATUS(ot_aac_parse_asc(writer.data, 2, &asc), OT_AAC_ERR_TRUNCATED);
}

static void test_adts_header_write_parse(void)
{
    const uint8_t asc_bytes[] = {0x12, 0x10};
    const uint8_t expected_zero[7] = {0xFF, 0xF1, 0x50, 0x80, 0x00, 0xFF, 0xFC};
    const uint8_t expected_max[7] = {0xFF, 0xF1, 0x50, 0x83, 0xFF, 0xFF, 0xFC};
    ot_aac_asc config;
    ot_aac_asc bad;
    ot_aac_adts adts;
    uint8_t header[9];
    uint8_t *frame;

    CHECK_STATUS(ot_aac_parse_asc(asc_bytes, sizeof(asc_bytes), &config), OT_AAC_OK);

    memset(header, 0, sizeof(header));
    CHECK_STATUS(ot_aac_adts_write(&config, 0, header, sizeof(header)), OT_AAC_OK);
    CHECK(memcmp(header, expected_zero, 7) == 0);
    CHECK_STATUS(ot_aac_adts_parse(header, 7, &adts), OT_AAC_OK);
    CHECK(adts.profile == 1);
    CHECK(adts.object_type == 2);
    CHECK(adts.sample_rate_index == 4);
    CHECK(adts.sample_rate == 44100);
    CHECK(adts.channel_config == 2);
    CHECK(adts.channels == 2);
    CHECK(adts.frame_length == 7);
    CHECK(adts.payload_length == 0);
    CHECK(adts.protection_absent == 1);
    CHECK(adts.header_size == 7);
    CHECK(adts.num_raw_data_blocks == 0);

    CHECK_STATUS(ot_aac_adts_write(&config, 8184, header, sizeof(header)), OT_AAC_OK);
    CHECK(memcmp(header, expected_max, 7) == 0);
    frame = (uint8_t *)calloc(8191, 1);
    CHECK(frame != NULL);
    if (frame != NULL) {
        memcpy(frame, header, 7);
        CHECK_STATUS(ot_aac_adts_parse(frame, 8191, &adts), OT_AAC_OK);
        CHECK(adts.frame_length == 8191);
        CHECK(adts.payload_length == 8184);
        CHECK_STATUS(ot_aac_adts_parse(frame, 8190, &adts), OT_AAC_ERR_TRUNCATED);
        free(frame);
    }

    CHECK_STATUS(ot_aac_adts_write(&config, 8185, header, sizeof(header)), OT_AAC_ERR_SIZE);
    CHECK_STATUS(ot_aac_adts_write(&config, 8191, header, sizeof(header)), OT_AAC_ERR_SIZE);
    CHECK_STATUS(ot_aac_adts_write(&config, 0, header, 6), OT_AAC_ERR_BUFFER);
    CHECK_STATUS(ot_aac_adts_write(NULL, 0, header, sizeof(header)), OT_AAC_ERR_ARGUMENT);
    CHECK_STATUS(ot_aac_adts_write(&config, 0, NULL, sizeof(header)), OT_AAC_ERR_ARGUMENT);

    bad = config;
    bad.object_type = 5;
    CHECK_STATUS(ot_aac_adts_write(&bad, 0, header, sizeof(header)), OT_AAC_ERR_UNSUPPORTED);
    bad = config;
    bad.object_type = 0;
    CHECK_STATUS(ot_aac_adts_write(&bad, 0, header, sizeof(header)), OT_AAC_ERR_OBJECT_TYPE);
    bad = config;
    bad.sample_rate_index = 15;
    CHECK_STATUS(ot_aac_adts_write(&bad, 0, header, sizeof(header)), OT_AAC_ERR_SAMPLE_RATE);
    bad = config;
    bad.channel_config = 0;
    CHECK_STATUS(ot_aac_adts_write(&bad, 0, header, sizeof(header)), OT_AAC_ERR_CHANNEL_CONFIG);
    bad = config;
    bad.channel_config = 8;
    CHECK_STATUS(ot_aac_adts_write(&bad, 0, header, sizeof(header)), OT_AAC_ERR_CHANNEL_CONFIG);

    CHECK_STATUS(ot_aac_adts_parse(NULL, 7, &adts), OT_AAC_ERR_ARGUMENT);
    CHECK_STATUS(ot_aac_adts_parse(header, 0, &adts), OT_AAC_ERR_TRUNCATED);
}

static void set_frame_length(uint8_t *header, unsigned length)
{
    header[3] = (uint8_t)((header[3] & 0xFCu) | ((length >> 11) & 0x03u));
    header[4] = (uint8_t)((length >> 3) & 0xFFu);
    header[5] = (uint8_t)((header[5] & 0x1Fu) | ((length & 0x07u) << 5));
}

static void test_adts_parse_rejections(void)
{
    const uint8_t asc_bytes[] = {0x12, 0x10};
    ot_aac_asc config;
    ot_aac_adts adts;
    uint8_t header[9];
    uint8_t frame[16];

    CHECK_STATUS(ot_aac_parse_asc(asc_bytes, sizeof(asc_bytes), &config), OT_AAC_OK);
    CHECK_STATUS(ot_aac_adts_write(&config, 8, header, sizeof(header)), OT_AAC_OK);
    memset(frame, 0, sizeof(frame));
    memcpy(frame, header, 7);
    CHECK_STATUS(ot_aac_adts_parse(frame, 15, &adts), OT_AAC_OK);
    CHECK(adts.frame_length == 15);
    CHECK(adts.payload_length == 8);

    frame[0] = 0x00;
    CHECK_STATUS(ot_aac_adts_parse(frame, 15, &adts), OT_AAC_ERR_SYNC);
    memcpy(frame, header, 7);
    frame[1] |= 0x02;
    CHECK_STATUS(ot_aac_adts_parse(frame, 15, &adts), OT_AAC_ERR_LAYER);
    memcpy(frame, header, 7);
    frame[2] = (uint8_t)((frame[2] & 0xC3) | (15 << 2));
    CHECK_STATUS(ot_aac_adts_parse(frame, 15, &adts), OT_AAC_ERR_SAMPLE_RATE);
    memcpy(frame, header, 7);
    frame[2] &= 0xFE;
    frame[3] &= 0x3F;
    CHECK_STATUS(ot_aac_adts_parse(frame, 15, &adts), OT_AAC_ERR_CHANNEL_CONFIG);
    memcpy(frame, header, 7);
    set_frame_length(frame, 0);
    CHECK_STATUS(ot_aac_adts_parse(frame, 15, &adts), OT_AAC_ERR_SIZE);
    memcpy(frame, header, 7);
    set_frame_length(frame, 15);
    CHECK_STATUS(ot_aac_adts_parse(frame, 7, &adts), OT_AAC_ERR_TRUNCATED);

    memcpy(frame, header, 7);
    frame[1] &= (uint8_t)~1u;
    set_frame_length(frame, 9);
    memset(frame + 7, 0, 2);
    CHECK_STATUS(ot_aac_adts_parse(frame, 9, &adts), OT_AAC_OK);
    CHECK(adts.protection_absent == 0);
    CHECK(adts.header_size == 9);
    CHECK(adts.frame_length == 9);
    CHECK(adts.payload_length == 0);

    config.object_type = 4;
    config.sample_rate_index = 12;
    config.channel_config = 7;
    CHECK_STATUS(ot_aac_adts_write(&config, 0, header, sizeof(header)), OT_AAC_OK);
    CHECK_STATUS(ot_aac_adts_parse(header, 7, &adts), OT_AAC_OK);
    CHECK(adts.profile == 3);
    CHECK(adts.object_type == 4);
    CHECK(adts.sample_rate == 7350);
    CHECK(adts.channel_config == 7);
    CHECK(adts.channels == 8);
}

int main(void)
{
    test_asc_known_configs();
    test_asc_variants();
    test_asc_rejections();
    test_adts_header_write_parse();
    test_adts_parse_rejections();

    if (failures != 0) {
        fprintf(stderr, "%d check(s) failed\n", failures);
        return 1;
    }
    printf("aac tests passed\n");
    return 0;
}
