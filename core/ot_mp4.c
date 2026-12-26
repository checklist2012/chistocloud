#include "ot_mp4.h"

#include "ot_aac.h"

#include <stdlib.h>
#include <string.h>

#define OT_MP4_BOX_FTYP 0x66747970u
#define OT_MP4_BOX_MOOV 0x6D6F6F76u
#define OT_MP4_BOX_TRAK 0x7472616Bu
#define OT_MP4_BOX_TKHD 0x746B6864u
#define OT_MP4_BOX_MDIA 0x6D646961u
#define OT_MP4_BOX_MDHD 0x6D646864u
#define OT_MP4_BOX_HDLR 0x68646C72u
#define OT_MP4_BOX_MINF 0x6D696E66u
#define OT_MP4_BOX_STBL 0x7374626Cu
#define OT_MP4_BOX_STSD 0x73747364u
#define OT_MP4_BOX_MP4A 0x6D703461u
#define OT_MP4_BOX_ESDS 0x65736473u
#define OT_MP4_BOX_MOOF 0x6D6F6F66u
#define OT_MP4_BOX_MFHD 0x6D666864u
#define OT_MP4_BOX_TRAF 0x74726166u
#define OT_MP4_BOX_TFHD 0x74666864u
#define OT_MP4_BOX_TFDT 0x74666474u
#define OT_MP4_BOX_TRUN 0x7472756Eu
#define OT_MP4_BOX_MDAT 0x6D646174u
#define OT_MP4_HANDLER_SOUN 0x736F756Eu

#define OT_MP4_TFHD_KNOWN_FLAGS 0x0003003Bu
#define OT_MP4_TRUN_KNOWN_FLAGS 0x00000F05u

typedef struct {
    const uint8_t *data;
    uint32_t box_count;
    uint32_t max_boxes;
} ot_mp4_ctx;

typedef struct {
    size_t start;
    size_t total_size;
    size_t payload_offset;
    size_t payload_size;
    uint32_t type;
} ot_mp4_box;

typedef struct {
    uint32_t track_id;
    uint32_t default_duration;
    uint32_t default_size;
    uint32_t default_flags;
    uint64_t base_data_offset;
    uint8_t has_base_data_offset;
    uint8_t has_default_duration;
    uint8_t has_default_size;
    uint8_t has_default_flags;
    uint8_t default_base_is_moof;
} ot_mp4_tfhd;

static uint16_t ot_mp4_u16(const uint8_t *data)
{
    return (uint16_t)(((uint16_t)data[0] << 8) | (uint16_t)data[1]);
}

static uint32_t ot_mp4_u32(const uint8_t *data)
{
    return ((uint32_t)data[0] << 24) | ((uint32_t)data[1] << 16) |
           ((uint32_t)data[2] << 8) | (uint32_t)data[3];
}

static uint64_t ot_mp4_u64(const uint8_t *data)
{
    return ((uint64_t)ot_mp4_u32(data) << 32) | (uint64_t)ot_mp4_u32(data + 4);
}

static ot_mp4_status ot_mp4_read_box(ot_mp4_ctx *ctx, size_t limit, size_t *position,
                                     ot_mp4_box *box)
{
    size_t start;
    size_t header_size;
    size_t total_size;
    uint32_t size32;
    uint64_t size64;
    size_t remaining;

    if (ctx == NULL || position == NULL || box == NULL || *position > limit) {
        return OT_MP4_ERR_ARGUMENT;
    }
    start = *position;
    remaining = limit - start;
    if (remaining < 8) {
        return OT_MP4_ERR_TRUNCATED;
    }
    size32 = ot_mp4_u32(ctx->data + start);
    header_size = 8;
    if (size32 == 0) {
        total_size = remaining;
    } else if (size32 == 1) {
        if (remaining < 16) {
            return OT_MP4_ERR_TRUNCATED;
        }
        size64 = ot_mp4_u64(ctx->data + start + 8);
        if (size64 < 16) {
            return OT_MP4_ERR_BOX_SIZE;
        }
        if (size64 > (uint64_t)remaining) {
            return OT_MP4_ERR_BOX_SIZE;
        }
        total_size = (size_t)size64;
        header_size = 16;
    } else {
        total_size = (size_t)size32;
        if (total_size < 8) {
            return OT_MP4_ERR_BOX_SIZE;
        }
        if (total_size > remaining) {
            return OT_MP4_ERR_BOX_SIZE;
        }
    }
    if (ctx->box_count >= ctx->max_boxes) {
        return OT_MP4_ERR_BOX_COUNT;
    }
    ctx->box_count++;

    box->start = start;
    box->total_size = total_size;
    box->payload_offset = start + header_size;
    box->payload_size = total_size - header_size;
    box->type = ot_mp4_u32(ctx->data + start + 4);
    *position = start + total_size;
    return OT_MP4_OK;
}

static int ot_mp4_full_box(const uint8_t *data, size_t size, uint8_t *version,
                           uint32_t *flags)
{
    if (size < 4) {
        return 0;
    }
    *version = data[0];
    *flags = ((uint32_t)data[1] << 16) | ((uint32_t)data[2] << 8) | (uint32_t)data[3];
    return 1;
}

static int ot_mp4_descriptor(const uint8_t *data, size_t limit, size_t *position,
                             uint8_t *tag, size_t *content_offset, size_t *content_size)
{
    size_t pos;
    uint32_t length;
    unsigned count;
    uint8_t byte;

    pos = *position;
    if (pos >= limit) {
        return 0;
    }
    *tag = data[pos++];
    length = 0;
    count = 0;
    for (;;) {
        if (pos >= limit) {
            return 0;
        }
        byte = data[pos++];
        length = (length << 7) | (uint32_t)(byte & 0x7Fu);
        count++;
        if ((byte & 0x80u) == 0) {
            break;
        }
        if (count == 4) {
            return 0;
        }
    }
    if ((size_t)length > limit - pos) {
        return 0;
    }
    *content_offset = pos;
    *content_size = (size_t)length;
    *position = pos + (size_t)length;
    return 1;
}

