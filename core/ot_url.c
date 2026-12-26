#include "ot_url.h"

#include <string.h>

typedef struct {
    const char *scheme;
    size_t scheme_len;
    int has_scheme;
    int has_authority;
    const char *authority;
    size_t authority_len;
    const char *path;
    size_t path_len;
    int has_query;
    const char *query;
    size_t query_len;
    int has_fragment;
    const char *fragment;
    size_t fragment_len;
} url_view_t;

static int url_is_alpha(unsigned char c) {
    return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z');
}

static int url_is_digit(unsigned char c) {
    return c >= '0' && c <= '9';
}

static int url_is_hex(unsigned char c) {
    return url_is_digit(c) || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
}

static int url_hex_value(unsigned char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    return c - 'A' + 10;
}

static int url_is_scheme_char(unsigned char c) {
    return url_is_alpha(c) || url_is_digit(c) || c == '+' || c == '-' || c == '.';
}

static int url_is_unreserved(unsigned char c) {
    return url_is_alpha(c) || url_is_digit(c) || c == '-' || c == '.' || c == '_' || c == '~';
}

static int url_valid_text(const char *s, size_t len) {
    size_t i;
    for (i = 0; i < len; ++i) {
        unsigned char c = (unsigned char)s[i];
        if (c <= 0x20 || c >= 0x7f) return 0;
        if (c == '%') {
            if (i + 2 >= len || !url_is_hex((unsigned char)s[i + 1]) ||
                !url_is_hex((unsigned char)s[i + 2])) return 0;
            i += 2;
            continue;
        }
        switch (c) {
            case '"': case '<': case '>': case '\\': case '^':
            case '`': case '{': case '|': case '}':
                return 0;
            default:
                break;
        }
    }
    return 1;
}

static ot_url_status_t url_scan_scheme(const char *s, size_t len, size_t *colon,
                                       int *has_scheme) {
    size_t i;
    *has_scheme = 0;
    for (i = 0; i < len; ++i) {
        unsigned char c = (unsigned char)s[i];
        if (c == ':') {
            size_t j;
            if (i == 0 || !url_is_alpha((unsigned char)s[0])) return OT_URL_ERR_MALFORMED;
            for (j = 1; j < i; ++j) {
                if (!url_is_scheme_char((unsigned char)s[j])) return OT_URL_ERR_MALFORMED;
            }
            *colon = i;
            *has_scheme = 1;
            return OT_URL_OK;
        }
        if (c == '/' || c == '?' || c == '#') return OT_URL_OK;
    }
    return OT_URL_OK;
}

static ot_url_status_t url_split(const char *s, url_view_t *v) {
    size_t len;
    size_t colon = 0;
    size_t authority_start;
    size_t hash_pos;
    size_t query_pos;
    size_t p = 0;
    int has_scheme = 0;
    ot_url_status_t status;

    memset(v, 0, sizeof *v);
    if (!s) return OT_URL_ERR_ARG;
    len = strlen(s);
    if (len >= OT_URL_MAX) return OT_URL_ERR_TRUNCATED;
    if (!url_valid_text(s, len)) return OT_URL_ERR_MALFORMED;

    status = url_scan_scheme(s, len, &colon, &has_scheme);
    if (status != OT_URL_OK) return status;
    v->has_scheme = has_scheme;
    if (has_scheme) {
        v->scheme = s;
        v->scheme_len = colon;
        p = colon + 1;
    }

    if (len - p >= 2 && s[p] == '/' && s[p + 1] == '/') {
        v->has_authority = 1;
        p += 2;
        authority_start = p;
        while (p < len && s[p] != '/' && s[p] != '?' && s[p] != '#') ++p;
        v->authority = s + authority_start;
        v->authority_len = p - authority_start;
    }

    hash_pos = len;
    {
        size_t i;
        for (i = p; i < len; ++i) {
            if (s[i] == '#') {
                hash_pos = i;
                break;
            }
        }
    }
    query_pos = hash_pos;
    {
        size_t i;
        for (i = p; i < hash_pos; ++i) {
            if (s[i] == '?') {
                query_pos = i;
                break;
            }
        }
    }
    v->path = s + p;
    v->path_len = query_pos - p;
    if (query_pos < hash_pos) {
        v->has_query = 1;
        v->query = s + query_pos + 1;
        v->query_len = hash_pos - query_pos - 1;
    }
    if (hash_pos < len) {
        v->has_fragment = 1;
        v->fragment = s + hash_pos + 1;
        v->fragment_len = len - hash_pos - 1;
    }
    return OT_URL_OK;
}

