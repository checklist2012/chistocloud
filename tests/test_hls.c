#include "ot_hls.h"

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
        ot_hls_status status_ = (expr);                                        \
        if (status_ != (expected)) {                                           \
            fprintf(stderr, "%s:%d: %s returned %d, expected %d\n", __FILE__,  \
                    __LINE__, #expr, (int)status_, (int)(expected));           \
            failures++;                                                        \
        }                                                                      \
    } while (0)

static int near(double first, double second)
{
    double difference;

    difference = first - second;
    if (difference < 0.0) {
        difference = -difference;
    }
    return difference <= 1.0e-9;
}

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

static void test_media_playlist(void)
{
    static const char playlist[] =
        "#EXTM3U\n"
        "#EXT-X-VERSION:7\n"
        "#EXT-X-TARGETDURATION:10\n"
        "#EXT-X-MEDIA-SEQUENCE:5\n"
        "#EXT-X-PLAYLIST-TYPE:VOD\n"
        "# a plain comment\n"
        "#EXT-X-INDEPENDENT-SEGMENTS\n"
        "#EXT-X-CUSTOM-TAG:VALUE=1\n"
        "#EXT-X-MAP:URI=\"init.mp4\"\n"
        "#EXTINF:10.0,\n"
        "seg0.m4s\n"
        "#EXTINF:9.5,title, with a comma\n"
        "seg1.m4s?token=abc#fragment\n"
        "#EXT-X-ENDLIST\n";
    static const char base[] =
        "https://cdn.example.com/audio/track/playlist.m3u8?token=base#basefrag";
    ot_hls_playlist playlist_value;
    ot_hls_playlist *value;
    size_t index;
    double start;

    value = &playlist_value;
    CHECK_STATUS(ot_hls_parse(playlist, strlen(playlist), base, NULL, value), OT_HLS_OK);
    CHECK(ot_hls_playlist_kind(value) == OT_HLS_KIND_MEDIA);
    CHECK(ot_hls_segment_count(value) == 2);
    CHECK(ot_hls_variant_count(value) == 0);
    CHECK(near(ot_hls_playlist_duration(value), 19.5));
    CHECK(value->has_version == 1);
    CHECK(value->version == 7);
    CHECK(value->has_target_duration == 1);
    CHECK(near(value->target_duration, 10.0));
    CHECK(value->media_sequence == 5);
    CHECK(value->playlist_type == OT_HLS_PLAYLIST_TYPE_VOD);
    CHECK(value->has_playlist_type == 1);
    CHECK(value->has_endlist == 1);
    CHECK(value->map_count == 1);
    CHECK(value->key_count == 0);
    CHECK(value->map_count == 1 && value->maps[0].uri != NULL);
    if (value->map_count == 1 && value->maps[0].uri != NULL) {
        CHECK(strcmp(value->maps[0].uri,
                     "https://cdn.example.com/audio/track/init.mp4") == 0);
        CHECK(value->maps[0].has_byte_range == 0);
    }
    CHECK(value->segment_count == 2);
    if (value->segment_count == 2) {
        ot_hls_segment *first;
        ot_hls_segment *second;

        first = &value->segments[0];
        second = &value->segments[1];
        CHECK(first->uri != NULL);
        CHECK(second->uri != NULL);
        if (first->uri != NULL && second->uri != NULL) {
            CHECK(strcmp(first->uri,
                         "https://cdn.example.com/audio/track/seg0.m4s") == 0);
            CHECK(strcmp(second->uri,
                         "https://cdn.example.com/audio/track/seg1.m4s?token=abc#fragment") == 0);
        }
        CHECK(near(first->duration, 10.0));
        CHECK(near(second->duration, 9.5));
        CHECK(near(first->start_time, 0.0));
        CHECK(near(second->start_time, 10.0));
        CHECK(first->sequence == 5);
        CHECK(second->sequence == 6);
        CHECK(first->has_byte_range == 0);
        CHECK(first->key_index == -1);
        CHECK(first->map_index == 0);
        CHECK(second->key_index == -1);
        CHECK(second->map_index == 0);
    }

    CHECK_STATUS(ot_hls_segment_start_time(value, 0, &start), OT_HLS_OK);
    CHECK(near(start, 0.0));
    CHECK_STATUS(ot_hls_segment_start_time(value, 1, &start), OT_HLS_OK);
    CHECK(near(start, 10.0));
    CHECK_STATUS(ot_hls_segment_start_time(value, 2, &start), OT_HLS_ERR_OUT_OF_RANGE);
    CHECK_STATUS(ot_hls_segment_start_time(value, 0, NULL), OT_HLS_ERR_ARGUMENT);

    CHECK_STATUS(ot_hls_segment_at_time(value, 0.0, &index), OT_HLS_OK);
    CHECK(index == 0);
    CHECK_STATUS(ot_hls_segment_at_time(value, 9.99, &index), OT_HLS_OK);
    CHECK(index == 0);
    CHECK_STATUS(ot_hls_segment_at_time(value, 10.0, &index), OT_HLS_OK);
    CHECK(index == 1);
    CHECK_STATUS(ot_hls_segment_at_time(value, 19.49, &index), OT_HLS_OK);
    CHECK(index == 1);
    CHECK_STATUS(ot_hls_segment_at_time(value, 19.5, &index), OT_HLS_ERR_OUT_OF_RANGE);
    CHECK_STATUS(ot_hls_segment_at_time(value, -1.0, &index), OT_HLS_ERR_OUT_OF_RANGE);
    CHECK_STATUS(ot_hls_segment_at_time(value, 0.0, NULL), OT_HLS_ERR_ARGUMENT);

    {
        ot_hls_variant_request request;
        const ot_hls_variant *variant;
        const char *url;

        memset(&request, 0, sizeof(request));
        request.index = OT_HLS_VARIANT_AUTO;
        CHECK_STATUS(ot_hls_select_variant(value, &request, &variant), OT_HLS_ERR_NOT_MASTER);
        CHECK_STATUS(ot_hls_master_media_url(value, &request, &url), OT_HLS_ERR_NOT_MASTER);
    }
    ot_hls_playlist_free(value);
    CHECK(value->segments == NULL);
    CHECK(value->segment_count == 0);

    CHECK(ot_hls_playlist_kind(NULL) == OT_HLS_KIND_UNKNOWN);
    CHECK(near(ot_hls_playlist_duration(NULL), 0.0));
    CHECK(ot_hls_segment_count(NULL) == 0);
    CHECK(ot_hls_variant_count(NULL) == 0);
    CHECK_STATUS(ot_hls_segment_start_time(NULL, 0, &start), OT_HLS_ERR_ARGUMENT);
    CHECK_STATUS(ot_hls_segment_at_time(NULL, 0.0, &index), OT_HLS_ERR_ARGUMENT);
}

