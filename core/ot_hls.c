#include "ot_hls.h"

#include "ot_url.h"

#include <limits.h>
#include <stdlib.h>
#include <string.h>

#define OT_HLS_MAX_ATTRS 32u

typedef struct {
    const char *name;
    size_t name_len;
    const char *value;
    size_t value_len;
    uint8_t quoted;
} ot_hls_attr;

typedef struct {
    ot_hls_attr attrs[OT_HLS_MAX_ATTRS];
    size_t count;
} ot_hls_attr_list;

typedef struct {
    ot_hls_playlist *playlist;
    ot_hls_limits limits;
    const char *base_url;
    size_t segment_capacity;
    size_t variant_capacity;
    size_t map_capacity;
    size_t key_capacity;
    int seen_master;
    int seen_media;
    int pending_extinf;
    double pending_duration;
    int pending_stream;
    uint64_t pending_bandwidth;
    uint64_t pending_average_bandwidth;
    int pending_has_average;
    int pending_byterange;
    uint64_t pending_br_length;
    uint64_t pending_br_offset;
    int pending_br_has_offset;
    int current_map_index;
    int current_key_index;
    double total_duration;
} ot_hls_parse_state;

static void ot_hls_limits_resolve(const ot_hls_limits *input, ot_hls_limits *limits)
{
    if (input != NULL) {
        *limits = *input;
    } else {
        memset(limits, 0, sizeof(*limits));
    }
    if (limits->max_playlist_bytes == 0) {
        limits->max_playlist_bytes = OT_HLS_DEFAULT_MAX_PLAYLIST_BYTES;
    }
    if (limits->max_segments == 0) {
        limits->max_segments = OT_HLS_DEFAULT_MAX_SEGMENTS;
    }
    if (limits->max_variants == 0) {
        limits->max_variants = OT_HLS_DEFAULT_MAX_VARIANTS;
    }
    if (limits->max_keys == 0) {
        limits->max_keys = OT_HLS_DEFAULT_MAX_KEYS;
    }
    if (limits->max_maps == 0) {
        limits->max_maps = OT_HLS_DEFAULT_MAX_MAPS;
    }
    if (limits->max_url_length == 0) {
        limits->max_url_length = OT_HLS_DEFAULT_MAX_URL_LENGTH;
    }
    if (limits->max_line_length == 0) {
        limits->max_line_length = OT_HLS_DEFAULT_MAX_LINE_LENGTH;
    }
}

static int ot_hls_is_alpha(char c)
{
    return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z');
}

static int ot_hls_is_digit(char c)
{
    return c >= '0' && c <= '9';
}

static int ot_hls_is_attr_name_char(char c)
{
    return ot_hls_is_alpha(c) || ot_hls_is_digit(c) || c == '-' || c == '_';
}

static int ot_hls_is_hex(char c)
{
    return ot_hls_is_digit(c) || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
}

static int ot_hls_hex_value(char c)
{
    if (c >= '0' && c <= '9') {
        return c - '0';
    }
    if (c >= 'a' && c <= 'f') {
        return c - 'a' + 10;
    }
    return c - 'A' + 10;
}

static void ot_hls_trim(const char *text, size_t length, const char **out, size_t *out_len)
{
    size_t start;
    size_t end;

    start = 0;
    end = length;
    while (start < end && (text[start] == ' ' || text[start] == '\t')) {
        start++;
    }
    while (end > start && (text[end - 1] == ' ' || text[end - 1] == '\t')) {
        end--;
    }
    *out = text + start;
    *out_len = end - start;
}

static int ot_hls_slice_eq(const char *text, size_t length, const char *literal)
{
    size_t literal_len;

    literal_len = strlen(literal);
    return length == literal_len && memcmp(text, literal, length) == 0;
}

static int ot_hls_parse_u64(const char *text, size_t length, uint64_t *value)
{
    uint64_t result;
    size_t i;

    if (length == 0) {
        return 0;
    }
    result = 0;
    for (i = 0; i < length; i++) {
        uint64_t digit;

        if (!ot_hls_is_digit(text[i])) {
            return 0;
        }
        digit = (uint64_t)(text[i] - '0');
        if (result > (UINT64_MAX - digit) / 10u) {
            return 0;
        }
        result = result * 10u + digit;
    }
    *value = result;
    return 1;
}

static int ot_hls_parse_u32(const char *text, size_t length, uint32_t *value)
{
    uint64_t result;

    if (!ot_hls_parse_u64(text, length, &result) || result > UINT32_MAX) {
        return 0;
    }
    *value = (uint32_t)result;
    return 1;
}

static int ot_hls_parse_duration(const char *text, size_t length, double *value)
{
    size_t i;
    size_t whole_digits;
    size_t fraction_digits;
    double whole;
    double fraction;
    double scale;
    double result;

    i = 0;
    whole = 0.0;
    whole_digits = 0;
    while (i < length && ot_hls_is_digit(text[i])) {
        whole = whole * 10.0 + (double)(text[i] - '0');
        if (whole > 1.0e9) {
            return 0;
        }
        whole_digits++;
        i++;
    }
    if (whole_digits == 0) {
        return 0;
    }
    fraction = 0.0;
    fraction_digits = 0;
    if (i < length && text[i] == '.') {
        i++;
        scale = 0.1;
        while (i < length && ot_hls_is_digit(text[i])) {
            if (fraction_digits < 12) {
                fraction += (double)(text[i] - '0') * scale;
                scale *= 0.1;
            }
            fraction_digits++;
            i++;
        }
        if (fraction_digits == 0) {
            return 0;
        }
    }
    if (i != length) {
        return 0;
    }
    result = whole + fraction;
    if (!(result > 0.0) || result > 1.0e9) {
        return 0;
    }
    *value = result;
    return 1;
}

