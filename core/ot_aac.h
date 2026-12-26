#ifndef OT_AAC_H
#define OT_AAC_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define OT_AAC_MAX_ASC_SIZE 64u

typedef enum {
    OT_AAC_OK = 0,
    OT_AAC_ERR_ARGUMENT,
    OT_AAC_ERR_TRUNCATED,
    OT_AAC_ERR_OBJECT_TYPE,
    OT_AAC_ERR_SAMPLE_RATE,
    OT_AAC_ERR_CHANNEL_CONFIG,
    OT_AAC_ERR_UNSUPPORTED,
    OT_AAC_ERR_SIZE,
    OT_AAC_ERR_SYNC,
    OT_AAC_ERR_LAYER,
    OT_AAC_ERR_BUFFER
} ot_aac_status;

typedef struct {
    uint8_t object_type;
    uint8_t sample_rate_index;
    uint32_t sample_rate;
    uint8_t channel_config;
    uint8_t channels;
    uint16_t frame_length;
    uint8_t bytes_used; /* bytes consumed, including any parsed sync extension */
} ot_aac_asc;

typedef struct {
    uint8_t profile;
    uint8_t object_type;
    uint8_t sample_rate_index;
    uint32_t sample_rate;
    uint8_t channel_config;
    uint8_t channels;
    uint16_t frame_length;
    uint16_t payload_length;
    uint8_t protection_absent;
    uint8_t num_raw_data_blocks;
    uint8_t header_size;
} ot_aac_adts;

ot_aac_status ot_aac_parse_asc(const uint8_t *data, size_t length, ot_aac_asc *out);
ot_aac_status ot_aac_adts_parse(const uint8_t *data, size_t length, ot_aac_adts *out);
ot_aac_status ot_aac_adts_write(const ot_aac_asc *config, size_t access_unit_size,
                                uint8_t *header, size_t header_capacity);

#ifdef __cplusplus
}
#endif

#endif
