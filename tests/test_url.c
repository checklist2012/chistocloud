#include "../core/ot_url.h"

#include <stdio.h>
#include <string.h>

static int failures;

static void check_status(ot_url_status_t got, ot_url_status_t want, int line) {
    if (got != want) {
        fprintf(stderr, "line %d: status %d, want %d\n", line, (int)got, (int)want);
        ++failures;
    }
}

static void check_string(const char *label, const char *got, const char *want, int line) {
    if (strcmp(got, want) != 0) {
        fprintf(stderr, "line %d: %s \"%s\", want \"%s\"\n", line, label, got, want);
        ++failures;
    }
}

#define CHECK(cond) do { if (!(cond)) { fprintf(stderr, "line %d: %s\n", __LINE__, #cond); ++failures; } } while (0)
#define CHECK_STATUS(got, want) check_status((got), (want), __LINE__)
#define CHECK_STR(got, want) check_string(#got, (got), (want), __LINE__)

typedef struct {
    const char *base;
    const char *ref;
    ot_url_status_t status;
    const char *expected;
} resolve_case_t;

static const resolve_case_t resolve_cases[] = {
    {"http://a/b/c/d;p?q", "g", OT_URL_OK, "http://a/b/c/g"},
    {"http://a/b/c/d;p?q", "./g", OT_URL_OK, "http://a/b/c/g"},
    {"http://a/b/c/d;p?q", "g/", OT_URL_OK, "http://a/b/c/g/"},
    {"http://a/b/c/d;p?q", "/g", OT_URL_OK, "http://a/g"},
    {"http://a/b/c/d;p?q", "//g", OT_URL_OK, "http://g"},
    {"http://a/b/c/d;p?q", "?y", OT_URL_OK, "http://a/b/c/d;p?y"},
    {"http://a/b/c/d;p?q", "g?y", OT_URL_OK, "http://a/b/c/g?y"},
    {"http://a/b/c/d;p?q", "#s", OT_URL_OK, "http://a/b/c/d;p?q#s"},
    {"http://a/b/c/d;p?q", "g#s", OT_URL_OK, "http://a/b/c/g#s"},
    {"http://a/b/c/d;p?q", "g?y#s", OT_URL_OK, "http://a/b/c/g?y#s"},
    {"http://a/b/c/d;p?q", ";x", OT_URL_OK, "http://a/b/c/;x"},
    {"http://a/b/c/d;p?q", "g;x", OT_URL_OK, "http://a/b/c/g;x"},
    {"http://a/b/c/d;p?q", "g;x?y#s", OT_URL_OK, "http://a/b/c/g;x?y#s"},
    {"http://a/b/c/d;p?q", "", OT_URL_OK, "http://a/b/c/d;p?q"},
    {"http://a/b/c/d;p?q", ".", OT_URL_OK, "http://a/b/c/"},
    {"http://a/b/c/d;p?q", "./", OT_URL_OK, "http://a/b/c/"},
    {"http://a/b/c/d;p?q", "..", OT_URL_OK, "http://a/b/"},
    {"http://a/b/c/d;p?q", "../", OT_URL_OK, "http://a/b/"},
    {"http://a/b/c/d;p?q", "../g", OT_URL_OK, "http://a/b/g"},
    {"http://a/b/c/d;p?q", "../..", OT_URL_OK, "http://a/"},
    {"http://a/b/c/d;p?q", "../../", OT_URL_OK, "http://a/"},
    {"http://a/b/c/d;p?q", "../../g", OT_URL_OK, "http://a/g"},
    {"http://a/b/c/d;p?q", "../../../g", OT_URL_OK, "http://a/g"},
    {"http://a/b/c/d;p?q", "../../../../g", OT_URL_OK, "http://a/g"},
    {"http://a/b/c/d;p?q", "/./g", OT_URL_OK, "http://a/g"},
    {"http://a/b/c/d;p?q", "/../g", OT_URL_OK, "http://a/g"},
    {"http://a/b/c/d;p?q", "g.", OT_URL_OK, "http://a/b/c/g."},
    {"http://a/b/c/d;p?q", ".g", OT_URL_OK, "http://a/b/c/.g"},
    {"http://a/b/c/d;p?q", "g..", OT_URL_OK, "http://a/b/c/g.."},
    {"http://a/b/c/d;p?q", "..g", OT_URL_OK, "http://a/b/c/..g"},
    {"http://a/b/c/d;p?q", "./../g", OT_URL_OK, "http://a/b/g"},
    {"http://a/b/c/d;p?q", "./g/.", OT_URL_OK, "http://a/b/c/g/"},
    {"http://a/b/c/d;p?q", "g/./h", OT_URL_OK, "http://a/b/c/g/h"},
    {"http://a/b/c/d;p?q", "g/../h", OT_URL_OK, "http://a/b/c/h"},
    {"http://a/b/c/d;p?q", "g;x=1/./y", OT_URL_OK, "http://a/b/c/g;x=1/y"},
    {"http://a/b/c/d;p?q", "g;x=1/../y", OT_URL_OK, "http://a/b/c/y"},
    {"http://a/b/c/d;p?q", "g?y/./x", OT_URL_OK, "http://a/b/c/g?y/./x"},
    {"http://a/b/c/d;p?q", "g?y/../x", OT_URL_OK, "http://a/b/c/g?y/../x"},
    {"http://a/b/c/d;p?q", "g#s/./x", OT_URL_OK, "http://a/b/c/g#s/./x"},
    {"http://a/b/c/d;p?q", "g#s/../x", OT_URL_OK, "http://a/b/c/g#s/../x"},
    {"http://a/b/c/d;p?q", "%2e%2e/g", OT_URL_OK, "http://a/b/c/%2e%2e/g"},
    {"http://a/b/c/d;p?q", "http://x/y", OT_URL_OK, "http://x/y"},
    {"http://a/b/c/d;p?q", "https://x/y?z#f", OT_URL_OK, "https://x/y?z#f"},
    {"http://a/b/c/d;p?q", "//cdn.example/x.m3u8", OT_URL_OK, "http://cdn.example/x.m3u8"},
    {"https://example.com/a/b/c?x=1#old", "", OT_URL_OK, "https://example.com/a/b/c?x=1"},
    {"https://example.com/a/b/c?x=1#old", "#new", OT_URL_OK, "https://example.com/a/b/c?x=1#new"},
    {"https://example.com/a/b/c?x=1#old", "?y=2", OT_URL_OK, "https://example.com/a/b/c?y=2"},
    {"https://example.com/a/b/c?x=1#old", "?", OT_URL_OK, "https://example.com/a/b/c?"},
    {"https://example.com/a/b/c?x=1#old", "d", OT_URL_OK, "https://example.com/a/b/d"},
    {"https://example.com/a/b/c?x=1#old", "d?y=2#z", OT_URL_OK, "https://example.com/a/b/d?y=2#z"},
    {"https://example.com/a/b/c?x=1#old", "../g?q#f", OT_URL_OK, "https://example.com/a/g?q#f"},
    {"https://example.com/a/b/c?x=1#old", "?y/./x#f", OT_URL_OK, "https://example.com/a/b/c?y/./x#f"},
    {"https://example.com", "a", OT_URL_OK, "https://example.com/a"},
    {"https://example.com", "", OT_URL_OK, "https://example.com"},
    {"https://example.com", "?x", OT_URL_OK, "https://example.com?x"},
    {"https://example.com", "/", OT_URL_OK, "https://example.com/"},
    {"https://example.com", "//cdn.example/x", OT_URL_OK, "https://cdn.example/x"},
    {"HTTP://Example.COM/a/b", "c", OT_URL_OK, "http://Example.COM/a/c"},
    {"HTTP://Example.COM/a/b", "HTTPS://CDN.Example/x", OT_URL_OK, "https://CDN.Example/x"},
    {"http://user:pass@example.com:8080/a/b", "c", OT_URL_OK, "http://user:pass@example.com:8080/a/c"},
    {"https://[2001:db8::1]:8443/a/b", "../c", OT_URL_OK, "https://[2001:db8::1]:8443/c"},
    {"http://a/b/c/d;p?q", "g/../h?x#y", OT_URL_OK, "http://a/b/c/h?x#y"},
    {"http://a/b?", "", OT_URL_OK, "http://a/b?"},
    {"http://a/b", "#", OT_URL_OK, "http://a/b#"}
};