static int ot_hls_parse_range(const char *text, size_t length, uint64_t *range_length,
                              uint64_t *range_offset, int *has_offset)
{
    const char *at;
    size_t length_digits;
    size_t i;

    at = (const char *)memchr(text, '@', length);
    if (at != NULL) {
        const char *second_at;

        length_digits = (size_t)(at - text);
        second_at = (const char *)memchr(at + 1, '@', length - length_digits - 1);
        if (second_at != NULL) {
            return 0;
        }
        if (length_digits == 0 || length - length_digits - 1 == 0) {
            return 0;
        }
        if (!ot_hls_parse_u64(at + 1, length - length_digits - 1, range_offset)) {
            return 0;
        }
        *has_offset = 1;
    } else {
        length_digits = length;
        *range_offset = 0;
        *has_offset = 0;
    }
    if (!ot_hls_parse_u64(text, length_digits, range_length) || *range_length == 0) {
        return 0;
    }
    if (*range_length > UINT64_MAX - *range_offset) {
        return 0;
    }
    for (i = 0; i < length_digits; i++) {
        if (!ot_hls_is_digit(text[i])) {
            return 0;
        }
    }
    return 1;
}

static int ot_hls_parse_iv(const char *text, size_t length, uint8_t iv[16])
{
    size_t i;
    size_t j;

    i = 0;
    if (length >= 2 && text[0] == '0' && (text[1] == 'x' || text[1] == 'X')) {
        i = 2;
    }
    if (length - i != 32) {
        return 0;
    }
    for (j = 0; j < 16; j++) {
        char high;
        char low;

        high = text[i + j * 2];
        low = text[i + j * 2 + 1];
        if (!ot_hls_is_hex(high) || !ot_hls_is_hex(low)) {
            return 0;
        }
        iv[j] = (uint8_t)((ot_hls_hex_value(high) << 4) | ot_hls_hex_value(low));
    }
    return 1;
}

static ot_hls_status ot_hls_resolve_url(const char *base_url, const char *reference,
                                        size_t reference_len, uint32_t max_len, char **out)
{
    char *reference_copy;
    char *resolved;
    size_t capacity;
    size_t resolved_len;
    ot_url_status_t url_status;

    if (reference_len == SIZE_MAX) {
        return OT_HLS_ERR_URL_TOO_LONG;
    }
    if (max_len >= OT_URL_MAX - 1u) {
        capacity = OT_URL_MAX;
    } else {
        capacity = (size_t)max_len + 1;
    }
    reference_copy = (char *)malloc(reference_len + 1);
    if (reference_copy == NULL) {
        return OT_HLS_ERR_NO_MEMORY;
    }
    memcpy(reference_copy, reference, reference_len);
    reference_copy[reference_len] = '\0';
    resolved = (char *)malloc(capacity);
    if (resolved == NULL) {
        free(reference_copy);
        return OT_HLS_ERR_NO_MEMORY;
    }
    url_status = ot_url_resolve(base_url, reference_copy, resolved, capacity);
    free(reference_copy);
    if (url_status != OT_URL_OK) {
        free(resolved);
        if (url_status == OT_URL_ERR_TRUNCATED) {
            return OT_HLS_ERR_URL_TOO_LONG;
        }
        return OT_HLS_ERR_INVALID_URL;
    }
    resolved_len = strlen(resolved);
    if (resolved_len > max_len) {
        free(resolved);
        return OT_HLS_ERR_URL_TOO_LONG;
    }
    *out = resolved;
    return OT_HLS_OK;
}

static ot_hls_status ot_hls_parse_attrs(const char *text, size_t length,
                                        ot_hls_attr_list *list)
{
    size_t position;

    list->count = 0;
    if (length == 0) {
        return OT_HLS_ERR_MALFORMED_TAG;
    }
    position = 0;
    while (position < length) {
        size_t name_start;
        size_t name_len;
        size_t value_start;
        size_t value_len;
        size_t i;
        uint8_t quoted;

        while (position < length && (text[position] == ' ' || text[position] == '\t')) {
            position++;
        }
        if (position >= length) {
            return OT_HLS_ERR_MALFORMED_TAG;
        }
        name_start = position;
        while (position < length && text[position] != '=' &&
               text[position] != ' ' && text[position] != '\t' &&
               text[position] != ',') {
            if (!ot_hls_is_attr_name_char(text[position])) {
                return OT_HLS_ERR_MALFORMED_TAG;
            }
            position++;
        }
        name_len = position - name_start;
        if (name_len == 0) {
            return OT_HLS_ERR_MALFORMED_TAG;
        }
        while (position < length && (text[position] == ' ' || text[position] == '\t')) {
            position++;
        }
        if (position >= length || text[position] != '=') {
            return OT_HLS_ERR_MALFORMED_TAG;
        }
        position++;
        while (position < length && (text[position] == ' ' || text[position] == '\t')) {
            position++;
        }
        if (position >= length) {
            return OT_HLS_ERR_MALFORMED_TAG;
        }
        if (text[position] == '"') {
            quoted = 1;
            position++;
            value_start = position;
            while (position < length && text[position] != '"') {
                position++;
            }
            if (position >= length) {
                return OT_HLS_ERR_MALFORMED_TAG;
            }
            value_len = position - value_start;
            position++;
            while (position < length && (text[position] == ' ' || text[position] == '\t')) {
                position++;
            }
            if (position < length && text[position] != ',') {
                return OT_HLS_ERR_MALFORMED_TAG;
            }
        } else {
            quoted = 0;
            value_start = position;
            while (position < length && text[position] != ',') {
                if (text[position] == '"') {
                    return OT_HLS_ERR_MALFORMED_TAG;
                }
                position++;
            }
            value_len = position - value_start;
            while (value_len > 0 && (text[value_start + value_len - 1] == ' ' ||
                                     text[value_start + value_len - 1] == '\t')) {
                value_len--;
            }
            if (value_len == 0) {
                return OT_HLS_ERR_MALFORMED_TAG;
            }
        }
        for (i = 0; i < list->count; i++) {
            if (list->attrs[i].name_len == name_len &&
                memcmp(list->attrs[i].name, text + name_start, name_len) == 0) {
                return OT_HLS_ERR_MALFORMED_TAG;
            }
        }
        if (list->count >= OT_HLS_MAX_ATTRS) {
            return OT_HLS_ERR_MALFORMED_TAG;
        }
        list->attrs[list->count].name = text + name_start;
        list->attrs[list->count].name_len = name_len;
        list->attrs[list->count].value = text + value_start;
        list->attrs[list->count].value_len = value_len;
        list->attrs[list->count].quoted = quoted;
        list->count++;
        if (position < length) {
            if (text[position] != ',') {
                return OT_HLS_ERR_MALFORMED_TAG;
            }
            position++;
            if (position >= length) {
                return OT_HLS_ERR_MALFORMED_TAG;
            }
        }
    }
    return OT_HLS_OK;
}