static void test_url_resolution(void)
{
    static const char playlist[] =
        "#EXTM3U\n"
        "#EXT-X-TARGETDURATION:4\n"
        "#EXTINF:4,\n"
        "seg1.m4s\n"
        "#EXTINF:4,\n"
        "/root/seg2.m4s\n"
        "#EXTINF:4,\n"
        "https://other.example.com/seg3.m4s?x=1#f\n"
        "#EXTINF:4,\n"
        "//cdn2.example.com/seg4.m4s\n"
        "#EXTINF:4,\n"
        "../up/seg5.m4s?q=a=b&c=d#frag\n"
        "#EXTINF:4,\n"
        "sub/./x/../seg6.m4s\n";
    static const char base[] =
        "https://user:pass@cdn.example.com:8443/a/b/playlist.m3u8?base=1#basefrag";
    static const char *expected[] = {
        "https://user:pass@cdn.example.com:8443/a/b/seg1.m4s",
        "https://user:pass@cdn.example.com:8443/root/seg2.m4s",
        "https://other.example.com/seg3.m4s?x=1#f",
        "https://cdn2.example.com/seg4.m4s",
        "https://user:pass@cdn.example.com:8443/a/up/seg5.m4s?q=a=b&c=d#frag",
        "https://user:pass@cdn.example.com:8443/a/b/sub/seg6.m4s"
    };
    ot_hls_playlist value;
    size_t i;
    size_t starts[6];

    CHECK_STATUS(ot_hls_parse(playlist, strlen(playlist), base, NULL, &value), OT_HLS_OK);
    CHECK(value.segment_count == 6);
    for (i = 0; i < 6 && i < value.segment_count; i++) {
        CHECK(value.segments[i].uri != NULL);
        if (value.segments[i].uri != NULL) {
            CHECK(strcmp(value.segments[i].uri, expected[i]) == 0);
        }
        CHECK_STATUS(ot_hls_segment_at_time(&value, value.segments[i].start_time, &starts[i]),
                     OT_HLS_OK);
        CHECK(starts[i] == i);
    }
    CHECK(near(value.duration, 24.0));
    ot_hls_playlist_free(&value);

    {
        static const char small[] =
            "#EXTM3U\n"
            "#EXT-X-TARGETDURATION:4\n"
            "#EXTINF:4,\n"
            "seg.m4s\n"
            "#EXTINF:4,\n"
            "/absolute.m4s\n"
            "#EXTINF:4,\n"
            "?query=1\n";
        CHECK_STATUS(ot_hls_parse(small, strlen(small), "https://example.com?base=1", NULL,
                                  &value),
                     OT_HLS_OK);
        CHECK(value.segment_count == 3);
        if (value.segment_count == 3) {
            CHECK(value.segments[0].uri != NULL &&
                  strcmp(value.segments[0].uri, "https://example.com/seg.m4s") == 0);
            CHECK(value.segments[1].uri != NULL &&
                  strcmp(value.segments[1].uri, "https://example.com/absolute.m4s") == 0);
            CHECK(value.segments[2].uri != NULL &&
                  strcmp(value.segments[2].uri, "https://example.com?query=1") == 0);
        }
        ot_hls_playlist_free(&value);
    }
}