static const resolve_case_t resolve_error_cases[] = {
    {"ftp://example.com/a", "b", OT_URL_ERR_SCHEME, NULL},
    {"https://example.com/a", "ftp://x/y", OT_URL_ERR_SCHEME, NULL},
    {"https://example.com/a", "javascript:alert(1)", OT_URL_ERR_SCHEME, NULL},
    {"https://example.com/a", "data:text/plain,x", OT_URL_ERR_SCHEME, NULL},
    {"https://example.com/a", "mailto:x@y", OT_URL_ERR_SCHEME, NULL},
    {"https://example.com/a", "http:/x", OT_URL_ERR_MALFORMED, NULL},
    {"https://example.com/a", "http:g", OT_URL_ERR_MALFORMED, NULL},
    {"https://example.com/a", "https://", OT_URL_ERR_HOST, NULL},
    {"https://example.com/a", "//", OT_URL_ERR_HOST, NULL},
    {"https://example.com/a", "///x", OT_URL_ERR_HOST, NULL},
    {"https://example.com/a", "//host:99999/x", OT_URL_ERR_PORT, NULL},
    {"https://example.com/a", "https://host:/x", OT_URL_ERR_PORT, NULL},
    {"https://example.com/a", "https://host:0/x", OT_URL_ERR_PORT, NULL},
    {"https://example.com/a", "https://host:abc/x", OT_URL_ERR_PORT, NULL},
    {"https://example.com/a", "https://host:80:90/x", OT_URL_ERR_PORT, NULL},
    {"https://example.com/a", "https://ho st/x", OT_URL_ERR_MALFORMED, NULL},
    {"https://example.com/a", "https://host/%zz", OT_URL_ERR_MALFORMED, NULL},
    {"https://example.com/a", "https://host/%2", OT_URL_ERR_MALFORMED, NULL},
    {"https://example.com/a", "https://host/a\x80", OT_URL_ERR_MALFORMED, NULL},
    {"https://example.com/a", "https://host/a\xc3\xa9", OT_URL_ERR_MALFORMED, NULL},
    {"https://example.com/a", "https://host/a\\b", OT_URL_ERR_MALFORMED, NULL},
    {"https://example.com/a", "https://host/a|b", OT_URL_ERR_MALFORMED, NULL},
    {"https://example.com/a", "https://host/a{b}", OT_URL_ERR_MALFORMED, NULL},
    {"https://example.com/a", "https://user@@host/a", OT_URL_ERR_MALFORMED, NULL},
    {"https://example.com/a", "https://[::1/a", OT_URL_ERR_MALFORMED, NULL},
    {"https://example.com/a", "https://[::1]x/a", OT_URL_ERR_MALFORMED, NULL},
    {"https://", "a", OT_URL_ERR_HOST, NULL},
    {"https://example.com:70000/a", "b", OT_URL_ERR_PORT, NULL},
    {"https://user@@host/a", "b", OT_URL_ERR_MALFORMED, NULL},
    {"/relative", "b", OT_URL_ERR_SCHEME, NULL},
    {"//host/a", "b", OT_URL_ERR_SCHEME, NULL},
    {"", "b", OT_URL_ERR_SCHEME, NULL},
    {"https://host/a", "https://host:65536/x", OT_URL_ERR_PORT, NULL}
};