static const ot_hls_attr *ot_hls_attr_find(const ot_hls_attr_list *list, const char *name)
{
    size_t length;
    size_t i;

    length = strlen(name);
    for (i = 0; i < list->count; i++) {
        if (list->attrs[i].name_len == length &&
            memcmp(list->attrs[i].name, name, length) == 0) {
            return &list->attrs[i];
        }
    }
    return NULL;
}

static ot_hls_status ot_hls_grow_array(void **array, size_t *capacity, size_t count,
                                       size_t element_size, size_t max_count)
{
    size_t new_capacity;
    void *memory;

    if (count < *capacity) {
        return OT_HLS_OK;
    }
    if (*capacity == 0) {
        new_capacity = 16;
    } else if (*capacity > SIZE_MAX / 2 || *capacity > max_count / 2) {
        new_capacity = max_count;
    } else {
        new_capacity = *capacity * 2;
    }
    if (new_capacity > max_count) {
        new_capacity = max_count;
    }
    if (new_capacity <= count) {
        new_capacity = count + 1;
    }
    if (new_capacity > SIZE_MAX / element_size) {
        return OT_HLS_ERR_NO_MEMORY;
    }
    memory = realloc(*array, new_capacity * element_size);
    if (memory == NULL) {
        return OT_HLS_ERR_NO_MEMORY;
    }
    *array = memory;
    *capacity = new_capacity;
    return OT_HLS_OK;
}

static ot_hls_status ot_hls_add_map(ot_hls_parse_state *state, char *uri,
                                    int has_range, uint64_t range_offset,
                                    uint64_t range_length, int *index)
{
    ot_hls_playlist *playlist;
    size_t i;
    ot_hls_status status;

    playlist = state->playlist;
    for (i = 0; i < playlist->map_count; i++) {
        ot_hls_map *map;

        map = &playlist->maps[i];
        if (strcmp(map->uri, uri) == 0 && map->has_byte_range == has_range &&
            (!has_range || (map->byte_range_offset == range_offset &&
                            map->byte_range_length == range_length))) {
            free(uri);
            *index = (int)i;
            return OT_HLS_OK;
        }
    }
    if (playlist->map_count >= state->limits.max_maps ||
        playlist->map_count > (size_t)INT_MAX) {
        free(uri);
        return OT_HLS_ERR_TOO_MANY_MAPS;
    }
    status = ot_hls_grow_array((void **)&playlist->maps, &state->map_capacity,
                               playlist->map_count, sizeof(*playlist->maps),
                               state->limits.max_maps);
    if (status != OT_HLS_OK) {
        free(uri);
        return status;
    }
    {
        ot_hls_map *map;

        map = &playlist->maps[playlist->map_count];
        map->uri = uri;
        map->byte_range_offset = has_range ? range_offset : 0;
        map->byte_range_length = has_range ? range_length : 0;
        map->has_byte_range = (uint8_t)(has_range != 0);
    }
    *index = (int)playlist->map_count;
    playlist->map_count++;
    return OT_HLS_OK;
}

static ot_hls_status ot_hls_add_key(ot_hls_parse_state *state, ot_hls_key_method method,
                                    char *uri, int has_iv, const uint8_t iv[16], int *index)
{
    ot_hls_playlist *playlist;
    size_t i;
    ot_hls_status status;

    playlist = state->playlist;
    for (i = 0; i < playlist->key_count; i++) {
        ot_hls_key *key;

        key = &playlist->keys[i];
        if (key->method == method && (key->uri == uri || strcmp(key->uri, uri) == 0) &&
            key->has_iv == (uint8_t)(has_iv != 0) &&
            (!has_iv || memcmp(key->iv, iv, 16) == 0)) {
            free(uri);
            *index = (int)i;
            return OT_HLS_OK;
        }
    }
    if (playlist->key_count >= state->limits.max_keys ||
        playlist->key_count > (size_t)INT_MAX) {
        free(uri);
        return OT_HLS_ERR_TOO_MANY_KEYS;
    }
    status = ot_hls_grow_array((void **)&playlist->keys, &state->key_capacity,
                               playlist->key_count, sizeof(*playlist->keys),
                               state->limits.max_keys);
    if (status != OT_HLS_OK) {
        free(uri);
        return status;
    }
    {
        ot_hls_key *key;

        key = &playlist->keys[playlist->key_count];
        key->method = method;
        key->uri = uri;
        if (has_iv) {
            memcpy(key->iv, iv, 16);
            key->has_iv = 1;
        } else {
            memset(key->iv, 0, sizeof(key->iv));
            key->has_iv = 0;
        }
    }
    *index = (int)playlist->key_count;
    playlist->key_count++;
    return OT_HLS_OK;
}