static int url_scheme_is(const char *s, size_t len, const char *lower) {
    size_t i;
    for (i = 0; i < len; ++i) {
        unsigned char c = (unsigned char)s[i];
        if (c >= 'A' && c <= 'Z') c = (unsigned char)(c - 'A' + 'a');
        if (lower[i] == '\0' || (unsigned char)lower[i] != c) return 0;
    }
    return lower[len] == '\0';
}

static ot_url_status_t url_scheme_http(const url_view_t *v, ot_url_scheme_t *scheme) {
    if (!v->has_scheme) return OT_URL_ERR_SCHEME;
    if (url_scheme_is(v->scheme, v->scheme_len, "http")) {
        *scheme = OT_URL_SCHEME_HTTP;
        return OT_URL_OK;
    }
    if (url_scheme_is(v->scheme, v->scheme_len, "https")) {
        *scheme = OT_URL_SCHEME_HTTPS;
        return OT_URL_OK;
    }
    return OT_URL_ERR_SCHEME;
}

static ot_url_status_t url_port(const char *s, size_t len, uint16_t *port) {
    size_t i;
    unsigned long value = 0;
    if (!port) return OT_URL_ERR_ARG;
    *port = 0;
    if (len == 0) return OT_URL_ERR_PORT;
    for (i = 0; i < len; ++i) {
        unsigned char c = (unsigned char)s[i];
        if (!url_is_digit(c)) return OT_URL_ERR_PORT;
        value = value * 10u + (unsigned long)(c - '0');
        if (value > 65535ul) return OT_URL_ERR_PORT;
    }
    if (value == 0) return OT_URL_ERR_PORT;
    *port = (uint16_t)value;
    return OT_URL_OK;
}

static ot_url_status_t url_authority_split(const char *a, size_t len, const char **host,
                                           size_t *host_len, uint16_t *port) {
    size_t i;
    size_t at = len;
    size_t host_start;
    size_t close;
    size_t colon;

    if (host) *host = a;
    if (host_len) *host_len = 0;
    if (port) *port = 0;
    if (!a || len == 0) return OT_URL_ERR_HOST;

    for (i = 0; i < len; ++i) {
        if (a[i] == '@') {
            if (at != len) return OT_URL_ERR_MALFORMED;
            at = i;
        }
    }
    host_start = (at == len) ? 0 : at + 1;
    if (host_start >= len) return OT_URL_ERR_HOST;

    if (a[host_start] == '[') {
        close = host_start + 1;
        while (close < len && a[close] != ']') ++close;
        if (close >= len) return OT_URL_ERR_MALFORMED;
        if (close == host_start + 1) return OT_URL_ERR_HOST;
        if (close + 1 < len) {
            ot_url_status_t status;
            if (a[close + 1] != ':') return OT_URL_ERR_MALFORMED;
            status = url_port(a + close + 2, len - (close + 2), port);
            if (status != OT_URL_OK) return status;
        }
        if (close - host_start + 1 >= OT_URL_HOST_MAX) return OT_URL_ERR_TRUNCATED;
        if (host) *host = a + host_start;
        if (host_len) *host_len = close - host_start + 1;
        return OT_URL_OK;
    }

    for (i = host_start; i < len; ++i) {
        if (a[i] == '[' || a[i] == ']') return OT_URL_ERR_MALFORMED;
        if (a[i] == ':') break;
    }
    colon = i;
    if (colon == host_start) return OT_URL_ERR_HOST;
    if (colon < len) {
        ot_url_status_t status = url_port(a + colon + 1, len - (colon + 1), port);
        if (status != OT_URL_OK) return status;
    }
    if (colon - host_start >= OT_URL_HOST_MAX) return OT_URL_ERR_TRUNCATED;
    if (host) *host = a + host_start;
    if (host_len) *host_len = colon - host_start;
    return OT_URL_OK;
}