static void test_resolve_table(void) {
    char out[512];
    size_t i;
    for (i = 0; i < sizeof resolve_cases / sizeof resolve_cases[0]; ++i) {
        const resolve_case_t *c = &resolve_cases[i];
        ot_url_status_t status;
        memset(out, 'x', sizeof out);
        out[sizeof out - 1] = '\0';
        status = ot_url_resolve(c->base, c->ref, out, sizeof out);
        if (status != c->status) {
            fprintf(stderr, "case %lu: status %d, want %d for %s + %s\n",
                    (unsigned long)i, (int)status, (int)c->status, c->base, c->ref);
            ++failures;
        } else if (status == OT_URL_OK && strcmp(out, c->expected) != 0) {
            fprintf(stderr, "case %lu: got \"%s\", want \"%s\" for %s + %s\n",
                    (unsigned long)i, out, c->expected, c->base, c->ref);
            ++failures;
        }
    }
    for (i = 0; i < sizeof resolve_error_cases / sizeof resolve_error_cases[0]; ++i) {
        const resolve_case_t *c = &resolve_error_cases[i];
        ot_url_status_t status;
        memset(out, 'x', sizeof out);
        out[sizeof out - 1] = '\0';
        status = ot_url_resolve(c->base, c->ref, out, sizeof out);
        if (status != c->status) {
            fprintf(stderr, "error case %lu: status %d, want %d for %s + %s\n",
                    (unsigned long)i, (int)status, (int)c->status, c->base, c->ref);
            ++failures;
        }
        CHECK(out[0] == '\0');
    }
}

