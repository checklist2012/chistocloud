#include "ot_mp4.h"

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
        ot_mp4_status status_ = (expr);                                        \
        if (status_ != (expected)) {                                           \
            fprintf(stderr, "%s:%d: %s returned %d, expected %d\n", __FILE__,  \
                    __LINE__, #expr, (int)status_, (int)(expected));           \
            failures++;                                                        \
        }                                                                      \
    } while (0)

static uint8_t *load_file(const char *path, size_t *length)
{
    FILE *file;
    long size;
    uint8_t *data;

    file = fopen(path, "rb");
    if (file == NULL) {
        fprintf(stderr, "cannot open fixture %s\n", path);
        failures++;
        return NULL;
    }
    if (fseek(file, 0, SEEK_END) != 0) {
        fclose(file);
        failures++;
        return NULL;
    }
    size = ftell(file);
    if (size < 0 || fseek(file, 0, SEEK_SET) != 0) {
        fclose(file);
        failures++;
        return NULL;
    }
    data = (uint8_t *)malloc((size_t)size);
    if (data == NULL) {
        fclose(file);
        failures++;
        return NULL;
    }
    if (fread(data, 1, (size_t)size, file) != (size_t)size) {
        free(data);
        fclose(file);
        failures++;
        return NULL;
    }
    fclose(file);
    *length = (size_t)size;
    return data;
}

static uint32_t read_be32(const uint8_t *data)
{
    return ((uint32_t)data[0] << 24) | ((uint32_t)data[1] << 16) |
           ((uint32_t)data[2] << 8) | (uint32_t)data[3];
}

static void write_be32(uint8_t *data, uint32_t value)
{
    data[0] = (uint8_t)(value >> 24);
    data[1] = (uint8_t)(value >> 16);
    data[2] = (uint8_t)(value >> 8);
    data[3] = (uint8_t)value;
}

static size_t find_top_mdat(const uint8_t *data, size_t length)
{
    size_t position;

    position = 0;
    while (position + 8 <= length) {
        uint32_t size;
        uint32_t type;

        size = read_be32(data + position);
        type = read_be32(data + position + 4);
        if (size < 8 || (size_t)size > length - position) {
            return SIZE_MAX;
        }
        if (type == 0x6D646174u) {
            return position + 8;
        }
        position += size;
    }
    return SIZE_MAX;
}

static void test_fixture_rate(const char *rate_name, uint32_t rate,
                              uint16_t channels, const uint8_t *asc,
                              size_t asc_size, size_t expected_first_packets,
                              const uint64_t expected_durations[3])
{
    char path[256];
    uint8_t *init_data;
    uint8_t *segment_data[3] = {NULL, NULL, NULL};
    size_t init_length;
    size_t segment_length[3];
    ot_mp4_init init;
    ot_mp4_segment segment;
    uint64_t expected_base;
    size_t i;

    snprintf(path, sizeof(path), "tests/fixtures/hls/%s/init.mp4", rate_name);
    init_data = load_file(path, &init_length);
    if (init_data == NULL) {
        return;
    }
    CHECK_STATUS(ot_mp4_parse_init(init_data, init_length, &init), OT_MP4_OK);
    CHECK(init.track_id == 1);
    CHECK(init.timescale == rate);
    CHECK(init.sample_rate == rate);
    CHECK(init.channel_count == channels);
    CHECK(init.object_type == 2);
    CHECK(init.sample_rate_index <= 12);
    CHECK(init.frames_per_packet == 1024);
    CHECK(init.es_descriptor_size == 42);
    CHECK(init.es_descriptor_offset >= 12 && init.es_descriptor_offset <= init_length);
    if (init.es_descriptor_offset >= 12 && init.es_descriptor_offset <= init_length &&
        init_length - init.es_descriptor_offset >= 42) {
        const uint8_t *cookie = init_data + init.es_descriptor_offset;
        CHECK(memcmp(cookie - 8, "esds", 4) == 0);
        CHECK(read_be32(cookie - 12) == init.es_descriptor_size + 12);
        CHECK(cookie[0] == 0x03 && cookie[4] == 37);
        CHECK(cookie[8] == 0x04 && cookie[13] == 0x40);
        CHECK(cookie[26] == 0x05 && cookie[30] == asc_size);
        CHECK(asc_size == 5 && memcmp(cookie + 31, asc, asc_size) == 0);
        CHECK(cookie[36] == 0x06 && cookie[41] == 0x02);
    }
    CHECK(init.asc_size == asc_size);
    CHECK(asc_size <= sizeof(init.asc));
    if (asc_size <= sizeof(init.asc)) {
        CHECK(memcmp(init.asc, asc, asc_size) == 0);
    }
    free(init_data);

    expected_base = 0;
    for (i = 0; i < 3; i++) {
        size_t mdat_payload;
        size_t j;

        snprintf(path, sizeof(path), "tests/fixtures/hls/%s/seg%u.m4s", rate_name,
                 (unsigned)i);
        segment_data[i] = load_file(path, &segment_length[i]);
        if (segment_data[i] == NULL) {
            goto cleanup;
        }
        CHECK_STATUS(ot_mp4_parse_segment(segment_data[i], segment_length[i],
                                          init.track_id, init.timescale, NULL, &segment),
                     OT_MP4_OK);
        CHECK(segment.track_id == init.track_id);
        CHECK(segment.timescale == init.timescale);
        CHECK(segment.moof_count == 1);
        CHECK(segment.base_decode_time == expected_base);
        CHECK(segment.packet_count > 0);
        if (i == 0) {
            CHECK(segment.packet_count == expected_first_packets);
        }
        CHECK(segment.total_duration == expected_durations[i]);
        mdat_payload = find_top_mdat(segment_data[i], segment_length[i]);
        CHECK(mdat_payload != SIZE_MAX);
        {
            uint64_t summed_duration;
            summed_duration = 0;
            for (j = 0; j < segment.packet_count; j++) {
                const ot_mp4_packet *packet;

                packet = &segment.packets[j];
                CHECK(packet->size > 0);
                CHECK(packet->duration > 0);
                if (i < 2) {
                    CHECK(packet->duration == 1024);
                }
                summed_duration += packet->duration;
                CHECK((size_t)packet->offset + packet->size <= segment_length[i]);
            if (j == 0) {
                CHECK(packet->offset == mdat_payload);
                } else {
                    CHECK(packet->offset ==
                          segment.packets[j - 1].offset + segment.packets[j - 1].size);
                }
            }
            CHECK(summed_duration == segment.total_duration);
        }
        expected_base = segment.base_decode_time + segment.total_duration;
        ot_mp4_segment_free(&segment);
        CHECK(segment.packets == NULL);
        CHECK(segment.packet_count == 0);
        CHECK(segment.base_decode_time == 0);
    }

cleanup:
    for (i = 0; i < 3; i++) {
        free(segment_data[i]);
    }
}

