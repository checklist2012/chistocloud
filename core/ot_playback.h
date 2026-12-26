#ifndef OT_PLAYBACK_H
#define OT_PLAYBACK_H

#ifdef __cplusplus
extern "C" {
#endif

/* monotonic time is seconds on one clock. a state transition or report must use a time that does not go backwards, and reset must be called before any other function */

typedef enum {
    OT_PLAYBACK_PAUSED = 0,
    OT_PLAYBACK_BUFFERING,
    OT_PLAYBACK_PLAYING,
    OT_PLAYBACK_ENDED,
    OT_PLAYBACK_FAILED
} ot_playback_state_t;

typedef enum {
    OT_PLAYBACK_OK = 0,
    OT_PLAYBACK_ERR_ARG,
    OT_PLAYBACK_ERR_STALE,
    OT_PLAYBACK_ERR_STATE
} ot_playback_status_t;

typedef struct {
    ot_playback_state_t state;
    double position;    /* position at anchor_time */
    double anchor_time; /* monotonic seconds */
    double duration;    /* 0 when unknown */
} ot_playback_t;

/* start a track at 0 and pause it. duration 0 means unknown, >= 0 sets the bound */
ot_playback_status_t ot_playback_reset(ot_playback_t *p, double now, double duration);

/* resume a paused track. buffering stays buffering, ended and failed are refused until seek or reset */
ot_playback_status_t ot_playback_play(ot_playback_t *p, double now);

/* fold the elapsed time into position and hold it. ended and failed are refused */
ot_playback_status_t ot_playback_pause(ot_playback_t *p, double now);

/* buffering 1 stalls a playing track and holds its position, buffering 0 resumes it. paused, ended and failed are refused */
ot_playback_status_t ot_playback_report_buffering(ot_playback_t *p, double now, int buffering);

/* only a playing state accepts clock reports. a report below the current estimate changes nothing and returns OT_PLAYBACK_ERR_STALE; accepted reports become the new anchor */
ot_playback_status_t ot_playback_report_progress(ot_playback_t *p, double now, double position);

/* 0 means unknown. elapsed time is folded at now first, so a shorter duration clamps position and a later longer duration does not replay the gap */
ot_playback_status_t ot_playback_report_duration(ot_playback_t *p, double now, double duration);

/* move to the end and stop. position becomes the duration when known */
ot_playback_status_t ot_playback_report_end(ot_playback_t *p, double now);

/* freeze the current position and enter failed. reset is the recovery path */
ot_playback_status_t ot_playback_report_failure(ot_playback_t *p, double now);

/* clamp to [0, duration] and keep the current playing or buffering state; ended becomes paused. failed is refused */
ot_playback_status_t ot_playback_seek(ot_playback_t *p, double now, double position);

/* playing advances from the anchor by now minus anchor_time. every other state holds position, and a known duration caps the result */
double ot_playback_effective_position(const ot_playback_t *p, double now);

#ifdef __cplusplus
}
#endif

#endif
