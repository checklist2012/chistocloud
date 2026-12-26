#ifndef OT_STREAM_H
#define OT_STREAM_H

typedef enum {
    OT_STREAM_UNSUPPORTED,
    OT_STREAM_ENCRYPTED,
    OT_STREAM_AAC,
    OT_STREAM_ADAPTIVE,
    OT_STREAM_MP3
} ot_stream_format;

int ot_stream_is_preview(int snipped, double duration, double full_duration);
ot_stream_format ot_stream_classify(const char *protocol, const char *mime, const char *preset);

/* returns the selected bitrate in kbit/s or zero when neither URL is usable */
int ot_stream_select_aac(const char *standard, const char *low, int prefer_low);

#endif