static void test_fixtures(void)
{
    static const uint8_t asc_24000[] = {0x13, 0x08, 0x56, 0xE5, 0x00};
    static const uint8_t asc_44100[] = {0x12, 0x10, 0x56, 0xE5, 0x00};
    static const uint8_t asc_48000[] = {0x11, 0x88, 0x56, 0xE5, 0x00};

    static const uint64_t durations_24000[3] = {24576, 23552, 896};
    static const uint64_t durations_44100[3] = {45056, 44032, 136};
    static const uint64_t durations_48000[3] = {48128, 48128, 768};

    test_fixture_rate("24000", 24000, 1, asc_24000, sizeof(asc_24000), 24,
                      durations_24000);
    test_fixture_rate("44100", 44100, 2, asc_44100, sizeof(asc_44100), 44,
                      durations_44100);
    test_fixture_rate("48000", 48000, 1, asc_48000, sizeof(asc_48000), 47,
                      durations_48000);

    {
        char path[256];
        uint8_t *init_data;
        uint8_t *segment_data;
        size_t init_length;
        size_t segment_length;
        ot_mp4_init init;
        ot_mp4_segment segment;

        snprintf(path, sizeof(path), "tests/fixtures/hls/44100/init.mp4");
        init_data = load_file(path, &init_length);
        snprintf(path, sizeof(path), "tests/fixtures/hls/44100/seg0.m4s");
        segment_data = load_file(path, &segment_length);
        if (init_data != NULL && segment_data != NULL) {
            CHECK_STATUS(ot_mp4_parse_init(init_data, init_length, &init), OT_MP4_OK);
            CHECK_STATUS(ot_mp4_parse_segment(segment_data, segment_length,
                                              init.track_id, init.timescale, NULL, &segment),
                         OT_MP4_OK);
            if (segment.packets != NULL) {
                ot_mp4_segment_free(&segment);
            }
            CHECK_STATUS(ot_mp4_parse_segment(segment_data, segment_length, 2,
                                              init.timescale, NULL, &segment),
                         OT_MP4_ERR_NO_TRACK);
            CHECK(segment.packets == NULL);
            CHECK_STATUS(ot_mp4_parse_segment(segment_data, segment_length, init.track_id,
                                              0, NULL, &segment),
                         OT_MP4_ERR_ARGUMENT);
        }
        free(init_data);
        free(segment_data);
    }
}

typedef struct {
    uint8_t *data;
    size_t length;
    size_t capacity;
} byte_buffer;

typedef struct {
    size_t prefix_size;
    uint32_t track_id;
    uint32_t tfhd_flags;
    uint64_t base_data_offset;
    uint32_t default_duration;
    uint32_t default_size;
    uint32_t default_flags;
    int have_tfdt;
    uint8_t tfdt_version;
    uint64_t tfdt;
    uint8_t trun_version;
    uint32_t trun_flags;
    int auto_data_offset;
    int32_t data_offset;
    uint32_t first_sample_flags;
    uint32_t sample_count;
    const uint32_t *durations;
    const uint32_t *sizes;
    const uint32_t *sample_flags;
    const uint32_t *composition_offsets;
    const uint8_t *mdat;
    size_t mdat_size;
    uint32_t mfhd_sequence;
} segment_spec;