static void test_resolve_arguments_and_truncation(void) {
    char out[128];
    char huge[OT_URL_MAX + 1];
    char long_url[OT_URL_HOST_MAX + 16];
    char long_path[32 + OT_URL_PATH_MAX];
    char long_query[32 + OT_URL_QUERY_MAX];
    const char *expected = "https://example.com/a/b";
    const char *prefix;
    size_t need = strlen(expected) + 1;
    size_t prefix_len;
    ot_url_t parsed;
    ot_url_status_t status;

    out[0] = 'x';
    status = ot_url_resolve("https://example.com/a/", "b", out, need);
    CHECK_STATUS(status, OT_URL_OK);
    CHECK_STR(out, expected);

    out[0] = 'x';
    status = ot_url_resolve("https://example.com/a/", "b", out, need - 1);
    CHECK_STATUS(status, OT_URL_ERR_TRUNCATED);
    CHECK(out[0] == '\0');

    out[0] = 'x';
    status = ot_url_resolve("https://example.com/a/", "b", out, 8);
    CHECK_STATUS(status, OT_URL_ERR_TRUNCATED);
    CHECK(out[0] == '\0');

    CHECK_STATUS(ot_url_resolve("https://example.com/a", "b", out, 0), OT_URL_ERR_ARG);
    CHECK_STATUS(ot_url_resolve(NULL, "b", out, sizeof out), OT_URL_ERR_ARG);
    CHECK_STATUS(ot_url_resolve("https://example.com/a", NULL, out, sizeof out), OT_URL_ERR_ARG);
    CHECK_STATUS(ot_url_resolve("https://example.com/a", "b", NULL, sizeof out), OT_URL_ERR_ARG);

    memset(huge, 'a', OT_URL_MAX);
    huge[OT_URL_MAX] = '\0';
    out[0] = 'x';
    status = ot_url_resolve("https://example.com/", huge, out, sizeof out);
    CHECK_STATUS(status, OT_URL_ERR_TRUNCATED);
    CHECK(out[0] == '\0');

    prefix = "https://";
    prefix_len = strlen(prefix);
    memcpy(long_url, prefix, prefix_len);
    memset(long_url + prefix_len, 'a', OT_URL_HOST_MAX);
    long_url[prefix_len + OT_URL_HOST_MAX] = '\0';
    memset(&parsed, 0x5a, sizeof parsed);
    status = ot_url_parse(long_url, &parsed);
    CHECK_STATUS(status, OT_URL_ERR_TRUNCATED);
    CHECK(parsed.host[0] == '\0');

    prefix = "https://example.com/";
    prefix_len = strlen(prefix);
    memcpy(long_path, prefix, prefix_len);
    memset(long_path + prefix_len, 'a', OT_URL_PATH_MAX);
    long_path[prefix_len + OT_URL_PATH_MAX] = '\0';
    status = ot_url_parse(long_path, &parsed);
    CHECK_STATUS(status, OT_URL_ERR_TRUNCATED);

    prefix = "https://example.com/?q=";
    prefix_len = strlen(prefix);
    memcpy(long_query, prefix, prefix_len);
    memset(long_query + prefix_len, 'b', OT_URL_QUERY_MAX);
    long_query[prefix_len + OT_URL_QUERY_MAX] = '\0';
    status = ot_url_parse(long_query, &parsed);
    CHECK_STATUS(status, OT_URL_ERR_TRUNCATED);
}