static void url_pop_segment(char *out, size_t *len) {
    size_t n = *len;
    while (n > 0 && out[n - 1] != '/') --n;
    if (n > 0) --n;
    *len = n;
}

static ot_url_status_t url_remove_dot_segments(const char *in, size_t len, char *out,
                                               size_t cap, size_t *out_len) {
    size_t i = 0;
    size_t n = 0;

    if (!out || cap == 0 || !out_len) return OT_URL_ERR_ARG;
    while (i < len) {
        size_t rem = len - i;
        if (rem >= 3 && in[i] == '.' && in[i + 1] == '.' && in[i + 2] == '/') {
            i += 3;
            continue;
        }
        if (rem >= 2 && in[i] == '.' && in[i + 1] == '/') {
            i += 2;
            continue;
        }
        if (rem >= 3 && in[i] == '/' && in[i + 1] == '.' && in[i + 2] == '/') {
            i += 2;
            continue;
        }
        if (rem == 2 && in[i] == '/' && in[i + 1] == '.') {
            if (n + 1 >= cap) return OT_URL_ERR_TRUNCATED;
            out[n++] = '/';
            i = len;
            continue;
        }
        if (rem >= 4 && in[i] == '/' && in[i + 1] == '.' && in[i + 2] == '.' &&
            in[i + 3] == '/') {
            i += 3;
            url_pop_segment(out, &n);
            continue;
        }
        if (rem == 3 && in[i] == '/' && in[i + 1] == '.' && in[i + 2] == '.') {
            url_pop_segment(out, &n);
            if (n + 1 >= cap) return OT_URL_ERR_TRUNCATED;
            out[n++] = '/';
            i = len;
            continue;
        }
        if ((rem == 1 && in[i] == '.') ||
            (rem == 2 && in[i] == '.' && in[i + 1] == '.')) {
            i = len;
            continue;
        }
        if (in[i] == '/') {
            if (n + 1 >= cap) return OT_URL_ERR_TRUNCATED;
            out[n++] = '/';
            ++i;
        }
        while (i < len && in[i] != '/') {
            if (n + 1 >= cap) return OT_URL_ERR_TRUNCATED;
            out[n++] = in[i++];
        }
    }
    if (n >= cap) return OT_URL_ERR_TRUNCATED;
    out[n] = '\0';
    *out_len = n;
    return OT_URL_OK;
}

static ot_url_status_t url_append(char *buf, size_t cap, size_t *len, const char *s,
                                  size_t n) {
    if (*len >= cap || n > cap - 1 - *len) return OT_URL_ERR_TRUNCATED;
    if (n > 0) memcpy(buf + *len, s, n);
    *len += n;
    buf[*len] = '\0';
    return OT_URL_OK;
}

static ot_url_status_t url_decode_range(const char *s, size_t len, char *out, size_t out_cap) {
    size_t i = 0;
    size_t n = 0;
    if (!s || !out || out_cap == 0) return OT_URL_ERR_ARG;
    out[0] = '\0';
    while (i < len) {
        unsigned char c = (unsigned char)s[i];
        if (c == '+') {
            c = ' ';
            ++i;
        } else if (c == '%') {
            if (i + 2 >= len || !url_is_hex((unsigned char)s[i + 1]) ||
                !url_is_hex((unsigned char)s[i + 2])) {
                out[0] = '\0';
                return OT_URL_ERR_MALFORMED;
            }
            c = (unsigned char)((url_hex_value((unsigned char)s[i + 1]) << 4) |
                                url_hex_value((unsigned char)s[i + 2]));
            if (c == 0) {
                out[0] = '\0';
                return OT_URL_ERR_MALFORMED;
            }
            i += 3;
        } else {
            ++i;
        }
        if (n + 1 >= out_cap) {
            out[0] = '\0';
            return OT_URL_ERR_TRUNCATED;
        }
        out[n++] = (char)c;
    }
    out[n] = '\0';
    return OT_URL_OK;
}