static ot_hls_status ot_hls_add_variant(ot_hls_parse_state *state, char *uri,
                                        uint64_t bandwidth, uint64_t average_bandwidth,
                                        int has_average)
{
    ot_hls_playlist *playlist;
    ot_hls_status status;

    playlist = state->playlist;
    if (playlist->variant_count >= state->limits.max_variants) {
        free(uri);
        return OT_HLS_ERR_TOO_MANY_VARIANTS;
    }
    status = ot_hls_grow_array((void **)&playlist->variants, &state->variant_capacity,
                               playlist->variant_count, sizeof(*playlist->variants),
                               state->limits.max_variants);
    if (status != OT_HLS_OK) {
        free(uri);
        return status;
    }
    {
        ot_hls_variant *variant;

        variant = &playlist->variants[playlist->variant_count];
        variant->uri = uri;
        variant->bandwidth = bandwidth;
        variant->average_bandwidth = has_average ? average_bandwidth : 0;
        variant->has_average_bandwidth = (uint8_t)(has_average != 0);
    }
    playlist->variant_count++;
    return OT_HLS_OK;
}

static ot_hls_status ot_hls_add_segment(ot_hls_parse_state *state, char *uri,
                                        double duration, int has_range,
                                        uint64_t range_offset, uint64_t range_length)
{
    ot_hls_playlist *playlist;
    ot_hls_segment *segment;
    ot_hls_status status;

    playlist = state->playlist;
    if (playlist->segment_count >= state->limits.max_segments) {
        free(uri);
        return OT_HLS_ERR_TOO_MANY_SEGMENTS;
    }
    status = ot_hls_grow_array((void **)&playlist->segments, &state->segment_capacity,
                               playlist->segment_count, sizeof(*playlist->segments),
                               state->limits.max_segments);
    if (status != OT_HLS_OK) {
        free(uri);
        return status;
    }
    segment = &playlist->segments[playlist->segment_count];
    memset(segment, 0, sizeof(*segment));
    segment->uri = uri;
    segment->duration = duration;
    segment->start_time = state->total_duration;
    segment->byte_range_offset = has_range ? range_offset : 0;
    segment->byte_range_length = has_range ? range_length : 0;
    segment->has_byte_range = (uint8_t)(has_range != 0);
    segment->key_index = state->current_key_index;
    segment->map_index = state->current_map_index;
    state->total_duration += duration;
    playlist->segment_count++;
    return OT_HLS_OK;
}

static ot_hls_status ot_hls_mark_media(ot_hls_parse_state *state)
{
    if (state->seen_master) {
        return OT_HLS_ERR_MIXED_PLAYLIST;
    }
    state->seen_media = 1;
    return OT_HLS_OK;
}

static ot_hls_status ot_hls_mark_master(ot_hls_parse_state *state)
{
    if (state->seen_media) {
        return OT_HLS_ERR_MIXED_PLAYLIST;
    }
    state->seen_master = 1;
    return OT_HLS_OK;
}

static ot_hls_status ot_hls_handle_map(ot_hls_parse_state *state, const char *text,
                                       size_t length)
{
    ot_hls_attr_list attrs;
    const ot_hls_attr *uri_attr;
    const ot_hls_attr *range_attr;
    char *uri;
    uint64_t range_length;
    uint64_t range_offset;
    int has_offset;
    int has_range;
    int index;
    ot_hls_status status;

    status = ot_hls_parse_attrs(text, length, &attrs);
    if (status != OT_HLS_OK) {
        return status;
    }
    uri_attr = ot_hls_attr_find(&attrs, "URI");
    if (uri_attr == NULL || !uri_attr->quoted || uri_attr->value_len == 0) {
        return OT_HLS_ERR_MALFORMED_TAG;
    }
    range_attr = ot_hls_attr_find(&attrs, "BYTERANGE");
    has_range = 0;
    range_length = 0;
    range_offset = 0;
    if (range_attr != NULL) {
        if (!range_attr->quoted ||
            !ot_hls_parse_range(range_attr->value, range_attr->value_len, &range_length,
                                &range_offset, &has_offset)) {
            return OT_HLS_ERR_MALFORMED_TAG;
        }
        has_range = 1;
        if (!has_offset) {
            range_offset = 0;
        }
    }
    status = ot_hls_resolve_url(state->base_url, uri_attr->value, uri_attr->value_len,
                                state->limits.max_url_length, &uri);
    if (status != OT_HLS_OK) {
        return status;
    }
    status = ot_hls_add_map(state, uri, has_range, range_offset, range_length, &index);
    if (status != OT_HLS_OK) {
        return status;
    }
    state->current_map_index = index;
    return OT_HLS_OK;
}

