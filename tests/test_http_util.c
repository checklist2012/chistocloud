/* the helpers live beside the transport, so link core/ot_http.c with OpenSSL */
#include "ot_http.h"

#include <stdint.h>
#include <sys/socket.h>
#include <unistd.h>
#include <stdio.h>
#include <string.h>

static unsigned int failures;
static unsigned int checks;

static void check(int condition, const char *message)
{
    checks++;
    if (!condition) {
        failures++;
        fprintf(stderr, "fail: %s\n", message);
    }
}

static void check_status(ot_http_status actual, ot_http_status expected, const char *message)
{
    checks++;
    if (actual != expected) {
        failures++;
        fprintf(stderr, "fail: %s (got %d, expected %d)\n", message, (int)actual,
                (int)expected);
    }
}

static void test_urls(void)
{
    ot_http_url url;

    check_status(ot_http_parse_url("https://api-v2.soundcloud.com/search/tracks?q=lofi&limit=1",
                                   0, &url), OT_HTTP_OK, "parse a normal https URL");
    check(strcmp(url.host, "api-v2.soundcloud.com") == 0, "host is parsed");
    check(url.port == 443u, "https defaults to port 443");
    check(url.secure == 1, "https is secure");
    check(strcmp(url.target, "/search/tracks?q=lofi&limit=1") == 0, "path and query are kept");

    check_status(ot_http_parse_url("HTTPS://Example.COM:8443/a/b", 0, &url), OT_HTTP_OK,
                 "scheme and host are case insensitive");
    check(strcmp(url.host, "example.com") == 0, "host is lowercased");
    check(url.port == 8443u, "an explicit port is parsed");
    check(strcmp(url.target, "/a/b") == 0, "the path is kept");

    check_status(ot_http_parse_url("https://example.com", 0, &url), OT_HTTP_OK,
                 "an empty path becomes a slash");
    check(strcmp(url.target, "/") == 0, "empty path target");
    check_status(ot_http_parse_url("https://example.com?x=1", 0, &url), OT_HTTP_OK,
                 "a query without a path is accepted");
    check(strcmp(url.target, "/?x=1") == 0, "query target starts with a slash");
    check_status(ot_http_parse_url("https://example.com/a#fragment", 0, &url), OT_HTTP_OK,
                 "a fragment is ignored");
    check(strcmp(url.target, "/a") == 0, "fragment is removed");

    check_status(ot_http_parse_url("https://[2001:db8::1]:9443/x?y", 0, &url), OT_HTTP_OK,
                 "IPv6 literal URL");
    check(strcmp(url.host, "2001:db8::1") == 0, "IPv6 host keeps no brackets");
    check(url.port == 9443u, "IPv6 port is parsed");
    check(strcmp(url.target, "/x?y") == 0, "IPv6 target is parsed");

    check_status(ot_http_parse_url("http://example.com/", 0, &url), OT_HTTP_ERR_SCHEME,
                 "plain http is refused by default");
    check_status(ot_http_parse_url("http://example.com/", 1, &url), OT_HTTP_OK,
                 "plain http is accepted for the local host probe");
    check(url.port == 80u, "http defaults to port 80");
    check(url.secure == 0, "http is not marked secure");
    check_status(ot_http_parse_url("ftp://example.com/", 1, &url), OT_HTTP_ERR_SCHEME,
                 "unsupported schemes are refused");
    check_status(ot_http_parse_url("https://", 0, &url), OT_HTTP_ERR_URL, "missing host");
    check_status(ot_http_parse_url("https://user:pass@example.com/", 0, &url), OT_HTTP_ERR_URL,
                 "userinfo is refused");
    check_status(ot_http_parse_url("https://example.com:0/", 0, &url), OT_HTTP_ERR_URL,
                 "port zero is refused");
    check_status(ot_http_parse_url("https://example.com:65536/", 0, &url), OT_HTTP_ERR_URL,
                 "an out of range port is refused");
    check_status(ot_http_parse_url("https://example.com:/", 0, &url), OT_HTTP_ERR_URL,
                 "an empty port is refused");
    check_status(ot_http_parse_url("https://[2001:db8::1/", 0, &url), OT_HTTP_ERR_URL,
                 "an unterminated IPv6 literal is refused");
    check_status(ot_http_parse_url("https://exa mple.com/", 0, &url), OT_HTTP_ERR_URL,
                 "a space in the host is refused");
    check_status(ot_http_parse_url("https://example.com/a b", 0, &url), OT_HTTP_ERR_URL,
                 "a space in the target is refused");
    check_status(ot_http_parse_url("https://example.com/\x01", 0, &url), OT_HTTP_ERR_URL,
                 "a control byte in the target is refused");
    check_status(ot_http_parse_url("/relative", 0, &url), OT_HTTP_ERR_URL,
                 "a relative URL is refused");
    check_status(ot_http_parse_url("", 0, &url), OT_HTTP_ERR_URL, "an empty URL is refused");
}