static ot_mp4_status ot_mp4_parse_mdhd(const ot_mp4_ctx *ctx, const ot_mp4_box *box,
                                       uint32_t *timescale)
{
    const uint8_t *data;
    uint8_t version;
    uint32_t flags;

    data = ctx->data + box->payload_offset;
    if (!ot_mp4_full_box(data, box->payload_size, &version, &flags)) {
        return OT_MP4_ERR_TRUNCATED;
    }
    if (version > 1) {
        return OT_MP4_ERR_UNSUPPORTED;
    }
    if (flags != 0) {
        return OT_MP4_ERR_RESERVED;
    }
    if (version == 0) {
        if (box->payload_size < 24) {
            return OT_MP4_ERR_TRUNCATED;
        }
        *timescale = ot_mp4_u32(data + 12);
    } else {
        if (box->payload_size < 36) {
            return OT_MP4_ERR_TRUNCATED;
        }
        *timescale = ot_mp4_u32(data + 20);
    }
    if (*timescale == 0) {
        return OT_MP4_ERR_BOX_SIZE;
    }
    return OT_MP4_OK;
}

static ot_mp4_status ot_mp4_parse_tkhd(const ot_mp4_ctx *ctx, const ot_mp4_box *box,
                                       uint32_t *track_id)
{
    const uint8_t *data;
    uint8_t version;
    uint32_t flags;

    data = ctx->data + box->payload_offset;
    if (!ot_mp4_full_box(data, box->payload_size, &version, &flags)) {
        return OT_MP4_ERR_TRUNCATED;
    }
    if (version > 1) {
        return OT_MP4_ERR_UNSUPPORTED;
    }
    if ((flags & ~0x000007u) != 0) {
        return OT_MP4_ERR_RESERVED;
    }
    if (version == 0) {
        if (box->payload_size < 16) {
            return OT_MP4_ERR_TRUNCATED;
        }
        *track_id = ot_mp4_u32(data + 12);
    } else {
        if (box->payload_size < 24) {
            return OT_MP4_ERR_TRUNCATED;
        }
        *track_id = ot_mp4_u32(data + 20);
    }
    if (*track_id == 0) {
        return OT_MP4_ERR_TRACK_ID;
    }
    return OT_MP4_OK;
}

static ot_mp4_status ot_mp4_parse_hdlr(const ot_mp4_ctx *ctx, const ot_mp4_box *box,
                                       uint32_t *handler)
{
    const uint8_t *data;
    uint8_t version;
    uint32_t flags;

    data = ctx->data + box->payload_offset;
    if (!ot_mp4_full_box(data, box->payload_size, &version, &flags)) {
        return OT_MP4_ERR_TRUNCATED;
    }
    if (version != 0) {
        return OT_MP4_ERR_UNSUPPORTED;
    }
    if (flags != 0) {
        return OT_MP4_ERR_RESERVED;
    }
    if (box->payload_size < 12) {
        return OT_MP4_ERR_TRUNCATED;
    }
    *handler = ot_mp4_u32(data + 8);
    return OT_MP4_OK;
}

static ot_mp4_status ot_mp4_parse_esds(const ot_mp4_ctx *ctx, const ot_mp4_box *box,
                                       ot_mp4_init *out)
{
    const uint8_t *data;
    size_t end;
    size_t position;
    size_t content_offset;
    size_t content_size;
    size_t cursor;
    size_t cursor_end;
    uint8_t tag;
    uint8_t version;
    uint32_t flags;
    uint8_t asc[OT_MP4_MAX_ASC_SIZE];
    size_t asc_size;
    int have_asc;
    ot_aac_asc parsed;
    ot_aac_status aac_status;

    data = ctx->data + box->payload_offset;
    if (!ot_mp4_full_box(data, box->payload_size, &version, &flags)) {
        return OT_MP4_ERR_TRUNCATED;
    }
    if (version != 0 || flags != 0) {
        return OT_MP4_ERR_UNSUPPORTED;
    }
    end = box->payload_offset + box->payload_size;
    position = box->payload_offset + 4;
    if (!ot_mp4_descriptor(ctx->data, end, &position, &tag, &content_offset, &content_size) ||
        tag != 0x03) {
        return OT_MP4_ERR_ESDS;
    }
    if (content_offset + content_size != end) {
        return OT_MP4_ERR_ESDS;
    }
    if (content_size < 3) {
        return OT_MP4_ERR_ESDS;
    }

    cursor = content_offset;
    cursor_end = content_offset + content_size;
    flags = ctx->data[cursor + 2];
    cursor += 3;
    if ((flags & 0x80u) != 0) {
        if (cursor_end - cursor < 2) {
            return OT_MP4_ERR_ESDS;
        }
        cursor += 2;
    }
    if ((flags & 0x40u) != 0) {
        uint8_t url_length;

        if (cursor >= cursor_end) {
            return OT_MP4_ERR_ESDS;
        }
        url_length = ctx->data[cursor++];
        if ((size_t)url_length > cursor_end - cursor) {
            return OT_MP4_ERR_ESDS;
        }
        cursor += url_length;
    }
    if ((flags & 0x20u) != 0) {
        if (cursor_end - cursor < 2) {
            return OT_MP4_ERR_ESDS;
        }
        cursor += 2;
    }

    have_asc = 0;
    asc_size = 0;
    while (cursor < cursor_end) {
        size_t descriptor_content;
        size_t descriptor_size;

        if (!ot_mp4_descriptor(ctx->data, cursor_end, &cursor, &tag, &descriptor_content,
                               &descriptor_size)) {
            return OT_MP4_ERR_ESDS;
        }
        if (tag == 0x04) {
            const uint8_t *decoder;
            size_t decoder_cursor;
            size_t decoder_end;

            if (descriptor_size < 13) {
                return OT_MP4_ERR_ESDS;
            }
            decoder = ctx->data + descriptor_content;
            if (decoder[0] != 0x40 && decoder[0] != 0x66 && decoder[0] != 0x67 &&
                decoder[0] != 0x68) {
                return OT_MP4_ERR_UNSUPPORTED;
            }
            if ((decoder[1] >> 2) != 5) {
                return OT_MP4_ERR_UNSUPPORTED;
            }
            if ((decoder[1] & 1u) == 0) {
                return OT_MP4_ERR_RESERVED;
            }
            decoder_cursor = descriptor_content + 13;
            decoder_end = descriptor_content + descriptor_size;
            while (decoder_cursor < decoder_end) {
                size_t dsi_content;
                size_t dsi_size;

                if (!ot_mp4_descriptor(ctx->data, decoder_end, &decoder_cursor, &tag,
                                       &dsi_content, &dsi_size)) {
                    return OT_MP4_ERR_ESDS;
                }
                if (tag == 0x05 && !have_asc) {
                    if (dsi_size == 0) {
                        return OT_MP4_ERR_NO_ASC;
                    }
                    if (dsi_size > sizeof(asc)) {
                        return OT_MP4_ERR_LIMIT;
                    }
                    memcpy(asc, ctx->data + dsi_content, dsi_size);
                    asc_size = dsi_size;
                    have_asc = 1;
                }
            }
        }
    }
    if (!have_asc) {
        return OT_MP4_ERR_NO_ASC;
    }

    aac_status = ot_aac_parse_asc(asc, asc_size, &parsed);
    if (aac_status != OT_AAC_OK) {
        if (aac_status == OT_AAC_ERR_UNSUPPORTED || aac_status == OT_AAC_ERR_OBJECT_TYPE) {
            return OT_MP4_ERR_UNSUPPORTED;
        }
        return OT_MP4_ERR_ASC;
    }

    out->sample_rate = parsed.sample_rate;
    out->channel_count = parsed.channels;
    out->frames_per_packet = parsed.frame_length;
    out->object_type = parsed.object_type;
    out->sample_rate_index = parsed.sample_rate_index;
    out->asc_size = (uint8_t)asc_size;
    memcpy(out->asc, asc, asc_size);
    out->es_descriptor_offset = box->payload_offset + 4;
    out->es_descriptor_size = end - out->es_descriptor_offset;
    return OT_MP4_OK;
}

