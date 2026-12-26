#ifndef OT_HTTP_H
#define OT_HTTP_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define OT_HTTP_MAX_URL_LENGTH 8192u
#define OT_HTTP_MAX_HOST_LENGTH 255u
#define OT_HTTP_MAX_TARGET_LENGTH 8192u
#define OT_HTTP_MAX_REQUEST_HEADERS 64u
#define OT_HTTP_MAX_HEAD_BYTES (64u * 1024u)
#define OT_HTTP_MAX_REDIRECTS 5u

typedef enum {
    OT_HTTP_OK = 0,
    OT_HTTP_ERR_ARGUMENT,
    OT_HTTP_ERR_URL,
    OT_HTTP_ERR_SCHEME,
    OT_HTTP_ERR_DNS,
    OT_HTTP_ERR_CONNECT,
    OT_HTTP_ERR_CONNECT_TIMEOUT,
    OT_HTTP_ERR_TLS,
    OT_HTTP_ERR_CERTIFICATE,
    OT_HTTP_ERR_TLS_TIMEOUT,
    OT_HTTP_ERR_IO_TIMEOUT,
    OT_HTTP_ERR_TIMEOUT,
    OT_HTTP_ERR_IO,
    OT_HTTP_ERR_CA_FILE,
    OT_HTTP_ERR_PROTOCOL,
    OT_HTTP_ERR_HEADERS,
    OT_HTTP_ERR_BODY,
    OT_HTTP_ERR_TOO_LARGE,
    OT_HTTP_ERR_REDIRECT,
    OT_HTTP_ERR_REDIRECT_LIMIT,
    OT_HTTP_ERR_REDIRECT_SCHEME,
    OT_HTTP_ERR_MEMORY,
    OT_HTTP_ERR_UNSUPPORTED,
    OT_HTTP_ERR_CANCELLED
} ot_http_status;

/* Retry only transient transport failures for idempotent reads. */
static inline int ot_http_retryable_read(ot_http_status status) {
    return status == OT_HTTP_ERR_CONNECT_TIMEOUT || status == OT_HTTP_ERR_TLS_TIMEOUT ||
        status == OT_HTTP_ERR_IO_TIMEOUT || status == OT_HTTP_ERR_TIMEOUT || status == OT_HTTP_ERR_IO;
}

/* Transient upstream gateway errors can be retried on a GET only.
   Do not automatically retry access denials, rate limits or service
   unavailable responses that may carry a Retry-After instruction. */
static inline int ot_http_retryable_get(ot_http_status status, int http_status) {
    return ot_http_retryable_read(status) ||
        (status == OT_HTTP_OK && (http_status == 502 || http_status == 504));
}

/* Keep all attempts inside one deadline. The caller supplies monotonic
   elapsed milliseconds; leave at least one second for a new attempt. */
static inline int ot_http_retry_room(int total_ms, int64_t elapsed_ms, int delay_ms) {
    return elapsed_ms >= 0 && delay_ms >= 0 &&
        elapsed_ms <= (int64_t)total_ms - delay_ms - 1000;
}

/* install before starting workers. only success with fd -1 permits direct DNS and TCP */
typedef ot_http_status (*ot_http_connector)(void *context, const char *host, uint16_t port, int timeout_ms, int *fd);
void ot_http_set_connector(ot_http_connector connector, void *context);

typedef struct {
    char host[OT_HTTP_MAX_HOST_LENGTH + 1u];
    /* request target: path and query, starts with '/' */
    char target[OT_HTTP_MAX_TARGET_LENGTH + 1u];
    uint16_t port;
    int secure;
} ot_http_url;

/* Optional single-owner cache; callers must serialize access. */
typedef struct ot_http_reuse ot_http_reuse;
ot_http_reuse *ot_http_reuse_create(void);
void ot_http_reuse_close_idle(ot_http_reuse *reuse);
void ot_http_reuse_free(ot_http_reuse *reuse);
int ot_http_reuse_has_idle(const ot_http_reuse *reuse);

typedef struct {
    const char *method;
    const char *url;
    /* "name: value" lines ending with NULL; framing and transport headers are supplied by the client */
    const char *const *headers;
    const uint8_t *body;
    size_t body_length;
    /* cap on the response body, in bytes; zero accepts only an empty body */
    size_t max_response;
    /* optional file sink, discard partial output on failure and check the final status */
    int (*write_body)(void *context, const uint8_t *bytes, size_t length);
    void *write_context;
    int connect_timeout_ms;
    int tls_timeout_ms;
    int io_timeout_ms;
    int overall_timeout_ms;
    const char *ca_file;
    const char *user_agent;
    /* the host probe's local test switch; the app never sets it and redirects must still be https */
    int allow_plain_http;
    int reject_redirects;
    /* Optional additional per-hop policy; checked before opening the next URL.
       Existing callers with a NULL validator keep their current behavior. */
    int (*allow_redirect)(void *context, const char *url);
    void *redirect_context;
    int (*is_cancelled)(void *context);
    void *cancel_context;
    ot_http_reuse *reuse; /* opt-in, HTTPS GET without a streaming sink */
} ot_http_request;

typedef struct {
    char *name;
    char *value;
} ot_http_header;

typedef struct {
    int status;
    char http_version[9];
    ot_http_header *headers;
    size_t header_count;
    uint8_t *body;
    size_t body_length;
    char final_url[OT_HTTP_MAX_URL_LENGTH + 1u];
    unsigned int redirects;
} ot_http_response;

/* response must be zeroed with this before ot_http_perform; perform frees previous contents */
void ot_http_response_init(ot_http_response *response);
void ot_http_response_free(ot_http_response *response);
void ot_http_request_init(ot_http_request *request);

/* timeout fields left at zero use the defaults; negative values are rejected */
ot_http_status ot_http_perform(const ot_http_request *request, ot_http_response *response,
                               char *error, size_t error_size);

/* pure helpers shared with the host tests */
ot_http_status ot_http_parse_url(const char *url, int allow_plain_http, ot_http_url *out);
ot_http_status ot_http_resolve_location(const char *base_url, const char *location,
                                        char *out, size_t out_size);
ot_http_status ot_http_parse_status_line(const char *line, size_t length, int *status,
                                         char *version, size_t version_size);
ot_http_status ot_http_parse_chunk_size(const char *line, size_t length, uint64_t *size);

#ifdef __cplusplus
}
#endif

#endif /* OT_HTTP_H */