typedef struct {
    uint8_t *data;
    size_t length;
    size_t moof_offset;
    size_t mdat_offset;
    size_t mdat_payload_offset;
    size_t data_offset_field;
} built_segment;

static void test_oom(void)
{
    fprintf(stderr, "test allocation failed\n");
    exit(2);
}

static void buffer_reserve(byte_buffer *buffer, size_t extra)
{
    size_t needed;
    size_t capacity;
    uint8_t *data;

    if (extra > SIZE_MAX - buffer->length) {
        test_oom();
    }
    needed = buffer->length + extra;
    if (needed <= buffer->capacity) {
        return;
    }
    capacity = buffer->capacity == 0 ? 256 : buffer->capacity;
    while (capacity < needed) {
        if (capacity > SIZE_MAX / 2) {
            capacity = needed;
            break;
        }
        capacity *= 2;
    }
    data = (uint8_t *)realloc(buffer->data, capacity);
    if (data == NULL) {
        test_oom();
    }
    buffer->data = data;
    buffer->capacity = capacity;
}

static void buffer_bytes(byte_buffer *buffer, const void *data, size_t size)
{
    buffer_reserve(buffer, size);
    if (size != 0) {
        memcpy(buffer->data + buffer->length, data, size);
        buffer->length += size;
    }
}

static void buffer_zeros(byte_buffer *buffer, size_t size)
{
    buffer_reserve(buffer, size);
    if (size != 0) {
        memset(buffer->data + buffer->length, 0, size);
        buffer->length += size;
    }
}

static void buffer_u8(byte_buffer *buffer, uint8_t value)
{
    buffer_bytes(buffer, &value, 1);
}

static void buffer_u32(byte_buffer *buffer, uint32_t value)
{
    uint8_t bytes[4];

    write_be32(bytes, value);
    buffer_bytes(buffer, bytes, sizeof(bytes));
}

static void buffer_u64(byte_buffer *buffer, uint64_t value)
{
    buffer_u32(buffer, (uint32_t)(value >> 32));
    buffer_u32(buffer, (uint32_t)value);
}

static size_t buffer_box_begin(byte_buffer *buffer, uint32_t type)
{
    size_t start;

    start = buffer->length;
    buffer_u32(buffer, 0);
    buffer_u32(buffer, type);
    return start;
}

static void buffer_box_end(byte_buffer *buffer, size_t start)
{
    uint32_t size;

    size = (uint32_t)(buffer->length - start);
    write_be32(buffer->data + start, size);
}

static void buffer_fullbox(byte_buffer *buffer, uint8_t version, uint32_t flags)
{
    buffer_u8(buffer, version);
    buffer_u8(buffer, (uint8_t)(flags >> 16));
    buffer_u8(buffer, (uint8_t)(flags >> 8));
    buffer_u8(buffer, (uint8_t)flags);
}

static uint32_t sample_value(const uint32_t *values, uint32_t index)
{
    return values == NULL ? 0 : values[index];
}

