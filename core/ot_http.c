#if defined(__APPLE__)
#ifndef _DARWIN_C_SOURCE
#define _DARWIN_C_SOURCE 1
#endif
#else
#ifndef _POSIX_C_SOURCE
#define _POSIX_C_SOURCE 200809L
#endif
#endif

#include "ot_http.h"

#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <poll.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/types.h>
#include <unistd.h>
#ifdef __APPLE__
#include <mach/mach_time.h>
#else
#include <time.h>
#endif

#include <openssl/err.h>
#include <openssl/ssl.h>
#include <openssl/x509.h>
#include <openssl/x509_vfy.h>

#define OT_HTTP_MAX_REQUEST_HEAD_BYTES (32u * 1024u)
#define OT_HTTP_MAX_RESPONSE_HEADERS 128u
#define OT_HTTP_MAX_INTERIM_RESPONSES 4u
#define OT_HTTP_MAX_CHUNK_LINE 1024u
#define OT_HTTP_MAX_TRAILER_LINE 2048u
#define OT_HTTP_MAX_TRAILER_BYTES 8192u
#define OT_HTTP_MAX_TRAILER_LINES 32u
#define OT_HTTP_READ_CHUNK 4096u
#define OT_HTTP_WRITE_CHUNK 16384u
#define OT_HTTP_DEFAULT_CONNECT_TIMEOUT_MS 10000
#define OT_HTTP_DEFAULT_TLS_TIMEOUT_MS 10000
#define OT_HTTP_DEFAULT_IO_TIMEOUT_MS 15000
#define OT_HTTP_DEFAULT_OVERALL_TIMEOUT_MS 60000
#define OT_HTTP_DEFAULT_USER_AGENT "chistocloud"
#define OT_HTTP_MAX_USER_AGENT 256u

typedef struct {
    char message[256];
} ot_http_err;

static void err_init(ot_http_err *error)
{
    if (error != NULL) {
        error->message[0] = '\0';
    }
}

static void err_set(ot_http_err *error, const char *format, ...)
{
    va_list arguments;

    if (error == NULL) {
        return;
    }
    va_start(arguments, format);
    (void)vsnprintf(error->message, sizeof(error->message), format, arguments);
    va_end(arguments);
    error->message[sizeof(error->message) - 1u] = '\0';
}

static const char *err_default_message(ot_http_status status)
{
    switch (status) {
    case OT_HTTP_ERR_ARGUMENT:
        return "invalid HTTP request";
    case OT_HTTP_ERR_URL:
        return "invalid URL";
    case OT_HTTP_ERR_SCHEME:
        return "only HTTPS is allowed";
    case OT_HTTP_ERR_DNS:
        return "host lookup failed";
    case OT_HTTP_ERR_CONNECT:
        return "connection failed";
    case OT_HTTP_ERR_CONNECT_TIMEOUT:
        return "connect timed out";
    case OT_HTTP_ERR_TLS:
        return "TLS handshake failed";
    case OT_HTTP_ERR_CERTIFICATE:
        return "certificate verification failed";
    case OT_HTTP_ERR_TLS_TIMEOUT:
        return "TLS handshake timed out";
    case OT_HTTP_ERR_IO_TIMEOUT:
        return "read or write timed out";
    case OT_HTTP_ERR_TIMEOUT:
        return "request timed out";
    case OT_HTTP_ERR_IO:
        return "connection I/O failed";
    case OT_HTTP_ERR_CA_FILE:
        return "trust bundle could not be loaded";
    case OT_HTTP_ERR_PROTOCOL:
        return "invalid HTTP response";
    case OT_HTTP_ERR_HEADERS:
        return "invalid or oversized HTTP headers";
    case OT_HTTP_ERR_BODY:
        return "invalid response body";
    case OT_HTTP_ERR_TOO_LARGE:
        return "response body exceeds the caller limit";
    case OT_HTTP_ERR_REDIRECT:
        return "invalid redirect";
    case OT_HTTP_ERR_REDIRECT_LIMIT:
        return "too many redirects";
    case OT_HTTP_ERR_REDIRECT_SCHEME:
        return "redirect to a non-https URL is not allowed";
    case OT_HTTP_ERR_MEMORY:
        return "out of memory";
    case OT_HTTP_ERR_UNSUPPORTED:
        return "unsupported HTTP response";
    case OT_HTTP_ERR_CANCELLED:
        return "request cancelled";
    case OT_HTTP_OK:
        return "";
    default:
        return "HTTP request failed";
    }
}

static size_t bounded_strlen(const char *text, size_t maximum)
{
    size_t length = 0;

    while (length < maximum && text[length] != '\0') {
        length++;
    }
    return length;
}

static unsigned char ascii_lower(unsigned char value)
{
    if (value >= (unsigned char)'A' && value <= (unsigned char)'Z') {
        return (unsigned char)(value + ((unsigned char)'a' - (unsigned char)'A'));
    }
    return value;
}

static int ascii_case_equal_n(const char *left, const char *right, size_t length)
{
    size_t index;

    for (index = 0; index < length; index++) {
        if (ascii_lower((unsigned char)left[index]) != ascii_lower((unsigned char)right[index])) {
            return 0;
        }
    }
    return 1;
}

static int is_token_char(unsigned char value)
{
    if ((value >= (unsigned char)'A' && value <= (unsigned char)'Z') ||
        (value >= (unsigned char)'a' && value <= (unsigned char)'z') ||
        (value >= (unsigned char)'0' && value <= (unsigned char)'9')) {
        return 1;
    }
    switch (value) {
    case '!':
    case '#':
    case '$':
    case '%':
    case '&':
    case '\'':
    case '*':
    case '+':
    case '-':
    case '.':
    case '^':
    case '_':
    case '`':
    case '|':
    case '~':
        return 1;
    default:
        return 0;
    }
}

static int is_field_value_char(unsigned char value)
{
    return value == (unsigned char)'\t' || (value >= 0x20u && value != 0x7Fu);
}

static ot_http_status parse_header_line(const char *line, size_t length,
                                        const char **name, size_t *name_length,
                                        const char **value, size_t *value_length)
{
    size_t colon = 0;
    size_t value_start;
    size_t value_end;
    size_t index;

    if (line == NULL || name == NULL || name_length == NULL ||
        value == NULL || value_length == NULL) {
        return OT_HTTP_ERR_ARGUMENT;
    }
    *name = NULL;
    *name_length = 0;
    *value = NULL;
    *value_length = 0;
    if (length == 0 || line[0] == ' ' || line[0] == '\t') {
        return OT_HTTP_ERR_HEADERS;
    }
    while (colon < length && line[colon] != ':') {
        if (!is_token_char((unsigned char)line[colon])) {
            return OT_HTTP_ERR_HEADERS;
        }
        colon++;
    }
    if (colon == 0 || colon == length) {
        return OT_HTTP_ERR_HEADERS;
    }
    value_start = colon + 1u;
    while (value_start < length && (line[value_start] == ' ' || line[value_start] == '\t')) {
        value_start++;
    }
    value_end = length;
    while (value_end > value_start &&
           (line[value_end - 1u] == ' ' || line[value_end - 1u] == '\t')) {
        value_end--;
    }
    for (index = value_start; index < value_end; index++) {
        if (!is_field_value_char((unsigned char)line[index])) {
            return OT_HTTP_ERR_HEADERS;
        }
    }
    *name = line;
    *name_length = colon;
    *value = line + value_start;
    *value_length = value_end - value_start;
    return OT_HTTP_OK;
}

static int request_header_is(const char *name, size_t length, const char *literal)
{
    size_t literal_length = strlen(literal);

    return literal_length == length && ascii_case_equal_n(name, literal, length);
}

static int header_name_equals(const char *name, const char *literal)
{
    size_t name_length = strlen(name);
    size_t literal_length = strlen(literal);

    return name_length == literal_length && ascii_case_equal_n(name, literal, name_length);
}

static ot_http_status copy_target(const char *url, size_t start, size_t end, int prefix_slash,
                                  ot_http_url *out)
{
    size_t target_length = end - start;
    size_t index;
    size_t offset = 0;

    if (prefix_slash) {
        if (target_length + 1u > OT_HTTP_MAX_TARGET_LENGTH) {
            return OT_HTTP_ERR_URL;
        }
        out->target[0] = '/';
        offset = 1u;
    } else {
        if (target_length == 0 || target_length > OT_HTTP_MAX_TARGET_LENGTH) {
            return OT_HTTP_ERR_URL;
        }
    }
    for (index = 0; index < target_length; index++) {
        unsigned char value = (unsigned char)url[start + index];

        if (value <= 0x20u || value >= 0x7Fu) {
            return OT_HTTP_ERR_URL;
        }
        out->target[offset + index] = (char)value;
    }
    out->target[offset + target_length] = '\0';
    return OT_HTTP_OK;
}

ot_http_status ot_http_parse_url(const char *url, int allow_plain_http, ot_http_url *out)
{
    size_t length;
    size_t scheme_length = 0;
    size_t authority_start;
    size_t authority_end;
    size_t authority_index;
    size_t port_start = 0;
    size_t port_end = 0;
    size_t fragment;
    size_t target_end;
    size_t index;
    int has_port = 0;
    int secure;
    unsigned long port;
    struct in6_addr address6;

    if (url == NULL || out == NULL) {
        return OT_HTTP_ERR_ARGUMENT;
    }
    memset(out, 0, sizeof(*out));
    length = bounded_strlen(url, OT_HTTP_MAX_URL_LENGTH + 1u);
    if (length == 0 || length > OT_HTTP_MAX_URL_LENGTH) {
        return OT_HTTP_ERR_URL;
    }
    while (scheme_length < length && url[scheme_length] != ':') {
        unsigned char value = (unsigned char)url[scheme_length];

        if (scheme_length == 0) {
            if (!((value >= (unsigned char)'A' && value <= (unsigned char)'Z') ||
                  (value >= (unsigned char)'a' && value <= (unsigned char)'z'))) {
                return OT_HTTP_ERR_URL;
            }
        } else if (!((value >= (unsigned char)'A' && value <= (unsigned char)'Z') ||
                     (value >= (unsigned char)'a' && value <= (unsigned char)'z') ||
                     (value >= (unsigned char)'0' && value <= (unsigned char)'9') ||
                     value == (unsigned char)'+' || value == (unsigned char)'-' ||
                     value == (unsigned char)'.')) {
            return OT_HTTP_ERR_URL;
        }
        scheme_length++;
    }
    if (scheme_length == 0 || scheme_length >= length || url[scheme_length] != ':') {
        return OT_HTTP_ERR_URL;
    }
    if (scheme_length + 3u > length || url[scheme_length + 1u] != '/' ||
        url[scheme_length + 2u] != '/') {
        return OT_HTTP_ERR_URL;
    }
    if (scheme_length == 5 && ascii_case_equal_n(url, "https", 5)) {
        secure = 1;
    } else if (scheme_length == 4 && ascii_case_equal_n(url, "http", 4)) {
        secure = 0;
        if (!allow_plain_http) {
            return OT_HTTP_ERR_SCHEME;
        }
    } else {
        return OT_HTTP_ERR_SCHEME;
    }
    authority_start = scheme_length + 3u;
    authority_end = authority_start;
    while (authority_end < length && url[authority_end] != '/' &&
           url[authority_end] != '?' && url[authority_end] != '#') {
        authority_end++;
    }
    if (authority_end == authority_start) {
        return OT_HTTP_ERR_URL;
    }
    for (authority_index = authority_start; authority_index < authority_end; authority_index++) {
        unsigned char value = (unsigned char)url[authority_index];

        if (value == (unsigned char)'@' || value <= 0x20u || value >= 0x7Fu) {
            return OT_HTTP_ERR_URL;
        }
    }
    if (url[authority_start] == '[') {
        size_t close = authority_start + 1u;
        size_t host_length;

        while (close < authority_end && url[close] != ']') {
            close++;
        }
        if (close == authority_end) {
            return OT_HTTP_ERR_URL;
        }
        host_length = close - (authority_start + 1u);
        if (host_length == 0 || host_length > OT_HTTP_MAX_HOST_LENGTH) {
            return OT_HTTP_ERR_URL;
        }
        for (index = 0; index < host_length; index++) {
            out->host[index] = (char)ascii_lower((unsigned char)url[authority_start + 1u + index]);
        }
        out->host[host_length] = '\0';
        if (inet_pton(AF_INET6, out->host, &address6) != 1) {
            return OT_HTTP_ERR_URL;
        }
        if (close + 1u < authority_end) {
            if (url[close + 1u] != ':') {
                return OT_HTTP_ERR_URL;
            }
            has_port = 1;
            port_start = close + 2u;
            port_end = authority_end;
        }
    } else {
        size_t colon = authority_start;
        size_t host_length;

        while (colon < authority_end && url[colon] != ':') {
            colon++;
        }
        host_length = colon - authority_start;
        if (host_length == 0 || host_length > OT_HTTP_MAX_HOST_LENGTH) {
            return OT_HTTP_ERR_URL;
        }
        for (index = 0; index < host_length; index++) {
            unsigned char value = (unsigned char)url[authority_start + index];

            if ((value >= (unsigned char)'A' && value <= (unsigned char)'Z') ||
                (value >= (unsigned char)'a' && value <= (unsigned char)'z') ||
                (value >= (unsigned char)'0' && value <= (unsigned char)'9') ||
                value == (unsigned char)'-' || value == (unsigned char)'.' ||
                value == (unsigned char)'_') {
                out->host[index] = (char)ascii_lower(value);
            } else {
                return OT_HTTP_ERR_URL;
            }
        }
        out->host[host_length] = '\0';
        if (colon < authority_end) {
            has_port = 1;
            port_start = colon + 1u;
            port_end = authority_end;
        }
    }
    port = secure ? 443ul : 80ul;
    if (has_port) {
        size_t digits = port_end - port_start;
        unsigned long value = 0;

        if (digits == 0 || digits > 5u) {
            return OT_HTTP_ERR_URL;
        }
        for (index = port_start; index < port_end; index++) {
            unsigned char digit = (unsigned char)url[index];

            if (digit < (unsigned char)'0' || digit > (unsigned char)'9') {
                return OT_HTTP_ERR_URL;
            }
            value = value * 10ul + (unsigned long)(digit - (unsigned char)'0');
            if (value > 65535ul) {
                return OT_HTTP_ERR_URL;
            }
        }
        if (value == 0) {
            return OT_HTTP_ERR_URL;
        }
        port = value;
    }
    out->port = (uint16_t)port;
    out->secure = secure;
    fragment = authority_end;
    while (fragment < length && url[fragment] != '#') {
        fragment++;
    }
    target_end = fragment;
    if (target_end == authority_end) {
        out->target[0] = '/';
        out->target[1] = '\0';
    } else if (url[authority_end] == '?') {
        ot_http_status target_status = copy_target(url, authority_end, target_end, 1, out);

        if (target_status != OT_HTTP_OK) {
            return target_status;
        }
    } else if (url[authority_end] == '/') {
        ot_http_status target_status = copy_target(url, authority_end, target_end, 0, out);

        if (target_status != OT_HTTP_OK) {
            return target_status;
        }
    } else {
        return OT_HTTP_ERR_URL;
    }
    return OT_HTTP_OK;
}

