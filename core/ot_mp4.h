#ifndef OT_MP4_H
#define OT_MP4_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define OT_MP4_MAX_ASC_SIZE 64u
#define OT_MP4_DEFAULT_MAX_PACKETS 16384u
#define OT_MP4_DEFAULT_MAX_SAMPLE_SIZE (1024u * 1024u)
#define OT_MP4_DEFAULT_MAX_BOXES 4096u

typedef enum {
    OT_MP4_OK = 0,
    OT_MP4_ERR_ARGUMENT,
    OT_MP4_ERR_TRUNCATED,
    OT_MP4_ERR_BOX_SIZE,
    OT_MP4_ERR_BOX_COUNT,
    OT_MP4_ERR_BOX_MISSING,
    OT_MP4_ERR_UNSUPPORTED,
    OT_MP4_ERR_NO_TRACK,
    OT_MP4_ERR_TRACK_ID,
    OT_MP4_ERR_NO_SAMPLE_ENTRY,
    OT_MP4_ERR_SAMPLE_ENTRY,
    OT_MP4_ERR_NO_ASC,
    OT_MP4_ERR_ASC,
    OT_MP4_ERR_ESDS,
    OT_MP4_ERR_NO_SAMPLE_SIZE,
    OT_MP4_ERR_NO_SAMPLE_DURATION,
    OT_MP4_ERR_SAMPLE_SIZE,
    OT_MP4_ERR_OFFSET,
    OT_MP4_ERR_MDAT,
    OT_MP4_ERR_LIMIT,
    OT_MP4_ERR_RESERVED,
    OT_MP4_ERR_NO_SAMPLES,
    OT_MP4_ERR_NO_MEMORY
} ot_mp4_status;

/* zero fields use the defaults above */
typedef struct {
    uint32_t max_packets;
    uint32_t max_sample_size;
    uint32_t max_boxes;
} ot_mp4_limits;

typedef struct {
    uint32_t track_id;
    uint32_t timescale;
    uint32_t sample_rate;
    uint16_t channel_count;
    uint16_t frames_per_packet;
    uint8_t object_type;
    uint8_t sample_rate_index;
    uint8_t asc_size;
    uint8_t asc[OT_MP4_MAX_ASC_SIZE];
    /* ES_Descriptor range in the init segment, excluding the esds full box header */
    size_t es_descriptor_offset;
    size_t es_descriptor_size;
} ot_mp4_init;

typedef struct {
    uint32_t offset; /* relative to the media segment buffer */
    uint32_t size;
    uint32_t duration; /* in track timescale units */
    uint32_t flags;
} ot_mp4_packet;

typedef struct {
    uint32_t track_id;
    uint32_t timescale;
    uint64_t base_decode_time;
    uint64_t total_duration;
    ot_mp4_packet *packets;
    size_t packet_count;
    uint32_t moof_count;
} ot_mp4_segment;

ot_mp4_status ot_mp4_parse_init(const uint8_t *data, size_t length, ot_mp4_init *out);
/* track_id and timescale come from ot_mp4_parse_init, limits may be NULL */
ot_mp4_status ot_mp4_parse_segment(const uint8_t *data, size_t length,
                                   uint32_t track_id, uint32_t timescale,
                                   const ot_mp4_limits *limits, ot_mp4_segment *out);
void ot_mp4_segment_free(ot_mp4_segment *segment);

#ifdef __cplusplus
}
#endif

#endif