static void build_segment(const segment_spec *spec, built_segment *built)
{
    byte_buffer buffer;
    size_t start;
    size_t moof_start;
    size_t traf_start;
    size_t tfhd_start;
    size_t trun_start;
    size_t mdat_start;
    size_t data_offset_field;
    uint32_t index;

    memset(&buffer, 0, sizeof(buffer));
    memset(built, 0, sizeof(*built));
    data_offset_field = 0;
    if (spec->prefix_size != 0) {
        if (spec->prefix_size < 8 || (spec->prefix_size % 8) != 0) {
            test_oom();
        }
        start = buffer_box_begin(&buffer, 0x66726565u);
        buffer_zeros(&buffer, spec->prefix_size - 8);
        buffer_box_end(&buffer, start);
    }
    moof_start = buffer.length;
    start = buffer_box_begin(&buffer, 0x6D6F6F66u);
    {
        size_t child;

        child = buffer_box_begin(&buffer, 0x6D666864u);
        buffer_fullbox(&buffer, 0, 0);
        buffer_u32(&buffer, spec->mfhd_sequence == 0 ? 1 : spec->mfhd_sequence);
        buffer_box_end(&buffer, child);
    }
    traf_start = buffer_box_begin(&buffer, 0x74726166u);
    tfhd_start = buffer_box_begin(&buffer, 0x74666864u);
    buffer_fullbox(&buffer, 0, spec->tfhd_flags);
    buffer_u32(&buffer, spec->track_id);
    if ((spec->tfhd_flags & 0x000001u) != 0) {
        buffer_u64(&buffer, spec->base_data_offset);
    }
    if ((spec->tfhd_flags & 0x000002u) != 0) {
        buffer_u32(&buffer, 1);
    }
    if ((spec->tfhd_flags & 0x000008u) != 0) {
        buffer_u32(&buffer, spec->default_duration);
    }
    if ((spec->tfhd_flags & 0x000010u) != 0) {
        buffer_u32(&buffer, spec->default_size);
    }
    if ((spec->tfhd_flags & 0x000020u) != 0) {
        buffer_u32(&buffer, spec->default_flags);
    }
    buffer_box_end(&buffer, tfhd_start);
    if (spec->have_tfdt) {
        size_t tfdt_start;

        tfdt_start = buffer_box_begin(&buffer, 0x74666474u);
        buffer_fullbox(&buffer, spec->tfdt_version, 0);
        if (spec->tfdt_version == 0) {
            buffer_u32(&buffer, (uint32_t)spec->tfdt);
        } else {
            buffer_u64(&buffer, spec->tfdt);
        }
        buffer_box_end(&buffer, tfdt_start);
    }
    trun_start = buffer_box_begin(&buffer, 0x7472756Eu);
    buffer_fullbox(&buffer, spec->trun_version, spec->trun_flags);
    buffer_u32(&buffer, spec->sample_count);
    if ((spec->trun_flags & 0x000001u) != 0) {
        data_offset_field = buffer.length;
        buffer_u32(&buffer, spec->auto_data_offset ? 0 : (uint32_t)spec->data_offset);
    }
    if ((spec->trun_flags & 0x000004u) != 0) {
        buffer_u32(&buffer, spec->first_sample_flags);
    }
    for (index = 0; index < spec->sample_count; index++) {
        if ((spec->trun_flags & 0x000100u) != 0) {
            buffer_u32(&buffer, sample_value(spec->durations, index));
        }
        if ((spec->trun_flags & 0x000200u) != 0) {
            buffer_u32(&buffer, sample_value(spec->sizes, index));
        }
        if ((spec->trun_flags & 0x000400u) != 0) {
            buffer_u32(&buffer, sample_value(spec->sample_flags, index));
        }
        if ((spec->trun_flags & 0x000800u) != 0) {
            buffer_u32(&buffer, sample_value(spec->composition_offsets, index));
        }
    }
    buffer_box_end(&buffer, trun_start);
    buffer_box_end(&buffer, traf_start);
    buffer_box_end(&buffer, start);
    mdat_start = buffer.length;
    start = buffer_box_begin(&buffer, 0x6D646174u);
    buffer_bytes(&buffer, spec->mdat, spec->mdat_size);
    buffer_box_end(&buffer, start);

    if (data_offset_field != 0 && spec->auto_data_offset) {
        uint64_t payload_offset;
        uint64_t base_offset;
        uint64_t offset;

        payload_offset = mdat_start + 8;
        base_offset = (spec->tfhd_flags & 0x000001u) != 0 ? spec->base_data_offset
                                                          : moof_start;
        offset = payload_offset - base_offset;
        write_be32(buffer.data + data_offset_field, (uint32_t)offset);
    }

    built->data = buffer.data;
    built->length = buffer.length;
    built->moof_offset = moof_start;
    built->mdat_offset = mdat_start;
    built->mdat_payload_offset = mdat_start + 8;
    built->data_offset_field = data_offset_field;
}

static void built_free(built_segment *segment)
{
    free(segment->data);
    memset(segment, 0, sizeof(*segment));
}

static void init_default_spec(segment_spec *spec)
{
    memset(spec, 0, sizeof(*spec));
    spec->track_id = 1;
    spec->tfhd_flags = 0x00020038u;
    spec->default_duration = 1024;
    spec->default_size = 4;
    spec->default_flags = 0x01000000u;
    spec->trun_flags = 0x00000001u;
    spec->auto_data_offset = 1;
    spec->mdat = (const uint8_t *)"abcdefgh";
    spec->mdat_size = 8;
}

static int replace_fourcc(uint8_t *data, size_t length, const char *from, const char *to)
{
    size_t i;

    for (i = 0; i + 4 <= length; i++) {
        if (memcmp(data + i, from, 4) == 0) {
            memcpy(data + i, to, 4);
            return 1;
        }
    }
    return 0;
}