static void test_parse(void) {
    ot_url_t u;
    ot_url_status_t status;
    const char *url = "HTTPS://user:pass@Example.COM:8443/audio/123/stream.m3u8?client_id=a%20b&x=1#frag";

    status = ot_url_parse(url, &u);
    CHECK_STATUS(status, OT_URL_OK);
    CHECK(u.scheme == OT_URL_SCHEME_HTTPS);
    CHECK(u.port == 8443);
    CHECK_STR(u.host, "Example.COM");
    CHECK_STR(u.path, "/audio/123/stream.m3u8");
    CHECK_STR(u.query, "client_id=a%20b&x=1");
    CHECK_STR(u.fragment, "frag");
    CHECK(u.has_query == 1);
    CHECK(u.has_fragment == 1);

    CHECK_STATUS(ot_url_parse("http://example.com/path", &u), OT_URL_OK);
    CHECK(u.scheme == OT_URL_SCHEME_HTTP);
    CHECK(u.port == 0);
    CHECK_STR(u.host, "example.com");
    CHECK_STR(u.path, "/path");
    CHECK_STR(u.query, "");
    CHECK_STR(u.fragment, "");
    CHECK(u.has_query == 0);
    CHECK(u.has_fragment == 0);

    CHECK_STATUS(ot_url_parse("https://example.com", &u), OT_URL_OK);
    CHECK_STR(u.path, "");

    CHECK_STATUS(ot_url_parse("https://example.com/?#", &u), OT_URL_OK);
    CHECK(u.has_query == 1);
    CHECK(u.has_fragment == 1);
    CHECK_STR(u.query, "");
    CHECK_STR(u.fragment, "");

    CHECK_STATUS(ot_url_parse("https://[2001:db8::1]:8443/x", &u), OT_URL_OK);
    CHECK_STR(u.host, "[2001:db8::1]");
    CHECK(u.port == 8443);
    CHECK_STR(u.path, "/x");

    CHECK_STATUS(ot_url_parse("http://user@host:80/", &u), OT_URL_OK);
    CHECK_STR(u.host, "host");
    CHECK(u.port == 80);
    CHECK_STR(u.path, "/");

    CHECK_STATUS(ot_url_parse("https://host/a%20b?x=%2F", &u), OT_URL_OK);
    CHECK_STR(u.path, "/a%20b");
    CHECK_STR(u.query, "x=%2F");

    {
        const char *bad[] = {
            "ftp://example.com/x",
            "//example.com/x",
            "/x",
            "",
            "1http://example.com/",
            "http://",
            "http:///x",
            "http://:80/",
            "http://host:/x",
            "http://host:abc/x",
            "http://host:65536/x",
            "http://host:0/x",
            "http:/host",
            "http:host",
            "http://ho st/x",
            "http://host/%zz",
            "http://host/a|b",
            "http://host/a\\b",
            "http://host/a\xc3\xa9",
            "http://host/a\x7f",
            "http://user@@host/x",
            "http://[::1/x",
            "http://[::1]x/y",
            "http://host:80:90/x",
            "://host/"
        };
        size_t i;
        for (i = 0; i < sizeof bad / sizeof bad[0]; ++i) {
            memset(&u, 0x5a, sizeof u);
            status = ot_url_parse(bad[i], &u);
            if (status == OT_URL_OK) {
                fprintf(stderr, "bad url accepted: \"%s\"\n", bad[i]);
                ++failures;
            }
            CHECK(u.host[0] == '\0');
            CHECK(u.path[0] == '\0');
        }
    }

    CHECK_STATUS(ot_url_parse("ftp://example.com/x", &u), OT_URL_ERR_SCHEME);
    CHECK_STATUS(ot_url_parse("//example.com/x", &u), OT_URL_ERR_SCHEME);
    CHECK_STATUS(ot_url_parse("http://", &u), OT_URL_ERR_HOST);
    CHECK_STATUS(ot_url_parse("http:///x", &u), OT_URL_ERR_HOST);
    CHECK_STATUS(ot_url_parse("http://host:/x", &u), OT_URL_ERR_PORT);
    CHECK_STATUS(ot_url_parse("http://host:65536/x", &u), OT_URL_ERR_PORT);
    CHECK_STATUS(ot_url_parse("http:/host", &u), OT_URL_ERR_MALFORMED);
    CHECK_STATUS(ot_url_parse("http://host/%zz", &u), OT_URL_ERR_MALFORMED);
    memset(&u, 0x5a, sizeof u);
    CHECK_STATUS(ot_url_parse(NULL, &u), OT_URL_ERR_ARG);
    CHECK(u.host[0] == '\0');
    CHECK_STATUS(ot_url_parse("http://host/", NULL), OT_URL_ERR_ARG);
}