static int url_query_name_matches(const char *raw, size_t len, const char *name) {
    size_t i = 0;
    size_t n = 0;
    while (i < len) {
        unsigned char c = (unsigned char)raw[i];
        if (c == '+') {
            c = ' ';
            ++i;
        } else if (c == '%') {
            if (i + 2 >= len || !url_is_hex((unsigned char)raw[i + 1]) ||
                !url_is_hex((unsigned char)raw[i + 2])) return 0;
            c = (unsigned char)((url_hex_value((unsigned char)raw[i + 1]) << 4) |
                                url_hex_value((unsigned char)raw[i + 2]));
            if (c == 0) return 0;
            i += 3;
        } else {
            ++i;
        }
        if (name[n] == '\0' || (unsigned char)name[n] != c) return 0;
        ++n;
    }
    return name[n] == '\0';
}

ot_url_status_t ot_url_parse(const char *url, ot_url_t *out) {
    url_view_t v;
    ot_url_status_t status;
    ot_url_scheme_t scheme;
    const char *host = NULL;
    size_t host_len = 0;
    uint16_t port = 0;

    if (!out) return OT_URL_ERR_ARG;
    memset(out, 0, sizeof *out);
    if (!url) return OT_URL_ERR_ARG;
    status = url_split(url, &v);
    if (status != OT_URL_OK) return status;
    status = url_scheme_http(&v, &scheme);
    if (status != OT_URL_OK) return status;
    if (!v.has_authority) return OT_URL_ERR_MALFORMED;
    status = url_authority_split(v.authority, v.authority_len, &host, &host_len, &port);
    if (status != OT_URL_OK) return status;
    if (host_len + 1 > OT_URL_HOST_MAX) return OT_URL_ERR_TRUNCATED;
    if (v.path_len + 1 > OT_URL_PATH_MAX) return OT_URL_ERR_TRUNCATED;
    if (v.has_fragment && v.fragment_len + 1 > OT_URL_FRAGMENT_MAX)
        return OT_URL_ERR_TRUNCATED;
    if (v.has_query && v.query_len + 1 > OT_URL_QUERY_MAX) return OT_URL_ERR_TRUNCATED;

    out->scheme = scheme;
    out->port = port;
    out->has_query = v.has_query ? 1 : 0;
    out->has_fragment = v.has_fragment ? 1 : 0;
    memcpy(out->host, host, host_len);
    out->host[host_len] = '\0';
    memcpy(out->path, v.path, v.path_len);
    out->path[v.path_len] = '\0';
    if (v.has_query) memcpy(out->query, v.query, v.query_len);
    out->query[v.query_len] = '\0';
    if (v.has_fragment) memcpy(out->fragment, v.fragment, v.fragment_len);
    out->fragment[v.fragment_len] = '\0';
    return OT_URL_OK;
}