static void test_synthetic_defaults(void)
{
    segment_spec spec;
    built_segment built;
    ot_mp4_segment segment;

    init_default_spec(&spec);
    spec.have_tfdt = 1;
    spec.tfdt_version = 1;
    spec.tfdt = 5000;
    spec.sample_count = 2;
    spec.mdat = (const uint8_t *)"abcdefgh";
    spec.mdat_size = 8;
    build_segment(&spec, &built);
    CHECK_STATUS(ot_mp4_parse_segment(built.data, built.length, 1, 44100, NULL, &segment),
                 OT_MP4_OK);
    CHECK(segment.track_id == 1);
    CHECK(segment.timescale == 44100);
    CHECK(segment.moof_count == 1);
    CHECK(segment.packet_count == 2);
    CHECK(segment.base_decode_time == 5000);
    CHECK(segment.total_duration == 2048);
    if (segment.packet_count == 2) {
        CHECK(segment.packets[0].offset == built.mdat_payload_offset);
        CHECK(segment.packets[0].size == 4);
        CHECK(segment.packets[0].duration == 1024);
        CHECK(segment.packets[0].flags == 0x01000000u);
        CHECK(segment.packets[1].offset == built.mdat_payload_offset + 4);
        CHECK(segment.packets[1].size == 4);
        CHECK(segment.packets[1].duration == 1024);
    }
    ot_mp4_segment_free(&segment);
    built_free(&built);

    init_default_spec(&spec);
    spec.trun_flags = 0x00000005u;
    spec.tfhd_flags = 0x00020038u;
    spec.default_flags = 0xAAAAAAAAu;
    spec.first_sample_flags = 0xBBBBBBBBu;
    spec.sample_count = 2;
    build_segment(&spec, &built);
    CHECK_STATUS(ot_mp4_parse_segment(built.data, built.length, 1, 48000, NULL, &segment),
                 OT_MP4_OK);
    CHECK(segment.packet_count == 2);
    CHECK(segment.base_decode_time == 0);
    CHECK(segment.total_duration == 2048);
    if (segment.packet_count == 2) {
        CHECK(segment.packets[0].flags == 0xBBBBBBBBu);
        CHECK(segment.packets[1].flags == 0xAAAAAAAAu);
    }
    ot_mp4_segment_free(&segment);
    built_free(&built);
}

static void test_synthetic_per_sample(void)
{
    static const uint32_t durations[] = {100, 200, 300};
    static const uint32_t sizes[] = {1, 2, 3};
    static const uint32_t flags[] = {0x2222, 0x3333, 0x4444};
    static const uint32_t offsets[] = {10, 0xFFFFFFFBu, 7};
    segment_spec spec;
    built_segment built;
    ot_mp4_segment segment;

    init_default_spec(&spec);
    spec.tfhd_flags = 0x00020000u;
    spec.have_tfdt = 1;
    spec.tfdt_version = 1;
    spec.tfdt = 8192;
    spec.trun_version = 1;
    spec.trun_flags = 0x00000F05u;
    spec.sample_count = 3;
    spec.first_sample_flags = 0x1111;
    spec.durations = durations;
    spec.sizes = sizes;
    spec.sample_flags = flags;
    spec.composition_offsets = offsets;
    spec.mdat = (const uint8_t *)"ABCDEF";
    spec.mdat_size = 6;
    build_segment(&spec, &built);
    CHECK_STATUS(ot_mp4_parse_segment(built.data, built.length, 1, 44100, NULL, &segment),
                 OT_MP4_OK);
    CHECK(segment.packet_count == 3);
    CHECK(segment.base_decode_time == 8192);
    CHECK(segment.total_duration == 600);
    if (segment.packet_count == 3) {
        CHECK(segment.packets[0].size == 1);
        CHECK(segment.packets[0].duration == 100);
        CHECK(segment.packets[0].flags == 0x1111);
        CHECK(segment.packets[1].size == 2);
        CHECK(segment.packets[1].duration == 200);
        CHECK(segment.packets[1].flags == 0x3333);
        CHECK(segment.packets[2].size == 3);
        CHECK(segment.packets[2].duration == 300);
        CHECK(segment.packets[2].flags == 0x4444);
        CHECK(segment.packets[0].offset == built.mdat_payload_offset);
        CHECK(segment.packets[1].offset == built.mdat_payload_offset + 1);
        CHECK(segment.packets[2].offset == built.mdat_payload_offset + 3);
    }
    ot_mp4_segment_free(&segment);
    built_free(&built);
}

static void test_synthetic_multiple_moofs(void)
{
    segment_spec spec;
    built_segment first;
    built_segment second;
    uint8_t *joined;
    size_t joined_length;
    ot_mp4_segment segment;

    init_default_spec(&spec);
    spec.have_tfdt = 1;
    spec.tfdt_version = 1;
    spec.tfdt = 0;
    spec.sample_count = 2;
    spec.default_size = 2;
    spec.mdat = (const uint8_t *)"abcd";
    spec.mdat_size = 4;
    build_segment(&spec, &first);

    spec.tfdt = 2048;
    spec.mfhd_sequence = 2;
    build_segment(&spec, &second);

    joined_length = first.length + second.length;
    joined = (uint8_t *)malloc(joined_length);
    if (joined == NULL) {
        test_oom();
    }
    memcpy(joined, first.data, first.length);
    memcpy(joined + first.length, second.data, second.length);

    CHECK_STATUS(ot_mp4_parse_segment(joined, joined_length, 1, 44100, NULL, &segment),
                 OT_MP4_OK);
    CHECK(segment.moof_count == 2);
    CHECK(segment.packet_count == 4);
    CHECK(segment.base_decode_time == 0);
    CHECK(segment.total_duration == 4096);
    if (segment.packet_count == 4) {
        CHECK(segment.packets[0].offset == first.mdat_payload_offset);
        CHECK(segment.packets[1].offset == first.mdat_payload_offset + 2);
        CHECK(segment.packets[2].offset == first.length + second.mdat_payload_offset);
        CHECK(segment.packets[3].offset == first.length + second.mdat_payload_offset + 2);
    }
    ot_mp4_segment_free(&segment);
    free(joined);
    built_free(&second);
    built_free(&first);
}