static void remove_last_segment(char *output, size_t *length)
{
    while (*length > 0 && output[*length - 1u] != '/') {
        (*length)--;
    }
    if (*length > 0) {
        (*length)--;
    }
    output[*length] = '\0';
}

static ot_http_status remove_dot_segments(const char *path, char *output, size_t output_size)
{
    char *input;
    size_t length;
    size_t output_length = 0;

    if (path == NULL || output == NULL || output_size == 0) {
        return OT_HTTP_ERR_ARGUMENT;
    }
    output[0] = '\0';
    length = strlen(path);
    if (length == 0 || path[0] != '/') {
        return OT_HTTP_ERR_URL;
    }
    if (length + 1u > output_size) {
        return OT_HTTP_ERR_URL;
    }
    input = (char *)malloc(length + 1u);
    if (input == NULL) {
        return OT_HTTP_ERR_MEMORY;
    }
    memcpy(input, path, length + 1u);
    while (input[0] != '\0') {
        size_t input_length = strlen(input);

        if (input_length >= 3u && strncmp(input, "../", 3u) == 0) {
            memmove(input, input + 3u, input_length - 3u + 1u);
        } else if (input_length >= 2u && strncmp(input, "./", 2u) == 0) {
            memmove(input, input + 2u, input_length - 2u + 1u);
        } else if (input_length >= 3u && strncmp(input, "/./", 3u) == 0) {
            memmove(input, input + 2u, input_length - 2u + 1u);
        } else if (input_length == 2u && input[0] == '/' && input[1] == '.') {
            input[1] = '\0';
        } else if (input_length >= 4u && strncmp(input, "/../", 4u) == 0) {
            remove_last_segment(output, &output_length);
            memmove(input, input + 3u, input_length - 3u + 1u);
        } else if (input_length == 3u && strncmp(input, "/..", 3u) == 0) {
            remove_last_segment(output, &output_length);
            input[1] = '\0';
        } else if ((input_length == 1u && input[0] == '.') ||
                   (input_length == 2u && input[0] == '.' && input[1] == '.')) {
            input[0] = '\0';
        } else {
            size_t segment_length = 0;

            if (input[0] == '/') {
                segment_length = 1u;
            }
            while (input[segment_length] != '\0' && input[segment_length] != '/') {
                segment_length++;
            }
            if (segment_length == 0 || output_length + segment_length + 1u > output_size) {
                free(input);
                return OT_HTTP_ERR_URL;
            }
            memcpy(output + output_length, input, segment_length);
            output_length += segment_length;
            output[output_length] = '\0';
            memmove(input, input + segment_length, input_length - segment_length + 1u);
        }
    }
    free(input);
    if (output_length == 0) {
        if (output_size < 2u) {
            return OT_HTTP_ERR_URL;
        }
        output[0] = '/';
        output[1] = '\0';
    }
    return OT_HTTP_OK;
}

static ot_http_status build_url(const ot_http_url *url, char *out, size_t out_size)
{
    char host[OT_HTTP_MAX_HOST_LENGTH + 3u];
    int written;
    unsigned port = (unsigned)url->port;
    int default_port = (url->secure && port == 443u) || (!url->secure && port == 80u);

    if (out == NULL || out_size == 0) {
        return OT_HTTP_ERR_ARGUMENT;
    }
    if (strchr(url->host, ':') != NULL) {
        written = snprintf(host, sizeof(host), "[%s]", url->host);
    } else {
        written = snprintf(host, sizeof(host), "%s", url->host);
    }
    if (written < 0 || (size_t)written >= sizeof(host)) {
        return OT_HTTP_ERR_URL;
    }
    if (default_port) {
        written = snprintf(out, out_size, "%s://%s%s", url->secure ? "https" : "http",
                           host, url->target);
    } else {
        written = snprintf(out, out_size, "%s://%s:%u%s", url->secure ? "https" : "http",
                           host, port, url->target);
    }
    if (written < 0 || (size_t)written >= out_size) {
        return OT_HTTP_ERR_URL;
    }
    return OT_HTTP_OK;
}

static int reference_scheme_length(const char *reference, size_t length, size_t *scheme_length)
{
    size_t index;

    if (length == 0) {
        return 0;
    }
    if (!((reference[0] >= 'A' && reference[0] <= 'Z') ||
          (reference[0] >= 'a' && reference[0] <= 'z'))) {
        return 0;
    }
    for (index = 1; index < length; index++) {
        unsigned char value = (unsigned char)reference[index];

        if (value == (unsigned char)':') {
            *scheme_length = index;
            return 1;
        }
        if (!((value >= (unsigned char)'A' && value <= (unsigned char)'Z') ||
              (value >= (unsigned char)'a' && value <= (unsigned char)'z') ||
              (value >= (unsigned char)'0' && value <= (unsigned char)'9') ||
              value == (unsigned char)'+' || value == (unsigned char)'-' ||
              value == (unsigned char)'.')) {
            return 0;
        }
    }
    return 0;
}

ot_http_status ot_http_resolve_location(const char *base_url, const char *location,
                                        char *out, size_t out_size)
{
    ot_http_url base;
    ot_http_url parsed;
    ot_http_status status;
    char reference[OT_HTTP_MAX_URL_LENGTH + 1u];
    char candidate[OT_HTTP_MAX_URL_LENGTH + 1u];
    char path_buffer[OT_HTTP_MAX_TARGET_LENGTH + 1u];
    char clean_path[OT_HTTP_MAX_TARGET_LENGTH + 1u];
    size_t location_length;
    size_t reference_length;
    size_t scheme_length = 0;
    size_t index;
    size_t base_path_length;
    size_t base_directory_length;
    size_t reference_path_length;
    size_t reference_query_length;
    const char *reference_query;
    size_t clean_length;

    if (base_url == NULL || location == NULL || out == NULL || out_size == 0) {
        return OT_HTTP_ERR_ARGUMENT;
    }
    out[0] = '\0';
    location_length = bounded_strlen(location, OT_HTTP_MAX_URL_LENGTH + 1u);
    if (location_length == 0) {
        return OT_HTTP_ERR_ARGUMENT;
    }
    if (location_length > OT_HTTP_MAX_URL_LENGTH) {
        return OT_HTTP_ERR_URL;
    }
    for (index = 0; index < location_length; index++) {
        unsigned char value = (unsigned char)location[index];

        if (value <= 0x20u || value >= 0x7Fu) {
            return OT_HTTP_ERR_URL;
        }
    }
    status = ot_http_parse_url(base_url, 1, &base);
    if (status != OT_HTTP_OK) {
        return status;
    }
    reference_length = 0;
    while (reference_length < location_length && location[reference_length] != '#') {
        reference_length++;
    }
    if (reference_length == 0) {
        return build_url(&base, out, out_size);
    }
    memcpy(reference, location, reference_length);
    reference[reference_length] = '\0';
    if (reference_scheme_length(reference, reference_length, &scheme_length)) {
        if (!((scheme_length == 5 && ascii_case_equal_n(reference, "https", 5)) ||
              (scheme_length == 4 && ascii_case_equal_n(reference, "http", 4)))) {
            return OT_HTTP_ERR_SCHEME;
        }
        status = ot_http_parse_url(reference, 1, &parsed);
        if (status != OT_HTTP_OK) {
            return status;
        }
        return build_url(&parsed, out, out_size);
    }
    if (reference_length >= 2u && reference[0] == '/' && reference[1] == '/') {
        int written = snprintf(candidate, sizeof(candidate), "%s:%s",
                               base.secure ? "https" : "http", reference);
        if (written < 0 || (size_t)written >= sizeof(candidate)) {
            return OT_HTTP_ERR_URL;
        }
        status = ot_http_parse_url(candidate, 1, &parsed);
        if (status != OT_HTTP_OK) {
            return status;
        }
        return build_url(&parsed, out, out_size);
    }
    base_path_length = 0;
    while (base.target[base_path_length] != '\0' && base.target[base_path_length] != '?') {
        base_path_length++;
    }
    if (reference[0] == '?') {
        if (base_path_length + reference_length > OT_HTTP_MAX_TARGET_LENGTH) {
            return OT_HTTP_ERR_URL;
        }
        memcpy(path_buffer, base.target, base_path_length);
        memcpy(path_buffer + base_path_length, reference, reference_length);
        path_buffer[base_path_length + reference_length] = '\0';
        parsed = base;
        memcpy(parsed.target, path_buffer, base_path_length + reference_length + 1u);
        return build_url(&parsed, out, out_size);
    }
    reference_query = memchr(reference, '?', reference_length);
    if (reference_query != NULL) {
        reference_path_length = (size_t)(reference_query - reference);
        reference_query_length = reference_length - reference_path_length;
    } else {
        reference_path_length = reference_length;
        reference_query_length = 0;
    }
    if (reference[0] == '/') {
        if (reference_path_length > OT_HTTP_MAX_TARGET_LENGTH) {
            return OT_HTTP_ERR_URL;
        }
        memcpy(path_buffer, reference, reference_path_length);
        path_buffer[reference_path_length] = '\0';
    } else {
        base_directory_length = 0;
        for (index = 0; index < base_path_length; index++) {
            if (base.target[index] == '/') {
                base_directory_length = index + 1u;
            }
        }
        if (base_directory_length == 0) {
            base_directory_length = 1u;
        }
        if (base_directory_length + reference_path_length > OT_HTTP_MAX_TARGET_LENGTH) {
            return OT_HTTP_ERR_URL;
        }
        memcpy(path_buffer, base.target, base_directory_length);
        memcpy(path_buffer + base_directory_length, reference, reference_path_length);
        path_buffer[base_directory_length + reference_path_length] = '\0';
    }
    status = remove_dot_segments(path_buffer, clean_path, sizeof(clean_path));
    if (status != OT_HTTP_OK) {
        return status;
    }
    clean_length = strlen(clean_path);
    if (clean_length + reference_query_length > OT_HTTP_MAX_TARGET_LENGTH) {
        return OT_HTTP_ERR_URL;
    }
    memcpy(path_buffer, clean_path, clean_length);
    if (reference_query_length > 0) {
        memcpy(path_buffer + clean_length, reference_query, reference_query_length);
    }
    path_buffer[clean_length + reference_query_length] = '\0';
    parsed = base;
    memcpy(parsed.target, path_buffer, clean_length + reference_query_length + 1u);
    return build_url(&parsed, out, out_size);
}

ot_http_status ot_http_parse_status_line(const char *line, size_t length, int *status,
                                         char *version, size_t version_size)
{
    size_t index;
    int code;

    if (line == NULL || status == NULL) {
        return OT_HTTP_ERR_ARGUMENT;
    }
    *status = 0;
    if (version != NULL && version_size > 0) {
        version[0] = '\0';
    }
    if (length < 12u) {
        return OT_HTTP_ERR_PROTOCOL;
    }
    for (index = 0; index < 7u; index++) {
        if (line[index] != "HTTP/1."[index]) {
            return OT_HTTP_ERR_PROTOCOL;
        }
    }
    if (line[7] != '1' && line[7] != '0') {
        return OT_HTTP_ERR_PROTOCOL;
    }
    if (line[8] != ' ') {
        return OT_HTTP_ERR_PROTOCOL;
    }
    for (index = 9u; index < 12u; index++) {
        if (line[index] < '0' || line[index] > '9') {
            return OT_HTTP_ERR_PROTOCOL;
        }
    }
    code = (int)(line[9] - '0') * 100 + (int)(line[10] - '0') * 10 + (int)(line[11] - '0');
    if (code < 100 || code > 599) {
        return OT_HTTP_ERR_PROTOCOL;
    }
    if (length > 12u) {
        if (line[12] != ' ') {
            return OT_HTTP_ERR_PROTOCOL;
        }
        for (index = 13u; index < length; index++) {
            unsigned char value = (unsigned char)line[index];

            if (!is_field_value_char(value)) {
                return OT_HTTP_ERR_PROTOCOL;
            }
        }
    }
    if (version != NULL) {
        if (version_size < 9u) {
            return OT_HTTP_ERR_ARGUMENT;
        }
        memcpy(version, line, 8u);
        version[8] = '\0';
    }
    *status = code;
    return OT_HTTP_OK;
}