static ot_hls_status ot_hls_handle_key(ot_hls_parse_state *state, const char *text,
                                       size_t length)
{
    ot_hls_attr_list attrs;
    const ot_hls_attr *method_attr;
    const ot_hls_attr *uri_attr;
    const ot_hls_attr *iv_attr;
    const ot_hls_attr *keyformat_attr;
    char *uri;
    uint8_t iv[16];
    int has_iv;
    int index;
    ot_hls_status status;

    status = ot_hls_parse_attrs(text, length, &attrs);
    if (status != OT_HLS_OK) {
        return status;
    }
    method_attr = ot_hls_attr_find(&attrs, "METHOD");
    if (method_attr == NULL || method_attr->quoted) {
        return OT_HLS_ERR_MALFORMED_TAG;
    }
    if (ot_hls_slice_eq(method_attr->value, method_attr->value_len, "NONE")) {
        if (attrs.count != 1) {
            return OT_HLS_ERR_MALFORMED_TAG;
        }
        state->current_key_index = -1;
        return OT_HLS_OK;
    }
    if (!ot_hls_slice_eq(method_attr->value, method_attr->value_len, "AES-128")) {
        return OT_HLS_ERR_UNSUPPORTED;
    }
    uri_attr = ot_hls_attr_find(&attrs, "URI");
    if (uri_attr == NULL || !uri_attr->quoted || uri_attr->value_len == 0) {
        return OT_HLS_ERR_MALFORMED_TAG;
    }
    keyformat_attr = ot_hls_attr_find(&attrs, "KEYFORMAT");
    if (keyformat_attr != NULL) {
        if (!keyformat_attr->quoted) {
            return OT_HLS_ERR_MALFORMED_TAG;
        }
        if (!ot_hls_slice_eq(keyformat_attr->value, keyformat_attr->value_len,
                             "identity")) {
            return OT_HLS_ERR_UNSUPPORTED;
        }
    }
    iv_attr = ot_hls_attr_find(&attrs, "IV");
    has_iv = 0;
    memset(iv, 0, sizeof(iv));
    if (iv_attr != NULL) {
        if (!ot_hls_parse_iv(iv_attr->value, iv_attr->value_len, iv)) {
            return OT_HLS_ERR_MALFORMED_TAG;
        }
        has_iv = 1;
    }
    status = ot_hls_resolve_url(state->base_url, uri_attr->value, uri_attr->value_len,
                                state->limits.max_url_length, &uri);
    if (status != OT_HLS_OK) {
        return status;
    }
    status = ot_hls_add_key(state, OT_HLS_KEY_METHOD_AES_128, uri, has_iv, iv, &index);
    if (status != OT_HLS_OK) {
        return status;
    }
    state->current_key_index = index;
    return OT_HLS_OK;
}

void ot_hls_playlist_free(ot_hls_playlist *playlist)
{
    size_t i;

    if (playlist == NULL) {
        return;
    }
    for (i = 0; i < playlist->segment_count; i++) {
        free(playlist->segments[i].uri);
    }
    free(playlist->segments);
    for (i = 0; i < playlist->map_count; i++) {
        free(playlist->maps[i].uri);
    }
    free(playlist->maps);
    for (i = 0; i < playlist->key_count; i++) {
        free(playlist->keys[i].uri);
    }
    free(playlist->keys);
    for (i = 0; i < playlist->variant_count; i++) {
        free(playlist->variants[i].uri);
    }
    free(playlist->variants);
    memset(playlist, 0, sizeof(*playlist));
}