static void test_master_playlist(void)
{
    static const char playlist[] =
        "#EXTM3U\n"
        "#EXT-X-VERSION:4\n"
        "#EXT-X-STREAM-INF:CODECS=\"mp4a.40.2,avc1.4d401e\","
        "BANDWIDTH=128000,AVERAGE-BANDWIDTH=100000\n"
        "low.m3u8\n"
        "#EXT-X-STREAM-INF:BANDWIDTH=256000,RESOLUTION=1920x1080\n"
        "high.m3u8?token=1#v\n"
        "#EXT-X-STREAM-INF:BANDWIDTH=192000\n"
        "../mid.m3u8\n";
    static const char base[] = "https://master.example.com/vod/playlist.m3u8?token=base";
    ot_hls_playlist value;
    ot_hls_variant_request request;
    const ot_hls_variant *variant;
    const char *url;

    CHECK_STATUS(ot_hls_parse(playlist, strlen(playlist), base, NULL, &value), OT_HLS_OK);
    CHECK(value.kind == OT_HLS_KIND_MASTER);
    CHECK(ot_hls_playlist_kind(&value) == OT_HLS_KIND_MASTER);
    CHECK(ot_hls_variant_count(&value) == 3);
    CHECK(ot_hls_segment_count(&value) == 0);
    CHECK(near(ot_hls_playlist_duration(&value), 0.0));
    CHECK(value.segment_count == 0);
    CHECK(value.variant_count == 3);
    if (value.variant_count == 3) {
        CHECK(value.variants[0].uri != NULL &&
              strcmp(value.variants[0].uri, "https://master.example.com/vod/low.m3u8") == 0);
        CHECK(value.variants[0].bandwidth == 128000);
        CHECK(value.variants[0].has_average_bandwidth == 1);
        CHECK(value.variants[0].average_bandwidth == 100000);
        CHECK(value.variants[1].uri != NULL &&
              strcmp(value.variants[1].uri,
                     "https://master.example.com/vod/high.m3u8?token=1#v") == 0);
        CHECK(value.variants[1].bandwidth == 256000);
        CHECK(value.variants[1].has_average_bandwidth == 0);
        CHECK(value.variants[2].uri != NULL &&
              strcmp(value.variants[2].uri, "https://master.example.com/mid.m3u8") == 0);
        CHECK(value.variants[2].bandwidth == 192000);
    }

    CHECK_STATUS(ot_hls_select_variant(&value, NULL, &variant), OT_HLS_OK);
    CHECK(variant != NULL && variant == &value.variants[1]);
    CHECK_STATUS(ot_hls_master_media_url(&value, NULL, &url), OT_HLS_OK);
    CHECK(url != NULL &&
          strcmp(url, "https://master.example.com/vod/high.m3u8?token=1#v") == 0);

    memset(&request, 0, sizeof(request));
    request.index = OT_HLS_VARIANT_AUTO;
    request.max_bandwidth = 200000;
    CHECK_STATUS(ot_hls_select_variant(&value, &request, &variant), OT_HLS_OK);
    CHECK(variant != NULL && variant == &value.variants[2]);
    request.max_bandwidth = 0;
    request.min_bandwidth = 200000;
    CHECK_STATUS(ot_hls_select_variant(&value, &request, &variant), OT_HLS_OK);
    CHECK(variant != NULL && variant == &value.variants[1]);
    request.min_bandwidth = 300000;
    CHECK_STATUS(ot_hls_select_variant(&value, &request, &variant), OT_HLS_ERR_NO_VARIANT);
    request.index = 0;
    CHECK_STATUS(ot_hls_select_variant(&value, &request, &variant), OT_HLS_OK);
    CHECK(variant != NULL && variant == &value.variants[0]);
    request.index = 3;
    CHECK_STATUS(ot_hls_select_variant(&value, &request, &variant), OT_HLS_ERR_OUT_OF_RANGE);
    request.index = 0;
    CHECK_STATUS(ot_hls_master_media_url(&value, &request, &url), OT_HLS_OK);
    CHECK(url != NULL &&
          strcmp(url, "https://master.example.com/vod/low.m3u8") == 0);

    {
        double start_time;
        size_t index;

        CHECK_STATUS(ot_hls_segment_start_time(&value, 0, &start_time), OT_HLS_ERR_NOT_MEDIA);
        CHECK_STATUS(ot_hls_segment_at_time(&value, 0.0, &index), OT_HLS_ERR_NOT_MEDIA);
    }
    ot_hls_playlist_free(&value);
}