ot_http_status ot_http_parse_chunk_size(const char *line, size_t length, uint64_t *size)
{
    size_t index = 0;
    size_t digits = 0;
    uint64_t value = 0;

    if (line == NULL || size == NULL) {
        return OT_HTTP_ERR_ARGUMENT;
    }
    *size = 0;
    if (length == 0) {
        return OT_HTTP_ERR_BODY;
    }
    while (index < length) {
        unsigned char character = (unsigned char)line[index];
        uint64_t digit;

        if (character >= (unsigned char)'0' && character <= (unsigned char)'9') {
            digit = (uint64_t)(character - (unsigned char)'0');
        } else if (character >= (unsigned char)'a' && character <= (unsigned char)'f') {
            digit = (uint64_t)(character - (unsigned char)'a') + 10u;
        } else if (character >= (unsigned char)'A' && character <= (unsigned char)'F') {
            digit = (uint64_t)(character - (unsigned char)'A') + 10u;
        } else {
            break;
        }
        if (value > (UINT64_MAX - digit) / 16u) {
            return OT_HTTP_ERR_BODY;
        }
        value = value * 16u + digit;
        digits++;
        index++;
    }
    if (digits == 0) {
        return OT_HTTP_ERR_BODY;
    }
    if (index < length) {
        if (line[index] != ';') {
            return OT_HTTP_ERR_BODY;
        }
        for (; index < length; index++) {
            unsigned char character = (unsigned char)line[index];

            if (character != (unsigned char)'\t' && (character < 0x20u || character == 0x7Fu)) {
                return OT_HTTP_ERR_BODY;
            }
        }
    }
    *size = value;
    return OT_HTTP_OK;
}

static uint64_t http_now_ms(void)
{
#ifdef __APPLE__
    mach_timebase_info_data_t timebase;
    uint64_t ticks;

    if (mach_timebase_info(&timebase) != KERN_SUCCESS || timebase.denom == 0) {
        return 0;
    }
    ticks = mach_absolute_time();
    return (ticks / timebase.denom) * timebase.numer / 1000000u;
#else
    struct timespec now;

    if (clock_gettime(CLOCK_MONOTONIC, &now) != 0) {
        return 0;
    }
    return (uint64_t)now.tv_sec * 1000u + (uint64_t)now.tv_nsec / 1000000u;
#endif
}

static uint64_t deadline_new(int timeout_ms)
{
    uint64_t now = http_now_ms();
    uint64_t added = (uint64_t)timeout_ms;
    uint64_t deadline = now + added;

    if (deadline < now) {
        return UINT64_MAX;
    }
    return deadline;
}

typedef struct {
    SSL_CTX *ctx;
    SSL_SESSION *session;
    uint64_t overall_deadline;
    int connect_timeout_ms;
    int tls_timeout_ms;
    int io_timeout_ms;
    int (*is_cancelled)(void *context);
    void *cancel_context;
    ot_http_err *error;
} ot_http_call;

typedef struct {
    ot_http_call *call;
    int fd;
    SSL *ssl;
    const ot_http_request *request;
    int framed_body;
} ot_http_io;

static int is_cancelled(const ot_http_call *call)
{
    if (call->is_cancelled == NULL) {
        return 0;
    }
    if (call->is_cancelled(call->cancel_context)) {
        err_set(call->error, "request cancelled");
        return 1;
    }
    return 0;
}

static ot_http_status wait_fd(const ot_http_call *call, int fd, short events,
                              uint64_t phase_deadline, int phase_timeout)
{
    for (;;) {
        struct pollfd descriptor;
        uint64_t now;
        uint64_t effective;
        uint64_t wait;
        int timeout;
        int result;

        if (is_cancelled(call)) {
            return OT_HTTP_ERR_CANCELLED;
        }
        now = http_now_ms();
        effective = phase_deadline < call->overall_deadline ?
                    phase_deadline : call->overall_deadline;
        if (now >= effective) {
            if (call->overall_deadline <= phase_deadline) {
                err_set(call->error, "request timed out");
                return OT_HTTP_ERR_TIMEOUT;
            }
            err_set(call->error, "%s", err_default_message((ot_http_status)phase_timeout));
            return (ot_http_status)phase_timeout;
        }
        wait = effective - now;
        timeout = wait > 100u ? 100 : (int)wait;
        if (timeout <= 0) {
            timeout = 1;
        }
        descriptor.fd = fd;
        descriptor.events = events;
        descriptor.revents = 0;
        result = poll(&descriptor, (nfds_t)1, timeout);
        if (result > 0) {
            return OT_HTTP_OK;
        }
        if (result == 0) {
            continue;
        }
        if (errno == EINTR) {
            continue;
        }
        err_set(call->error, "poll failed: %s", strerror(errno));
        return OT_HTTP_ERR_IO;
    }
}

static void ssl_error_text(char *out, size_t out_size, const char *prefix)
{
    unsigned long code = ERR_get_error();
    char detail[256];
    size_t prefix_length;
    size_t length;

    if (out == NULL || out_size == 0) {
        ERR_clear_error();
        return;
    }
    prefix_length = strlen(prefix);
    if (prefix_length >= out_size) {
        prefix_length = out_size - 1u;
    }
    memcpy(out, prefix, prefix_length);
    length = prefix_length;
    out[length] = '\0';
    if (code != 0) {
        size_t detail_length;

        ERR_error_string_n(code, detail, sizeof(detail));
        detail_length = strlen(detail);
        if (length + 2u < out_size) {
            size_t room;

            out[length] = ':';
            out[length + 1u] = ' ';
            length += 2u;
            room = out_size - length - 1u;
            if (detail_length > room) {
                detail_length = room;
            }
            memcpy(out + length, detail, detail_length);
            length += detail_length;
            out[length] = '\0';
        }
    }
    out[out_size - 1u] = '\0';
    ERR_clear_error();
}

static ot_http_status make_context(ot_http_call *call, const ot_http_request *request,
                                   SSL_CTX **out_context)
{
    SSL_CTX *context;
    char message[256];

    if (request->ca_file == NULL || request->ca_file[0] == '\0') {
        err_set(call->error, "trust bundle path is empty");
        return OT_HTTP_ERR_CA_FILE;
    }
    if (OPENSSL_init_ssl(OPENSSL_INIT_NO_LOAD_CONFIG, NULL) != 1) {
        ssl_error_text(message, sizeof(message), "OpenSSL initialization failed");
        err_set(call->error, "%s", message);
        return OT_HTTP_ERR_TLS;
    }
    context = SSL_CTX_new(TLS_client_method());
    if (context == NULL) {
        ssl_error_text(message, sizeof(message), "cannot create TLS context");
        err_set(call->error, "%s", message);
        return OT_HTTP_ERR_MEMORY;
    }
    if (SSL_CTX_set_min_proto_version(context, TLS1_2_VERSION) != 1) {
        ssl_error_text(message, sizeof(message), "cannot require TLS 1.2");
        err_set(call->error, "%s", message);
        SSL_CTX_free(context);
        return OT_HTTP_ERR_TLS;
    }
    (void)SSL_CTX_set_options(context, SSL_OP_NO_COMPRESSION);
#ifdef SSL_OP_IGNORE_UNEXPECTED_EOF
    /* connection-close bodies end at a TCP close; the HTTP framing still rejects a short body */
    (void)SSL_CTX_set_options(context, SSL_OP_IGNORE_UNEXPECTED_EOF);
#endif
    SSL_CTX_set_verify(context, SSL_VERIFY_PEER, NULL);
    if (SSL_CTX_load_verify_locations(context, request->ca_file, NULL) != 1) {
        ssl_error_text(message, sizeof(message), "cannot load trust bundle");
        err_set(call->error, "%s (%s)", message, request->ca_file);
        SSL_CTX_free(context);
        return OT_HTTP_ERR_CA_FILE;
    }
    *out_context = context;
    return OT_HTTP_OK;
}

static ot_http_connector route_connect;
static void *route_context;

void ot_http_set_connector(ot_http_connector connector, void *context)
{
    route_context = context;
    route_connect = connector;
}

static ot_http_status connect_tcp(ot_http_call *call, const ot_http_url *url, int *out_fd)
{
    struct addrinfo hints;
    struct addrinfo *addresses = NULL;
    const struct addrinfo *address;
    char service[8];
    int result;
    int last_error = 0;
    ot_http_status last_status = OT_HTTP_ERR_CONNECT;
    uint64_t phase_deadline;

    if (out_fd == NULL) {
        return OT_HTTP_ERR_ARGUMENT;
    }
    *out_fd = -1;
    memset(&hints, 0, sizeof(hints));
    hints.ai_family = AF_UNSPEC;
    hints.ai_socktype = SOCK_STREAM;
    hints.ai_protocol = IPPROTO_TCP;
    result = snprintf(service, sizeof(service), "%u", (unsigned)url->port);
    if (result < 0 || (size_t)result >= sizeof(service)) {
        return OT_HTTP_ERR_ARGUMENT;
    }
    if (is_cancelled(call)) {
        return OT_HTTP_ERR_CANCELLED;
    }
    if (route_connect) {
        uint64_t now = http_now_ms();
        if (now >= call->overall_deadline) return OT_HTTP_ERR_TIMEOUT;
        uint64_t left = call->overall_deadline - now;
        int timeout = left < (uint64_t)call->connect_timeout_ms ? (int)left : call->connect_timeout_ms;
        ot_http_status status = route_connect(route_context, url->host, url->port, timeout, out_fd);
        if (status != OT_HTTP_OK) {
            err_set(call->error, "tunnel connection to %s failed", url->host);
            return status;
        }
        if (*out_fd >= 0) return OT_HTTP_OK;
    }
    result = getaddrinfo(url->host, service, &hints, &addresses);
    if (result != 0) {
        err_set(call->error, "cannot resolve %s: %s", url->host, gai_strerror(result));
        return OT_HTTP_ERR_DNS;
    }
    phase_deadline = deadline_new(call->connect_timeout_ms);
    for (address = addresses; address != NULL; address = address->ai_next) {
        int fd;
        int flags;
        int connected;
        int socket_error;
        socklen_t socket_error_length;
        ot_http_status wait_status;

        if (is_cancelled(call)) {
            last_status = OT_HTTP_ERR_CANCELLED;
            break;
        }
        fd = socket(address->ai_family, address->ai_socktype, address->ai_protocol);
        if (fd < 0) {
            last_error = errno;
            continue;
        }
#ifdef SO_NOSIGPIPE
        {
            int one = 1;

            /* ios has no MSG_NOSIGNAL, a write to a closed peer would kill the process */
            if (setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, (socklen_t)sizeof(one)) != 0) {
                last_error = errno;
                close(fd);
                continue;
            }
        }
#endif
        flags = fcntl(fd, F_GETFL, 0);
        if (flags < 0 || fcntl(fd, F_SETFL, flags | O_NONBLOCK) < 0) {
            last_error = errno;
            close(fd);
            continue;
        }
        connected = connect(fd, address->ai_addr, address->ai_addrlen);
        if (connected != 0) {
            if (errno != EINPROGRESS && errno != EINTR) {
                last_error = errno;
                close(fd);
                continue;
            }
            wait_status = wait_fd(call, fd, (short)POLLOUT, phase_deadline,
                                  OT_HTTP_ERR_CONNECT_TIMEOUT);
            if (wait_status != OT_HTTP_OK) {
                close(fd);
                last_status = wait_status;
                break;
            }
            socket_error = 0;
            socket_error_length = (socklen_t)sizeof(socket_error);
            if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &socket_error, &socket_error_length) != 0) {
                socket_error = errno;
            }
            if (socket_error != 0) {
                last_error = socket_error;
                close(fd);
                continue;
            }
        }
        *out_fd = fd;
        freeaddrinfo(addresses);
        return OT_HTTP_OK;
    }
    freeaddrinfo(addresses);
    if (last_status != OT_HTTP_ERR_CONNECT) {
        return last_status;
    }
    err_set(call->error, "connect to %s:%u failed: %s", url->host, (unsigned)url->port,
            last_error != 0 ? strerror(last_error) : "no usable address");
    return OT_HTTP_ERR_CONNECT;
}