ot_hls_status ot_hls_parse(const char *text, size_t length, const char *base_url,
                           const ot_hls_limits *limits, ot_hls_playlist *out)
{
    ot_hls_limits resolved;
    ot_hls_playlist playlist;
    ot_hls_parse_state state;
    size_t base_length;
    size_t position;
    size_t bom;
    int seen_header;
    ot_hls_status status;
    size_t i;

    if (out == NULL) {
        return OT_HLS_ERR_ARGUMENT;
    }
    memset(out, 0, sizeof(*out));
    if (text == NULL) {
        return OT_HLS_ERR_ARGUMENT;
    }
    ot_hls_limits_resolve(limits, &resolved);
    if (length > resolved.max_playlist_bytes) {
        return OT_HLS_ERR_TOO_LARGE;
    }
    for (i = 0; i < length; i++) {
        if (text[i] == '\0') {
            return OT_HLS_ERR_NUL_BYTE;
        }
    }
    if (base_url == NULL) {
        return OT_HLS_ERR_INVALID_URL;
    }
    base_length = strlen(base_url);
    if (base_length == 0) {
        return OT_HLS_ERR_INVALID_URL;
    }
    if (base_length > resolved.max_url_length) {
        return OT_HLS_ERR_URL_TOO_LONG;
    }
    {
        char *validated;

        status = ot_hls_resolve_url(base_url, "", 0, resolved.max_url_length, &validated);
        if (status != OT_HLS_OK) {
            return status;
        }
        free(validated);
    }
    if (length == 0) {
        return OT_HLS_ERR_EMPTY_PLAYLIST;
    }

    memset(&playlist, 0, sizeof(playlist));
    memset(&state, 0, sizeof(state));
    state.playlist = &playlist;
    state.limits = resolved;
    state.base_url = base_url;
    state.current_map_index = -1;
    state.current_key_index = -1;
    playlist.media_sequence = 0;

    bom = 0;
    if (length >= 3 && (unsigned char)text[0] == 0xEF &&
        (unsigned char)text[1] == 0xBB && (unsigned char)text[2] == 0xBF) {
        bom = 3;
    }
    position = bom;
    seen_header = 0;
    while (position < length) {
        size_t start;
        size_t end;
        const char *line;
        size_t line_len;

        start = position;
        while (position < length && text[position] != '\n') {
            position++;
        }
        end = position;
        if (position < length) {
            position++;
        }
        if (end > start && text[end - 1] == '\r') {
            end--;
        }
        if (end - start > resolved.max_line_length) {
            status = OT_HLS_ERR_LINE_TOO_LONG;
            goto fail;
        }
        ot_hls_trim(text + start, end - start, &line, &line_len);
        if (!seen_header) {
            if (!ot_hls_slice_eq(line, line_len, "#EXTM3U")) {
                status = OT_HLS_ERR_NOT_PLAYLIST;
                goto fail;
            }
            seen_header = 1;
            continue;
        }
        if (line_len == 0) {
            continue;
        }
        if (line[0] == '#') {
            const char *colon;
            size_t name_len;
            const char *value;
            size_t value_len;

            colon = (const char *)memchr(line, ':', line_len);
            name_len = colon != NULL ? (size_t)(colon - line) : line_len;
            value = colon != NULL ? colon + 1 : NULL;
            value_len = colon != NULL ? line_len - name_len - 1 : 0;
            if (line_len < 4 || memcmp(line, "#EXT", 4) != 0) {
                continue;
            }
            if (ot_hls_slice_eq(line, name_len, "#EXTM3U")) {
                continue;
            }
            if (ot_hls_slice_eq(line, name_len, "#EXT-X-VERSION")) {
                uint32_t version;

                if (colon == NULL || !ot_hls_parse_u32(value, value_len, &version) ||
                    version == 0) {
                    status = OT_HLS_ERR_MALFORMED_TAG;
                    goto fail;
                }
                playlist.version = version;
                playlist.has_version = 1;
                continue;
            }
            if (ot_hls_slice_eq(line, name_len, "#EXT-X-TARGETDURATION")) {
                uint32_t target;

                if (colon == NULL) {
                    status = OT_HLS_ERR_MALFORMED_TAG;
                    goto fail;
                }
                if (!ot_hls_parse_u32(value, value_len, &target) || target == 0) {
                    status = OT_HLS_ERR_INVALID_DURATION;
                    goto fail;
                }
                status = ot_hls_mark_media(&state);
                if (status != OT_HLS_OK) {
                    goto fail;
                }
                playlist.target_duration = (double)target;
                playlist.has_target_duration = 1;
                continue;
            }
            if (ot_hls_slice_eq(line, name_len, "#EXT-X-MEDIA-SEQUENCE")) {
                uint64_t sequence;

                if (colon == NULL || !ot_hls_parse_u64(value, value_len, &sequence)) {
                    status = OT_HLS_ERR_MALFORMED_TAG;
                    goto fail;
                }
                status = ot_hls_mark_media(&state);
                if (status != OT_HLS_OK) {
                    goto fail;
                }
                playlist.media_sequence = sequence;
                continue;
            }
            if (ot_hls_slice_eq(line, name_len, "#EXT-X-PLAYLIST-TYPE")) {
                if (colon == NULL) {
                    status = OT_HLS_ERR_MALFORMED_TAG;
                    goto fail;
                }
                status = ot_hls_mark_media(&state);
                if (status != OT_HLS_OK) {
                    goto fail;
                }
                if (ot_hls_slice_eq(value, value_len, "VOD")) {
                    playlist.playlist_type = OT_HLS_PLAYLIST_TYPE_VOD;
                } else if (ot_hls_slice_eq(value, value_len, "EVENT")) {
                    playlist.playlist_type = OT_HLS_PLAYLIST_TYPE_EVENT;
                } else {
                    status = OT_HLS_ERR_MALFORMED_TAG;
                    goto fail;
                }
                playlist.has_playlist_type = 1;
                continue;
            }
            if (ot_hls_slice_eq(line, name_len, "#EXT-X-ENDLIST")) {
                if (colon != NULL) {
                    status = OT_HLS_ERR_MALFORMED_TAG;
                    goto fail;
                }
                status = ot_hls_mark_media(&state);
                if (status != OT_HLS_OK) {
                    goto fail;
                }
                playlist.has_endlist = 1;
                continue;
            }
            if (ot_hls_slice_eq(line, name_len, "#EXT-X-BYTERANGE")) {
                uint64_t range_length;
                uint64_t range_offset;
                int has_offset;

                if (colon == NULL ||
                    !ot_hls_parse_range(value, value_len, &range_length, &range_offset,
                                        &has_offset)) {
                    status = OT_HLS_ERR_MALFORMED_TAG;
                    goto fail;
                }
                status = ot_hls_mark_media(&state);
                if (status != OT_HLS_OK) {
                    goto fail;
                }
                if (state.pending_byterange) {
                    status = OT_HLS_ERR_MALFORMED_TAG;
                    goto fail;
                }
                state.pending_byterange = 1;
                state.pending_br_length = range_length;
                state.pending_br_offset = range_offset;
                state.pending_br_has_offset = has_offset;
                continue;
            }
            if (ot_hls_slice_eq(line, name_len, "#EXT-X-MAP")) {
                if (colon == NULL) {
                    status = OT_HLS_ERR_MALFORMED_TAG;
                    goto fail;
                }
                status = ot_hls_mark_media(&state);
                if (status != OT_HLS_OK) {
                    goto fail;
                }
                status = ot_hls_handle_map(&state, value, value_len);
                if (status != OT_HLS_OK) {
                    goto fail;
                }
                continue;
            }
            if (ot_hls_slice_eq(line, name_len, "#EXT-X-KEY")) {
                if (colon == NULL) {
                    status = OT_HLS_ERR_MALFORMED_TAG;
                    goto fail;
                }
                status = ot_hls_mark_media(&state);
                if (status != OT_HLS_OK) {
                    goto fail;
                }
                status = ot_hls_handle_key(&state, value, value_len);
                if (status != OT_HLS_OK) {
                    goto fail;
                }
                continue;
            }
            if (ot_hls_slice_eq(line, name_len, "#EXTINF")) {
                const char *comma;
                const char *duration_text;
                size_t duration_len;
                double duration;

                if (colon == NULL) {
                    status = OT_HLS_ERR_MALFORMED_TAG;
                    goto fail;
                }
                status = ot_hls_mark_media(&state);
                if (status != OT_HLS_OK) {
                    goto fail;
                }
                if (state.pending_extinf) {
                    status = OT_HLS_ERR_MISSING_URI;
                    goto fail;
                }
                comma = (const char *)memchr(value, ',', value_len);
                duration_text = value;
                duration_len = comma != NULL ? (size_t)(comma - value) : value_len;
                ot_hls_trim(duration_text, duration_len, &duration_text, &duration_len);
                if (!ot_hls_parse_duration(duration_text, duration_len, &duration)) {
                    status = OT_HLS_ERR_INVALID_DURATION;
                    goto fail;
                }
                state.pending_extinf = 1;
                state.pending_duration = duration;
                continue;
            }
            if (ot_hls_slice_eq(line, name_len, "#EXT-X-STREAM-INF")) {
                ot_hls_attr_list attrs;
                const ot_hls_attr *bandwidth_attr;
                const ot_hls_attr *average_attr;
                uint64_t bandwidth;
                uint64_t average_bandwidth;
                int has_average;

                if (colon == NULL) {
                    status = OT_HLS_ERR_MALFORMED_TAG;
                    goto fail;
                }
                status = ot_hls_mark_master(&state);
                if (status != OT_HLS_OK) {
                    goto fail;
                }
                if (state.pending_stream) {
                    status = OT_HLS_ERR_MISSING_URI;
                    goto fail;
                }
                status = ot_hls_parse_attrs(value, value_len, &attrs);
                if (status != OT_HLS_OK) {
                    goto fail;
                }
                bandwidth_attr = ot_hls_attr_find(&attrs, "BANDWIDTH");
                if (bandwidth_attr == NULL || bandwidth_attr->quoted ||
                    !ot_hls_parse_u64(bandwidth_attr->value, bandwidth_attr->value_len,
                                      &bandwidth) ||
                    bandwidth == 0) {
                    status = OT_HLS_ERR_MALFORMED_TAG;
                    goto fail;
                }
                average_attr = ot_hls_attr_find(&attrs, "AVERAGE-BANDWIDTH");
                average_bandwidth = 0;
                has_average = 0;
                if (average_attr != NULL) {
                    if (average_attr->quoted ||
                        !ot_hls_parse_u64(average_attr->value, average_attr->value_len,
                                          &average_bandwidth) ||
                        average_bandwidth == 0) {
                        status = OT_HLS_ERR_MALFORMED_TAG;
                        goto fail;
                    }
                    has_average = 1;
                }
                state.pending_stream = 1;
                state.pending_bandwidth = bandwidth;
                state.pending_average_bandwidth = average_bandwidth;
                state.pending_has_average = has_average;
                continue;
            }
            continue;
        }

        if (state.pending_stream) {
            char *uri;

            if (state.pending_extinf || state.pending_byterange) {
                status = OT_HLS_ERR_MIXED_PLAYLIST;
                goto fail;
            }
            status = ot_hls_resolve_url(base_url, line, line_len,
                                        resolved.max_url_length, &uri);
            if (status != OT_HLS_OK) {
                goto fail;
            }
            status = ot_hls_add_variant(&state, uri, state.pending_bandwidth,
                                        state.pending_average_bandwidth,
                                        state.pending_has_average);
            if (status != OT_HLS_OK) {
                goto fail;
            }
            state.pending_stream = 0;
            continue;
        }
        if (state.pending_extinf) {
            char *uri;
            int has_range;
            uint64_t range_offset;
            uint64_t range_length;

            if (playlist.segment_count >= resolved.max_segments) {
                status = OT_HLS_ERR_TOO_MANY_SEGMENTS;
                goto fail;
            }
            status = ot_hls_resolve_url(base_url, line, line_len,
                                        resolved.max_url_length, &uri);
            if (status != OT_HLS_OK) {
                goto fail;
            }
            has_range = state.pending_byterange;
            range_offset = state.pending_br_offset;
            range_length = state.pending_br_length;
            if (has_range && !state.pending_br_has_offset) {
                ot_hls_segment *previous;

                if (playlist.segment_count == 0) {
                    free(uri);
                    status = OT_HLS_ERR_MALFORMED_TAG;
                    goto fail;
                }
                previous = &playlist.segments[playlist.segment_count - 1];
                if (!previous->has_byte_range || strcmp(previous->uri, uri) != 0 ||
                    previous->byte_range_length >
                        UINT64_MAX - previous->byte_range_offset) {
                    free(uri);
                    status = OT_HLS_ERR_MALFORMED_TAG;
                    goto fail;
                }
                range_offset = previous->byte_range_offset + previous->byte_range_length;
            }
            status = ot_hls_add_segment(&state, uri, state.pending_duration, has_range,
                                        range_offset, range_length);
            if (status != OT_HLS_OK) {
                goto fail;
            }
            state.pending_extinf = 0;
            state.pending_byterange = 0;
            state.pending_br_has_offset = 0;
            continue;
        }
        if (state.seen_master) {
            status = OT_HLS_ERR_MALFORMED_TAG;
            goto fail;
        }
        status = OT_HLS_ERR_MISSING_EXTINF;
        goto fail;
    }

    if (!seen_header) {
        status = OT_HLS_ERR_NOT_PLAYLIST;
        goto fail;
    }
    if (state.pending_extinf || state.pending_stream || state.pending_byterange) {
        status = OT_HLS_ERR_TRUNCATED;
        goto fail;
    }
    if (state.seen_master && state.seen_media) {
        status = OT_HLS_ERR_MIXED_PLAYLIST;
        goto fail;
    }
    if (state.seen_master) {
        if (playlist.variant_count == 0) {
            status = OT_HLS_ERR_EMPTY_PLAYLIST;
            goto fail;
        }
        playlist.kind = OT_HLS_KIND_MASTER;
    } else if (state.seen_media) {
        if (playlist.segment_count == 0) {
            status = OT_HLS_ERR_NO_SEGMENTS;
            goto fail;
        }
        if (!playlist.has_target_duration) {
            status = OT_HLS_ERR_MISSING_TARGET_DURATION;
            goto fail;
        }
        for (i = 0; i < playlist.segment_count; i++) {
            if (playlist.media_sequence > UINT64_MAX - (uint64_t)i) {
                status = OT_HLS_ERR_MALFORMED_TAG;
                goto fail;
            }
            playlist.segments[i].sequence = playlist.media_sequence + (uint64_t)i;
        }
        playlist.duration = state.total_duration;
        playlist.kind = OT_HLS_KIND_MEDIA;
    } else {
        status = OT_HLS_ERR_EMPTY_PLAYLIST;
        goto fail;
    }
    *out = playlist;
    return OT_HLS_OK;

fail:
    ot_hls_playlist_free(&playlist);
    return status;
}