static void test_synthetic_base_offset(void)
{
    segment_spec spec;
    built_segment built;
    ot_mp4_segment segment;

    init_default_spec(&spec);
    spec.prefix_size = 16;
    spec.tfhd_flags = 0x00000039u;
    spec.base_data_offset = 0;
    spec.default_size = 4;
    spec.sample_count = 1;
    spec.mdat = (const uint8_t *)"wxyz";
    spec.mdat_size = 4;
    build_segment(&spec, &built);
    CHECK(built.moof_offset == 16);
    CHECK_STATUS(ot_mp4_parse_segment(built.data, built.length, 1, 44100, NULL, &segment),
                 OT_MP4_OK);
    CHECK(segment.packet_count == 1);
    if (segment.packet_count == 1) {
        CHECK(segment.packets[0].offset == built.mdat_payload_offset);
        CHECK(segment.packets[0].offset < 1000);
    }
    ot_mp4_segment_free(&segment);
    built_free(&built);
}

static void test_synthetic_rejections(void)
{
    segment_spec spec;
    built_segment built;
    ot_mp4_segment segment;
    ot_mp4_limits limits;

    memset(&limits, 0, sizeof(limits));
    init_default_spec(&spec);
    spec.sample_count = 2;
    build_segment(&spec, &built);

    CHECK_STATUS(ot_mp4_parse_segment(NULL, built.length, 1, 44100, NULL, &segment),
                 OT_MP4_ERR_ARGUMENT);
    CHECK_STATUS(ot_mp4_parse_segment(built.data, built.length, 0, 44100, NULL, &segment),
                 OT_MP4_ERR_ARGUMENT);
    CHECK_STATUS(ot_mp4_parse_segment(built.data, built.length, 1, 0, NULL, &segment),
                 OT_MP4_ERR_ARGUMENT);
    CHECK_STATUS(ot_mp4_parse_segment(built.data, 0, 1, 44100, NULL, &segment),
                 OT_MP4_ERR_TRUNCATED);
    CHECK_STATUS(ot_mp4_parse_segment(built.data, built.length, 2, 44100, NULL, &segment),
                 OT_MP4_ERR_NO_TRACK);

    limits.max_packets = 1;
    CHECK_STATUS(ot_mp4_parse_segment(built.data, built.length, 1, 44100, &limits, &segment),
                 OT_MP4_ERR_LIMIT);
    limits.max_packets = 0;
    limits.max_sample_size = 3;
    CHECK_STATUS(ot_mp4_parse_segment(built.data, built.length, 1, 44100, &limits, &segment),
                 OT_MP4_ERR_SAMPLE_SIZE);
    limits.max_sample_size = 0;
    limits.max_boxes = 2;
    CHECK_STATUS(ot_mp4_parse_segment(built.data, built.length, 1, 44100, &limits, &segment),
                 OT_MP4_ERR_BOX_COUNT);
    memset(&limits, 0, sizeof(limits));

    {
        uint8_t *copy;

        copy = (uint8_t *)malloc(built.length);
        if (copy == NULL) {
            test_oom();
        }
        memcpy(copy, built.data, built.length);
        write_be32(copy, (uint32_t)built.length + 100);
        CHECK_STATUS(ot_mp4_parse_segment(copy, built.length, 1, 44100, NULL, &segment),
                     OT_MP4_ERR_BOX_SIZE);
        write_be32(copy, 4);
        CHECK_STATUS(ot_mp4_parse_segment(copy, built.length, 1, 44100, NULL, &segment),
                     OT_MP4_ERR_BOX_SIZE);
        memcpy(copy, built.data, built.length);
        copy[built.length - 1] = copy[built.length - 1];
        CHECK_STATUS(ot_mp4_parse_segment(copy, built.length - 3, 1, 44100, NULL, &segment),
                     OT_MP4_ERR_BOX_SIZE);
        free(copy);
    }

    {
        uint8_t *copy;

        copy = (uint8_t *)malloc(built.length);
        if (copy == NULL) {
            test_oom();
        }
        memcpy(copy, built.data, built.length);
        CHECK(replace_fourcc(copy, built.length, "tfhd", "free"));
        CHECK_STATUS(ot_mp4_parse_segment(copy, built.length, 1, 44100, NULL, &segment),
                     OT_MP4_ERR_BOX_MISSING);
        memcpy(copy, built.data, built.length);
        write_be32(copy + built.mdat_offset + 4, 0x6D6F6F66u);
        CHECK_STATUS(ot_mp4_parse_segment(copy, built.length, 1, 44100, NULL, &segment),
                     OT_MP4_ERR_MDAT);
        free(copy);
    }

    {
        static const uint8_t stray_mdat[] = {0, 0, 0, 8, 'm', 'd', 'a', 't'};
        CHECK_STATUS(ot_mp4_parse_segment(stray_mdat, sizeof(stray_mdat), 1, 44100, NULL,
                                          &segment),
                     OT_MP4_ERR_MDAT);
        CHECK_STATUS(ot_mp4_parse_segment(built.data, built.mdat_offset, 1, 44100, NULL,
                                          &segment),
                     OT_MP4_ERR_MDAT);
    }

    {
        static const uint8_t truncated_header[] = {0, 0, 0, 0};
        static const uint8_t bad_small_box[] = {0, 0, 0, 4, 'm', 'o', 'o', 'f'};
        static const uint8_t bad_large_box[] = {0, 0, 0, 1, 'f', 'r', 'e', 'e',
                                                0, 0, 0, 0, 0, 0, 0, 8};
        CHECK_STATUS(ot_mp4_parse_segment(truncated_header, sizeof(truncated_header), 1,
                                          44100, NULL, &segment),
                     OT_MP4_ERR_TRUNCATED);
        CHECK_STATUS(ot_mp4_parse_segment(bad_small_box, sizeof(bad_small_box), 1, 44100,
                                          NULL, &segment),
                     OT_MP4_ERR_BOX_SIZE);
        CHECK_STATUS(ot_mp4_parse_segment(bad_large_box, sizeof(bad_large_box), 1, 44100,
                                          NULL, &segment),
                     OT_MP4_ERR_BOX_SIZE);
    }
    built_free(&built);

    init_default_spec(&spec);
    spec.tfhd_flags = 0x00020000u;
    spec.trun_flags = 0x00000001u;
    spec.sample_count = 1;
    spec.mdat = (const uint8_t *)"abcd";
    spec.mdat_size = 4;
    build_segment(&spec, &built);
    CHECK_STATUS(ot_mp4_parse_segment(built.data, built.length, 1, 44100, NULL, &segment),
                 OT_MP4_ERR_NO_SAMPLE_DURATION);
    built_free(&built);

    init_default_spec(&spec);
    spec.tfhd_flags = 0x00020008u;
    spec.trun_flags = 0x00000001u;
    spec.sample_count = 1;
    spec.mdat = (const uint8_t *)"abcd";
    spec.mdat_size = 4;
    build_segment(&spec, &built);
    CHECK_STATUS(ot_mp4_parse_segment(built.data, built.length, 1, 44100, NULL, &segment),
                 OT_MP4_ERR_NO_SAMPLE_SIZE);
    built_free(&built);

    init_default_spec(&spec);
    spec.trun_flags = 0x00000011u;
    spec.sample_count = 1;
    build_segment(&spec, &built);
    CHECK_STATUS(ot_mp4_parse_segment(built.data, built.length, 1, 44100, NULL, &segment),
                 OT_MP4_ERR_RESERVED);
    built_free(&built);

    init_default_spec(&spec);
    spec.tfhd_flags = 0x0002003Cu;
    spec.sample_count = 1;
    build_segment(&spec, &built);
    CHECK_STATUS(ot_mp4_parse_segment(built.data, built.length, 1, 44100, NULL, &segment),
                 OT_MP4_ERR_RESERVED);
    built_free(&built);

    init_default_spec(&spec);
    spec.auto_data_offset = 0;
    spec.data_offset = 0x7FFFFFFF;
    spec.sample_count = 1;
    build_segment(&spec, &built);
    CHECK_STATUS(ot_mp4_parse_segment(built.data, built.length, 1, 44100, NULL, &segment),
                 OT_MP4_ERR_OFFSET);
    built_free(&built);

    init_default_spec(&spec);
    spec.default_size = 100;
    spec.sample_count = 1;
    spec.mdat = (const uint8_t *)"abcd";
    spec.mdat_size = 4;
    build_segment(&spec, &built);
    CHECK_STATUS(ot_mp4_parse_segment(built.data, built.length, 1, 44100, NULL, &segment),
                 OT_MP4_ERR_OFFSET);
    built_free(&built);
}