static ot_http_status tls_connect(ot_http_call *call, int fd, const ot_http_url *url,
                                  SSL **out_ssl)
{
    SSL *ssl;
    X509_VERIFY_PARAM *param;
    struct in_addr address4;
    struct in6_addr address6;
    int is_ip;
    uint64_t phase_deadline;

    *out_ssl = NULL;
    ssl = SSL_new(call->ctx);
    if (ssl == NULL) {
        err_set(call->error, "cannot allocate a TLS connection");
        return OT_HTTP_ERR_MEMORY;
    }
    if (SSL_set_fd(ssl, fd) != 1) {
        char message[256];

        ssl_error_text(message, sizeof(message), "cannot attach TLS to the socket");
        err_set(call->error, "%s", message);
        SSL_free(ssl);
        return OT_HTTP_ERR_TLS;
    }
    is_ip = inet_pton(AF_INET, url->host, &address4) == 1 ||
            inet_pton(AF_INET6, url->host, &address6) == 1;
    if (is_ip) {
        param = SSL_get0_param(ssl);
        if (param == NULL || X509_VERIFY_PARAM_set1_ip_asc(param, url->host) != 1) {
            err_set(call->error, "cannot verify the server IP address");
            SSL_free(ssl);
            return OT_HTTP_ERR_TLS;
        }
    } else {
        if (SSL_set_tlsext_host_name(ssl, url->host) != 1) {
            err_set(call->error, "cannot set the TLS server name");
            SSL_free(ssl);
            return OT_HTTP_ERR_TLS;
        }
        if (SSL_set1_host(ssl, url->host) != 1) {
            err_set(call->error, "cannot verify the TLS server name");
            SSL_free(ssl);
            return OT_HTTP_ERR_TLS;
        }
    }
    if (call->session != NULL) {
        if (SSL_set_session(ssl, call->session) != 1) ERR_clear_error();
    }
    phase_deadline = deadline_new(call->tls_timeout_ms);
    for (;;) {
        int result;
        int ssl_error;

        if (is_cancelled(call)) {
            SSL_free(ssl);
            return OT_HTTP_ERR_CANCELLED;
        }
        ERR_clear_error();
        result = SSL_connect(ssl);
        if (result == 1) {
            break;
        }
        ssl_error = SSL_get_error(ssl, result);
        if (ssl_error == SSL_ERROR_WANT_READ || ssl_error == SSL_ERROR_WANT_WRITE) {
            ot_http_status wait_status = wait_fd(call, fd,
                                                 (short)(ssl_error == SSL_ERROR_WANT_READ ?
                                                         POLLIN : POLLOUT),
                                                 phase_deadline, OT_HTTP_ERR_TLS_TIMEOUT);
            if (wait_status != OT_HTTP_OK) {
                SSL_free(ssl);
                return wait_status;
            }
            continue;
        }
        {
            long verify_result = SSL_get_verify_result(ssl);
            char message[256];

            if (verify_result != X509_V_OK) {
                err_set(call->error, "certificate verification failed: %s",
                        X509_verify_cert_error_string(verify_result));
            } else {
                ssl_error_text(message, sizeof(message), "TLS handshake failed");
                err_set(call->error, "%s (%s)", message, url->host);
            }
            ERR_clear_error();
            SSL_free(ssl);
            return verify_result != X509_V_OK ? OT_HTTP_ERR_CERTIFICATE : OT_HTTP_ERR_TLS;
        }
    }
    if (SSL_get_verify_result(ssl) != X509_V_OK) {
        long verify_result = SSL_get_verify_result(ssl);

        err_set(call->error, "certificate verification failed: %s",
                X509_verify_cert_error_string(verify_result));
        SSL_free(ssl);
        return OT_HTTP_ERR_CERTIFICATE;
    }
    {
        X509 *peer = SSL_get1_peer_certificate(ssl);

        if (peer == NULL) {
            err_set(call->error, "server presented no certificate");
            SSL_free(ssl);
            return OT_HTTP_ERR_CERTIFICATE;
        }
        X509_free(peer);
    }
    *out_ssl = ssl;
    return OT_HTTP_OK;
}

static ot_http_status ssl_read_some(ot_http_io *io, uint8_t *buffer, size_t capacity,
                                    size_t *out_length)
{
    uint64_t phase_deadline;

    if (io == NULL || buffer == NULL || out_length == NULL || capacity == 0) {
        return OT_HTTP_ERR_ARGUMENT;
    }
    *out_length = 0;
    if (capacity > 0x7FFFFFFFu) {
        capacity = 0x7FFFFFFFu;
    }
    phase_deadline = deadline_new(io->call->io_timeout_ms);
    if (io->ssl == NULL) {
        for (;;) {
            ssize_t result;

            if (is_cancelled(io->call)) {
                return OT_HTTP_ERR_CANCELLED;
            }
            errno = 0;
            result = recv(io->fd, buffer, capacity, 0);
            if (result > 0) {
                *out_length = (size_t)result;
                return OT_HTTP_OK;
            }
            if (result == 0) {
                return OT_HTTP_OK;
            }
            if (errno == EINTR) {
                continue;
            }
            if (errno == EAGAIN || errno == EWOULDBLOCK) {
                ot_http_status wait_status = wait_fd(io->call, io->fd, (short)POLLIN,
                                                     phase_deadline, OT_HTTP_ERR_IO_TIMEOUT);
                if (wait_status != OT_HTTP_OK) {
                    return wait_status;
                }
                continue;
            }
            err_set(io->call->error, "socket read failed: %s", strerror(errno));
            return OT_HTTP_ERR_IO;
        }
    }
    for (;;) {
        int result;
        int ssl_error;

        if (is_cancelled(io->call)) {
            return OT_HTTP_ERR_CANCELLED;
        }
        errno = 0;
        ERR_clear_error();
        result = SSL_read(io->ssl, buffer, (int)capacity);
        if (result > 0) {
            *out_length = (size_t)result;
            return OT_HTTP_OK;
        }
        ssl_error = SSL_get_error(io->ssl, result);
        if (ssl_error == SSL_ERROR_WANT_READ || ssl_error == SSL_ERROR_WANT_WRITE) {
            ot_http_status wait_status = wait_fd(io->call, io->fd,
                                                 (short)(ssl_error == SSL_ERROR_WANT_READ ?
                                                         POLLIN : POLLOUT),
                                                 phase_deadline, OT_HTTP_ERR_IO_TIMEOUT);
            if (wait_status != OT_HTTP_OK) {
                return wait_status;
            }
            continue;
        }
        if (ssl_error == SSL_ERROR_ZERO_RETURN) {
            return OT_HTTP_OK;
        }
        if (ssl_error == SSL_ERROR_SYSCALL) {
            if (errno == EINTR) {
                continue;
            }
            if (errno == EAGAIN || errno == EWOULDBLOCK) {
                ot_http_status wait_status = wait_fd(io->call, io->fd, (short)POLLIN,
                                                     phase_deadline, OT_HTTP_ERR_IO_TIMEOUT);
                if (wait_status != OT_HTTP_OK) {
                    return wait_status;
                }
                continue;
            }
            if (result == 0 && errno == 0) {
                return OT_HTTP_OK;
            }
            err_set(io->call->error, "TLS read failed: %s", strerror(errno));
            return OT_HTTP_ERR_IO;
        }
#ifdef SSL_R_UNEXPECTED_EOF_WHILE_READING
        if (ssl_error == SSL_ERROR_SSL &&
            ERR_GET_REASON(ERR_peek_error()) == SSL_R_UNEXPECTED_EOF_WHILE_READING) {
            ERR_clear_error();
            return OT_HTTP_OK;
        }
#endif
        {
            char message[256];

            ssl_error_text(message, sizeof(message), "TLS read failed");
            err_set(io->call->error, "%s", message);
        }
        return OT_HTTP_ERR_IO;
    }
}

static ot_http_status ssl_write_some(ot_http_io *io, const uint8_t *buffer, size_t length,
                                     size_t *out_written)
{
    uint64_t phase_deadline;

    if (io == NULL || buffer == NULL || out_written == NULL) {
        return OT_HTTP_ERR_ARGUMENT;
    }
    *out_written = 0;
    if (length == 0) {
        return OT_HTTP_OK;
    }
    if (length > 0x7FFFFFFFu) {
        length = 0x7FFFFFFFu;
    }
    phase_deadline = deadline_new(io->call->io_timeout_ms);
    if (io->ssl == NULL) {
        for (;;) {
            ssize_t result;

            if (is_cancelled(io->call)) {
                return OT_HTTP_ERR_CANCELLED;
            }
            errno = 0;
#ifdef MSG_NOSIGNAL
            result = send(io->fd, buffer, length, MSG_NOSIGNAL);
#else
            result = send(io->fd, buffer, length, 0);
#endif
            if (result > 0) {
                *out_written = (size_t)result;
                return OT_HTTP_OK;
            }
            if (result == 0) {
                err_set(io->call->error, "socket write made no progress");
                return OT_HTTP_ERR_IO;
            }
            if (errno == EINTR) {
                continue;
            }
            if (errno == EAGAIN || errno == EWOULDBLOCK) {
                ot_http_status wait_status = wait_fd(io->call, io->fd, (short)POLLOUT,
                                                     phase_deadline, OT_HTTP_ERR_IO_TIMEOUT);
                if (wait_status != OT_HTTP_OK) {
                    return wait_status;
                }
                continue;
            }
            err_set(io->call->error, "socket write failed: %s", strerror(errno));
            return OT_HTTP_ERR_IO;
        }
    }
    for (;;) {
        int result;
        int ssl_error;

        if (is_cancelled(io->call)) {
            return OT_HTTP_ERR_CANCELLED;
        }
        errno = 0;
        ERR_clear_error();
        result = SSL_write(io->ssl, buffer, (int)length);
        if (result > 0) {
            *out_written = (size_t)result;
            return OT_HTTP_OK;
        }
        ssl_error = SSL_get_error(io->ssl, result);
        if (ssl_error == SSL_ERROR_WANT_READ || ssl_error == SSL_ERROR_WANT_WRITE) {
            ot_http_status wait_status = wait_fd(io->call, io->fd,
                                                 (short)(ssl_error == SSL_ERROR_WANT_READ ?
                                                         POLLIN : POLLOUT),
                                                 phase_deadline, OT_HTTP_ERR_IO_TIMEOUT);
            if (wait_status != OT_HTTP_OK) {
                return wait_status;
            }
            continue;
        }
        if (ssl_error == SSL_ERROR_ZERO_RETURN) {
            err_set(io->call->error, "TLS connection closed while writing");
            return OT_HTTP_ERR_IO;
        }
        if (ssl_error == SSL_ERROR_SYSCALL) {
            if (errno == EINTR) {
                continue;
            }
            if (errno == EAGAIN || errno == EWOULDBLOCK) {
                ot_http_status wait_status = wait_fd(io->call, io->fd, (short)POLLOUT,
                                                     phase_deadline, OT_HTTP_ERR_IO_TIMEOUT);
                if (wait_status != OT_HTTP_OK) {
                    return wait_status;
                }
                continue;
            }
            err_set(io->call->error, "TLS write failed: %s", strerror(errno));
            return OT_HTTP_ERR_IO;
        }
        {
            char message[256];

            ssl_error_text(message, sizeof(message), "TLS write failed");
            err_set(io->call->error, "%s", message);
        }
        return OT_HTTP_ERR_IO;
    }
}

static ot_http_status ssl_write_all(ot_http_io *io, const void *data, size_t length)
{
    const uint8_t *bytes = (const uint8_t *)data;
    size_t offset = 0;

    while (offset < length) {
        size_t chunk = length - offset;
        size_t written = 0;
        ot_http_status status;

        if (chunk > OT_HTTP_WRITE_CHUNK) {
            chunk = OT_HTTP_WRITE_CHUNK;
        }
        status = ssl_write_some(io, bytes + offset, chunk, &written);
        if (status != OT_HTTP_OK) {
            return status;
        }
        if (written == 0) {
            err_set(io->call->error, "TLS write made no progress");
            return OT_HTTP_ERR_IO;
        }
        offset += written;
    }
    return OT_HTTP_OK;
}

typedef struct {
    ot_http_io *io;
    const uint8_t *prefix;
    size_t prefix_length;
    size_t prefix_position;
    uint8_t buffer[OT_HTTP_READ_CHUNK];
    size_t buffer_position;
    size_t buffer_length;
    int eof;
} ot_http_reader;

static void reader_init(ot_http_reader *reader, ot_http_io *io,
                        const uint8_t *prefix, size_t prefix_length)
{
    memset(reader, 0, sizeof(*reader));
    reader->io = io;
    reader->prefix = prefix;
    reader->prefix_length = prefix_length;
}

static ot_http_status reader_get_byte(ot_http_reader *reader, uint8_t *out)
{
    if (reader->prefix_position < reader->prefix_length) {
        *out = reader->prefix[reader->prefix_position];
        reader->prefix_position++;
        return OT_HTTP_OK;
    }
    if (reader->buffer_position < reader->buffer_length) {
        *out = reader->buffer[reader->buffer_position];
        reader->buffer_position++;
        return OT_HTTP_OK;
    }
    if (!reader->eof) {
        size_t got = 0;
        ot_http_status status = ssl_read_some(reader->io, reader->buffer,
                                              sizeof(reader->buffer), &got);
        if (status != OT_HTTP_OK) {
            return status;
        }
        if (got != 0) {
            reader->buffer_position = 1u;
            reader->buffer_length = got;
            *out = reader->buffer[0];
            return OT_HTTP_OK;
        }
        reader->eof = 1;
    }
    err_set(reader->io->call->error, "connection closed while reading the response");
    return OT_HTTP_ERR_IO;
}

static ot_http_status reader_read_some(ot_http_reader *reader, uint8_t *out, size_t capacity,
                                       size_t *out_length)
{
    if (out_length == NULL) {
        return OT_HTTP_ERR_ARGUMENT;
    }
    *out_length = 0;
    if (capacity == 0) {
        return OT_HTTP_OK;
    }
    if (reader->prefix_position < reader->prefix_length) {
        size_t available = reader->prefix_length - reader->prefix_position;
        size_t take = available < capacity ? available : capacity;

        memcpy(out, reader->prefix + reader->prefix_position, take);
        reader->prefix_position += take;
        *out_length = take;
        return OT_HTTP_OK;
    }
    if (reader->buffer_position < reader->buffer_length) {
        size_t available = reader->buffer_length - reader->buffer_position;
        size_t take = available < capacity ? available : capacity;

        memcpy(out, reader->buffer + reader->buffer_position, take);
        reader->buffer_position += take;
        *out_length = take;
        return OT_HTTP_OK;
    }
    if (reader->eof) {
        return OT_HTTP_OK;
    }
    {
        ot_http_status status = ssl_read_some(reader->io, out, capacity, out_length);

        if (status != OT_HTTP_OK) {
            return status;
        }
        if (*out_length == 0) {
            reader->eof = 1;
        }
    }
    return OT_HTTP_OK;
}