static void test_map_key_byterange(void)
{
    static const char playlist[] =
        "#EXTM3U\n"
        "#EXT-X-VERSION:7\n"
        "#EXT-X-TARGETDURATION:4\n"
        "#EXT-X-MAP:URI=\"init.mp4\",BYTERANGE=\"720@0\"\n"
        "#EXT-X-KEY:METHOD=AES-128,URI=\"../keys/key.bin?t=1\","
        "IV=0x000102030405060708090a0b0c0d0e0f,KEYFORMAT=\"identity\"\n"
        "#EXT-X-BYTERANGE:1000@0\n"
        "#EXTINF:4.0,\n"
        "single.m4s\n"
        "#EXT-X-BYTERANGE:1500\n"
        "#EXTINF:4.0,\n"
        "single.m4s\n"
        "#EXT-X-KEY:METHOD=AES-128,URI=\"../keys/key.bin?t=1\","
        "IV=0x000102030405060708090a0b0c0d0e0f\n"
        "#EXTINF:3.0,\n"
        "other.m4s\n"
        "#EXT-X-MAP:URI=\"init2.mp4\",BYTERANGE=\"10\"\n"
        "#EXTINF:2.0,\n"
        "next.m4s\n"
        "#EXT-X-KEY:METHOD=NONE\n"
        "#EXTINF:1.0,\n"
        "plain.m4s\n"
        "#EXT-X-KEY:METHOD=AES-128,URI=\"../keys/key2.bin\"\n"
        "#EXTINF:1.0,\n"
        "keyed2.m4s\n"
        "#EXT-X-ENDLIST\n";
    static const char base[] = "https://media.example.com/vod/track/playlist.m3u8";
    ot_hls_playlist value;
    size_t i;

    CHECK_STATUS(ot_hls_parse(playlist, strlen(playlist), base, NULL, &value), OT_HLS_OK);
    CHECK(value.segment_count == 6);
    CHECK(value.map_count == 2);
    CHECK(value.key_count == 2);
    CHECK(near(value.duration, 15.0));
    CHECK(value.map_count == 2);
    if (value.map_count == 2) {
        CHECK(value.maps[0].uri != NULL &&
              strcmp(value.maps[0].uri,
                     "https://media.example.com/vod/track/init.mp4") == 0);
        CHECK(value.maps[0].has_byte_range == 1);
        CHECK(value.maps[0].byte_range_offset == 0);
        CHECK(value.maps[0].byte_range_length == 720);
        CHECK(value.maps[1].uri != NULL &&
              strcmp(value.maps[1].uri,
                     "https://media.example.com/vod/track/init2.mp4") == 0);
        CHECK(value.maps[1].has_byte_range == 1);
        CHECK(value.maps[1].byte_range_offset == 0);
        CHECK(value.maps[1].byte_range_length == 10);
    }
    CHECK(value.key_count == 2);
    if (value.key_count == 2) {
        static const uint8_t expected_iv[16] = {
            0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07,
            0x08, 0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F
        };

        CHECK(value.keys[0].method == OT_HLS_KEY_METHOD_AES_128);
        CHECK(value.keys[0].uri != NULL &&
              strcmp(value.keys[0].uri,
                     "https://media.example.com/vod/keys/key.bin?t=1") == 0);
        CHECK(value.keys[0].has_iv == 1);
        CHECK(memcmp(value.keys[0].iv, expected_iv, 16) == 0);
        CHECK(value.keys[1].method == OT_HLS_KEY_METHOD_AES_128);
        CHECK(value.keys[1].uri != NULL &&
              strcmp(value.keys[1].uri,
                     "https://media.example.com/vod/keys/key2.bin") == 0);
        CHECK(value.keys[1].has_iv == 0);
    }
    if (value.segment_count == 6) {
        static const double starts[6] = {0.0, 4.0, 8.0, 11.0, 13.0, 14.0};
        static const double durations[6] = {4.0, 4.0, 3.0, 2.0, 1.0, 1.0};
        static const int key_indices[6] = {0, 0, 0, 0, -1, 1};
        static const int map_indices[6] = {0, 0, 0, 1, 1, 1};

        for (i = 0; i < 6; i++) {
            CHECK(near(value.segments[i].start_time, starts[i]));
            CHECK(near(value.segments[i].duration, durations[i]));
            CHECK(value.segments[i].key_index == key_indices[i]);
            CHECK(value.segments[i].map_index == map_indices[i]);
            CHECK(value.segments[i].sequence == i);
        }
        CHECK(value.segments[0].has_byte_range == 1);
        CHECK(value.segments[0].byte_range_offset == 0);
        CHECK(value.segments[0].byte_range_length == 1000);
        CHECK(value.segments[1].has_byte_range == 1);
        CHECK(value.segments[1].byte_range_offset == 1000);
        CHECK(value.segments[1].byte_range_length == 1500);
        CHECK(value.segments[2].has_byte_range == 0);
        CHECK(value.segments[3].has_byte_range == 0);
        CHECK(value.segments[0].uri != NULL &&
              strcmp(value.segments[0].uri,
                     "https://media.example.com/vod/track/single.m4s") == 0);
    }
    ot_hls_playlist_free(&value);
}

static void test_missing_and_truncated(void)
{
    static const char base[] = "https://example.com/hls/playlist.m3u8";
    static const char header[] = "#EXTM3U\n";
    static const char missing_extinf[] =
        "#EXTM3U\n"
        "#EXT-X-TARGETDURATION:4\n"
        "#EXTINF:4.0,\n"
        "seg.m4s\n"
        "orphan.m4s\n";
    static const char end_after_extinf[] =
        "#EXTM3U\n"
        "#EXT-X-TARGETDURATION:4\n"
        "#EXTINF:4.0,\n";
    static const char two_extinf[] =
        "#EXTM3U\n"
        "#EXT-X-TARGETDURATION:4\n"
        "#EXTINF:4.0,\n"
        "#EXTINF:4.0,\n"
        "seg.m4s\n";
    static const char no_target[] =
        "#EXTM3U\n"
        "#EXTINF:4.0,\n"
        "seg.m4s\n";
    static const char no_segments[] =
        "#EXTM3U\n"
        "#EXT-X-TARGETDURATION:4\n"
        "#EXT-X-MAP:URI=\"init.mp4\"\n"
        "#EXT-X-ENDLIST\n";
    static const char byterange_truncated[] =
        "#EXTM3U\n"
        "#EXT-X-TARGETDURATION:4\n"
        "#EXT-X-BYTERANGE:100@0\n";
    static const char no_final_newline[] =
        "#EXTM3U\n"
        "#EXT-X-TARGETDURATION:4\n"
        "#EXTINF:4.0,\n"
        "seg.m4s";
    static const char bad_uri[] =
        "#EXTM3U\n"
        "#EXT-X-TARGETDURATION:4\n"
        "#EXTINF:4.0,\n"
        "bad uri.m4s\n";
    ot_hls_playlist value;

    CHECK_STATUS(ot_hls_parse(missing_extinf, strlen(missing_extinf), base, NULL, &value),
                 OT_HLS_ERR_MISSING_EXTINF);
    CHECK_STATUS(ot_hls_parse(end_after_extinf, strlen(end_after_extinf), base, NULL, &value),
                 OT_HLS_ERR_TRUNCATED);
    CHECK_STATUS(ot_hls_parse(two_extinf, strlen(two_extinf), base, NULL, &value),
                 OT_HLS_ERR_MISSING_URI);
    CHECK_STATUS(ot_hls_parse(no_target, strlen(no_target), base, NULL, &value),
                 OT_HLS_ERR_MISSING_TARGET_DURATION);
    CHECK_STATUS(ot_hls_parse(no_segments, strlen(no_segments), base, NULL, &value),
                 OT_HLS_ERR_NO_SEGMENTS);
    CHECK_STATUS(ot_hls_parse(byterange_truncated, strlen(byterange_truncated), base, NULL,
                              &value),
                 OT_HLS_ERR_TRUNCATED);
    CHECK_STATUS(ot_hls_parse(header, strlen(header), base, NULL, &value),
                 OT_HLS_ERR_EMPTY_PLAYLIST);
    CHECK_STATUS(ot_hls_parse("not a playlist\n", 15, base, NULL, &value),
                 OT_HLS_ERR_NOT_PLAYLIST);
    CHECK_STATUS(ot_hls_parse("", 0, base, NULL, &value), OT_HLS_ERR_EMPTY_PLAYLIST);
    CHECK_STATUS(ot_hls_parse(NULL, 1, base, NULL, &value), OT_HLS_ERR_ARGUMENT);
    CHECK_STATUS(ot_hls_parse(missing_extinf, strlen(missing_extinf), base, NULL, NULL),
                 OT_HLS_ERR_ARGUMENT);
    CHECK_STATUS(ot_hls_parse(missing_extinf, strlen(missing_extinf), NULL, NULL, &value),
                 OT_HLS_ERR_INVALID_URL);
    CHECK_STATUS(ot_hls_parse(missing_extinf, strlen(missing_extinf), "", NULL, &value),
                 OT_HLS_ERR_INVALID_URL);
    CHECK_STATUS(ot_hls_parse(missing_extinf, strlen(missing_extinf),
                              "relative/playlist.m3u8", NULL, &value),
                 OT_HLS_ERR_INVALID_URL);
    CHECK_STATUS(ot_hls_parse(missing_extinf, strlen(missing_extinf),
                              "https://example.com/a b.m3u8", NULL, &value),
                 OT_HLS_ERR_INVALID_URL);
    CHECK_STATUS(ot_hls_parse(bad_uri, strlen(bad_uri), base, NULL, &value),
                 OT_HLS_ERR_INVALID_URL);
    CHECK_STATUS(ot_hls_parse(no_final_newline, strlen(no_final_newline), base, NULL,
                              &value),
                 OT_HLS_OK);
    CHECK(value.segment_count == 1);
    if (value.segment_count == 1 && value.segments[0].uri != NULL) {
        CHECK(strcmp(value.segments[0].uri,
                     "https://example.com/hls/seg.m4s") == 0);
    }
    ot_hls_playlist_free(&value);
}