static ot_mp4_status ot_mp4_parse_mp4a(ot_mp4_ctx *ctx, const ot_mp4_box *box,
                                       ot_mp4_init *out)
{
    const uint8_t *entry;
    uint16_t version;
    uint16_t channels;
    uint32_t rate;
    size_t position;
    size_t end;
    ot_mp4_box esds = {0};
    int have_esds;

    if (box->payload_size < 28) {
        return OT_MP4_ERR_TRUNCATED;
    }
    entry = ctx->data + box->payload_offset;
    if (ot_mp4_u16(entry + 6) == 0) {
        return OT_MP4_ERR_SAMPLE_ENTRY;
    }
    version = ot_mp4_u16(entry + 8);
    if (version != 0) {
        return OT_MP4_ERR_UNSUPPORTED;
    }
    channels = ot_mp4_u16(entry + 16);
    rate = ot_mp4_u32(entry + 24) >> 16;
    if (channels == 0 || rate == 0) {
        return OT_MP4_ERR_SAMPLE_ENTRY;
    }

    end = box->payload_offset + box->payload_size;
    position = box->payload_offset + 28;
    have_esds = 0;
    while (position < end) {
        ot_mp4_box child;
        ot_mp4_status status;

        status = ot_mp4_read_box(ctx, end, &position, &child);
        if (status != OT_MP4_OK) {
            return status;
        }
        if (child.type == OT_MP4_BOX_ESDS && !have_esds) {
            esds = child;
            have_esds = 1;
        }
    }
    if (!have_esds) {
        return OT_MP4_ERR_NO_ASC;
    }
    {
        ot_mp4_status status;

        status = ot_mp4_parse_esds(ctx, &esds, out);
        if (status != OT_MP4_OK) {
            return status;
        }
    }
    if (rate != out->sample_rate || channels != out->channel_count) {
        return OT_MP4_ERR_SAMPLE_ENTRY;
    }
    return OT_MP4_OK;
}

static ot_mp4_status ot_mp4_parse_stsd(ot_mp4_ctx *ctx, const ot_mp4_box *box,
                                       ot_mp4_init *out)
{
    const uint8_t *data;
    uint8_t version;
    uint32_t flags;
    uint32_t entry_count;
    uint32_t count;
    size_t position;
    size_t end;
    int have_mp4a;
    ot_mp4_init candidate;

    data = ctx->data + box->payload_offset;
    if (!ot_mp4_full_box(data, box->payload_size, &version, &flags)) {
        return OT_MP4_ERR_TRUNCATED;
    }
    if (version != 0) {
        return OT_MP4_ERR_UNSUPPORTED;
    }
    if (flags != 0) {
        return OT_MP4_ERR_RESERVED;
    }
    if (box->payload_size < 8) {
        return OT_MP4_ERR_TRUNCATED;
    }
    entry_count = ot_mp4_u32(data + 4);
    if (entry_count == 0) {
        return OT_MP4_ERR_NO_SAMPLE_ENTRY;
    }

    candidate = *out;
    position = box->payload_offset + 8;
    end = box->payload_offset + box->payload_size;
    count = 0;
    have_mp4a = 0;
    while (position < end) {
        ot_mp4_box entry;
        ot_mp4_status status;

        status = ot_mp4_read_box(ctx, end, &position, &entry);
        if (status != OT_MP4_OK) {
            return status;
        }
        count++;
        if (entry.type == OT_MP4_BOX_MP4A && !have_mp4a) {
            status = ot_mp4_parse_mp4a(ctx, &entry, &candidate);
            if (status != OT_MP4_OK) {
                return status;
            }
            have_mp4a = 1;
        }
    }
    if (count != entry_count) {
        return OT_MP4_ERR_BOX_SIZE;
    }
    if (!have_mp4a) {
        return OT_MP4_ERR_NO_SAMPLE_ENTRY;
    }
    *out = candidate;
    return OT_MP4_OK;
}

