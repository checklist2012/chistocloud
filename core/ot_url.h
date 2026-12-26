#ifndef OT_URL_H
#define OT_URL_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* absolute http(s) urls for hls playlists. resolution follows rfc 3986 section 5, keeps percent encoding as written, and rejects anything that is not http or https */

/* url text and resolved output are capped at this many bytes including the terminator */
#define OT_URL_MAX 4096u
#define OT_URL_HOST_MAX 256u
#define OT_URL_PATH_MAX 2048u
#define OT_URL_QUERY_MAX 1536u
#define OT_URL_FRAGMENT_MAX 512u

typedef enum {
    OT_URL_OK = 0,
    OT_URL_ERR_ARG,
    OT_URL_ERR_SCHEME,
    OT_URL_ERR_HOST,
    OT_URL_ERR_PORT,
    OT_URL_ERR_MALFORMED,
    OT_URL_ERR_TRUNCATED,
    OT_URL_ERR_NOT_FOUND
} ot_url_status_t;

typedef enum {
    OT_URL_SCHEME_HTTP = 0,
    OT_URL_SCHEME_HTTPS
} ot_url_scheme_t;

typedef struct {
    ot_url_scheme_t scheme;
    uint16_t port;                  /* explicit port, 0 when absent */
    unsigned char has_query;
    unsigned char has_fragment;
    char host[OT_URL_HOST_MAX];     /* host only, brackets kept for ipv6 */
    char path[OT_URL_PATH_MAX];     /* leading slash when present */
    char query[OT_URL_QUERY_MAX];   /* without the ? */
    char fragment[OT_URL_FRAGMENT_MAX]; /* without the # */
} ot_url_t;

/* out is zeroed before parsing and on every failure. the fragment is parsed but http requests do not send it */
ot_url_status_t ot_url_parse(const char *url, ot_url_t *out);

/* base must be an absolute http(s) url and ref may be any rfc 3986 reference; the result is always an absolute http(s) url. non-http(s) schemes, raw spaces, raw bytes above ascii and bad percent escapes are rejected. out is emptied on failure and holds no partial url on truncation */
ot_url_status_t ot_url_resolve(const char *base, const char *ref, char *out, size_t out_cap);

/* percent-encode a raw query value; unreserved bytes stay, everything else becomes uppercase %XX */
ot_url_status_t ot_url_query_encode(const char *value, char *out, size_t out_cap);

/* decode one query value; %XX and + are decoded, %00 is rejected, out is emptied on failure */
ot_url_status_t ot_url_query_decode(const char *value, char *out, size_t out_cap);

/* copy the occurrence-th (counting from 0) decoded value of name. repeated parameters are found in query order and both names and values are percent-decoded */
ot_url_status_t ot_url_query_get(const char *url, const char *name, unsigned occurrence,
                                 char *out, size_t out_cap);

#ifdef __cplusplus
}
#endif

#endif
