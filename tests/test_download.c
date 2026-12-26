#include "ot_download.h"
#include "ot_http.h"
#include <assert.h>

int main(void) {
    assert(ot_http_retryable_read(OT_HTTP_ERR_IO));
    assert(ot_http_retryable_read(OT_HTTP_ERR_TIMEOUT));
    assert(ot_http_retryable_read(OT_HTTP_ERR_TLS_TIMEOUT));
    assert(!ot_http_retryable_read(OT_HTTP_ERR_CERTIFICATE));
    assert(!ot_http_retryable_read(OT_HTTP_ERR_REDIRECT));
    assert(!ot_http_retryable_read(OT_HTTP_ERR_TOO_LARGE));
    assert(!ot_http_retryable_read(OT_HTTP_OK));
    assert(ot_http_retryable_get(OT_HTTP_OK, 502));
    assert(ot_http_retryable_get(OT_HTTP_OK, 504));
    assert(ot_http_retryable_get(OT_HTTP_ERR_IO_TIMEOUT, 0));
    assert(!ot_http_retryable_get(OT_HTTP_OK, 200));
    assert(!ot_http_retryable_get(OT_HTTP_OK, 401));
    assert(!ot_http_retryable_get(OT_HTTP_OK, 403));
    assert(!ot_http_retryable_get(OT_HTTP_OK, 429));
    assert(!ot_http_retryable_get(OT_HTTP_OK, 503));
    assert(!ot_http_retryable_get(OT_HTTP_ERR_CERTIFICATE, 502));
    assert(!ot_http_retryable_get(OT_HTTP_ERR_CANCELLED, 504));
    assert(ot_http_retry_room(30000, 0, 500));
    assert(ot_http_retry_room(30000, 28500, 500));
    assert(!ot_http_retry_room(30000, 28501, 500));
    assert(!ot_http_retry_room(30000, 31000, 500));
    assert(!ot_http_retry_room(30000, -1, 500));
    assert(ot_download_duration_ok(180.0, 179.0));
    assert(ot_download_duration_ok(10.0, 10.0));
    assert(!ot_download_duration_ok(180.0, 30.0));
    assert(!ot_download_duration_ok(45.0, 30.0));
    assert(!ot_download_duration_ok(180.0, NAN));
    assert(!ot_download_duration_ok(180.0, 0.0));
    const uint8_t wave[] = "RIFF\x12\0\0\0WAVEfmt ";
    const uint8_t mp3[] = {0xff, 0xfb, 0x90, 0, 0, 0, 0, 0, 0, 0, 0, 0};
    assert(!strcmp(ot_download_extension(wave, sizeof(wave)), "wav"));
    assert(!strcmp(ot_download_extension(mp3, sizeof(mp3)), "mp3"));
    assert(!strcmp(ot_download_extension((const uint8_t *)"....ftypM4A ", 12), "m4a"));
    assert(!ot_download_extension((const uint8_t *)"<html>Error!", 12));
    assert(!ot_download_extension((const uint8_t *)"RIFF....WEBP", 12));
    assert(!ot_download_extension(NULL, 12));
    for (size_t i = 0; i < 12; ++i) assert(!ot_download_extension(wave, i));
    return 0;
}