ot_hls_kind ot_hls_playlist_kind(const ot_hls_playlist *playlist)
{
    if (playlist == NULL) {
        return OT_HLS_KIND_UNKNOWN;
    }
    return playlist->kind;
}

double ot_hls_playlist_duration(const ot_hls_playlist *playlist)
{
    if (playlist == NULL || playlist->kind != OT_HLS_KIND_MEDIA) {
        return 0.0;
    }
    return playlist->duration;
}

size_t ot_hls_segment_count(const ot_hls_playlist *playlist)
{
    if (playlist == NULL || playlist->kind != OT_HLS_KIND_MEDIA) {
        return 0;
    }
    return playlist->segment_count;
}

size_t ot_hls_variant_count(const ot_hls_playlist *playlist)
{
    if (playlist == NULL || playlist->kind != OT_HLS_KIND_MASTER) {
        return 0;
    }
    return playlist->variant_count;
}

ot_hls_status ot_hls_segment_start_time(const ot_hls_playlist *playlist, size_t index,
                                        double *start_time)
{
    if (playlist == NULL || start_time == NULL) {
        return OT_HLS_ERR_ARGUMENT;
    }
    if (playlist->kind != OT_HLS_KIND_MEDIA) {
        return OT_HLS_ERR_NOT_MEDIA;
    }
    if (index >= playlist->segment_count) {
        return OT_HLS_ERR_OUT_OF_RANGE;
    }
    *start_time = playlist->segments[index].start_time;
    return OT_HLS_OK;
}