static ot_mp4_status ot_mp4_find_box(ot_mp4_ctx *ctx, size_t start, size_t end,
                                     uint32_t type, ot_mp4_box *found, int *have_found)
{
    size_t position;

    position = start;
    while (position < end) {
        ot_mp4_box box;
        ot_mp4_status status;

        status = ot_mp4_read_box(ctx, end, &position, &box);
        if (status != OT_MP4_OK) {
            return status;
        }
        if (box.type == type && !*have_found) {
            *found = box;
            *have_found = 1;
        }
    }
    return OT_MP4_OK;
}

static ot_mp4_status ot_mp4_parse_stbl(ot_mp4_ctx *ctx, const ot_mp4_box *box,
                                       ot_mp4_init *out)
{
    ot_mp4_box stsd;
    int have_stsd;
    ot_mp4_status status;

    have_stsd = 0;
    status = ot_mp4_find_box(ctx, box->payload_offset,
                             box->payload_offset + box->payload_size, OT_MP4_BOX_STSD,
                             &stsd, &have_stsd);
    if (status != OT_MP4_OK) {
        return status;
    }
    if (!have_stsd) {
        return OT_MP4_ERR_BOX_MISSING;
    }
    return ot_mp4_parse_stsd(ctx, &stsd, out);
}

static ot_mp4_status ot_mp4_parse_minf(ot_mp4_ctx *ctx, const ot_mp4_box *box,
                                       ot_mp4_init *out)
{
    ot_mp4_box stbl;
    int have_stbl;
    ot_mp4_status status;

    have_stbl = 0;
    status = ot_mp4_find_box(ctx, box->payload_offset,
                             box->payload_offset + box->payload_size, OT_MP4_BOX_STBL,
                             &stbl, &have_stbl);
    if (status != OT_MP4_OK) {
        return status;
    }
    if (!have_stbl) {
        return OT_MP4_ERR_BOX_MISSING;
    }
    return ot_mp4_parse_stbl(ctx, &stbl, out);
}

static ot_mp4_status ot_mp4_parse_mdia(ot_mp4_ctx *ctx, const ot_mp4_box *box,
                                       ot_mp4_init *out, int *is_audio)
{
    ot_mp4_box mdhd;
    ot_mp4_box hdlr;
    ot_mp4_box minf;
    int have_mdhd;
    int have_hdlr;
    int have_minf;
    uint32_t handler;
    ot_mp4_status status;

    have_mdhd = 0;
    have_hdlr = 0;
    have_minf = 0;
    status = ot_mp4_find_box(ctx, box->payload_offset,
                             box->payload_offset + box->payload_size, OT_MP4_BOX_MDHD,
                             &mdhd, &have_mdhd);
    if (status != OT_MP4_OK) {
        return status;
    }
    status = ot_mp4_find_box(ctx, box->payload_offset,
                             box->payload_offset + box->payload_size, OT_MP4_BOX_HDLR,
                             &hdlr, &have_hdlr);
    if (status != OT_MP4_OK) {
        return status;
    }
    status = ot_mp4_find_box(ctx, box->payload_offset,
                             box->payload_offset + box->payload_size, OT_MP4_BOX_MINF,
                             &minf, &have_minf);
    if (status != OT_MP4_OK) {
        return status;
    }
    if (!have_mdhd || !have_hdlr) {
        return OT_MP4_ERR_BOX_MISSING;
    }
    status = ot_mp4_parse_mdhd(ctx, &mdhd, &out->timescale);
    if (status != OT_MP4_OK) {
        return status;
    }
    status = ot_mp4_parse_hdlr(ctx, &hdlr, &handler);
    if (status != OT_MP4_OK) {
        return status;
    }
    *is_audio = handler == OT_MP4_HANDLER_SOUN;
    if (!*is_audio) {
        return OT_MP4_OK;
    }
    if (!have_minf) {
        return OT_MP4_ERR_BOX_MISSING;
    }
    return ot_mp4_parse_minf(ctx, &minf, out);
}

static ot_mp4_status ot_mp4_parse_trak(ot_mp4_ctx *ctx, const ot_mp4_box *box,
                                       ot_mp4_init *out, int *is_audio)
{
    ot_mp4_box tkhd;
    ot_mp4_box mdia;
    int have_tkhd;
    int have_mdia;
    ot_mp4_status status;

    have_tkhd = 0;
    have_mdia = 0;
    status = ot_mp4_find_box(ctx, box->payload_offset,
                             box->payload_offset + box->payload_size, OT_MP4_BOX_TKHD,
                             &tkhd, &have_tkhd);
    if (status != OT_MP4_OK) {
        return status;
    }
    status = ot_mp4_find_box(ctx, box->payload_offset,
                             box->payload_offset + box->payload_size, OT_MP4_BOX_MDIA,
                             &mdia, &have_mdia);
    if (status != OT_MP4_OK) {
        return status;
    }
    if (!have_tkhd || !have_mdia) {
        return OT_MP4_ERR_BOX_MISSING;
    }
    status = ot_mp4_parse_tkhd(ctx, &tkhd, &out->track_id);
    if (status != OT_MP4_OK) {
        return status;
    }
    return ot_mp4_parse_mdia(ctx, &mdia, out, is_audio);
}

