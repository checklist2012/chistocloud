#ifndef OT_HLS_H
#define OT_HLS_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define OT_HLS_DEFAULT_MAX_PLAYLIST_BYTES (512u * 1024u)
#define OT_HLS_DEFAULT_MAX_SEGMENTS 2048u
#define OT_HLS_DEFAULT_MAX_VARIANTS 64u
#define OT_HLS_DEFAULT_MAX_KEYS 64u
#define OT_HLS_DEFAULT_MAX_MAPS 64u
#define OT_HLS_DEFAULT_MAX_URL_LENGTH 4096u
#define OT_HLS_DEFAULT_MAX_LINE_LENGTH 8192u
#define OT_HLS_VARIANT_AUTO UINT32_MAX

typedef enum {
    OT_HLS_OK = 0,
    OT_HLS_ERR_ARGUMENT,
    OT_HLS_ERR_TOO_LARGE,
    OT_HLS_ERR_LINE_TOO_LONG,
    OT_HLS_ERR_URL_TOO_LONG,
    OT_HLS_ERR_NUL_BYTE,
    OT_HLS_ERR_NOT_PLAYLIST,
    OT_HLS_ERR_EMPTY_PLAYLIST,
    OT_HLS_ERR_MIXED_PLAYLIST,
    OT_HLS_ERR_MALFORMED_TAG,
    OT_HLS_ERR_MISSING_EXTINF,
    OT_HLS_ERR_MISSING_URI,
    OT_HLS_ERR_MISSING_TARGET_DURATION,
    OT_HLS_ERR_INVALID_DURATION,
    OT_HLS_ERR_UNSUPPORTED,
    OT_HLS_ERR_INVALID_URL,
    OT_HLS_ERR_TRUNCATED,
    OT_HLS_ERR_TOO_MANY_SEGMENTS,
    OT_HLS_ERR_TOO_MANY_VARIANTS,
    OT_HLS_ERR_TOO_MANY_KEYS,
    OT_HLS_ERR_TOO_MANY_MAPS,
    OT_HLS_ERR_OUT_OF_RANGE,
    OT_HLS_ERR_NOT_MEDIA,
    OT_HLS_ERR_NOT_MASTER,
    OT_HLS_ERR_NO_VARIANT,
    OT_HLS_ERR_NO_SEGMENTS,
    OT_HLS_ERR_NO_MEMORY
} ot_hls_status;

typedef enum {
    OT_HLS_KIND_UNKNOWN = 0,
    OT_HLS_KIND_MEDIA = 1,
    OT_HLS_KIND_MASTER = 2
} ot_hls_kind;

typedef enum {
    OT_HLS_PLAYLIST_TYPE_NONE = 0,
    OT_HLS_PLAYLIST_TYPE_VOD = 1,
    OT_HLS_PLAYLIST_TYPE_EVENT = 2
} ot_hls_playlist_type;

typedef enum {
    OT_HLS_KEY_METHOD_NONE = 0,
    OT_HLS_KEY_METHOD_AES_128 = 1
} ot_hls_key_method;

/* zero fields use the defaults above */
typedef struct {
    uint32_t max_playlist_bytes;
    uint32_t max_segments;
    uint32_t max_variants;
    uint32_t max_keys;
    uint32_t max_maps;
    uint32_t max_url_length;
    uint32_t max_line_length;
} ot_hls_limits;

typedef struct {
    char *uri;
    uint64_t byte_range_offset;
    uint64_t byte_range_length;
    uint8_t has_byte_range;
} ot_hls_map;

typedef struct {
    ot_hls_key_method method;
    char *uri;
    uint8_t iv[16];
    uint8_t has_iv;
} ot_hls_key;

typedef struct {
    char *uri;
    double duration;
    double start_time;
    uint64_t sequence;
    uint64_t byte_range_offset;
    uint64_t byte_range_length;
    uint8_t has_byte_range;
    int key_index; /* -1 when no key applies */
    int map_index; /* -1 when no initialization section applies */
} ot_hls_segment;

typedef struct {
    char *uri;
    uint64_t bandwidth;
    uint64_t average_bandwidth;
    uint8_t has_average_bandwidth;
} ot_hls_variant;

typedef struct {
    ot_hls_kind kind;
    uint64_t media_sequence;
    double target_duration;
    uint32_t version;
    ot_hls_playlist_type playlist_type;
    uint8_t has_version;
    uint8_t has_target_duration;
    uint8_t has_playlist_type;
    uint8_t has_endlist;
    ot_hls_segment *segments;
    size_t segment_count;
    double duration;
    ot_hls_map *maps;
    size_t map_count;
    ot_hls_key *keys;
    size_t key_count;
    ot_hls_variant *variants;
    size_t variant_count;
} ot_hls_playlist;

/* index OT_HLS_VARIANT_AUTO selects the highest bandwidth inside the optional bounds */
typedef struct {
    uint32_t index;
    uint64_t min_bandwidth;
    uint64_t max_bandwidth;
} ot_hls_variant_request;

ot_hls_status ot_hls_parse(const char *text, size_t length, const char *base_url,
                           const ot_hls_limits *limits, ot_hls_playlist *out);
void ot_hls_playlist_free(ot_hls_playlist *playlist);
ot_hls_kind ot_hls_playlist_kind(const ot_hls_playlist *playlist);
double ot_hls_playlist_duration(const ot_hls_playlist *playlist);
size_t ot_hls_segment_count(const ot_hls_playlist *playlist);
size_t ot_hls_variant_count(const ot_hls_playlist *playlist);
ot_hls_status ot_hls_segment_start_time(const ot_hls_playlist *playlist, size_t index,
                                        double *start_time);
ot_hls_status ot_hls_segment_at_time(const ot_hls_playlist *playlist, double time,
                                     size_t *index);
ot_hls_status ot_hls_select_variant(const ot_hls_playlist *playlist,
                                    const ot_hls_variant_request *request,
                                    const ot_hls_variant **variant);
ot_hls_status ot_hls_master_media_url(const ot_hls_playlist *playlist,
                                      const ot_hls_variant_request *request,
                                      const char **url);

#ifdef __cplusplus
}
#endif

#endif