ot_url_status_t ot_url_resolve(const char *base, const char *ref, char *out, size_t out_cap) {
    url_view_t vb;
    url_view_t vr;
    ot_url_status_t status;
    ot_url_scheme_t base_scheme;
    ot_url_scheme_t target_scheme;
    const char *host = NULL;
    size_t host_len = 0;
    uint16_t port = 0;
    const char *target_authority = NULL;
    size_t target_authority_len = 0;
    const char *target_query = NULL;
    size_t target_query_len = 0;
    int target_has_query = 0;
    const char *path_source = NULL;
    size_t path_source_len = 0;
    int path_direct = 0;
    char merged[OT_URL_MAX];
    char clean[OT_URL_MAX];
    size_t clean_len = 0;
    char result[OT_URL_MAX];
    size_t result_len = 0;
    const char *scheme_text;

    if (!out || out_cap == 0) return OT_URL_ERR_ARG;
    if (!base || !ref) {
        out[0] = '\0';
        return OT_URL_ERR_ARG;
    }

    status = url_split(base, &vb);
    if (status != OT_URL_OK) goto done;
    status = url_split(ref, &vr);
    if (status != OT_URL_OK) goto done;

    status = url_scheme_http(&vb, &base_scheme);
    if (status != OT_URL_OK) goto done;
    if (!vb.has_authority) {
        status = OT_URL_ERR_MALFORMED;
        goto done;
    }
    status = url_authority_split(vb.authority, vb.authority_len, &host, &host_len, &port);
    if (status != OT_URL_OK) goto done;

    if (vr.has_scheme) {
        status = url_scheme_http(&vr, &target_scheme);
        if (status != OT_URL_OK) goto done;
        if (!vr.has_authority) {
            status = OT_URL_ERR_MALFORMED;
            goto done;
        }
    } else {
        target_scheme = base_scheme;
    }
    if (vr.has_authority) {
        status = url_authority_split(vr.authority, vr.authority_len, &host, &host_len, &port);
        if (status != OT_URL_OK) goto done;
    }

    if (vr.has_scheme || vr.has_authority) {
        target_authority = vr.authority;
        target_authority_len = vr.authority_len;
        target_has_query = vr.has_query;
        target_query = vr.query;
        target_query_len = vr.query_len;
        status = url_remove_dot_segments(vr.path, vr.path_len, clean, sizeof clean, &clean_len);
        if (status != OT_URL_OK) goto done;
    } else {
        target_authority = vb.authority;
        target_authority_len = vb.authority_len;
        if (vr.path_len == 0) {
            path_source = vb.path;
            path_source_len = vb.path_len;
            path_direct = 1;
            if (vr.has_query) {
                target_has_query = 1;
                target_query = vr.query;
                target_query_len = vr.query_len;
            } else {
                target_has_query = vb.has_query;
                target_query = vb.query;
                target_query_len = vb.query_len;
            }
        } else {
            if (vr.path[0] == '/') {
                path_source = vr.path;
                path_source_len = vr.path_len;
            } else if (vb.path_len == 0) {
                if (1 + vr.path_len > sizeof merged) {
                    status = OT_URL_ERR_TRUNCATED;
                    goto done;
                }
                merged[0] = '/';
                memcpy(merged + 1, vr.path, vr.path_len);
                path_source = merged;
                path_source_len = 1 + vr.path_len;
            } else {
                size_t dir_len = vb.path_len;
                while (dir_len > 0 && vb.path[dir_len - 1] != '/') --dir_len;
                if (dir_len + vr.path_len > sizeof merged) {
                    status = OT_URL_ERR_TRUNCATED;
                    goto done;
                }
                if (dir_len > 0) memcpy(merged, vb.path, dir_len);
                memcpy(merged + dir_len, vr.path, vr.path_len);
                path_source = merged;
                path_source_len = dir_len + vr.path_len;
            }
            status = url_remove_dot_segments(path_source, path_source_len, clean,
                                             sizeof clean, &clean_len);
            if (status != OT_URL_OK) goto done;
            target_has_query = vr.has_query;
            target_query = vr.query;
            target_query_len = vr.query_len;
        }
    }

    scheme_text = (target_scheme == OT_URL_SCHEME_HTTPS) ? "https" : "http";
    result[0] = '\0';
    status = url_append(result, sizeof result, &result_len, scheme_text, strlen(scheme_text));
    if (status != OT_URL_OK) goto done;
    status = url_append(result, sizeof result, &result_len, "://", 3);
    if (status != OT_URL_OK) goto done;
    status = url_append(result, sizeof result, &result_len, target_authority,
                        target_authority_len);
    if (status != OT_URL_OK) goto done;
    if (path_direct) {
        status = url_append(result, sizeof result, &result_len, path_source, path_source_len);
    } else {
        status = url_append(result, sizeof result, &result_len, clean, clean_len);
    }
    if (status != OT_URL_OK) goto done;
    if (target_has_query) {
        status = url_append(result, sizeof result, &result_len, "?", 1);
        if (status != OT_URL_OK) goto done;
        status = url_append(result, sizeof result, &result_len, target_query,
                            target_query_len);
        if (status != OT_URL_OK) goto done;
    }
    if (vr.has_fragment) {
        status = url_append(result, sizeof result, &result_len, "#", 1);
        if (status != OT_URL_OK) goto done;
        status = url_append(result, sizeof result, &result_len, vr.fragment, vr.fragment_len);
        if (status != OT_URL_OK) goto done;
    }
    if (result_len + 1 > out_cap) {
        status = OT_URL_ERR_TRUNCATED;
        goto done;
    }
    memcpy(out, result, result_len + 1);
    status = OT_URL_OK;

done:
    if (out && out_cap > 0 && status != OT_URL_OK) out[0] = '\0';
    return status;
}