static void test_invalid_durations(void)
{
    static const char *bad[] = {
        "", ".5", "1.", "-1", "abc", "1e3", "0", "nan", "1.2.3", " 10x"
    };
    static const char base[] = "https://example.com/hls/playlist.m3u8";
    ot_hls_playlist value;
    size_t i;

    for (i = 0; i < sizeof(bad) / sizeof(bad[0]); i++) {
        char buffer[256];
        ot_hls_status status;

        snprintf(buffer, sizeof(buffer),
                 "#EXTM3U\n#EXT-X-TARGETDURATION:4\n#EXTINF:%s,\nseg.m4s\n", bad[i]);
        status = ot_hls_parse(buffer, strlen(buffer), base, NULL, &value);
        if (status != OT_HLS_ERR_INVALID_DURATION) {
            fprintf(stderr, "duration %s returned %d\n", bad[i], (int)status);
            failures++;
        }
    }
}

static void test_malformed_tags(void)
{
    static const char base[] = "https://example.com/hls/playlist.m3u8";
    static const struct {
        const char *tag;
        ot_hls_status status;
    } cases[] = {
        {"#EXT-X-TARGETDURATION:0\n", OT_HLS_ERR_INVALID_DURATION},
        {"#EXT-X-TARGETDURATION:abc\n", OT_HLS_ERR_INVALID_DURATION},
        {"#EXT-X-TARGETDURATION\n", OT_HLS_ERR_MALFORMED_TAG},
        {"#EXT-X-VERSION:0\n", OT_HLS_ERR_MALFORMED_TAG},
        {"#EXT-X-VERSION:abc\n", OT_HLS_ERR_MALFORMED_TAG},
        {"#EXT-X-MEDIA-SEQUENCE:-1\n", OT_HLS_ERR_MALFORMED_TAG},
        {"#EXT-X-MEDIA-SEQUENCE:abc\n", OT_HLS_ERR_MALFORMED_TAG},
        {"#EXT-X-PLAYLIST-TYPE:LIVE\n", OT_HLS_ERR_MALFORMED_TAG},
        {"#EXT-X-ENDLIST:1\n", OT_HLS_ERR_MALFORMED_TAG},
        {"#EXT-X-BYTERANGE:abc\n", OT_HLS_ERR_MALFORMED_TAG},
        {"#EXT-X-BYTERANGE:100@\n", OT_HLS_ERR_MALFORMED_TAG},
        {"#EXT-X-BYTERANGE:@5\n", OT_HLS_ERR_MALFORMED_TAG},
        {"#EXT-X-BYTERANGE:0\n", OT_HLS_ERR_MALFORMED_TAG},
        {"#EXT-X-BYTERANGE:100@1@2\n", OT_HLS_ERR_MALFORMED_TAG}
    };
    ot_hls_playlist value;
    size_t i;

    for (i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
        char buffer[256];
        ot_hls_status status;

        snprintf(buffer, sizeof(buffer), "#EXTM3U\n%s", cases[i].tag);
        status = ot_hls_parse(buffer, strlen(buffer), base, NULL, &value);
        if (status != cases[i].status) {
            fprintf(stderr, "tag %s returned %d, expected %d\n", cases[i].tag,
                    (int)status, (int)cases[i].status);
            failures++;
        }
    }
}