static ot_mp4_status ot_mp4_parse_moov(ot_mp4_ctx *ctx, const ot_mp4_box *box,
                                       ot_mp4_init *out, int *have_audio)
{
    size_t position;
    size_t end;

    position = box->payload_offset;
    end = box->payload_offset + box->payload_size;
    while (position < end) {
        ot_mp4_box child;
        ot_mp4_status status;

        status = ot_mp4_read_box(ctx, end, &position, &child);
        if (status != OT_MP4_OK) {
            return status;
        }
        if (child.type == OT_MP4_BOX_TRAK) {
            ot_mp4_init candidate;
            int is_audio;

            memset(&candidate, 0, sizeof(candidate));
            is_audio = 0;
            status = ot_mp4_parse_trak(ctx, &child, &candidate, &is_audio);
            if (status != OT_MP4_OK) {
                return status;
            }
            if (is_audio && !*have_audio) {
                *out = candidate;
                *have_audio = 1;
            }
        }
    }
    return OT_MP4_OK;
}

ot_mp4_status ot_mp4_parse_init(const uint8_t *data, size_t length, ot_mp4_init *out)
{
    ot_mp4_ctx ctx;
    ot_mp4_init candidate;
    size_t position;
    int have_moov;
    int have_audio;
    ot_mp4_status status;

    if (out == NULL) {
        return OT_MP4_ERR_ARGUMENT;
    }
    memset(out, 0, sizeof(*out));
    if (data == NULL) {
        return OT_MP4_ERR_ARGUMENT;
    }
    if (length == 0) {
        return OT_MP4_ERR_TRUNCATED;
    }

    ctx.data = data;
    ctx.box_count = 0;
    ctx.max_boxes = OT_MP4_DEFAULT_MAX_BOXES;
    memset(&candidate, 0, sizeof(candidate));
    position = 0;
    have_moov = 0;
    have_audio = 0;
    while (position < length) {
        ot_mp4_box box;

        status = ot_mp4_read_box(&ctx, length, &position, &box);
        if (status != OT_MP4_OK) {
            return status;
        }
        if (box.type == OT_MP4_BOX_MOOV) {
            if (have_moov) {
                return OT_MP4_ERR_BOX_SIZE;
            }
            have_moov = 1;
            status = ot_mp4_parse_moov(&ctx, &box, &candidate, &have_audio);
            if (status != OT_MP4_OK) {
                return status;
            }
        }
    }
    if (!have_moov) {
        return OT_MP4_ERR_BOX_MISSING;
    }
    if (!have_audio) {
        return OT_MP4_ERR_NO_TRACK;
    }
    *out = candidate;
    return OT_MP4_OK;
}

static void ot_mp4_limits_resolve(const ot_mp4_limits *input, ot_mp4_limits *limits)
{
    if (input != NULL) {
        *limits = *input;
    } else {
        memset(limits, 0, sizeof(*limits));
    }
    if (limits->max_packets == 0) {
        limits->max_packets = OT_MP4_DEFAULT_MAX_PACKETS;
    }
    if (limits->max_sample_size == 0) {
        limits->max_sample_size = OT_MP4_DEFAULT_MAX_SAMPLE_SIZE;
    }
    if (limits->max_boxes == 0) {
        limits->max_boxes = OT_MP4_DEFAULT_MAX_BOXES;
    }
}

static ot_mp4_status ot_mp4_parse_tfhd(const ot_mp4_ctx *ctx, const ot_mp4_box *box,
                                       ot_mp4_tfhd *tfhd)
{
    const uint8_t *data;
    uint8_t version;
    uint32_t flags;
    size_t pos;

    data = ctx->data + box->payload_offset;
    if (!ot_mp4_full_box(data, box->payload_size, &version, &flags)) {
        return OT_MP4_ERR_TRUNCATED;
    }
    if (version != 0) {
        return OT_MP4_ERR_UNSUPPORTED;
    }
    if ((flags & ~OT_MP4_TFHD_KNOWN_FLAGS) != 0) {
        return OT_MP4_ERR_RESERVED;
    }
    if (box->payload_size < 8) {
        return OT_MP4_ERR_TRUNCATED;
    }
    memset(tfhd, 0, sizeof(*tfhd));
    tfhd->track_id = ot_mp4_u32(data + 4);
    if (tfhd->track_id == 0) {
        return OT_MP4_ERR_TRACK_ID;
    }
    tfhd->default_base_is_moof = (uint8_t)((flags & 0x00020000u) != 0);
    pos = 8;
    if ((flags & 0x000001u) != 0) {
        if (box->payload_size - pos < 8) {
            return OT_MP4_ERR_TRUNCATED;
        }
        tfhd->base_data_offset = ot_mp4_u64(data + pos);
        tfhd->has_base_data_offset = 1;
        pos += 8;
    }
    if ((flags & 0x000002u) != 0) {
        if (box->payload_size - pos < 4) {
            return OT_MP4_ERR_TRUNCATED;
        }
        pos += 4;
    }
    if ((flags & 0x000008u) != 0) {
        if (box->payload_size - pos < 4) {
            return OT_MP4_ERR_TRUNCATED;
        }
        tfhd->default_duration = ot_mp4_u32(data + pos);
        tfhd->has_default_duration = 1;
        pos += 4;
    }
    if ((flags & 0x000010u) != 0) {
        if (box->payload_size - pos < 4) {
            return OT_MP4_ERR_TRUNCATED;
        }
        tfhd->default_size = ot_mp4_u32(data + pos);
        tfhd->has_default_size = 1;
        pos += 4;
    }
    if ((flags & 0x000020u) != 0) {
        if (box->payload_size - pos < 4) {
            return OT_MP4_ERR_TRUNCATED;
        }
        tfhd->default_flags = ot_mp4_u32(data + pos);
        tfhd->has_default_flags = 1;
        pos += 4;
    }
    if (pos != box->payload_size) {
        return OT_MP4_ERR_BOX_SIZE;
    }
    return OT_MP4_OK;
}

static ot_mp4_status ot_mp4_parse_mfhd(const ot_mp4_ctx *ctx, const ot_mp4_box *box)
{
    const uint8_t *data;
    uint8_t version;
    uint32_t flags;

    data = ctx->data + box->payload_offset;
    if (!ot_mp4_full_box(data, box->payload_size, &version, &flags)) {
        return OT_MP4_ERR_TRUNCATED;
    }
    if (version != 0) {
        return OT_MP4_ERR_UNSUPPORTED;
    }
    if (flags != 0) {
        return OT_MP4_ERR_RESERVED;
    }
    if (box->payload_size != 8) {
        return OT_MP4_ERR_BOX_SIZE;
    }
    return OT_MP4_OK;
}