ot_hls_status ot_hls_segment_at_time(const ot_hls_playlist *playlist, double time,
                                     size_t *index)
{
    size_t low;
    size_t high;

    if (playlist == NULL || index == NULL) {
        return OT_HLS_ERR_ARGUMENT;
    }
    if (playlist->kind != OT_HLS_KIND_MEDIA) {
        return OT_HLS_ERR_NOT_MEDIA;
    }
    if (!(time >= 0.0) || time >= playlist->duration) {
        return OT_HLS_ERR_OUT_OF_RANGE;
    }
    low = 0;
    high = playlist->segment_count;
    while (low < high) {
        size_t middle;
        size_t count;

        count = high - low;
        middle = low + count / 2;
        if (playlist->segments[middle].start_time <= time) {
            low = middle + 1;
        } else {
            high = middle;
        }
    }
    if (low == 0) {
        return OT_HLS_ERR_OUT_OF_RANGE;
    }
    *index = low - 1;
    return OT_HLS_OK;
}

ot_hls_status ot_hls_select_variant(const ot_hls_playlist *playlist,
                                    const ot_hls_variant_request *request,
                                    const ot_hls_variant **variant)
{
    uint64_t min_bandwidth;
    uint64_t max_bandwidth;
    size_t best;
    size_t i;

    if (playlist == NULL || variant == NULL) {
        return OT_HLS_ERR_ARGUMENT;
    }
    if (playlist->kind != OT_HLS_KIND_MASTER) {
        return OT_HLS_ERR_NOT_MASTER;
    }
    if (playlist->variant_count == 0) {
        return OT_HLS_ERR_NO_VARIANT;
    }
    if (request != NULL && request->index != OT_HLS_VARIANT_AUTO) {
        if ((size_t)request->index >= playlist->variant_count) {
            return OT_HLS_ERR_OUT_OF_RANGE;
        }
        *variant = &playlist->variants[request->index];
        return OT_HLS_OK;
    }
    min_bandwidth = request != NULL ? request->min_bandwidth : 0;
    max_bandwidth = request != NULL ? request->max_bandwidth : 0;
    best = SIZE_MAX;
    for (i = 0; i < playlist->variant_count; i++) {
        uint64_t bandwidth;

        bandwidth = playlist->variants[i].bandwidth;
        if (min_bandwidth != 0 && bandwidth < min_bandwidth) {
            continue;
        }
        if (max_bandwidth != 0 && bandwidth > max_bandwidth) {
            continue;
        }
        if (best == SIZE_MAX || bandwidth > playlist->variants[best].bandwidth) {
            best = i;
        }
    }
    if (best == SIZE_MAX) {
        return OT_HLS_ERR_NO_VARIANT;
    }
    *variant = &playlist->variants[best];
    return OT_HLS_OK;
}

ot_hls_status ot_hls_master_media_url(const ot_hls_playlist *playlist,
                                      const ot_hls_variant_request *request,
                                      const char **url)
{
    const ot_hls_variant *variant;
    ot_hls_status status;

    if (playlist == NULL || url == NULL) {
        return OT_HLS_ERR_ARGUMENT;
    }
    status = ot_hls_select_variant(playlist, request, &variant);
    if (status != OT_HLS_OK) {
        return status;
    }
    *url = variant->uri;
    return OT_HLS_OK;
}