static void test_locations(void)
{
    char out[OT_HTTP_MAX_URL_LENGTH + 1u];
    static const char base[] = "https://example.com/a/b/page?old=1";

    check_status(ot_http_resolve_location(base, "https://other.test/x?y=2", out, sizeof(out)),
                 OT_HTTP_OK, "absolute Location");
    check(strcmp(out, "https://other.test/x?y=2") == 0, "absolute Location is kept");

    check_status(ot_http_resolve_location(base, "/root", out, sizeof(out)), OT_HTTP_OK,
                 "absolute path Location");
    check(strcmp(out, "https://example.com/root") == 0, "absolute path drops the old query");

    check_status(ot_http_resolve_location(base, "next", out, sizeof(out)), OT_HTTP_OK,
                 "relative path Location");
    check(strcmp(out, "https://example.com/a/b/next") == 0, "relative path is merged");

    check_status(ot_http_resolve_location(base, "../next?x=1", out, sizeof(out)), OT_HTTP_OK,
                 "dot segments and query Location");
    check(strcmp(out, "https://example.com/a/next?x=1") == 0,
          "dot segments are removed and the new query is kept");

    check_status(ot_http_resolve_location(base, "?new=2", out, sizeof(out)), OT_HTTP_OK,
                 "query-only Location");
    check(strcmp(out, "https://example.com/a/b/page?new=2") == 0,
          "query-only Location keeps the path");

    check_status(ot_http_resolve_location(base, "//cdn.test/file", out, sizeof(out)), OT_HTTP_OK,
                 "network-path Location");
    check(strcmp(out, "https://cdn.test/file") == 0, "network-path Location keeps the scheme");

    check_status(ot_http_resolve_location(base, "#fragment", out, sizeof(out)), OT_HTTP_OK,
                 "fragment-only Location");
    check(strcmp(out, "https://example.com/a/b/page?old=1") == 0,
          "fragment-only Location drops only the fragment");

    check_status(ot_http_resolve_location(base, "./", out, sizeof(out)), OT_HTTP_OK,
                 "dot directory Location");
    check(strcmp(out, "https://example.com/a/b/") == 0, "dot directory is resolved");

    check_status(ot_http_resolve_location(base, "http://plain.test/", out, sizeof(out)),
                 OT_HTTP_OK, "plain http Location is resolved for the caller to reject");
    check(strcmp(out, "http://plain.test/") == 0, "plain http Location is reported");

    check_status(ot_http_resolve_location(base, "ftp://other.test/", out, sizeof(out)),
                 OT_HTTP_ERR_SCHEME, "an unsupported Location scheme is refused");
    check_status(ot_http_resolve_location(base, "", out, sizeof(out)), OT_HTTP_ERR_ARGUMENT,
                 "an empty Location is refused");
    check_status(ot_http_resolve_location(base, "has space", out, sizeof(out)),
                 OT_HTTP_ERR_URL, "a Location with a space is refused");
}

