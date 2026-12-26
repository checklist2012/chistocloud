#include "ot_playback.h"

#include <math.h>

static int playback_time_ok(const ot_playback_t *p, double now) {
    return p && isfinite(now) && now >= 0.0 && now >= p->anchor_time;
}

static int playback_duration_ok(double duration) {
    return isfinite(duration) && duration >= 0.0;
}

static double playback_clamp(const ot_playback_t *p, double position) {
    if (p->duration > 0.0 && position > p->duration) return p->duration;
    return position;
}

static void playback_hold(ot_playback_t *p, double now) {
    p->position = ot_playback_effective_position(p, now);
    p->anchor_time = now;
}

ot_playback_status_t ot_playback_reset(ot_playback_t *p, double now, double duration) {
    if (!p || !isfinite(now) || now < 0.0) return OT_PLAYBACK_ERR_ARG;
    if (!playback_duration_ok(duration)) return OT_PLAYBACK_ERR_ARG;
    p->state = OT_PLAYBACK_PAUSED;
    p->position = 0.0;
    p->anchor_time = now;
    p->duration = duration > 0.0 ? duration : 0.0;
    return OT_PLAYBACK_OK;
}

ot_playback_status_t ot_playback_play(ot_playback_t *p, double now) {
    if (!playback_time_ok(p, now)) return OT_PLAYBACK_ERR_ARG;
    if (p->state == OT_PLAYBACK_PAUSED) {
        p->state = OT_PLAYBACK_PLAYING;
        p->anchor_time = now;
        return OT_PLAYBACK_OK;
    }
    if (p->state == OT_PLAYBACK_PLAYING || p->state == OT_PLAYBACK_BUFFERING)
        return OT_PLAYBACK_OK;
    return OT_PLAYBACK_ERR_STATE;
}

ot_playback_status_t ot_playback_pause(ot_playback_t *p, double now) {
    if (!playback_time_ok(p, now)) return OT_PLAYBACK_ERR_ARG;
    if (p->state == OT_PLAYBACK_PLAYING || p->state == OT_PLAYBACK_BUFFERING) {
        playback_hold(p, now);
        p->state = OT_PLAYBACK_PAUSED;
        return OT_PLAYBACK_OK;
    }
    if (p->state == OT_PLAYBACK_PAUSED) return OT_PLAYBACK_OK;
    return OT_PLAYBACK_ERR_STATE;
}

ot_playback_status_t ot_playback_report_buffering(ot_playback_t *p, double now, int buffering) {
    if (!playback_time_ok(p, now)) return OT_PLAYBACK_ERR_ARG;
    if (buffering) {
        if (p->state == OT_PLAYBACK_PLAYING) {
            playback_hold(p, now);
            p->state = OT_PLAYBACK_BUFFERING;
            return OT_PLAYBACK_OK;
        }
        if (p->state == OT_PLAYBACK_BUFFERING) {
            playback_hold(p, now);
            return OT_PLAYBACK_OK;
        }
        return OT_PLAYBACK_ERR_STATE;
    }
    if (p->state == OT_PLAYBACK_BUFFERING) {
        playback_hold(p, now);
        p->state = OT_PLAYBACK_PLAYING;
        return OT_PLAYBACK_OK;
    }
    if (p->state == OT_PLAYBACK_PLAYING) return OT_PLAYBACK_OK;
    return OT_PLAYBACK_ERR_STATE;
}

ot_playback_status_t ot_playback_report_progress(ot_playback_t *p, double now, double position) {
    double current;
    if (!playback_time_ok(p, now)) return OT_PLAYBACK_ERR_ARG;
    if (!isfinite(position) || position < 0.0) return OT_PLAYBACK_ERR_ARG;
    if (p->state != OT_PLAYBACK_PLAYING) return OT_PLAYBACK_ERR_STATE;
    current = ot_playback_effective_position(p, now);
    if (position < current) return OT_PLAYBACK_ERR_STALE;
    p->position = playback_clamp(p, position);
    p->anchor_time = now;
    return OT_PLAYBACK_OK;
}

ot_playback_status_t ot_playback_report_duration(ot_playback_t *p, double now, double duration) {
    double current;
    if (!playback_time_ok(p, now)) return OT_PLAYBACK_ERR_ARG;
    if (!playback_duration_ok(duration)) return OT_PLAYBACK_ERR_ARG;
    current = ot_playback_effective_position(p, now);
    if (duration > 0.0 && current > duration) current = duration;
    p->duration = duration > 0.0 ? duration : 0.0;
    if (p->state == OT_PLAYBACK_ENDED && duration > 0.0) current = duration;
    p->position = current;
    p->anchor_time = now;
    return OT_PLAYBACK_OK;
}

ot_playback_status_t ot_playback_report_end(ot_playback_t *p, double now) {
    if (!playback_time_ok(p, now)) return OT_PLAYBACK_ERR_ARG;
    if (p->state == OT_PLAYBACK_FAILED) return OT_PLAYBACK_ERR_STATE;
    if (p->duration > 0.0) {
        p->position = p->duration;
    } else if (p->state != OT_PLAYBACK_ENDED) {
        p->position = ot_playback_effective_position(p, now);
    }
    p->anchor_time = now;
    p->state = OT_PLAYBACK_ENDED;
    return OT_PLAYBACK_OK;
}

ot_playback_status_t ot_playback_report_failure(ot_playback_t *p, double now) {
    if (!playback_time_ok(p, now)) return OT_PLAYBACK_ERR_ARG;
    p->position = ot_playback_effective_position(p, now);
    p->anchor_time = now;
    p->state = OT_PLAYBACK_FAILED;
    return OT_PLAYBACK_OK;
}

ot_playback_status_t ot_playback_seek(ot_playback_t *p, double now, double position) {
    if (!playback_time_ok(p, now)) return OT_PLAYBACK_ERR_ARG;
    if (!isfinite(position)) return OT_PLAYBACK_ERR_ARG;
    if (p->state == OT_PLAYBACK_FAILED) return OT_PLAYBACK_ERR_STATE;
    if (position < 0.0) position = 0.0;
    position = playback_clamp(p, position);
    if (p->state == OT_PLAYBACK_ENDED) p->state = OT_PLAYBACK_PAUSED;
    p->position = position;
    p->anchor_time = now;
    return OT_PLAYBACK_OK;
}

double ot_playback_effective_position(const ot_playback_t *p, double now) {
    double position;
    if (!p) return 0.0;
    position = p->position;
    if (p->state == OT_PLAYBACK_PLAYING && isfinite(now) && now > p->anchor_time) {
        position += now - p->anchor_time;
    }
    position = playback_clamp(p, position);
    if (!(position > 0.0)) position = 0.0;
    return position;
}