static void test_synthetic_optional_tfdt(void)
{
    segment_spec spec;
    built_segment built;
    ot_mp4_segment segment;

    init_default_spec(&spec);
    spec.sample_count = 2;
    build_segment(&spec, &built);
    CHECK_STATUS(ot_mp4_parse_segment(built.data, built.length, 1, 44100, NULL, &segment),
                 OT_MP4_OK);
    CHECK(segment.base_decode_time == 0);
    CHECK(segment.total_duration == 2048);
    ot_mp4_segment_free(&segment);
    built_free(&built);

    init_default_spec(&spec);
    spec.have_tfdt = 1;
    spec.tfdt_version = 0;
    spec.tfdt = 1234;
    spec.sample_count = 1;
    build_segment(&spec, &built);
    CHECK_STATUS(ot_mp4_parse_segment(built.data, built.length, 1, 44100, NULL, &segment),
                 OT_MP4_OK);
    CHECK(segment.base_decode_time == 1234);
    ot_mp4_segment_free(&segment);
    built_free(&built);
}

static void test_synthetic_large_box(void)
{
    static const uint8_t large_free[16] = {
        0, 0, 0, 1, 'f', 'r', 'e', 'e', 0, 0, 0, 0, 0, 0, 0, 16
    };
    segment_spec spec;
    built_segment built;
    ot_mp4_segment segment;
    uint8_t *data;
    size_t length;

    init_default_spec(&spec);
    spec.sample_count = 1;
    build_segment(&spec, &built);
    length = built.length + sizeof(large_free);
    data = (uint8_t *)malloc(length);
    if (data == NULL) {
        test_oom();
    }
    memcpy(data, large_free, sizeof(large_free));
    memcpy(data + sizeof(large_free), built.data, built.length);
    CHECK_STATUS(ot_mp4_parse_segment(data, length, 1, 44100, NULL, &segment), OT_MP4_OK);
    CHECK(segment.packet_count == 1);
    if (segment.packet_count == 1) {
        CHECK(segment.packets[0].offset == built.mdat_payload_offset + sizeof(large_free));
    }
    ot_mp4_segment_free(&segment);
    free(data);
    built_free(&built);
}