static void test_query_encoding(void) {
    char out[128];
    ot_url_status_t status;

    status = ot_url_query_encode("AZaz09-._~", out, sizeof out);
    CHECK_STATUS(status, OT_URL_OK);
    CHECK_STR(out, "AZaz09-._~");

    status = ot_url_query_encode("a b&c=d/\xc3\xa9", out, sizeof out);
    CHECK_STATUS(status, OT_URL_OK);
    CHECK_STR(out, "a%20b%26c%3Dd%2F%C3%A9");

    status = ot_url_query_encode("%", out, sizeof out);
    CHECK_STATUS(status, OT_URL_OK);
    CHECK_STR(out, "%25");

    status = ot_url_query_encode("", out, sizeof out);
    CHECK_STATUS(status, OT_URL_OK);
    CHECK_STR(out, "");

    out[0] = 'x';
    status = ot_url_query_encode("a b", out, 6);
    CHECK_STATUS(status, OT_URL_OK);
    CHECK_STR(out, "a%20b");

    out[0] = 'x';
    status = ot_url_query_encode("a b", out, 5);
    CHECK_STATUS(status, OT_URL_ERR_TRUNCATED);
    CHECK(out[0] == '\0');

    out[0] = 'x';
    status = ot_url_query_encode(NULL, out, sizeof out);
    CHECK_STATUS(status, OT_URL_ERR_ARG);
    CHECK(out[0] == '\0');
    CHECK_STATUS(ot_url_query_encode("x", out, 0), OT_URL_ERR_ARG);
    CHECK_STATUS(ot_url_query_encode("x", NULL, sizeof out), OT_URL_ERR_ARG);

    status = ot_url_query_decode("a%20b%26c%3Dd%2F%C3%A9", out, sizeof out);
    CHECK_STATUS(status, OT_URL_OK);
    CHECK_STR(out, "a b&c=d/\xc3\xa9");

    status = ot_url_query_decode("a+b", out, sizeof out);
    CHECK_STATUS(status, OT_URL_OK);
    CHECK_STR(out, "a b");

    status = ot_url_query_decode("%2B", out, sizeof out);
    CHECK_STATUS(status, OT_URL_OK);
    CHECK_STR(out, "+");

    status = ot_url_query_decode("%2520", out, sizeof out);
    CHECK_STATUS(status, OT_URL_OK);
    CHECK_STR(out, "%20");

    status = ot_url_query_decode("", out, sizeof out);
    CHECK_STATUS(status, OT_URL_OK);
    CHECK_STR(out, "");

    out[0] = 'x';
    status = ot_url_query_decode("a%20b", out, 3);
    CHECK_STATUS(status, OT_URL_ERR_TRUNCATED);
    CHECK(out[0] == '\0');

    status = ot_url_query_decode("%ZZ", out, sizeof out);
    CHECK_STATUS(status, OT_URL_ERR_MALFORMED);
    CHECK(out[0] == '\0');
    status = ot_url_query_decode("%2", out, sizeof out);
    CHECK_STATUS(status, OT_URL_ERR_MALFORMED);
    CHECK(out[0] == '\0');
    status = ot_url_query_decode("%", out, sizeof out);
    CHECK_STATUS(status, OT_URL_ERR_MALFORMED);
    CHECK(out[0] == '\0');
    status = ot_url_query_decode("%00", out, sizeof out);
    CHECK_STATUS(status, OT_URL_ERR_MALFORMED);
    CHECK(out[0] == '\0');

    status = ot_url_query_decode(NULL, out, sizeof out);
    CHECK_STATUS(status, OT_URL_ERR_ARG);
    CHECK(out[0] == '\0');
}

