#include "ot_stream.h"
#include "ot_url.h"
#include <string.h>
#include <strings.h>

static int media_type(const char *mime, const char *type) {
    size_t n = strlen(type);
    return !strncasecmp(mime, type, n) && (!mime[n] || mime[n] == ';' || mime[n] == ' ');
}

int ot_stream_is_preview(int snipped, double duration, double full_duration) {
    return snipped || (duration > 0 && duration < full_duration - 1.5);
}

ot_stream_format ot_stream_classify(const char *protocol, const char *mime, const char *preset) {
    if (!protocol || !mime) return OT_STREAM_UNSUPPORTED;
    if (!strcasecmp(protocol, "cbc-encrypted-hls") || !strcasecmp(protocol, "ctr-encrypted-hls"))
        return OT_STREAM_ENCRYPTED;
    if (!strcasecmp(protocol, "progressive") && media_type(mime, "audio/mpeg")) return OT_STREAM_MP3;
    if (strcasecmp(protocol, "hls")) return OT_STREAM_UNSUPPORTED;
    if (media_type(mime, "audio/mp4")) {
        const char *params = strchr(mime, ';');
        if (!params) return OT_STREAM_AAC;
        for (const char *p = params; *p; p++) {
            if (strncasecmp(p, "codecs", 6)) continue;
            p += 6;
            while (*p == ' ') p++;
            if (*p != '=') return OT_STREAM_UNSUPPORTED;
            p++;
            while (*p == ' ') p++;
            if (*p == '"') p++;
            if (strncasecmp(p, "mp4a.40.2", 9)) return OT_STREAM_UNSUPPORTED;
            p += 9;
            return !*p || *p == '"' || *p == ';' || *p == ' ' ? OT_STREAM_AAC : OT_STREAM_UNSUPPORTED;
        }
        return OT_STREAM_AAC;
    }
    /* abr_sq describes the playlist, the init segment still has to pass the AAC-LC check */
    if (preset && !strcmp(preset, "abr_sq") &&
        (media_type(mime, "audio/mpegurl") || media_type(mime, "application/vnd.apple.mpegurl")))
        return OT_STREAM_ADAPTIVE;
    return OT_STREAM_UNSUPPORTED;
}

static int valid_playlist(const char *url) {
    ot_url_t parsed;
    return url && ot_url_parse(url, &parsed) == OT_URL_OK &&
           parsed.scheme == OT_URL_SCHEME_HTTPS && parsed.path[0] &&
           (!parsed.port || parsed.port == 443);
}

int ot_stream_select_aac(const char *standard, const char *low, int prefer_low) {
    if (prefer_low && valid_playlist(low)) return 96;
    if (valid_playlist(standard)) return 160;
    return !prefer_low && valid_playlist(low) ? 96 : 0;
}