static void test_status_lines(void)
{
    int status = 0;
    char version[9];

    check_status(ot_http_parse_status_line("HTTP/1.1 200 OK", 15u, &status, version,
                                           sizeof(version)), OT_HTTP_OK, "parse a status line");
    check(status == 200, "status 200");
    check(strcmp(version, "HTTP/1.1") == 0, "HTTP/1.1 version");
    check_status(ot_http_parse_status_line("HTTP/1.0 404 Not Found", 22u, &status, version,
                                           sizeof(version)), OT_HTTP_OK, "HTTP/1.0 status line");
    check(status == 404, "status 404");
    check(strcmp(version, "HTTP/1.0") == 0, "HTTP/1.0 version");
    check_status(ot_http_parse_status_line("HTTP/1.1 204", 12u, &status, NULL, 0u),
                 OT_HTTP_OK, "a missing reason is accepted");
    check(status == 204, "status 204");
    check_status(ot_http_parse_status_line("HTTP/1.1 200 ", 13u, &status, NULL, 0u),
                 OT_HTTP_OK, "an empty reason is accepted");
    check_status(ot_http_parse_status_line("HTTP/2.0 200 OK", 15u, &status, NULL, 0u),
                 OT_HTTP_ERR_PROTOCOL, "HTTP/2 is refused");
    check_status(ot_http_parse_status_line("HTTP/1.1 99 OK", 14u, &status, NULL, 0u),
                 OT_HTTP_ERR_PROTOCOL, "a short status code is refused");
    check_status(ot_http_parse_status_line("HTTP/1.1 600 OK", 15u, &status, NULL, 0u),
                 OT_HTTP_ERR_PROTOCOL, "an out of range status code is refused");
    check_status(ot_http_parse_status_line("HTTP/1.1 20X OK", 15u, &status, NULL, 0u),
                 OT_HTTP_ERR_PROTOCOL, "a non numeric status code is refused");
    check_status(ot_http_parse_status_line("HTTP/1.1 200OK", 13u, &status, NULL, 0u),
                 OT_HTTP_ERR_PROTOCOL, "a missing reason separator is refused");
    check_status(ot_http_parse_status_line("HTTP/1.1 200 O\x01K", 16u, &status, NULL, 0u),
                 OT_HTTP_ERR_PROTOCOL, "a control byte in the reason is refused");
    check_status(ot_http_parse_status_line("HTTP/1.1 200 OK", 15u, &status, version, 5u),
                 OT_HTTP_ERR_ARGUMENT, "a short version buffer is refused");
    check_status(ot_http_parse_status_line("", 0u, &status, NULL, 0u),
                 OT_HTTP_ERR_PROTOCOL, "an empty status line is refused");
}

static void test_chunk_sizes(void)
{
    uint64_t size = 0;

    check_status(ot_http_parse_chunk_size("0", 1u, &size), OT_HTTP_OK, "zero chunk");
    check(size == 0, "zero chunk size");
    check_status(ot_http_parse_chunk_size("1a", 2u, &size), OT_HTTP_OK, "lowercase hex chunk");
    check(size == 26u, "lowercase hex value");
    check_status(ot_http_parse_chunk_size("FF", 2u, &size), OT_HTTP_OK, "uppercase hex chunk");
    check(size == 255u, "uppercase hex value");
    check_status(ot_http_parse_chunk_size("10;name=value", 13u, &size), OT_HTTP_OK,
                 "chunk extension");
    check(size == 16u, "chunk extension keeps the size");
    check_status(ot_http_parse_chunk_size("", 0u, &size), OT_HTTP_ERR_BODY, "empty chunk line");
    check_status(ot_http_parse_chunk_size("-1", 2u, &size), OT_HTTP_ERR_BODY,
                 "a negative chunk is refused");
    check_status(ot_http_parse_chunk_size("1g", 2u, &size), OT_HTTP_ERR_BODY,
                 "a non hex chunk is refused");
    check_status(ot_http_parse_chunk_size("10 ", 3u, &size), OT_HTTP_ERR_BODY,
                 "trailing whitespace without an extension is refused");
    check_status(ot_http_parse_chunk_size("10000000000000000", 17u, &size), OT_HTTP_ERR_BODY,
                 "an overflowing chunk size is refused");
    check_status(ot_http_parse_chunk_size("1;bad\x01", 7u, &size), OT_HTTP_ERR_BODY,
                 "a control byte in a chunk extension is refused");
}