ot_url_status_t ot_url_query_encode(const char *value, char *out, size_t out_cap) {
    static const char hex[] = "0123456789ABCDEF";
    size_t i;
    size_t len;
    size_t n = 0;

    if (!value || !out || out_cap == 0) {
        if (out && out_cap > 0) out[0] = '\0';
        return OT_URL_ERR_ARG;
    }
    out[0] = '\0';
    len = strlen(value);
    for (i = 0; i < len; ++i) {
        unsigned char c = (unsigned char)value[i];
        if (url_is_unreserved(c)) {
            if (n + 1 >= out_cap) {
                out[0] = '\0';
                return OT_URL_ERR_TRUNCATED;
            }
            out[n++] = (char)c;
        } else {
            if (n + 3 >= out_cap) {
                out[0] = '\0';
                return OT_URL_ERR_TRUNCATED;
            }
            out[n++] = '%';
            out[n++] = hex[c >> 4];
            out[n++] = hex[c & 0x0f];
        }
    }
    out[n] = '\0';
    return OT_URL_OK;
}

ot_url_status_t ot_url_query_decode(const char *value, char *out, size_t out_cap) {
    if (!value || !out || out_cap == 0) {
        if (out && out_cap > 0) out[0] = '\0';
        return OT_URL_ERR_ARG;
    }
    return url_decode_range(value, strlen(value), out, out_cap);
}

ot_url_status_t ot_url_query_get(const char *url, const char *name, unsigned occurrence,
                                 char *out, size_t out_cap) {
    const char *end;
    const char *hash;
    const char *q;
    const char *p;
    unsigned seen = 0;

    if (!url || !name || name[0] == '\0' || !out || out_cap == 0) {
        if (out && out_cap > 0) out[0] = '\0';
        return OT_URL_ERR_ARG;
    }
    out[0] = '\0';
    hash = strchr(url, '#');
    end = hash ? hash : url + strlen(url);
    q = memchr(url, '?', (size_t)(end - url));
    if (!q) return OT_URL_ERR_NOT_FOUND;
    p = q + 1;
    while (p < end) {
        const char *amp = memchr(p, '&', (size_t)(end - p));
        const char *segment_end = amp ? amp : end;
        if (segment_end > p) {
            const char *eq = memchr(p, '=', (size_t)(segment_end - p));
            const char *name_end = eq ? eq : segment_end;
            if (url_query_name_matches(p, (size_t)(name_end - p), name)) {
                if (seen == occurrence) {
                    const char *value = eq ? eq + 1 : segment_end;
                    return url_decode_range(value, (size_t)(segment_end - value), out,
                                            out_cap);
                }
                ++seen;
            }
        }
        if (!amp) break;
        p = amp + 1;
    }
    return OT_URL_ERR_NOT_FOUND;
}