static ot_http_status reader_read_exact(ot_http_reader *reader, uint8_t *out, size_t length)
{
    size_t offset = 0;

    while (offset < length) {
        size_t got = 0;
        ot_http_status status = reader_read_some(reader, out + offset, length - offset, &got);

        if (status != OT_HTTP_OK) {
            return status;
        }
        if (got == 0) {
            err_set(reader->io->call->error,
                    "connection closed before the response body was complete");
            return OT_HTTP_ERR_IO;
        }
        offset += got;
    }
    return OT_HTTP_OK;
}

static ot_http_status reader_read_line(ot_http_reader *reader, char *line, size_t capacity,
                                       size_t *out_length)
{
    size_t stored = 0;
    int pending_cr = 0;

    if (line == NULL || capacity == 0 || out_length == NULL) {
        return OT_HTTP_ERR_ARGUMENT;
    }
    *out_length = 0;
    for (;;) {
        uint8_t character = 0;
        ot_http_status status = reader_get_byte(reader, &character);

        if (status != OT_HTTP_OK) {
            return status;
        }
        if (character == (uint8_t)'\n') {
            if (!pending_cr) {
                err_set(reader->io->call->error, "response line is not CRLF terminated");
                return OT_HTTP_ERR_BODY;
            }
            break;
        }
        if (pending_cr) {
            if (stored >= capacity) {
                err_set(reader->io->call->error, "response line exceeds %lu bytes",
                        (unsigned long)capacity);
                return OT_HTTP_ERR_BODY;
            }
            line[stored] = '\r';
            stored++;
            pending_cr = 0;
        }
        if (character == (uint8_t)'\r') {
            pending_cr = 1;
            continue;
        }
        if (stored >= capacity) {
            err_set(reader->io->call->error, "response line exceeds %lu bytes",
                    (unsigned long)capacity);
            return OT_HTTP_ERR_BODY;
        }
        line[stored] = (char)character;
        stored++;
    }
    *out_length = stored;
    return OT_HTTP_OK;
}

static ot_http_status response_add_header(ot_http_response *response,
                                          const char *name, size_t name_length,
                                          const char *value, size_t value_length)
{
    char *name_copy;
    char *value_copy;
    ot_http_header *grown;

    if (response->header_count >= OT_HTTP_MAX_RESPONSE_HEADERS) {
        return OT_HTTP_ERR_HEADERS;
    }
    name_copy = (char *)malloc(name_length + 1u);
    if (name_copy == NULL) {
        return OT_HTTP_ERR_MEMORY;
    }
    value_copy = (char *)malloc(value_length + 1u);
    if (value_copy == NULL) {
        free(name_copy);
        return OT_HTTP_ERR_MEMORY;
    }
    memcpy(name_copy, name, name_length);
    name_copy[name_length] = '\0';
    memcpy(value_copy, value, value_length);
    value_copy[value_length] = '\0';
    grown = (ot_http_header *)realloc(response->headers,
                                      (response->header_count + 1u) * sizeof(*grown));
    if (grown == NULL) {
        free(name_copy);
        free(value_copy);
        return OT_HTTP_ERR_MEMORY;
    }
    response->headers = grown;
    response->headers[response->header_count].name = name_copy;
    response->headers[response->header_count].value = value_copy;
    response->header_count++;
    return OT_HTTP_OK;
}

static void response_clear_headers(ot_http_response *response)
{
    size_t index;

    for (index = 0; index < response->header_count; index++) {
        free(response->headers[index].name);
        free(response->headers[index].value);
    }
    free(response->headers);
    response->headers = NULL;
    response->header_count = 0;
}

static void response_clear(ot_http_response *response)
{
    response_clear_headers(response);
    free(response->body);
    response->body = NULL;
    response->body_length = 0;
    response->status = 0;
    response->http_version[0] = '\0';
    response->final_url[0] = '\0';
    response->redirects = 0;
}

static void response_free(ot_http_response *response)
{
    response_clear(response);
    memset(response, 0, sizeof(*response));
}

static const ot_http_header *response_find_header(const ot_http_response *response,
                                                  const char *name)
{
    size_t index;

    for (index = 0; index < response->header_count; index++) {
        if (header_name_equals(response->headers[index].name, name)) {
            return &response->headers[index];
        }
    }
    return NULL;
}

static int response_has_header(const ot_http_response *response, const char *name)
{
    return response_find_header(response, name) != NULL;
}

static const char *skip_ows(const char *start, const char *end)
{
    while (start < end && (*start == ' ' || *start == '\t')) {
        start++;
    }
    return start;
}

static const char *trim_ows_end(const char *start, const char *end)
{
    while (end > start && (end[-1] == ' ' || end[-1] == '\t')) {
        end--;
    }
    return end;
}

static ot_http_status parse_content_length(const ot_http_response *response, uint64_t *out_length)
{
    int seen = 0;
    uint64_t length = 0;
    size_t index;

    for (index = 0; index < response->header_count; index++) {
        const char *value;
        const char *end;
        const char *token;

        if (!header_name_equals(response->headers[index].name, "Content-Length")) {
            continue;
        }
        value = response->headers[index].value;
        end = value + strlen(value);
        token = value;
        for (;;) {
            const char *comma = token;
            const char *token_end;
            const char *digits;
            uint64_t number = 0;

            while (comma < end && *comma != ',') {
                comma++;
            }
            token_end = trim_ows_end(token, comma);
            digits = skip_ows(token, token_end);
            if (digits == token_end) {
                return OT_HTTP_ERR_BODY;
            }
            while (digits < token_end) {
                unsigned char character = (unsigned char)*digits;
                uint64_t digit;

                if (character < (unsigned char)'0' || character > (unsigned char)'9') {
                    return OT_HTTP_ERR_BODY;
                }
                digit = (uint64_t)(character - (unsigned char)'0');
                if (number > (UINT64_MAX - digit) / 10u) {
                    return OT_HTTP_ERR_BODY;
                }
                number = number * 10u + digit;
                digits++;
            }
            if (!seen) {
                length = number;
                seen = 1;
            } else if (length != number) {
                return OT_HTTP_ERR_BODY;
            }
            if (comma == end) {
                break;
            }
            token = comma + 1;
        }
    }
    if (!seen) {
        return OT_HTTP_ERR_BODY;
    }
    *out_length = length;
    return OT_HTTP_OK;
}

static ot_http_status parse_transfer_encoding(const ot_http_response *response, int *out_chunked)
{
    size_t index;
    int seen_header = 0;
    int chunked = 0;

    *out_chunked = 0;
    for (index = 0; index < response->header_count; index++) {
        const char *value;
        const char *end;
        const char *token;

        if (!header_name_equals(response->headers[index].name, "Transfer-Encoding")) {
            continue;
        }
        if (seen_header) {
            return OT_HTTP_ERR_UNSUPPORTED;
        }
        seen_header = 1;
        value = response->headers[index].value;
        end = value + strlen(value);
        token = value;
        {
            int tokens = 0;

            for (;;) {
                const char *comma = token;
                const char *token_end;
                const char *start;

                while (comma < end && *comma != ',') {
                    comma++;
                }
                token_end = trim_ows_end(token, comma);
                start = skip_ows(token, token_end);
                if (start == token_end) {
                    return OT_HTTP_ERR_UNSUPPORTED;
                }
                tokens++;
                if (tokens != 1 ||
                    (size_t)(token_end - start) != 7u ||
                    !ascii_case_equal_n(start, "chunked", 7u)) {
                    return OT_HTTP_ERR_UNSUPPORTED;
                }
                chunked = 1;
                if (comma == end) {
                    break;
                }
                token = comma + 1;
            }
        }
    }
    if (!seen_header) {
        return OT_HTTP_ERR_BODY;
    }
    *out_chunked = chunked;
    return OT_HTTP_OK;
}

static ot_http_status read_trailers(ot_http_reader *reader)
{
    char line[OT_HTTP_MAX_TRAILER_LINE];
    size_t total = 0;
    unsigned int lines = 0;

    for (;;) {
        size_t line_length = 0;
        ot_http_status status = reader_read_line(reader, line, sizeof(line), &line_length);

        if (status != OT_HTTP_OK) {
            return status;
        }
        total += line_length + 2u;
        if (total > OT_HTTP_MAX_TRAILER_BYTES) {
            err_set(reader->io->call->error, "response trailers exceed %lu bytes",
                    (unsigned long)OT_HTTP_MAX_TRAILER_BYTES);
            return OT_HTTP_ERR_BODY;
        }
        if (line_length == 0) {
            return OT_HTTP_OK;
        }
        lines++;
        if (lines > OT_HTTP_MAX_TRAILER_LINES) {
            err_set(reader->io->call->error, "response has too many trailer lines");
            return OT_HTTP_ERR_BODY;
        }
        {
            const char *name;
            size_t name_length;
            const char *value;
            size_t value_length;
            ot_http_status header_status = parse_header_line(line, line_length, &name,
                                                             &name_length, &value, &value_length);

            if (header_status != OT_HTTP_OK) {
                err_set(reader->io->call->error, "invalid response trailer");
                return OT_HTTP_ERR_BODY;
            }
        }
    }
}

typedef struct {
    uint8_t *data;
    size_t length;
    size_t capacity;
    size_t limit;
} ot_http_bytes;

static void bytes_init(ot_http_bytes *bytes, size_t limit)
{
    memset(bytes, 0, sizeof(*bytes));
    bytes->limit = limit;
}

static void bytes_free(ot_http_bytes *bytes)
{
    free(bytes->data);
    memset(bytes, 0, sizeof(*bytes));
}

static ot_http_status bytes_reserve(ot_http_bytes *bytes, size_t needed)
{
    uint8_t *grown;
    size_t capacity;

    if (needed > bytes->limit) {
        return OT_HTTP_ERR_TOO_LARGE;
    }
    if (needed <= bytes->capacity) {
        return OT_HTTP_OK;
    }
    capacity = bytes->capacity != 0 ? bytes->capacity : 16384u;
    while (capacity < needed) {
        if (capacity > bytes->limit / 2u) {
            capacity = bytes->limit;
            break;
        }
        capacity *= 2u;
    }
    if (capacity < needed) {
        capacity = needed;
    }
    if (capacity > bytes->limit) {
        capacity = bytes->limit;
    }
    if (capacity < needed) {
        return OT_HTTP_ERR_TOO_LARGE;
    }
    grown = (uint8_t *)realloc(bytes->data, capacity);
    if (grown == NULL) {
        return OT_HTTP_ERR_MEMORY;
    }
    bytes->data = grown;
    bytes->capacity = capacity;
    return OT_HTTP_OK;
}

static ot_http_status write_body_piece(ot_http_reader *reader, const uint8_t *data, size_t length)
{
    const ot_http_request *request = reader->io->request;
    if (request->write_body(request->write_context, data, length)) return OT_HTTP_OK;
    err_set(reader->io->call->error, "cannot write the response body");
    return OT_HTTP_ERR_IO;
}

static ot_http_status read_body_piece(ot_http_reader *reader, ot_http_bytes *bytes, size_t length)
{
    if (!reader->io->request->write_body) {
        ot_http_status status = bytes_reserve(bytes, bytes->length + length);
        if (status != OT_HTTP_OK) return status;
        return reader_read_exact(reader, bytes->data + bytes->length, length);
    }
    uint8_t buffer[OT_HTTP_READ_CHUNK];
    while (length) {
        size_t count = length < sizeof(buffer) ? length : sizeof(buffer);
        ot_http_status status = reader_read_exact(reader, buffer, count);
        if (status != OT_HTTP_OK) return status;
        status = write_body_piece(reader, buffer, count);
        if (status != OT_HTTP_OK) return status;
        length -= count;
    }
    return OT_HTTP_OK;
}

static ot_http_status read_chunked_body(ot_http_reader *reader, ot_http_response *response,
                                        size_t maximum)
{
    ot_http_bytes bytes;
    char line[OT_HTTP_MAX_CHUNK_LINE];
    ot_http_status status;

    bytes_init(&bytes, maximum);
    for (;;) {
        uint64_t chunk_size = 0;
        size_t line_length = 0;
        size_t chunk_length;
        uint8_t crlf[2];

        status = reader_read_line(reader, line, sizeof(line), &line_length);
        if (status != OT_HTTP_OK) {
            bytes_free(&bytes);
            return status;
        }
        status = ot_http_parse_chunk_size(line, line_length, &chunk_size);
        if (status != OT_HTTP_OK) {
            err_set(reader->io->call->error, "malformed chunk size");
            bytes_free(&bytes);
            return OT_HTTP_ERR_BODY;
        }
        if (chunk_size == 0) {
            break;
        }
        if (chunk_size > (uint64_t)(maximum - bytes.length)) {
            err_set(reader->io->call->error, "response body exceeds the caller limit");
            bytes_free(&bytes);
            return OT_HTTP_ERR_TOO_LARGE;
        }
        chunk_length = (size_t)chunk_size;
        status = read_body_piece(reader, &bytes, chunk_length);
        if (status != OT_HTTP_OK) {
            bytes_free(&bytes);
            return status;
        }
        bytes.length += chunk_length;
        status = reader_read_exact(reader, crlf, sizeof(crlf));
        if (status != OT_HTTP_OK) {
            bytes_free(&bytes);
            return status;
        }
        if (crlf[0] != (uint8_t)'\r' || crlf[1] != (uint8_t)'\n') {
            err_set(reader->io->call->error, "chunk data is not followed by CRLF");
            bytes_free(&bytes);
            return OT_HTTP_ERR_BODY;
        }
    }
    status = read_trailers(reader);
    if (status != OT_HTTP_OK) {
        bytes_free(&bytes);
        return status;
    }
    response->body = bytes.data;
    response->body_length = bytes.length;
    return OT_HTTP_OK;
}

