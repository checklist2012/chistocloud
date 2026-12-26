#include "ot_stream.h"
#include <assert.h>
#include <stddef.h>

int main(void) {
    assert(ot_stream_is_preview(1, 0, 0));
    assert(ot_stream_is_preview(0, 30, 180));
    assert(!ot_stream_is_preview(0, 0, 180));
    assert(!ot_stream_is_preview(0, 178.5, 180));
    assert(ot_stream_classify("progressive", "audio/mpeg", NULL) == OT_STREAM_MP3);
    assert(ot_stream_classify("progressive", "audio/mpegurl", NULL) == OT_STREAM_UNSUPPORTED);
    const char *aac = "audio/mp4; codecs=\"mp4a.40.2\"";
    assert(ot_stream_classify("hls", aac, "aac_96k") == OT_STREAM_AAC);
    assert(ot_stream_classify("HLS", "audio/mp4", "aac_160k") == OT_STREAM_AAC);
    assert(ot_stream_classify("hls", "audio/mpegurl", "abr_sq") == OT_STREAM_ADAPTIVE);
    assert(ot_stream_classify("hls", "audio/mpegurl", NULL) == OT_STREAM_UNSUPPORTED);
    assert(ot_stream_classify("hls", "audio/mp4; codecs=mp4a.40.29", NULL) == OT_STREAM_UNSUPPORTED);
    assert(ot_stream_classify("hls", "audio/mpeg", "mp3_1_0") == OT_STREAM_UNSUPPORTED);
    assert(ot_stream_classify("progressive", aac, NULL) == OT_STREAM_UNSUPPORTED);
    assert(ot_stream_classify("cbc-encrypted-hls", aac, "aac_160k") == OT_STREAM_ENCRYPTED);
    assert(ot_stream_classify("ctr-encrypted-hls", "audio/mpegurl", "abr_sq") == OT_STREAM_ENCRYPTED);
    assert(ot_stream_classify(NULL, NULL, NULL) == OT_STREAM_UNSUPPORTED);
    const char *standard = "https://playback.media-streaming.soundcloud.cloud/160/playlist.m3u8?x=1";
    const char *low = "https://playback.media-streaming.soundcloud.cloud/96/playlist.m3u8";
    assert(ot_stream_select_aac(standard, low, 0) == 160);
    assert(ot_stream_select_aac(standard, low, 1) == 96);
    assert(ot_stream_select_aac(NULL, low, 0) == 96);
    assert(ot_stream_select_aac(standard, "", 1) == 160);
    assert(ot_stream_select_aac("http://example.org/a", low, 0) == 96);
    assert(ot_stream_select_aac("https://example.org:8080/a", "/relative", 0) == 0);
    assert(ot_stream_select_aac(NULL, NULL, 1) == 0);
    return 0;
}