static void test_mixed_playlists(void)
{
    static const char base[] = "https://example.com/hls/playlist.m3u8";
    static const char media_then_master[] =
        "#EXTM3U\n"
        "#EXT-X-TARGETDURATION:4\n"
        "#EXTINF:4.0,\n"
        "seg.m3u8\n"
        "#EXT-X-STREAM-INF:BANDWIDTH=128000\n"
        "high.m3u8\n";
    static const char master_then_media[] =
        "#EXTM3U\n"
        "#EXT-X-STREAM-INF:BANDWIDTH=128000\n"
        "high.m3u8\n"
        "#EXT-X-TARGETDURATION:4\n"
        "#EXTINF:4.0,\n"
        "seg.m3u8\n";
    ot_hls_playlist value;

    CHECK_STATUS(ot_hls_parse(media_then_master, strlen(media_then_master), base, NULL,
                              &value),
                 OT_HLS_ERR_MIXED_PLAYLIST);
    CHECK_STATUS(ot_hls_parse(master_then_media, strlen(master_then_media), base, NULL,
                              &value),
                 OT_HLS_ERR_MIXED_PLAYLIST);
}

static void test_master_errors(void)
{
    static const char base[] = "https://example.com/hls/master.m3u8";
    static const char no_bandwidth[] =
        "#EXTM3U\n#EXT-X-STREAM-INF:CODECS=\"mp4a.40.2\"\nlow.m3u8\n";
    static const char zero_bandwidth[] =
        "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=0\nlow.m3u8\n";
    static const char quoted_bandwidth[] =
        "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=\"128000\"\nlow.m3u8\n";
    static const char no_uri[] =
        "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=128000\n";
    static const char two_streams[] =
        "#EXTM3U\n"
        "#EXT-X-STREAM-INF:BANDWIDTH=128000\n"
        "#EXT-X-STREAM-INF:BANDWIDTH=192000\n"
        "mid.m3u8\n";
    static const char orphan_uri[] =
        "#EXTM3U\n"
        "#EXT-X-STREAM-INF:BANDWIDTH=128000\n"
        "low.m3u8\n"
        "orphan.m3u8\n";
    ot_hls_playlist value;

    CHECK_STATUS(ot_hls_parse(no_bandwidth, strlen(no_bandwidth), base, NULL, &value),
                 OT_HLS_ERR_MALFORMED_TAG);
    CHECK_STATUS(ot_hls_parse(zero_bandwidth, strlen(zero_bandwidth), base, NULL, &value),
                 OT_HLS_ERR_MALFORMED_TAG);
    CHECK_STATUS(ot_hls_parse(quoted_bandwidth, strlen(quoted_bandwidth), base, NULL, &value),
                 OT_HLS_ERR_MALFORMED_TAG);
    CHECK_STATUS(ot_hls_parse(no_uri, strlen(no_uri), base, NULL, &value),
                 OT_HLS_ERR_TRUNCATED);
    CHECK_STATUS(ot_hls_parse(two_streams, strlen(two_streams), base, NULL, &value),
                 OT_HLS_ERR_MISSING_URI);
    CHECK_STATUS(ot_hls_parse(orphan_uri, strlen(orphan_uri), base, NULL, &value),
                 OT_HLS_ERR_MALFORMED_TAG);
}

static void test_map_key_errors(void)
{
    static const char base[] = "https://example.com/hls/playlist.m3u8";
    static const char *map_errors[] = {
        "#EXTM3U\n#EXT-X-MAP:BYTERANGE=\"10@0\"\n",
        "#EXTM3U\n#EXT-X-MAP:URI=init.mp4\n",
        "#EXTM3U\n#EXT-X-MAP:URI=\"\"\n",
        "#EXTM3U\n#EXT-X-MAP:URI=\"init.mp4\",BYTERANGE=10@0\n",
        "#EXTM3U\n#EXT-X-MAP:URI=\"init.mp4\",BYTERANGE=\"0@0\"\n"
    };
    static const char *key_errors[] = {
        "#EXTM3U\n#EXT-X-KEY:METHOD=SAMPLE-AES,URI=\"key.bin\"\n",
        "#EXTM3U\n#EXT-X-KEY:METHOD=AES-128\n",
        "#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=key.bin\n",
        "#EXTM3U\n#EXT-X-KEY:METHOD=NONE,URI=\"key.bin\"\n",
        "#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"key.bin\",IV=0x1234\n",
        "#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"key.bin\",KEYFORMAT=\"com.example\"\n",
        "#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"key.bin\",IV=0xzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz\n",
        "#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"key.bin\n",
        "#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"a\",URI=\"b\"\n",
        "#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"a\",=x\n",
        "#EXTM3U\n#EXT-X-KEY\n"
    };
    ot_hls_playlist value;
    size_t i;

    for (i = 0; i < sizeof(map_errors) / sizeof(map_errors[0]); i++) {
        CHECK_STATUS(ot_hls_parse(map_errors[i], strlen(map_errors[i]), base, NULL, &value),
                     OT_HLS_ERR_MALFORMED_TAG);
    }
    CHECK_STATUS(ot_hls_parse(key_errors[0], strlen(key_errors[0]), base, NULL, &value),
                 OT_HLS_ERR_UNSUPPORTED);
    CHECK_STATUS(ot_hls_parse(key_errors[5], strlen(key_errors[5]), base, NULL, &value),
                 OT_HLS_ERR_UNSUPPORTED);
    for (i = 1; i < sizeof(key_errors) / sizeof(key_errors[0]); i++) {
        if (i == 5) {
            continue;
        }
        CHECK_STATUS(ot_hls_parse(key_errors[i], strlen(key_errors[i]), base, NULL, &value),
                     OT_HLS_ERR_MALFORMED_TAG);
    }
}