static ot_http_status read_close_delimited_body(ot_http_reader *reader,
                                                ot_http_response *response, size_t maximum)
{
    ot_http_bytes bytes;
    uint8_t buffer[OT_HTTP_READ_CHUNK];
    ot_http_status status;

    bytes_init(&bytes, maximum);
    for (;;) {
        size_t got = 0;

        status = reader_read_some(reader, buffer, sizeof(buffer), &got);
        if (status != OT_HTTP_OK) {
            bytes_free(&bytes);
            return status;
        }
        if (got == 0) {
            break;
        }
        if (got > maximum - bytes.length) {
            err_set(reader->io->call->error, "response body exceeds the caller limit");
            bytes_free(&bytes);
            return OT_HTTP_ERR_TOO_LARGE;
        }
        if (reader->io->request->write_body) {
            status = write_body_piece(reader, buffer, got);
        } else {
            status = bytes_reserve(&bytes, bytes.length + got);
            if (status == OT_HTTP_OK) memcpy(bytes.data + bytes.length, buffer, got);
        }
        if (status != OT_HTTP_OK) {
            bytes_free(&bytes);
            return status;
        }
        bytes.length += got;
    }
    response->body = bytes.data;
    response->body_length = bytes.length;
    return OT_HTTP_OK;
}

static int reader_consumed(const ot_http_reader *reader)
{
    return !reader->eof &&
           reader->prefix_position == reader->prefix_length &&
           reader->buffer_position == reader->buffer_length;
}

static ot_http_status read_response_body(ot_http_io *io, const uint8_t *prefix,
                                         size_t prefix_length, ot_http_response *response,
                                         size_t maximum)
{
    ot_http_reader reader;
    ot_http_status status;
    int has_transfer_encoding;
    int has_content_length;
    int chunked = 0;
    uint64_t content_length = 0;

    if (response->status == 204 || response->status == 205 || response->status == 304) {
        return OT_HTTP_OK;
    }
    has_transfer_encoding = response_has_header(response, "Transfer-Encoding");
    has_content_length = response_has_header(response, "Content-Length");
    if (has_transfer_encoding && has_content_length) {
        err_set(io->call->error, "response has both Content-Length and Transfer-Encoding");
        return OT_HTTP_ERR_BODY;
    }
    reader_init(&reader, io, prefix, prefix_length);
    if (has_transfer_encoding) {
        status = parse_transfer_encoding(response, &chunked);
        if (status != OT_HTTP_OK) {
            err_set(io->call->error, "unsupported Transfer-Encoding");
            return OT_HTTP_ERR_UNSUPPORTED;
        }
        if (!chunked) {
            err_set(io->call->error, "unsupported Transfer-Encoding");
            return OT_HTTP_ERR_UNSUPPORTED;
        }
        status = read_chunked_body(&reader, response, maximum);
        io->framed_body = status == OT_HTTP_OK && reader_consumed(&reader);
        return status;
    }
    if (has_content_length) {
        status = parse_content_length(response, &content_length);
        if (status != OT_HTTP_OK) {
            err_set(io->call->error, "malformed Content-Length");
            return OT_HTTP_ERR_BODY;
        }
        if (content_length > (uint64_t)maximum) {
            err_set(io->call->error, "response body exceeds the caller limit");
            return OT_HTTP_ERR_TOO_LARGE;
        }
        if (content_length == 0) {
            io->framed_body = reader_consumed(&reader);
            return OT_HTTP_OK;
        }
        {
            size_t body_length = (size_t)content_length;
            if (io->request->write_body) {
                status = read_body_piece(&reader, NULL, body_length);
                if (status == OT_HTTP_OK) response->body_length = body_length;
                return status;
            }
            uint8_t *body = (uint8_t *)malloc(body_length);

            if (body == NULL) {
                err_set(io->call->error, "cannot allocate the response body");
                return OT_HTTP_ERR_MEMORY;
            }
            status = reader_read_exact(&reader, body, body_length);
            if (status != OT_HTTP_OK) {
                free(body);
                return status;
            }
            response->body = body;
            response->body_length = body_length;
        }
        io->framed_body = reader_consumed(&reader);
        return OT_HTTP_OK;
    }
    return read_close_delimited_body(&reader, response, maximum);
}

typedef enum {
    OT_HTTP_METHOD_GET,
    OT_HTTP_METHOD_POST,
    OT_HTTP_METHOD_PUT,
    OT_HTTP_METHOD_DELETE
} ot_http_method;

static const char *method_name(ot_http_method method)
{
    switch (method) {
    case OT_HTTP_METHOD_POST:
        return "POST";
    case OT_HTTP_METHOD_PUT:
        return "PUT";
    case OT_HTTP_METHOD_DELETE:
        return "DELETE";
    case OT_HTTP_METHOD_GET:
    default:
        return "GET";
    }
}

static ot_http_status parse_method(const char *method, ot_http_method *out_method)
{
    size_t length;

    if (out_method == NULL) {
        return OT_HTTP_ERR_ARGUMENT;
    }
    if (method == NULL || method[0] == '\0') {
        *out_method = OT_HTTP_METHOD_GET;
        return OT_HTTP_OK;
    }
    length = bounded_strlen(method, 16u);
    if (length == 0 || length >= 16u) {
        return OT_HTTP_ERR_ARGUMENT;
    }
    if (length == 3u && ascii_case_equal_n(method, "GET", 3u)) {
        *out_method = OT_HTTP_METHOD_GET;
    } else if (length == 4u && ascii_case_equal_n(method, "POST", 4u)) {
        *out_method = OT_HTTP_METHOD_POST;
    } else if (length == 3u && ascii_case_equal_n(method, "PUT", 3u)) {
        *out_method = OT_HTTP_METHOD_PUT;
    } else if (length == 6u && ascii_case_equal_n(method, "DELETE", 6u)) {
        *out_method = OT_HTTP_METHOD_DELETE;
    } else {
        return OT_HTTP_ERR_ARGUMENT;
    }
    return OT_HTTP_OK;
}

typedef struct {
    const char *user_agent;
    size_t user_agent_length;
    const char *accept;
    size_t accept_length;
    const char *content_type;
    size_t content_type_length;
    int has_user_agent;
    int has_content_type;
} ot_http_overrides;

typedef struct {
    ot_http_method method;
    const ot_http_url *url;
    const uint8_t *body;
    size_t body_length;
    int drop_credentials;
    int keep_alive;
    const char *const *request_headers;
    const ot_http_overrides *headers;
} ot_http_exchange;

typedef struct {
    char *data;
    size_t length;
    size_t capacity;
} ot_http_text;

static int text_append(ot_http_text *text, const char *format, ...)
{
    va_list arguments;
    size_t remaining;
    int written;

    if (text->length >= text->capacity) {
        return 0;
    }
    remaining = text->capacity - text->length;
    va_start(arguments, format);
    written = vsnprintf(text->data + text->length, remaining, format, arguments);
    va_end(arguments);
    if (written < 0 || (size_t)written >= remaining) {
        return 0;
    }
    text->length += (size_t)written;
    return 1;
}

static int request_header_skipped(const char *name, size_t length, int drop_credentials)
{
    if (request_header_is(name, length, "Host") ||
        request_header_is(name, length, "Content-Length") ||
        request_header_is(name, length, "Transfer-Encoding") ||
        request_header_is(name, length, "Connection") ||
        request_header_is(name, length, "Accept-Encoding") ||
        request_header_is(name, length, "Expect") ||
        request_header_is(name, length, "TE") ||
        request_header_is(name, length, "Upgrade") ||
        request_header_is(name, length, "Trailer") ||
        request_header_is(name, length, "Keep-Alive") ||
        request_header_is(name, length, "Proxy-Connection") ||
        request_header_is(name, length, "Proxy-Authorization") ||
        request_header_is(name, length, "User-Agent") ||
        request_header_is(name, length, "Accept") ||
        request_header_is(name, length, "Content-Type")) {
        return 1;
    }
    if (drop_credentials &&
        (request_header_is(name, length, "Authorization") ||
         request_header_is(name, length, "Cookie") ||
         request_header_is(name, length, "Cookie2"))) {
        return 1;
    }
    return 0;
}

static ot_http_status scan_request_headers(ot_http_call *call, const ot_http_request *request,
                                           ot_http_overrides *overrides)
{
    size_t index;

    memset(overrides, 0, sizeof(*overrides));
    overrides->user_agent = OT_HTTP_DEFAULT_USER_AGENT;
    overrides->user_agent_length = sizeof(OT_HTTP_DEFAULT_USER_AGENT) - 1u;
    overrides->accept = "*/*";
    overrides->accept_length = 3u;
    if (request->headers != NULL) {
        for (index = 0; index < OT_HTTP_MAX_REQUEST_HEADERS; index++) {
            const char *line = request->headers[index];
            const char *name;
            size_t name_length;
            const char *value;
            size_t value_length;
            size_t line_length;
            ot_http_status status;

            if (line == NULL) {
                break;
            }
            line_length = bounded_strlen(line, OT_HTTP_MAX_REQUEST_HEAD_BYTES + 1u);
            if (line_length > OT_HTTP_MAX_REQUEST_HEAD_BYTES) {
                err_set(call->error, "a request header is too long");
                return OT_HTTP_ERR_ARGUMENT;
            }
            status = parse_header_line(line, line_length, &name, &name_length,
                                       &value, &value_length);
            if (status != OT_HTTP_OK) {
                err_set(call->error, "a request header is malformed");
                return OT_HTTP_ERR_ARGUMENT;
            }
            if (value_length > 0) {
                if (request_header_is(name, name_length, "User-Agent")) {
                    overrides->user_agent = value;
                    overrides->user_agent_length = value_length;
                    overrides->has_user_agent = 1;
                } else if (request_header_is(name, name_length, "Accept")) {
                    overrides->accept = value;
                    overrides->accept_length = value_length;
                } else if (request_header_is(name, name_length, "Content-Type")) {
                    overrides->content_type = value;
                    overrides->content_type_length = value_length;
                    overrides->has_content_type = 1;
                }
            }
        }
        if (index == OT_HTTP_MAX_REQUEST_HEADERS && request->headers[index] != NULL) {
            err_set(call->error, "too many request headers");
            return OT_HTTP_ERR_ARGUMENT;
        }
    }
    if (request->user_agent != NULL && request->user_agent[0] != '\0' &&
        !overrides->has_user_agent) {
        size_t length = bounded_strlen(request->user_agent, OT_HTTP_MAX_USER_AGENT + 1u);
        size_t position;

        if (length == 0 || length > OT_HTTP_MAX_USER_AGENT) {
            err_set(call->error, "the user agent is too long");
            return OT_HTTP_ERR_ARGUMENT;
        }
        for (position = 0; position < length; position++) {
            if (!is_field_value_char((unsigned char)request->user_agent[position])) {
                err_set(call->error, "the user agent contains an invalid character");
                return OT_HTTP_ERR_ARGUMENT;
            }
        }
        overrides->user_agent = request->user_agent;
        overrides->user_agent_length = length;
    }
    return OT_HTTP_OK;
}

static ot_http_status append_request_headers(ot_http_io *io, const ot_http_exchange *exchange,
                                             ot_http_text *text)
{
    size_t index;

    if (exchange->request_headers == NULL) {
        return OT_HTTP_OK;
    }
    for (index = 0; index < OT_HTTP_MAX_REQUEST_HEADERS; index++) {
        const char *line = exchange->request_headers[index];
        const char *name;
        size_t name_length;
        const char *value;
        size_t value_length;
        size_t line_length;
        ot_http_status status;

        if (line == NULL) {
            break;
        }
        line_length = bounded_strlen(line, OT_HTTP_MAX_REQUEST_HEAD_BYTES + 1u);
        if (line_length > OT_HTTP_MAX_REQUEST_HEAD_BYTES) {
            err_set(io->call->error, "a request header is too long");
            return OT_HTTP_ERR_ARGUMENT;
        }
        status = parse_header_line(line, line_length, &name, &name_length,
                                   &value, &value_length);
        if (status != OT_HTTP_OK) {
            err_set(io->call->error, "a request header is malformed");
            return OT_HTTP_ERR_ARGUMENT;
        }
        if (request_header_skipped(name, name_length, exchange->drop_credentials)) {
            continue;
        }
        if (!text_append(text, "%.*s: %.*s\r\n", (int)name_length, name,
                         (int)value_length, value)) {
            err_set(io->call->error, "the request headers exceed %lu bytes",
                    (unsigned long)OT_HTTP_MAX_REQUEST_HEAD_BYTES);
            return OT_HTTP_ERR_ARGUMENT;
        }
    }
    return OT_HTTP_OK;
}