static void test_query_get(void) {
    const char *url =
        "https://api.example.com/v1/tracks?client_id=abc%20123&client_id=def&token=a%3Db%26c"
        "&empty=&flag&plus=a+b&plus2=a%2Bb&na%6De=decodedname&encodedvalue=na%6De"
        "&path=%2Fx%3Fy%3D1&double=%2520&calc=1%2B1&token2=a=b%3Dc&bad=%ZZ&good=ok"
        "#frag?client_id=ignored";
    char out[128];
    ot_url_status_t status;

    status = ot_url_query_get(url, "client_id", 0, out, sizeof out);
    CHECK_STATUS(status, OT_URL_OK);
    CHECK_STR(out, "abc 123");
    status = ot_url_query_get(url, "client_id", 1, out, sizeof out);
    CHECK_STATUS(status, OT_URL_OK);
    CHECK_STR(out, "def");
    status = ot_url_query_get(url, "client_id", 2, out, sizeof out);
    CHECK_STATUS(status, OT_URL_ERR_NOT_FOUND);
    CHECK(out[0] == '\0');

    status = ot_url_query_get(url, "token", 0, out, sizeof out);
    CHECK_STATUS(status, OT_URL_OK);
    CHECK_STR(out, "a=b&c");

    status = ot_url_query_get(url, "empty", 0, out, sizeof out);
    CHECK_STATUS(status, OT_URL_OK);
    CHECK_STR(out, "");

    status = ot_url_query_get(url, "flag", 0, out, sizeof out);
    CHECK_STATUS(status, OT_URL_OK);
    CHECK_STR(out, "");

    status = ot_url_query_get(url, "plus", 0, out, sizeof out);
    CHECK_STATUS(status, OT_URL_OK);
    CHECK_STR(out, "a b");

    status = ot_url_query_get(url, "plus2", 0, out, sizeof out);
    CHECK_STATUS(status, OT_URL_OK);
    CHECK_STR(out, "a+b");

    status = ot_url_query_get(url, "name", 0, out, sizeof out);
    CHECK_STATUS(status, OT_URL_OK);
    CHECK_STR(out, "decodedname");

    status = ot_url_query_get(url, "encodedvalue", 0, out, sizeof out);
    CHECK_STATUS(status, OT_URL_OK);
    CHECK_STR(out, "name");

    status = ot_url_query_get(url, "path", 0, out, sizeof out);
    CHECK_STATUS(status, OT_URL_OK);
    CHECK_STR(out, "/x?y=1");

    status = ot_url_query_get(url, "double", 0, out, sizeof out);
    CHECK_STATUS(status, OT_URL_OK);
    CHECK_STR(out, "%20");

    status = ot_url_query_get(url, "calc", 0, out, sizeof out);
    CHECK_STATUS(status, OT_URL_OK);
    CHECK_STR(out, "1+1");

    status = ot_url_query_get(url, "token2", 0, out, sizeof out);
    CHECK_STATUS(status, OT_URL_OK);
    CHECK_STR(out, "a=b=c");

    status = ot_url_query_get(url, "bad", 0, out, sizeof out);
    CHECK_STATUS(status, OT_URL_ERR_MALFORMED);
    CHECK(out[0] == '\0');

    status = ot_url_query_get(url, "good", 0, out, sizeof out);
    CHECK_STATUS(status, OT_URL_OK);
    CHECK_STR(out, "ok");

    status = ot_url_query_get(url, "missing", 0, out, sizeof out);
    CHECK_STATUS(status, OT_URL_ERR_NOT_FOUND);
    CHECK(out[0] == '\0');

    status = ot_url_query_get(url, "Client_id", 0, out, sizeof out);
    CHECK_STATUS(status, OT_URL_ERR_NOT_FOUND);

    status = ot_url_query_get(url, "client_id", 4294967295u, out, sizeof out);
    CHECK_STATUS(status, OT_URL_ERR_NOT_FOUND);

    status = ot_url_query_get("https://example.com/path", "x", 0, out, sizeof out);
    CHECK_STATUS(status, OT_URL_ERR_NOT_FOUND);

    status = ot_url_query_get("https://example.com/path#frag?x=1", "x", 0, out, sizeof out);
    CHECK_STATUS(status, OT_URL_ERR_NOT_FOUND);

    status = ot_url_query_get("https://example.com/path?x=1#frag", "x", 0, out, sizeof out);
    CHECK_STATUS(status, OT_URL_OK);
    CHECK_STR(out, "1");

    status = ot_url_query_get("https://example.com/path?&&a=1&&", "a", 0, out, sizeof out);
    CHECK_STATUS(status, OT_URL_OK);
    CHECK_STR(out, "1");

    status = ot_url_query_get("https://example.com/path?", "x", 0, out, sizeof out);
    CHECK_STATUS(status, OT_URL_ERR_NOT_FOUND);

    status = ot_url_query_get("https://example.com/?ba%ZZd=x", "bad", 0, out, sizeof out);
    CHECK_STATUS(status, OT_URL_ERR_NOT_FOUND);

    status = ot_url_query_get("https://example.com/?x=hello", "x", 0, out, 6);
    CHECK_STATUS(status, OT_URL_OK);
    CHECK_STR(out, "hello");

    out[0] = 'x';
    status = ot_url_query_get("https://example.com/?x=hello", "x", 0, out, 5);
    CHECK_STATUS(status, OT_URL_ERR_TRUNCATED);
    CHECK(out[0] == '\0');

    out[0] = 'x';
    status = ot_url_query_get("https://example.com/?x=%00", "x", 0, out, sizeof out);
    CHECK_STATUS(status, OT_URL_ERR_MALFORMED);
    CHECK(out[0] == '\0');

    out[0] = 'x';
    status = ot_url_query_get(NULL, "x", 0, out, sizeof out);
    CHECK_STATUS(status, OT_URL_ERR_ARG);
    CHECK(out[0] == '\0');
    status = ot_url_query_get("https://example.com/?x=1", NULL, 0, out, sizeof out);
    CHECK_STATUS(status, OT_URL_ERR_ARG);
    status = ot_url_query_get("https://example.com/?x=1", "", 0, out, sizeof out);
    CHECK_STATUS(status, OT_URL_ERR_ARG);
    status = ot_url_query_get("https://example.com/?x=1", "x", 0, out, 0);
    CHECK_STATUS(status, OT_URL_ERR_ARG);
}

int main(void) {
    test_resolve_table();
    test_resolve_arguments_and_truncation();
    test_parse();
    test_query_encoding();
    test_query_get();
    if (failures != 0) {
        fprintf(stderr, "test_url: %d failures\n", failures);
        return 1;
    }
    printf("test_url: ok\n");
    return 0;
}