static ot_mp4_status ot_mp4_parse_tfdt(const ot_mp4_ctx *ctx, const ot_mp4_box *box,
                                       uint64_t *base_time)
{
    const uint8_t *data;
    uint8_t version;
    uint32_t flags;

    data = ctx->data + box->payload_offset;
    if (!ot_mp4_full_box(data, box->payload_size, &version, &flags)) {
        return OT_MP4_ERR_TRUNCATED;
    }
    if (flags != 0) {
        return OT_MP4_ERR_RESERVED;
    }
    if (version == 0) {
        if (box->payload_size != 8) {
            return box->payload_size < 8 ? OT_MP4_ERR_TRUNCATED : OT_MP4_ERR_BOX_SIZE;
        }
        *base_time = ot_mp4_u32(data + 4);
    } else if (version == 1) {
        if (box->payload_size != 12) {
            return box->payload_size < 12 ? OT_MP4_ERR_TRUNCATED : OT_MP4_ERR_BOX_SIZE;
        }
        *base_time = ot_mp4_u64(data + 4);
    } else {
        return OT_MP4_ERR_UNSUPPORTED;
    }
    return OT_MP4_OK;
}

typedef struct {
    ot_mp4_segment *segment;
    size_t packet_capacity;
    const ot_mp4_limits *limits;
    uint32_t track_id;
    uint32_t timescale;
    uint64_t running_decode_time;
    uint64_t base_decode_time;
    int have_base_decode_time;
    int have_matching_traf;
    uint64_t mdat_payload_start;
    uint64_t mdat_payload_end;
    uint64_t moof_start;
    uint64_t moof_base;
} ot_mp4_segment_state;

static ot_mp4_status ot_mp4_append_packet(ot_mp4_segment_state *state,
                                          const ot_mp4_packet *packet)
{
    ot_mp4_segment *segment;

    segment = state->segment;
    if (segment->packet_count >= state->limits->max_packets) {
        return OT_MP4_ERR_LIMIT;
    }
    if (segment->packet_count == state->packet_capacity) {
        size_t capacity;
        ot_mp4_packet *packets;

        if (state->packet_capacity == 0) {
            capacity = 64;
        } else if (state->packet_capacity > state->limits->max_packets / 2) {
            capacity = state->limits->max_packets;
        } else {
            capacity = state->packet_capacity * 2;
        }
        if (capacity > state->limits->max_packets) {
            capacity = state->limits->max_packets;
        }
        if (capacity <= segment->packet_count) {
            capacity = segment->packet_count + 1;
        }
        if (capacity > SIZE_MAX / sizeof(*packets)) {
            return OT_MP4_ERR_LIMIT;
        }
        packets = (ot_mp4_packet *)realloc(segment->packets, capacity * sizeof(*packets));
        if (packets == NULL) {
            return OT_MP4_ERR_NO_MEMORY;
        }
        segment->packets = packets;
        state->packet_capacity = capacity;
    }
    segment->packets[segment->packet_count++] = *packet;
    if ((uint64_t)packet->duration > UINT64_MAX - segment->total_duration) {
        return OT_MP4_ERR_LIMIT;
    }
    segment->total_duration += packet->duration;
    return OT_MP4_OK;
}

static ot_mp4_status ot_mp4_trun_start(const ot_mp4_tfhd *tfhd,
                                       const ot_mp4_segment_state *state,
                                       int have_offset, int32_t data_offset,
                                       uint64_t *next_data_pos, uint64_t *run_start)
{
    uint64_t base;

    base = tfhd->has_base_data_offset ? tfhd->base_data_offset : state->moof_start;
    if (!have_offset) {
        *run_start = *next_data_pos;
        return OT_MP4_OK;
    }
    if (data_offset >= 0) {
        if ((uint64_t)data_offset > UINT64_MAX - base) {
            return OT_MP4_ERR_OFFSET;
        }
        *run_start = base + (uint64_t)data_offset;
    } else {
        uint64_t magnitude;

        magnitude = (uint64_t)(-(int64_t)data_offset);
        if (magnitude > base) {
            return OT_MP4_ERR_OFFSET;
        }
        *run_start = base - magnitude;
    }
    return OT_MP4_OK;
}