static ot_http_status send_request(ot_http_io *io, const ot_http_exchange *exchange)
{
    char host_header[OT_HTTP_MAX_HOST_LENGTH + 16u];
    char *head;
    ot_http_text text;
    int written;
    unsigned port = (unsigned)exchange->url->port;
    int default_port = (exchange->url->secure && port == 443u) ||
                       (!exchange->url->secure && port == 80u);
    ot_http_status status;

    if (strchr(exchange->url->host, ':') != NULL) {
        if (default_port) {
            written = snprintf(host_header, sizeof(host_header), "[%s]", exchange->url->host);
        } else {
            written = snprintf(host_header, sizeof(host_header), "[%s]:%u",
                               exchange->url->host, port);
        }
    } else {
        if (default_port) {
            written = snprintf(host_header, sizeof(host_header), "%s", exchange->url->host);
        } else {
            written = snprintf(host_header, sizeof(host_header), "%s:%u",
                               exchange->url->host, port);
        }
    }
    if (written < 0 || (size_t)written >= sizeof(host_header)) {
        err_set(io->call->error, "the Host header is too long");
        return OT_HTTP_ERR_ARGUMENT;
    }
    head = (char *)malloc(OT_HTTP_MAX_REQUEST_HEAD_BYTES);
    if (head == NULL) {
        err_set(io->call->error, "cannot allocate the request header");
        return OT_HTTP_ERR_MEMORY;
    }
    head[0] = '\0';
    text.data = head;
    text.length = 0;
    text.capacity = OT_HTTP_MAX_REQUEST_HEAD_BYTES;
    if (!text_append(&text, "%s %s HTTP/1.1\r\n", method_name(exchange->method),
                     exchange->url->target) ||
        !text_append(&text, "Host: %s\r\n", host_header) ||
        !text_append(&text, "User-Agent: %.*s\r\n",
                     (int)exchange->headers->user_agent_length,
                     exchange->headers->user_agent) ||
        !text_append(&text, "Accept: %.*s\r\n",
                     (int)exchange->headers->accept_length,
                     exchange->headers->accept) ||
        !text_append(&text, "Accept-Encoding: identity\r\n") ||
        !text_append(&text, "Connection: %s\r\n",
                     exchange->keep_alive ? "keep-alive" : "close")) {
        free(head);
        err_set(io->call->error, "the request headers exceed %lu bytes",
                (unsigned long)OT_HTTP_MAX_REQUEST_HEAD_BYTES);
        return OT_HTTP_ERR_ARGUMENT;
    }
    if (exchange->body_length > 0 || exchange->method == OT_HTTP_METHOD_POST ||
        exchange->method == OT_HTTP_METHOD_PUT) {
        if (!text_append(&text, "Content-Length: %lu\r\n",
                         (unsigned long)exchange->body_length)) {
            free(head);
            err_set(io->call->error, "the request headers exceed %lu bytes",
                    (unsigned long)OT_HTTP_MAX_REQUEST_HEAD_BYTES);
            return OT_HTTP_ERR_ARGUMENT;
        }
    }
    if (exchange->body_length > 0) {
        static const char default_content_type[] = "application/octet-stream";
        const char *content_type = exchange->headers->has_content_type ?
                                   exchange->headers->content_type : default_content_type;
        size_t content_type_length = exchange->headers->has_content_type ?
                                     exchange->headers->content_type_length :
                                     sizeof(default_content_type) - 1u;

        if (!text_append(&text, "Content-Type: %.*s\r\n",
                         (int)content_type_length, content_type)) {
            free(head);
            err_set(io->call->error, "the request headers exceed %lu bytes",
                    (unsigned long)OT_HTTP_MAX_REQUEST_HEAD_BYTES);
            return OT_HTTP_ERR_ARGUMENT;
        }
    } else if ((exchange->method == OT_HTTP_METHOD_POST ||
                exchange->method == OT_HTTP_METHOD_PUT) &&
               exchange->headers->has_content_type) {
        if (!text_append(&text, "Content-Type: %.*s\r\n",
                         (int)exchange->headers->content_type_length,
                         exchange->headers->content_type)) {
            free(head);
            err_set(io->call->error, "the request headers exceed %lu bytes",
                    (unsigned long)OT_HTTP_MAX_REQUEST_HEAD_BYTES);
            return OT_HTTP_ERR_ARGUMENT;
        }
    }
    status = append_request_headers(io, exchange, &text);
    if (status != OT_HTTP_OK) {
        free(head);
        return status;
    }
    if (!text_append(&text, "\r\n")) {
        free(head);
        err_set(io->call->error, "the request headers exceed %lu bytes",
                (unsigned long)OT_HTTP_MAX_REQUEST_HEAD_BYTES);
        return OT_HTTP_ERR_ARGUMENT;
    }
    status = ssl_write_all(io, text.data, text.length);
    if (status != OT_HTTP_OK) {
        free(head);
        return status;
    }
    if (exchange->body_length > 0) {
        status = ssl_write_all(io, exchange->body, exchange->body_length);
        if (status != OT_HTTP_OK) {
            free(head);
            return status;
        }
    }
    free(head);
    return OT_HTTP_OK;
}

typedef struct {
    int fd;
    SSL *ssl;
    uint8_t *head;
    size_t read_length;
    size_t head_end;
} ot_http_hop;

static void hop_init(ot_http_hop *hop)
{
    memset(hop, 0, sizeof(*hop));
    hop->fd = -1;
}

static void hop_close(ot_http_hop *hop)
{
    if (hop->ssl != NULL) {
        SSL_free(hop->ssl);
        hop->ssl = NULL;
    }
    if (hop->fd >= 0) {
        close(hop->fd);
        hop->fd = -1;
    }
    free(hop->head);
    hop->head = NULL;
    hop->read_length = 0;
    hop->head_end = 0;
}

/* One verified origin per owning HTTP worker/client, no global socket pool. */
#define OT_HTTP_REUSE_IDLE_MS 12000u
#define OT_HTTP_REUSE_CONTEXT_MS 300000u

struct ot_http_reuse {
    SSL_CTX *ctx;
    SSL_SESSION *session;
    SSL *ssl;
    int fd;
    char host[OT_HTTP_MAX_HOST_LENGTH + 1u];
    uint16_t port;
    char *ca_file;
    uint64_t created;
    uint64_t idle_since;
};

ot_http_reuse *ot_http_reuse_create(void)
{
    ot_http_reuse *reuse = (ot_http_reuse *)calloc(1, sizeof(*reuse));
    if (reuse != NULL) reuse->fd = -1;
    return reuse;
}

void ot_http_reuse_close_idle(ot_http_reuse *reuse)
{
    if (reuse == NULL) return;
    if (reuse->ssl != NULL) SSL_free(reuse->ssl);
    if (reuse->fd >= 0) close(reuse->fd);
    reuse->ssl = NULL;
    reuse->fd = -1;
    reuse->idle_since = 0;
}

int ot_http_reuse_has_idle(const ot_http_reuse *reuse)
{
    return reuse != NULL && reuse->ssl != NULL && reuse->fd >= 0;
}

static void reuse_reset(ot_http_reuse *reuse)
{
    ot_http_reuse_close_idle(reuse);
    if (reuse->session != NULL) SSL_SESSION_free(reuse->session);
    if (reuse->ctx != NULL) SSL_CTX_free(reuse->ctx);
    free(reuse->ca_file);
    reuse->session = NULL;
    reuse->ctx = NULL;
    reuse->ca_file = NULL;
    reuse->host[0] = '\0';
    reuse->created = 0;
}

void ot_http_reuse_free(ot_http_reuse *reuse)
{
    if (reuse == NULL) return;
    reuse_reset(reuse);
    free(reuse);
}

static ot_http_status reuse_prepare(ot_http_reuse *reuse, ot_http_call *call,
                                    const ot_http_request *request, const ot_http_url *url)
{
    uint64_t now = http_now_ms();
    ot_http_status status;

    if (reuse->ctx != NULL && reuse->ca_file != NULL &&
        strcmp(reuse->host, url->host) == 0 && reuse->port == url->port &&
        strcmp(reuse->ca_file, request->ca_file) == 0 &&
        now >= reuse->created && now - reuse->created < OT_HTTP_REUSE_CONTEXT_MS) {
        return OT_HTTP_OK;
    }
    reuse_reset(reuse);
    reuse->ca_file = strdup(request->ca_file);
    if (reuse->ca_file == NULL) return OT_HTTP_ERR_MEMORY;
    status = make_context(call, request, &reuse->ctx);
    if (status != OT_HTTP_OK) {
        reuse_reset(reuse);
        return status;
    }
    SSL_CTX_set_session_cache_mode(reuse->ctx, SSL_SESS_CACHE_CLIENT |
                                            SSL_SESS_CACHE_NO_INTERNAL_STORE);
    memcpy(reuse->host, url->host, strlen(url->host) + 1u);
    reuse->port = url->port;
    reuse->created = now;
    return OT_HTTP_OK;
}

static int reuse_take(ot_http_reuse *reuse, ot_http_hop *hop)
{
    struct pollfd descriptor;
    uint64_t now = http_now_ms();

    if (!ot_http_reuse_has_idle(reuse)) return 0;
    descriptor.fd = reuse->fd;
    descriptor.events = POLLIN;
    descriptor.revents = 0;
    /* Do not use a socket with an expired idle interval, EOF, or pending bytes. */
    if (now < reuse->idle_since || now - reuse->idle_since >= OT_HTTP_REUSE_IDLE_MS ||
        SSL_pending(reuse->ssl) != 0 || SSL_get_shutdown(reuse->ssl) != 0 ||
        poll(&descriptor, 1, 0) != 0) {
        ot_http_reuse_close_idle(reuse);
        return 0;
    }
    hop->fd = reuse->fd;
    hop->ssl = reuse->ssl;
    reuse->fd = -1;
    reuse->ssl = NULL;
    return 1;
}

static void reuse_remember_session(ot_http_reuse *reuse, SSL *ssl)
{
    SSL_SESSION *session = SSL_get_session(ssl);
    SSL_SESSION *copy;
    if (session == NULL || !SSL_SESSION_is_resumable(session)) return;
    /* Independent copy: freeing an ungracefully closed SSL must not invalidate it. */
    copy = SSL_SESSION_dup(session);
    if (copy == NULL) return;
    if (reuse->session != NULL) SSL_SESSION_free(reuse->session);
    reuse->session = copy;
}

static int response_can_reuse(const ot_http_response *response)
{
    size_t i;
    if (strcmp(response->http_version, "HTTP/1.1") != 0) return 0;
    for (i = 0; i < response->header_count; i++) {
        const char *p;
        if (!header_name_equals(response->headers[i].name, "Connection")) continue;
        p = response->headers[i].value;
        while (*p != '\0') {
            const char *end = strchr(p, ',');
            const char *finish;
            if (end == NULL) end = p + strlen(p);
            finish = trim_ows_end(p, end);
            p = skip_ows(p, finish);
            if ((size_t)(finish - p) == 5u && ascii_case_equal_n(p, "close", 5u)) return 0;
            if (*end == '\0') break;
            p = end + 1;
        }
    }
    return 1;
}

static void reuse_store(ot_http_reuse *reuse, ot_http_hop *hop)
{
    ot_http_reuse_close_idle(reuse);
    reuse->fd = hop->fd;
    reuse->ssl = hop->ssl;
    reuse->idle_since = http_now_ms();
    hop->fd = -1;
    hop->ssl = NULL;
}

static int find_head_end(const uint8_t *buffer, size_t length, size_t *out_end)
{
    size_t index;

    for (index = 0; index + 3u < length; index++) {
        if (buffer[index] == (uint8_t)'\r' && buffer[index + 1u] == (uint8_t)'\n' &&
            buffer[index + 2u] == (uint8_t)'\r' && buffer[index + 3u] == (uint8_t)'\n') {
            *out_end = index + 4u;
            return 1;
        }
    }
    return 0;
}

static int find_crlf(const uint8_t *buffer, size_t start, size_t length, size_t *out_end)
{
    size_t index;

    for (index = start; index + 1u < length; index++) {
        if (buffer[index] == (uint8_t)'\r' && buffer[index + 1u] == (uint8_t)'\n') {
            *out_end = index;
            return 1;
        }
    }
    return 0;
}

static ot_http_status parse_response_head(const uint8_t *buffer, size_t length,
                                          ot_http_response *response)
{
    size_t position = 0;
    int first = 1;
    int ended = 0;

    while (position < length) {
        size_t line_end = 0;
        ot_http_status status;

        if (!find_crlf(buffer, position, length, &line_end)) {
            return OT_HTTP_ERR_PROTOCOL;
        }
        if (line_end == position) {
            if (first) {
                return OT_HTTP_ERR_PROTOCOL;
            }
            ended = 1;
            break;
        }
        if (first) {
            status = ot_http_parse_status_line((const char *)(buffer + position),
                                               line_end - position, &response->status,
                                               response->http_version,
                                               sizeof(response->http_version));
            if (status != OT_HTTP_OK) {
                return status;
            }
            first = 0;
        } else {
            const char *name;
            size_t name_length;
            const char *value;
            size_t value_length;

            status = parse_header_line((const char *)(buffer + position), line_end - position,
                                       &name, &name_length, &value, &value_length);
            if (status != OT_HTTP_OK) {
                return OT_HTTP_ERR_HEADERS;
            }
            status = response_add_header(response, name, name_length, value, value_length);
            if (status != OT_HTTP_OK) {
                return status;
            }
        }
        position = line_end + 2u;
    }
    if (first || !ended) {
        return OT_HTTP_ERR_PROTOCOL;
    }
    return OT_HTTP_OK;
}

static ot_http_status hop_open(ot_http_hop *hop, ot_http_call *call, const ot_http_url *url)
{
    ot_http_status status = connect_tcp(call, url, &hop->fd);

    if (status != OT_HTTP_OK) {
        return status;
    }
    if (!url->secure) {
        return OT_HTTP_OK;
    }
    status = tls_connect(call, hop->fd, url, &hop->ssl);
    if (status != OT_HTTP_OK) {
        close(hop->fd);
        hop->fd = -1;
        return status;
    }
    return OT_HTTP_OK;
}

static ot_http_status hop_read_head(ot_http_hop *hop, ot_http_io *io, size_t *out_head_end)
{
    for (;;) {
        if (find_head_end(hop->head, hop->read_length, out_head_end)) {
            return OT_HTTP_OK;
        }
        if (hop->read_length == OT_HTTP_MAX_HEAD_BYTES) {
            err_set(io->call->error, "response headers exceed %lu bytes",
                    (unsigned long)OT_HTTP_MAX_HEAD_BYTES);
            return OT_HTTP_ERR_HEADERS;
        }
        {
            size_t got = 0;
            ot_http_status status = ssl_read_some(io, hop->head + hop->read_length,
                                                  OT_HTTP_MAX_HEAD_BYTES - hop->read_length, &got);

            if (status != OT_HTTP_OK) {
                return status;
            }
            if (got == 0) {
                err_set(io->call->error, "connection closed before a complete HTTP response header");
                return OT_HTTP_ERR_PROTOCOL;
            }
            hop->read_length += got;
        }
    }
}