static void test_byterange_errors(void)
{
    static const char base[] = "https://example.com/hls/playlist.m3u8";
    static const char first_without_offset[] =
        "#EXTM3U\n"
        "#EXT-X-TARGETDURATION:4\n"
        "#EXT-X-BYTERANGE:100\n"
        "#EXTINF:4.0,\n"
        "seg.m4s\n";
    static const char different_uri[] =
        "#EXTM3U\n"
        "#EXT-X-TARGETDURATION:4\n"
        "#EXT-X-BYTERANGE:100@0\n"
        "#EXTINF:4.0,\n"
        "a.m4s\n"
        "#EXT-X-BYTERANGE:100\n"
        "#EXTINF:4.0,\n"
        "b.m4s\n";
    static const char previous_without_range[] =
        "#EXTM3U\n"
        "#EXT-X-TARGETDURATION:4\n"
        "#EXTINF:4.0,\n"
        "a.m4s\n"
        "#EXT-X-BYTERANGE:100\n"
        "#EXTINF:4.0,\n"
        "a.m4s\n";
    ot_hls_playlist value;

    CHECK_STATUS(ot_hls_parse(first_without_offset, strlen(first_without_offset), base, NULL,
                              &value),
                 OT_HLS_ERR_MALFORMED_TAG);
    CHECK_STATUS(ot_hls_parse(different_uri, strlen(different_uri), base, NULL, &value),
                 OT_HLS_ERR_MALFORMED_TAG);
    CHECK_STATUS(ot_hls_parse(previous_without_range, strlen(previous_without_range), base,
                              NULL, &value),
                 OT_HLS_ERR_MALFORMED_TAG);
}

static void test_limits(void)
{
    static const char media[] =
        "#EXTM3U\n"
        "#EXT-X-TARGETDURATION:4\n"
        "#EXTINF:4.0,\n"
        "seg0.m4s\n"
        "#EXTINF:4.0,\n"
        "seg1.m4s\n";
    static const char master[] =
        "#EXTM3U\n"
        "#EXT-X-STREAM-INF:BANDWIDTH=128000\n"
        "low.m3u8\n"
        "#EXT-X-STREAM-INF:BANDWIDTH=256000\n"
        "high.m3u8\n";
    static const char keys[] =
        "#EXTM3U\n"
        "#EXT-X-TARGETDURATION:4\n"
        "#EXT-X-KEY:METHOD=AES-128,URI=\"key1.bin\"\n"
        "#EXTINF:4.0,\n"
        "seg0.m4s\n"
        "#EXT-X-KEY:METHOD=AES-128,URI=\"key2.bin\"\n"
        "#EXTINF:4.0,\n"
        "seg1.m4s\n";
    static const char maps[] =
        "#EXTM3U\n"
        "#EXT-X-TARGETDURATION:4\n"
        "#EXT-X-MAP:URI=\"init1.mp4\"\n"
        "#EXTINF:4.0,\n"
        "seg0.m4s\n"
        "#EXT-X-MAP:URI=\"init2.mp4\"\n"
        "#EXTINF:4.0,\n"
        "seg1.m4s\n";
    static const char base[] = "https://example.com/hls/playlist.m3u8";
    static const char short_base[] = "https://e.test/p";
    static const char absolute_segment[] =
        "#EXTM3U\n"
        "#EXT-X-TARGETDURATION:4\n"
        "#EXTINF:4.0,\n"
        "https://example.com/seg.m4s\n";
    ot_hls_limits limits;
    ot_hls_playlist value;

    memset(&limits, 0, sizeof(limits));
    limits.max_playlist_bytes = 20;
    CHECK_STATUS(ot_hls_parse(media, strlen(media), base, &limits, &value),
                 OT_HLS_ERR_TOO_LARGE);

    memset(&limits, 0, sizeof(limits));
    limits.max_line_length = 10;
    CHECK_STATUS(ot_hls_parse(media, strlen(media), base, &limits, &value),
                 OT_HLS_ERR_LINE_TOO_LONG);

    memset(&limits, 0, sizeof(limits));
    limits.max_url_length = 20;
    CHECK_STATUS(ot_hls_parse(absolute_segment, strlen(absolute_segment), short_base, &limits,
                              &value),
                 OT_HLS_ERR_URL_TOO_LONG);

    memset(&limits, 0, sizeof(limits));
    limits.max_url_length = 10;
    CHECK_STATUS(ot_hls_parse(absolute_segment, strlen(absolute_segment), base, &limits,
                              &value),
                 OT_HLS_ERR_URL_TOO_LONG);

    memset(&limits, 0, sizeof(limits));
    limits.max_segments = 1;
    CHECK_STATUS(ot_hls_parse(media, strlen(media), base, &limits, &value),
                 OT_HLS_ERR_TOO_MANY_SEGMENTS);

    memset(&limits, 0, sizeof(limits));
    limits.max_variants = 1;
    CHECK_STATUS(ot_hls_parse(master, strlen(master), base, &limits, &value),
                 OT_HLS_ERR_TOO_MANY_VARIANTS);

    memset(&limits, 0, sizeof(limits));
    limits.max_keys = 1;
    CHECK_STATUS(ot_hls_parse(keys, strlen(keys), base, &limits, &value),
                 OT_HLS_ERR_TOO_MANY_KEYS);

    memset(&limits, 0, sizeof(limits));
    limits.max_maps = 1;
    CHECK_STATUS(ot_hls_parse(maps, strlen(maps), base, &limits, &value),
                 OT_HLS_ERR_TOO_MANY_MAPS);
}

