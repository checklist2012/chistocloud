#include "ot_http.h"
#include <arpa/inet.h>
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

int main(void) {
    int server = socket(AF_INET, SOCK_STREAM, 0);
    assert(server >= 0);
    struct sockaddr_in address = {0};
    address.sin_family = AF_INET;
    address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    assert(bind(server, (struct sockaddr *)&address, sizeof(address)) == 0);
    socklen_t length = sizeof(address);
    assert(getsockname(server, (struct sockaddr *)&address, &length) == 0);
    assert(listen(server, 1) == 0);
    pid_t child = fork();
    assert(child >= 0);
    if (!child) {
        alarm(5);
        int client = accept(server, NULL, NULL);
        assert(client >= 0);
        char input[4096] = {0};
        size_t used = 0;
        while (!strstr(input, "\r\n\r\n{}")) {
            ssize_t n = read(client, input + used, sizeof(input) - used - 1);
            assert(n > 0);
            used += (size_t)n;
        }
        const char reply[] = "HTTP/1.1 307 Temporary Redirect\r\nLocation: https://127.0.0.1:1/other\r\nContent-Length: 0\r\n\r\n";
        size_t sent = 0;
        while (sent < sizeof(reply) - 1) {
            ssize_t n = write(client, reply + sent, sizeof(reply) - 1 - sent);
            assert(n > 0);
            sent += (size_t)n;
        }
        close(client);
        close(server);
        _exit(0);
    }
    close(server);
    char url[96], error[128];
    int written = snprintf(url, sizeof(url), "http://127.0.0.1:%u/pairing/sign-in", (unsigned)ntohs(address.sin_port));
    assert(written > 0 && (size_t)written < sizeof(url));
    ot_http_request request;
    ot_http_response response;
    ot_http_request_init(&request);
    ot_http_response_init(&response);
    request.url = url;
    request.ca_file = "resources/cacert.pem";
    request.allow_plain_http = 1;
    request.reject_redirects = 1;
    request.method = "POST";
    request.body = (const uint8_t *)"{}";
    request.body_length = 2;
    request.overall_timeout_ms = 3000;
    assert(ot_http_perform(&request, &response, error, sizeof(error)) == OT_HTTP_ERR_REDIRECT);
    ot_http_response_free(&response);
    int status;
    assert(waitpid(child, &status, 0) == child && WIFEXITED(status) && WEXITSTATUS(status) == 0);
    return 0;
}