static void test_init_rejections(void)
{
    uint8_t *init_data;
    size_t init_length;
    ot_mp4_init init;
    uint8_t *copy;

    init_data = load_file("tests/fixtures/hls/44100/init.mp4", &init_length);
    if (init_data == NULL) {
        return;
    }
    CHECK_STATUS(ot_mp4_parse_init(NULL, init_length, &init), OT_MP4_ERR_ARGUMENT);
    CHECK_STATUS(ot_mp4_parse_init(init_data, 0, &init), OT_MP4_ERR_TRUNCATED);

    copy = (uint8_t *)malloc(init_length);
    if (copy == NULL) {
        test_oom();
    }
    memcpy(copy, init_data, init_length);
    write_be32(copy, (uint32_t)init_length + 1);
    CHECK_STATUS(ot_mp4_parse_init(copy, init_length, &init), OT_MP4_ERR_BOX_SIZE);
    memcpy(copy, init_data, init_length);
    CHECK(replace_fourcc(copy, init_length, "mp4a", "ac-3"));
    CHECK_STATUS(ot_mp4_parse_init(copy, init_length, &init), OT_MP4_ERR_NO_SAMPLE_ENTRY);
    memcpy(copy, init_data, init_length);
    {
        size_t i;

        for (i = 0; i + 6 <= init_length; i++) {
            if (copy[i] == 0x05 && copy[i + 1] == 0x80 && copy[i + 2] == 0x80 &&
                copy[i + 3] == 0x80 && copy[i + 4] == 0x05 && copy[i + 5] == 0x12 &&
                copy[i + 6] == 0x10) {
                copy[i] = 0x06;
                break;
            }
        }
        CHECK(i + 6 <= init_length);
    }
    CHECK_STATUS(ot_mp4_parse_init(copy, init_length, &init), OT_MP4_ERR_NO_ASC);
    memcpy(copy, init_data, init_length);
    {
        size_t i;

        for (i = 0; i + 1 < init_length; i++) {
            if (copy[i] == 0x12 && copy[i + 1] == 0x10) {
                copy[i] = 0x02;
                break;
            }
        }
        CHECK(i + 1 < init_length);
    }
    CHECK_STATUS(ot_mp4_parse_init(copy, init_length, &init), OT_MP4_ERR_UNSUPPORTED);
    memcpy(copy, init_data, init_length - 1);
    CHECK_STATUS(ot_mp4_parse_init(copy, init_length - 1, &init), OT_MP4_ERR_BOX_SIZE);
    free(copy);
    free(init_data);
}

int main(void)
{
    test_fixtures();
    test_synthetic_defaults();
    test_synthetic_per_sample();
    test_synthetic_multiple_moofs();
    test_synthetic_base_offset();
    test_synthetic_optional_tfdt();
    test_synthetic_large_box();
    test_synthetic_rejections();
    test_init_rejections();

    if (failures != 0) {
        fprintf(stderr, "%d check(s) failed\n", failures);
        return 1;
    }
    printf("mp4 tests passed\n");
    return 0;
}