static int cancel_before_connect(void *context)
{
    (void)context;
    return 1;
}

static void test_request_headers(void)
{
    ot_http_request request;
    ot_http_response response;
    const char *headers[66];
    const char *short_list[] = {"Accept: application/json", NULL};
    char error[128];

    ot_http_request_init(&request);
    ot_http_response_init(&response);
    request.url = "https://127.0.0.1/";
    request.ca_file = "resources/cacert.pem";
    request.is_cancelled = cancel_before_connect;
    request.headers = headers;
    for (size_t i = 0; i < 65; i++) headers[i] = "X-Test: value";
    headers[65] = NULL;
    headers[0] = NULL;
    check_status(ot_http_perform(&request, &response, error, sizeof(error)),
                 OT_HTTP_ERR_CANCELLED, "empty list ignores unused header slots");
    headers[0] = "Accept: application/json";
    headers[1] = "User-Agent: Overtone";
    headers[2] = NULL;
    check_status(ot_http_perform(&request, &response, error, sizeof(error)),
                 OT_HTTP_ERR_CANCELLED, "chart headers end at the first null");
    headers[2] = "X-Test: value";
    check_status(ot_http_perform(&request, &response, error, sizeof(error)),
                 OT_HTTP_ERR_ARGUMENT, "reject 65 request headers");
    headers[64] = NULL;
    check_status(ot_http_perform(&request, &response, error, sizeof(error)),
                 OT_HTTP_ERR_CANCELLED, "accept 64 request headers");
    request.headers = short_list;
    check_status(ot_http_perform(&request, &response, error, sizeof(error)),
                 OT_HTTP_ERR_CANCELLED, "short list needs no padding");
    ot_http_response_free(&response);
}

static ot_http_status tunnel_connect(void *context, const char *host, uint16_t port, int timeout, int *fd)
{
    check(strcmp(host, "audio.invalid") == 0 && port == 8080, "route receives original host before DNS");
    check(timeout > 0 && timeout <= 5000 && *fd == -1, "route has bounded time and no socket");
    if (!context) return OT_HTTP_ERR_CONNECT_TIMEOUT;
    *fd = *(int *)context;
    return OT_HTTP_OK;
}

static void test_tunnel(void)
{
    ot_http_request request;
    ot_http_response response;
    char error[128];
    int pair[2];
    const char reply[] = "HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok";

    ot_http_request_init(&request);
    ot_http_response_init(&response);
    request.url = "http://audio.invalid:8080/music";
    request.allow_plain_http = 1;
    request.max_response = 2;
    request.ca_file = "resources/cacert.pem";
    request.connect_timeout_ms = 5000;
    ot_http_set_connector(tunnel_connect, NULL);
    check_status(ot_http_perform(&request, &response, error, sizeof(error)),
                 OT_HTTP_ERR_CONNECT_TIMEOUT, "blocked tunnel never falls back to direct DNS");
    if (socketpair(AF_UNIX, SOCK_STREAM, 0, pair) == 0) {
        check(write(pair[1], reply, sizeof(reply) - 1) == (ssize_t)sizeof(reply) - 1, "fixture response");
        ot_http_set_connector(tunnel_connect, pair);
        check_status(ot_http_perform(&request, &response, error, sizeof(error)),
                     OT_HTTP_OK, "HTTP through a tunnel descriptor");
        check(response.body_length == 2 && !memcmp(response.body, "ok", 2), "tunnel body");
        close(pair[1]);
    } else {
        check(0, "create tunnel pair");
    }
    ot_http_set_connector(NULL, NULL);
    ot_http_response_free(&response);
}

static int save_piece(void *context, const uint8_t *data, size_t length)
{
    return context && fwrite(data, 1, length, context) == length;
}