static ot_mp4_status ot_mp4_parse_trun(ot_mp4_ctx *ctx, const ot_mp4_box *box,
                                       const ot_mp4_tfhd *tfhd,
                                       ot_mp4_segment_state *state,
                                       uint64_t *next_data_pos)
{
    const uint8_t *data;
    uint8_t version;
    uint32_t flags;
    uint32_t sample_count;
    uint32_t first_sample_flags;
    int have_first_flags;
    int have_offset;
    int32_t data_offset;
    uint64_t entry_bytes;
    uint64_t expected_size;
    uint64_t run_start;
    const uint8_t *cursor;
    size_t payload_end;
    uint32_t index;
    ot_mp4_status status;

    data = ctx->data + box->payload_offset;
    if (!ot_mp4_full_box(data, box->payload_size, &version, &flags)) {
        return OT_MP4_ERR_TRUNCATED;
    }
    if (version > 1) {
        return OT_MP4_ERR_UNSUPPORTED;
    }
    if ((flags & ~OT_MP4_TRUN_KNOWN_FLAGS) != 0) {
        return OT_MP4_ERR_RESERVED;
    }
    if (box->payload_size < 8) {
        return OT_MP4_ERR_TRUNCATED;
    }
    sample_count = ot_mp4_u32(data + 4);
    entry_bytes = 0;
    if ((flags & 0x000100u) != 0) {
        entry_bytes += 4;
    }
    if ((flags & 0x000200u) != 0) {
        entry_bytes += 4;
    }
    if ((flags & 0x000400u) != 0) {
        entry_bytes += 4;
    }
    if ((flags & 0x000800u) != 0) {
        entry_bytes += 4;
    }
    expected_size = 8;
    if ((flags & 0x000001u) != 0) {
        expected_size += 4;
    }
    if ((flags & 0x000004u) != 0) {
        expected_size += 4;
    }
    if (entry_bytes != 0 && sample_count > (UINT64_MAX - expected_size) / entry_bytes) {
        return OT_MP4_ERR_BOX_SIZE;
    }
    expected_size += (uint64_t)sample_count * entry_bytes;
    if (expected_size != (uint64_t)box->payload_size) {
        return expected_size > (uint64_t)box->payload_size ? OT_MP4_ERR_TRUNCATED
                                                           : OT_MP4_ERR_BOX_SIZE;
    }

    cursor = data + 8;
    payload_end = box->payload_offset + box->payload_size;
    have_offset = 0;
    data_offset = 0;
    if ((flags & 0x000001u) != 0) {
        data_offset = (int32_t)ot_mp4_u32(cursor);
        cursor += 4;
        have_offset = 1;
    }
    have_first_flags = 0;
    first_sample_flags = 0;
    if ((flags & 0x000004u) != 0) {
        first_sample_flags = ot_mp4_u32(cursor);
        cursor += 4;
        have_first_flags = 1;
    }

    status = ot_mp4_trun_start(tfhd, state, have_offset, data_offset, next_data_pos,
                               &run_start);
    if (status != OT_MP4_OK) {
        return status;
    }
    if (have_offset) {
        *next_data_pos = run_start;
    }

    for (index = 0; index < sample_count; index++) {
        uint32_t duration;
        uint32_t size;
        uint32_t sample_flags;
        uint32_t value;
        ot_mp4_packet packet;

        if ((flags & 0x000100u) != 0) {
            duration = ot_mp4_u32(cursor);
            cursor += 4;
        } else if (tfhd->has_default_duration) {
            duration = tfhd->default_duration;
        } else {
            return OT_MP4_ERR_NO_SAMPLE_DURATION;
        }
        if ((flags & 0x000200u) != 0) {
            size = ot_mp4_u32(cursor);
            cursor += 4;
        } else if (tfhd->has_default_size) {
            size = tfhd->default_size;
        } else {
            return OT_MP4_ERR_NO_SAMPLE_SIZE;
        }
        if ((flags & 0x000400u) != 0) {
            sample_flags = ot_mp4_u32(cursor);
            cursor += 4;
        } else if (tfhd->has_default_flags) {
            sample_flags = tfhd->default_flags;
        } else {
            sample_flags = 0;
        }
        if (index == 0 && have_first_flags) {
            sample_flags = first_sample_flags;
        }
        if ((flags & 0x000800u) != 0) {
            value = ot_mp4_u32(cursor);
            cursor += 4;
            (void)value;
        }
        if (size == 0 || size > state->limits->max_sample_size) {
            return OT_MP4_ERR_SAMPLE_SIZE;
        }
        if (run_start < state->mdat_payload_start ||
            run_start > state->mdat_payload_end ||
            (uint64_t)size > state->mdat_payload_end - run_start) {
            return OT_MP4_ERR_OFFSET;
        }
        if (run_start > UINT32_MAX) {
            return OT_MP4_ERR_OFFSET;
        }
        packet.offset = (uint32_t)run_start;
        packet.size = size;
        packet.duration = duration;
        packet.flags = sample_flags;
        status = ot_mp4_append_packet(state, &packet);
        if (status != OT_MP4_OK) {
            return status;
        }
        run_start += size;
    }
    if ((size_t)(cursor - ctx->data) > payload_end) {
        return OT_MP4_ERR_BOX_SIZE;
    }
    *next_data_pos = run_start;
    return OT_MP4_OK;
}

static ot_mp4_status ot_mp4_parse_traf(ot_mp4_ctx *ctx, const ot_mp4_box *box,
                                       ot_mp4_segment_state *state)
{
    ot_mp4_tfhd tfhd;
    uint64_t tfdt;
    int have_tfhd;
    int have_tfdt;
    size_t position;
    size_t end;
    size_t position2;
    uint64_t next_data_pos;
    uint64_t traf_duration;
    uint64_t traf_start;
    ot_mp4_status status;

    memset(&tfhd, 0, sizeof(tfhd));
    have_tfhd = 0;
    position = box->payload_offset;
    end = box->payload_offset + box->payload_size;
    while (position < end) {
        ot_mp4_box child;

        status = ot_mp4_read_box(ctx, end, &position, &child);
        if (status != OT_MP4_OK) {
            return status;
        }
        if (child.type == OT_MP4_BOX_TFHD) {
            if (have_tfhd) {
                return OT_MP4_ERR_BOX_SIZE;
            }
            status = ot_mp4_parse_tfhd(ctx, &child, &tfhd);
            if (status != OT_MP4_OK) {
                return status;
            }
            have_tfhd = 1;
        }
    }
    if (!have_tfhd) {
        return OT_MP4_ERR_BOX_MISSING;
    }
    if (tfhd.has_base_data_offset) {
        state->moof_base = tfhd.base_data_offset;
    } else if (tfhd.default_base_is_moof) {
        state->moof_base = state->moof_start;
    }
    tfhd.base_data_offset = state->moof_base;
    tfhd.has_base_data_offset = 1;
    if (tfhd.track_id != state->track_id) {
        return OT_MP4_OK;
    }
    state->have_matching_traf = 1;

    have_tfdt = 0;
    tfdt = 0;
    position2 = box->payload_offset;
    next_data_pos = tfhd.has_base_data_offset ? tfhd.base_data_offset
                                              : state->moof_start;
    traf_duration = 0;
    while (position2 < end) {
        ot_mp4_box child;

        status = ot_mp4_read_box(ctx, end, &position2, &child);
        if (status != OT_MP4_OK) {
            return status;
        }
        if (child.type == OT_MP4_BOX_TFDT) {
            if (have_tfdt) {
                return OT_MP4_ERR_BOX_SIZE;
            }
            status = ot_mp4_parse_tfdt(ctx, &child, &tfdt);
            if (status != OT_MP4_OK) {
                return status;
            }
            have_tfdt = 1;
        } else if (child.type == OT_MP4_BOX_TRUN) {
            uint64_t before;

            before = state->segment->total_duration;
            status = ot_mp4_parse_trun(ctx, &child, &tfhd, state, &next_data_pos);
            if (status != OT_MP4_OK) {
                return status;
            }
            if (state->segment->total_duration < before ||
                state->segment->total_duration - before > UINT64_MAX - traf_duration) {
                return OT_MP4_ERR_LIMIT;
            }
            traf_duration += state->segment->total_duration - before;
        }
    }
    traf_start = have_tfdt ? tfdt : state->running_decode_time;
    if (!state->have_base_decode_time) {
        state->base_decode_time = traf_start;
        state->have_base_decode_time = 1;
    }
    if (traf_duration > UINT64_MAX - traf_start) {
        return OT_MP4_ERR_LIMIT;
    }
    state->running_decode_time = traf_start + traf_duration;
    return OT_MP4_OK;
}