static ot_http_status hop_exchange(ot_http_hop *hop, ot_http_call *call,
                                   const ot_http_exchange *exchange, ot_http_response *response)
{
    ot_http_io io;
    ot_http_status status;
    unsigned int interim = 0;

    memset(&io, 0, sizeof(io));
    io.call = call;
    io.fd = hop->fd;
    io.ssl = hop->ssl;
    status = send_request(&io, exchange);
    if (status != OT_HTTP_OK) {
        return status;
    }
    hop->head = (uint8_t *)malloc(OT_HTTP_MAX_HEAD_BYTES);
    if (hop->head == NULL) {
        err_set(call->error, "cannot allocate the response header buffer");
        return OT_HTTP_ERR_MEMORY;
    }
    hop->read_length = 0;
    for (;;) {
        size_t head_end = 0;

        status = hop_read_head(hop, &io, &head_end);
        if (status != OT_HTTP_OK) {
            return status;
        }
        status = parse_response_head(hop->head, head_end, response);
        if (status != OT_HTTP_OK) {
            return status;
        }
        if (response->status >= 100 && response->status < 200) {
            size_t leftover;

            if (response->status == 101) {
                err_set(call->error, "unexpected protocol upgrade");
                return OT_HTTP_ERR_PROTOCOL;
            }
            interim++;
            if (interim > OT_HTTP_MAX_INTERIM_RESPONSES) {
                err_set(call->error, "too many interim responses");
                return OT_HTTP_ERR_PROTOCOL;
            }
            response_clear_headers(response);
            leftover = hop->read_length - head_end;
            if (leftover > 0) {
                memmove(hop->head, hop->head + head_end, leftover);
            }
            hop->read_length = leftover;
            continue;
        }
        hop->head_end = head_end;
        return OT_HTTP_OK;
    }
}

ot_http_status ot_http_perform(const ot_http_request *request, ot_http_response *response,
                               char *error, size_t error_size)
{
    ot_http_err local_error;
    ot_http_call call;
    ot_http_overrides overrides;
    ot_http_exchange exchange;
    ot_http_url current_url;
    SSL_CTX *context = NULL;
    ot_http_reuse *reuse = NULL;
    char current_text[OT_HTTP_MAX_URL_LENGTH + 1u];
    char resolved_text[OT_HTTP_MAX_URL_LENGTH + 1u];
    ot_http_method method;
    unsigned int redirects = 0;
    ot_http_status status = OT_HTTP_OK;
    int overall_timeout;

    err_init(&local_error);
    memset(&call, 0, sizeof(call));
    call.error = &local_error;
    if (error != NULL && error_size > 0) {
        error[0] = '\0';
    }
    if (response == NULL) {
        err_set(&local_error, "the response is missing");
        return OT_HTTP_ERR_ARGUMENT;
    }
    response_free(response);
    if (request == NULL) {
        err_set(&local_error, "the request is missing");
        status = OT_HTTP_ERR_ARGUMENT;
        goto finish;
    }
    if (request->url == NULL || request->ca_file == NULL) {
        err_set(&local_error, "the request needs a URL and a trust bundle");
        status = OT_HTTP_ERR_ARGUMENT;
        goto finish;
    }
    if (request->connect_timeout_ms < 0 || request->tls_timeout_ms < 0 ||
        request->io_timeout_ms < 0 || request->overall_timeout_ms < 0) {
        err_set(&local_error, "request timeouts must not be negative");
        status = OT_HTTP_ERR_ARGUMENT;
        goto finish;
    }
    overall_timeout = request->overall_timeout_ms > 0 ?
                      request->overall_timeout_ms : OT_HTTP_DEFAULT_OVERALL_TIMEOUT_MS;
    call.overall_deadline = deadline_new(overall_timeout);
    call.connect_timeout_ms = request->connect_timeout_ms > 0 ?
                              request->connect_timeout_ms : OT_HTTP_DEFAULT_CONNECT_TIMEOUT_MS;
    call.tls_timeout_ms = request->tls_timeout_ms > 0 ?
                          request->tls_timeout_ms : OT_HTTP_DEFAULT_TLS_TIMEOUT_MS;
    call.io_timeout_ms = request->io_timeout_ms > 0 ?
                         request->io_timeout_ms : OT_HTTP_DEFAULT_IO_TIMEOUT_MS;
    call.is_cancelled = request->is_cancelled;
    call.cancel_context = request->cancel_context;
    status = parse_method(request->method, &method);
    if (status != OT_HTTP_OK) {
        err_set(&local_error, "unsupported HTTP method");
        goto finish;
    }
    status = ot_http_parse_url(request->url, request->allow_plain_http, &current_url);
    if (status != OT_HTTP_OK) {
        err_set(&local_error, status == OT_HTTP_ERR_SCHEME ?
                "only HTTPS is allowed" : "the URL is invalid");
        goto finish;
    }
    status = build_url(&current_url, current_text, sizeof(current_text));
    if (status != OT_HTTP_OK) {
        err_set(&local_error, "the URL is too long");
        goto finish;
    }
    if (request->body_length > 0 && request->body == NULL) {
        err_set(&local_error, "the request body is missing");
        status = OT_HTTP_ERR_ARGUMENT;
        goto finish;
    }
    status = scan_request_headers(&call, request, &overrides);
    if (status != OT_HTTP_OK) {
        goto finish;
    }
    if (is_cancelled(&call)) {
        status = OT_HTTP_ERR_CANCELLED;
        goto finish;
    }
    if (request->reuse != NULL && current_url.secure && method == OT_HTTP_METHOD_GET &&
        request->body_length == 0 && request->write_body == NULL && route_connect == NULL &&
        !request->allow_plain_http) {
        reuse = request->reuse;
        status = reuse_prepare(reuse, &call, request, &current_url);
        if (status != OT_HTTP_OK) goto finish;
        call.ctx = reuse->ctx;
    } else {
        status = make_context(&call, request, &context);
        if (status != OT_HTTP_OK) goto finish;
        call.ctx = context;
    }
    memset(&exchange, 0, sizeof(exchange));
    exchange.method = method;
    exchange.body = request->body;
    exchange.body_length = request->body_length;
    exchange.request_headers = request->headers;
    exchange.headers = &overrides;
    for (;;) {
        ot_http_hop hop;
        size_t prefix_length;
        const uint8_t *prefix;

        int reused_socket = 0;
        int framed_body = 0;
        exchange.url = &current_url;
        exchange.keep_alive = reuse != NULL && redirects == 0;
        hop_init(&hop);
        if (is_cancelled(&call)) {
            status = OT_HTTP_ERR_CANCELLED;
            break;
        }
        if (exchange.keep_alive) reused_socket = reuse_take(reuse, &hop);
        if (!reused_socket) {
            call.session = exchange.keep_alive ? reuse->session : NULL;
            status = hop_open(&hop, &call, &current_url);
            call.session = NULL;
            if (status != OT_HTTP_OK) {
                hop_close(&hop);
                break;
            }
        }
        status = hop_exchange(&hop, &call, &exchange, response);
        /* A stale idle socket can fail between poll and I/O. Retry a read once,
           on the original overall deadline, before accepting any response. */
        if (reused_socket && (status == OT_HTTP_ERR_IO ||
            status == OT_HTTP_ERR_PROTOCOL || status == OT_HTTP_ERR_IO_TIMEOUT) &&
            !is_cancelled(&call) && http_now_ms() < call.overall_deadline) {
            hop_close(&hop);
            response_clear(response);
            err_init(&local_error);
            call.session = reuse->session;
            status = hop_open(&hop, &call, &current_url);
            call.session = NULL;
            if (status == OT_HTTP_OK) status = hop_exchange(&hop, &call, &exchange, response);
        }
        if (status != OT_HTTP_OK) {
            hop_close(&hop);
            break;
        }
        if (response->status == 301 || response->status == 302 ||
            response->status == 303 || response->status == 307 ||
            response->status == 308) {
            const ot_http_header *location = response_find_header(response, "Location");

            if (request->reject_redirects) {
                err_set(&local_error, "redirect forbidden for this request");
                status = OT_HTTP_ERR_REDIRECT;
                hop_close(&hop);
                break;
            }
            if (location != NULL) {
                ot_http_url next_url;
                ot_http_status resolve_status;
                ot_http_status parse_status;

                if (location->value[0] == '\0') {
                    err_set(&local_error, "redirect response has an empty Location");
                    status = OT_HTTP_ERR_REDIRECT;
                    hop_close(&hop);
                    break;
                }
                resolve_status = ot_http_resolve_location(current_text, location->value,
                                                          resolved_text, sizeof(resolved_text));
                if (resolve_status != OT_HTTP_OK) {
                    if (resolve_status == OT_HTTP_ERR_SCHEME) {
                        status = OT_HTTP_ERR_REDIRECT_SCHEME;
                    } else {
                        status = OT_HTTP_ERR_REDIRECT;
                    }
                    err_set(&local_error, "%s", err_default_message(status));
                    hop_close(&hop);
                    break;
                }
                parse_status = ot_http_parse_url(resolved_text, 1, &next_url);
                if (parse_status != OT_HTTP_OK) {
                    err_set(&local_error, "the redirect Location is not a valid URL");
                    status = OT_HTTP_ERR_REDIRECT;
                    hop_close(&hop);
                    break;
                }
                if (!next_url.secure) {
                    err_set(&local_error, "redirect to a non-https URL is not allowed");
                    status = OT_HTTP_ERR_REDIRECT_SCHEME;
                    hop_close(&hop);
                    break;
                }
                if (request->allow_redirect &&
                    !request->allow_redirect(request->redirect_context, resolved_text)) {
                    err_set(&local_error, "redirect destination rejected");
                    status = OT_HTTP_ERR_REDIRECT;
                    hop_close(&hop);
                    break;
                }
                if (redirects >= OT_HTTP_MAX_REDIRECTS) {
                    err_set(&local_error, "too many redirects");
                    status = OT_HTTP_ERR_REDIRECT_LIMIT;
                    hop_close(&hop);
                    break;
                }
                if (response->status == 303 ||
                    ((response->status == 301 || response->status == 302) &&
                     method == OT_HTTP_METHOD_POST)) {
                    method = OT_HTTP_METHOD_GET;
                    exchange.method = OT_HTTP_METHOD_GET;
                    exchange.body = NULL;
                    exchange.body_length = 0;
                }
                if (strcmp(next_url.host, current_url.host) != 0 ||
                    next_url.port != current_url.port) {
                    exchange.drop_credentials = 1;
                }
                redirects++;
                current_url = next_url;
                (void)snprintf(current_text, sizeof(current_text), "%s", resolved_text);
                response_clear(response);
                hop_close(&hop);
                continue;
            }
        }
        prefix = hop.head + hop.head_end;
        prefix_length = hop.read_length - hop.head_end;
        {
            ot_http_io body_io;

            memset(&body_io, 0, sizeof(body_io));
            body_io.call = &call;
            body_io.request = request;
            body_io.fd = hop.fd;
            body_io.ssl = hop.ssl;
            status = read_response_body(&body_io, prefix, prefix_length, response,
                                        request->max_response);
            framed_body = body_io.framed_body;
        }
        if (status != OT_HTTP_OK) {
            hop_close(&hop);
            break;
        }
        (void)snprintf(response->final_url, sizeof(response->final_url), "%s", current_text);
        response->redirects = redirects;
        if (exchange.keep_alive && hop.ssl != NULL && !is_cancelled(&call)) {
            reuse_remember_session(reuse, hop.ssl);
            if (framed_body && response_can_reuse(response) &&
                SSL_pending(hop.ssl) == 0 && SSL_get_shutdown(hop.ssl) == 0) {
                reuse_store(reuse, &hop);
            }
        }
        hop_close(&hop);
        break;
    }
finish:
    if (context != NULL) {
        SSL_CTX_free(context);
    }
    if (status != OT_HTTP_OK) {
        response_free(response);
        if (local_error.message[0] == '\0') {
            err_set(&local_error, "%s", err_default_message(status));
        }
    }
    if (status == OT_HTTP_OK) {
        if (error != NULL && error_size > 0) {
            error[0] = '\0';
        }
    } else if (error != NULL && error_size > 0) {
        size_t length = strlen(local_error.message);
        size_t copy = length < error_size ? length : error_size - 1u;

        memcpy(error, local_error.message, copy);
        error[copy] = '\0';
    }
    return status;
}

void ot_http_request_init(ot_http_request *request)
{
    if (request == NULL) {
        return;
    }
    memset(request, 0, sizeof(*request));
    request->method = "GET";
    request->connect_timeout_ms = OT_HTTP_DEFAULT_CONNECT_TIMEOUT_MS;
    request->tls_timeout_ms = OT_HTTP_DEFAULT_TLS_TIMEOUT_MS;
    request->io_timeout_ms = OT_HTTP_DEFAULT_IO_TIMEOUT_MS;
    request->overall_timeout_ms = OT_HTTP_DEFAULT_OVERALL_TIMEOUT_MS;
}

void ot_http_response_init(ot_http_response *response)
{
    if (response != NULL) {
        memset(response, 0, sizeof(*response));
    }
}

void ot_http_response_free(ot_http_response *response)
{
    if (response != NULL) {
        response_free(response);
    }
}