static void test_download(void)
{
    const struct {
        const char *reply;
        ot_http_status expected;
    } cases[] = {
        {"HTTP/1.1 200 OK\r\nContent-Length: 4\r\n\r\ntest", OT_HTTP_OK},
        {"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n2\r\nte\r\n2\r\nst\r\n0\r\n\r\n", OT_HTTP_OK},
        {"HTTP/1.1 200 OK\r\n\r\ntest", OT_HTTP_OK},
        {"HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\n", OT_HTTP_ERR_TOO_LARGE},
        {"HTTP/1.1 200 OK\r\nContent-Length: 4\r\n\r\nte", OT_HTTP_ERR_IO},
        {"HTTP/1.1 200 OK\r\nContent-Length: 4\r\n\r\ntest", OT_HTTP_ERR_IO}
    };
    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); ++i) {
        int pair[2];
        char error[128], saved[4];
        ot_http_request request;
        ot_http_response response;
        FILE *file = tmpfile();
        if (!file || socketpair(AF_UNIX, SOCK_STREAM, 0, pair) != 0) {
            if (file) fclose(file);
            check(0, "create download fixture");
            return;
        }
        ot_http_request_init(&request);
        ot_http_response_init(&response);
        request.url = "http://audio.invalid:8080/file";
        request.allow_plain_http = 1;
        request.max_response = sizeof(saved);
        request.write_body = save_piece;
        request.write_context = i == 5 ? NULL : file;
        request.ca_file = "resources/cacert.pem";
        request.connect_timeout_ms = 5000;
        size_t size = strlen(cases[i].reply);
        check(write(pair[1], cases[i].reply, size) == (ssize_t)size, "download response");
        check(shutdown(pair[1], SHUT_WR) == 0, "end download response");
        ot_http_set_connector(tunnel_connect, pair);
        check_status(ot_http_perform(&request, &response, error, sizeof(error)), cases[i].expected, "download status");
        ot_http_set_connector(NULL, NULL);
        if (cases[i].expected == OT_HTTP_OK) {
            check(!response.body && response.body_length == sizeof(saved), "download stays out of memory");
            rewind(file);
            check(fread(saved, 1, sizeof(saved), file) == sizeof(saved) && !memcmp(saved, "test", 4), "saved bytes");
        }
        ot_http_response_free(&response);
        close(pair[1]);
        fclose(file);
    }
}

/* A redirected download must consult the per-hop allowlist before any new
   connection. Entire fixture runs on a socketpair; no real service involved. */
static int reject_download_redirect(void *context, const char *target)
{
    int *called = context;
    (*called)++;
    check(strcmp(target, "https://blocked.invalid/file") == 0, "redirect validator receives resolved target");
    return 0;
}

static void test_download_redirect_policy(void)
{
    int pair[2], called = 0;
    char error[128];
    ot_http_request request;
    ot_http_response response;
    const char reply[] = "HTTP/1.1 302 Found\r\nLocation: https://blocked.invalid/file\r\nContent-Length: 0\r\n\r\n";
    if (socketpair(AF_UNIX, SOCK_STREAM, 0, pair) != 0) {
        check(0, "create redirect fixture");
        return;
    }
    ot_http_request_init(&request);
    ot_http_response_init(&response);
    request.url = "http://audio.invalid:8080/file";
    request.allow_plain_http = 1;
    request.max_response = 16;
    request.ca_file = "resources/cacert.pem";
    request.connect_timeout_ms = 5000;
    request.allow_redirect = reject_download_redirect;
    request.redirect_context = &called;
    check(write(pair[1], reply, sizeof(reply) - 1) == (ssize_t)sizeof(reply) - 1, "redirect response");
    check(shutdown(pair[1], SHUT_WR) == 0, "end redirect response");
    ot_http_set_connector(tunnel_connect, pair);
    check_status(ot_http_perform(&request, &response, error, sizeof(error)), OT_HTTP_ERR_REDIRECT,
        "rejected download redirect is never followed");
    check(called == 1, "validator called once");
    ot_http_set_connector(NULL, NULL);
    ot_http_response_free(&response);
    close(pair[1]);
}

int main(void)
{
    test_tunnel();
    test_download();
    test_download_redirect_policy();
    test_request_headers();
    test_urls();
    test_locations();
    test_status_lines();
    test_chunk_sizes();
    printf("%u checks, %u failures\n", checks, failures);
    return failures == 0 ? 0 : 1;
}