static void test_bom_crlf_comments(void)
{
    static const char playlist[] =
        "\xEF\xBB\xBF#EXTM3U\r\n"
        "# comment\r\n"
        "#EXT-X-VERSION:7\r\n"
        "#EXT-X-TARGETDURATION:4\r\n"
        "#EXT-X-INDEPENDENT-SEGMENTS\r\n"
        "#EXT-X-UNKNOWN:VALUE=\"a,b\"\r\n"
        "\r\n"
        "#EXT-X-MAP:URI=\"init.mp4\"\r\n"
        "#EXTINF:4.0,\r\n"
        "seg.m4s\r\n"
        "#EXT-X-ENDLIST\r\n";
    static const char base[] = "https://example.com/hls/playlist.m3u8";
    ot_hls_playlist value;

    CHECK_STATUS(ot_hls_parse(playlist, strlen(playlist), base, NULL, &value), OT_HLS_OK);
    CHECK(value.segment_count == 1);
    CHECK(value.map_count == 1);
    CHECK(value.has_endlist == 1);
    if (value.segment_count == 1 && value.segments[0].uri != NULL) {
        CHECK(strcmp(value.segments[0].uri,
                     "https://example.com/hls/seg.m4s") == 0);
    }
    ot_hls_playlist_free(&value);
}

static void test_nul_and_arguments(void)
{
    static const char base[] = "https://example.com/hls/playlist.m3u8";
    static const char with_nul[] =
        "#EXTM3U\n"
        "#EXT-X-TARGETDURATION:4\n"
        "#EXTINF:4.0,\n"
        "seg\0.m4s\n";
    ot_hls_playlist value;

    CHECK_STATUS(ot_hls_parse(with_nul, sizeof(with_nul) - 1, base, NULL, &value),
                 OT_HLS_ERR_NUL_BYTE);
}

static void test_fixture_playlist(void)
{
    uint8_t *data;
    size_t length;
    ot_hls_playlist value;
    static const char base[] = "https://media.example.test/hls/44100/playlist.m3u8";
    const char *media_url;

    data = load_file("tests/fixtures/hls/44100/playlist.m3u8", &length);
    if (data == NULL) {
        return;
    }
    CHECK_STATUS(ot_hls_parse((const char *)data, length, base, NULL, &value), OT_HLS_OK);
    CHECK(value.kind == OT_HLS_KIND_MEDIA);
    CHECK(value.segment_count == 3);
    CHECK(value.map_count == 1);
    CHECK(value.key_count == 0);
    CHECK(value.has_version == 1);
    CHECK(value.version == 7);
    CHECK(value.has_target_duration == 1);
    CHECK(near(value.target_duration, 1.0));
    CHECK(value.media_sequence == 0);
    CHECK(value.playlist_type == OT_HLS_PLAYLIST_TYPE_VOD);
    CHECK(value.has_endlist == 1);
    CHECK(near(value.duration, 2.043356));
    if (value.map_count == 1 && value.maps[0].uri != NULL) {
        CHECK(strcmp(value.maps[0].uri,
                     "https://media.example.test/hls/44100/init.mp4") == 0);
        CHECK(value.maps[0].has_byte_range == 0);
    }
    if (value.segment_count == 3) {
        static const char *uris[3] = {
            "https://media.example.test/hls/44100/seg0.m4s",
            "https://media.example.test/hls/44100/seg1.m4s",
            "https://media.example.test/hls/44100/seg2.m4s"
        };
        static const double durations[3] = {1.021678, 0.998458, 0.023220};
        size_t i;

        for (i = 0; i < 3; i++) {
            CHECK(value.segments[i].uri != NULL &&
                  strcmp(value.segments[i].uri, uris[i]) == 0);
            CHECK(near(value.segments[i].duration, durations[i]));
            CHECK(value.segments[i].has_byte_range == 0);
            CHECK(value.segments[i].map_index == 0);
            CHECK(value.segments[i].key_index == -1);
            CHECK(value.segments[i].sequence == i);
        }
        CHECK(near(value.segments[1].start_time, 1.021678));
        CHECK(near(value.segments[2].start_time, 2.020136));
    }
    {
        double start;
        size_t index;

        CHECK_STATUS(ot_hls_segment_start_time(&value, 2, &start), OT_HLS_OK);
        CHECK(near(start, 2.020136));
        CHECK_STATUS(ot_hls_segment_at_time(&value, start, &index), OT_HLS_OK);
        CHECK(index == 2);
        CHECK_STATUS(ot_hls_segment_at_time(&value, value.duration, &index),
                     OT_HLS_ERR_OUT_OF_RANGE);
    }
    ot_hls_playlist_free(&value);

    {
        ot_hls_variant_request request;
        ot_hls_playlist master;
        const ot_hls_variant *variant;

        memset(&request, 0, sizeof(request));
        request.index = OT_HLS_VARIANT_AUTO;
        CHECK_STATUS(ot_hls_master_media_url(&value, &request, &media_url),
                     OT_HLS_ERR_NOT_MASTER);
        memset(&master, 0, sizeof(master));
        master.kind = OT_HLS_KIND_MASTER;
        CHECK_STATUS(ot_hls_select_variant(&master, &request, NULL),
                     OT_HLS_ERR_ARGUMENT);
        CHECK_STATUS(ot_hls_select_variant(&master, &request, &variant),
                     OT_HLS_ERR_NO_VARIANT);
        CHECK_STATUS(ot_hls_select_variant(NULL, &request, &variant),
                     OT_HLS_ERR_ARGUMENT);
    }
    free(data);
}

int main(void)
{
    test_media_playlist();
    test_url_resolution();
    test_master_playlist();
    test_map_key_byterange();
    test_missing_and_truncated();
    test_invalid_durations();
    test_malformed_tags();
    test_mixed_playlists();
    test_master_errors();
    test_map_key_errors();
    test_byterange_errors();
    test_limits();
    test_bom_crlf_comments();
    test_nul_and_arguments();
    test_fixture_playlist();

    if (failures != 0) {
        fprintf(stderr, "%d check(s) failed\n", failures);
        return 1;
    }
    printf("hls tests passed\n");
    return 0;
}