static ot_mp4_status ot_mp4_parse_moof(ot_mp4_ctx *ctx, const ot_mp4_box *moof,
                                       ot_mp4_segment_state *state)
{
    size_t position;
    size_t end;
    int have_mfhd;
    ot_mp4_status status;

    position = moof->payload_offset;
    end = moof->payload_offset + moof->payload_size;
    state->moof_base = moof->start;
    have_mfhd = 0;
    while (position < end) {
        ot_mp4_box child;

        status = ot_mp4_read_box(ctx, end, &position, &child);
        if (status != OT_MP4_OK) {
            return status;
        }
        if (child.type == OT_MP4_BOX_MFHD) {
            if (have_mfhd) {
                return OT_MP4_ERR_BOX_SIZE;
            }
            status = ot_mp4_parse_mfhd(ctx, &child);
            if (status != OT_MP4_OK) {
                return status;
            }
            have_mfhd = 1;
        } else if (child.type == OT_MP4_BOX_TRAF) {
            status = ot_mp4_parse_traf(ctx, &child, state);
            if (status != OT_MP4_OK) {
                return status;
            }
        }
    }
    if (!have_mfhd) {
        return OT_MP4_ERR_BOX_MISSING;
    }
    return OT_MP4_OK;
}

void ot_mp4_segment_free(ot_mp4_segment *segment)
{
    if (segment == NULL) {
        return;
    }
    free(segment->packets);
    memset(segment, 0, sizeof(*segment));
}

ot_mp4_status ot_mp4_parse_segment(const uint8_t *data, size_t length,
                                   uint32_t track_id, uint32_t timescale,
                                   const ot_mp4_limits *limits, ot_mp4_segment *out)
{
    ot_mp4_limits resolved;
    ot_mp4_ctx ctx;
    ot_mp4_segment_state state;
    ot_mp4_segment segment;
    size_t position;
    ot_mp4_status status;

    if (out == NULL) {
        return OT_MP4_ERR_ARGUMENT;
    }
    memset(out, 0, sizeof(*out));
    if (data == NULL || track_id == 0 || timescale == 0) {
        return OT_MP4_ERR_ARGUMENT;
    }
    if (length == 0) {
        return OT_MP4_ERR_TRUNCATED;
    }
    if (length > (size_t)UINT32_MAX) {
        return OT_MP4_ERR_LIMIT;
    }
    ot_mp4_limits_resolve(limits, &resolved);
    ctx.data = data;
    ctx.box_count = 0;
    ctx.max_boxes = resolved.max_boxes;

    memset(&segment, 0, sizeof(segment));
    segment.track_id = track_id;
    segment.timescale = timescale;
    memset(&state, 0, sizeof(state));
    state.segment = &segment;
    state.limits = &resolved;
    state.track_id = track_id;
    state.timescale = timescale;

    position = 0;
    while (position < length) {
        ot_mp4_box box;

        status = ot_mp4_read_box(&ctx, length, &position, &box);
        if (status != OT_MP4_OK) {
            goto fail;
        }
        if (box.type == OT_MP4_BOX_MOOF) {
            ot_mp4_box mdat;
            size_t scan;
            int have_mdat;

            state.moof_start = box.start;
            scan = position;
            have_mdat = 0;
            while (scan < length) {
                ot_mp4_box next;

                status = ot_mp4_read_box(&ctx, length, &scan, &next);
                if (status != OT_MP4_OK) {
                    goto fail;
                }
                if (next.type == OT_MP4_BOX_MOOF) {
                    status = OT_MP4_ERR_MDAT;
                    goto fail;
                }
                if (next.type == OT_MP4_BOX_MDAT) {
                    mdat = next;
                    have_mdat = 1;
                    break;
                }
            }
            if (!have_mdat) {
                status = OT_MP4_ERR_MDAT;
                goto fail;
            }
            state.mdat_payload_start = mdat.payload_offset;
            state.mdat_payload_end = mdat.payload_offset + mdat.payload_size;
            status = ot_mp4_parse_moof(&ctx, &box, &state);
            if (status != OT_MP4_OK) {
                goto fail;
            }
            segment.moof_count++;
            position = scan;
        } else if (box.type == OT_MP4_BOX_MDAT) {
            status = OT_MP4_ERR_MDAT;
            goto fail;
        }
    }
    if (!state.have_matching_traf) {
        status = OT_MP4_ERR_NO_TRACK;
        goto fail;
    }
    if (segment.packet_count == 0) {
        status = OT_MP4_ERR_NO_SAMPLES;
        goto fail;
    }
    segment.base_decode_time = state.base_decode_time;
    *out = segment;
    return OT_MP4_OK;

fail:
    ot_mp4_segment_free(&segment);
    return status;
}
