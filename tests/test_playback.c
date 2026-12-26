#include "../core/ot_playback.h"

#include <math.h>
#include <stdio.h>

static int failures;

static void check_status(ot_playback_status_t got, ot_playback_status_t want, int line) {
    if (got != want) {
        fprintf(stderr, "line %d: status %d, want %d\n", line, (int)got, (int)want);
        ++failures;
    }
}

static void check_position(const ot_playback_t *p, double now, double want, int line) {
    double got = ot_playback_effective_position(p, now);
    double d = got - want;
    if (d < 0.0) d = -d;
    if (d > 1e-9) {
        fprintf(stderr, "line %d: position %f at %f, want %f\n", line, got, now, want);
        ++failures;
    }
}

#define CHECK(cond) do { if (!(cond)) { fprintf(stderr, "line %d: %s\n", __LINE__, #cond); ++failures; } } while (0)
#define CHECK_STATUS(got, want) check_status((got), (want), __LINE__)
#define CHECK_POS(p, now, want) check_position((p), (now), (want), __LINE__)

static void test_reset_play_pause(void) {
    ot_playback_t p;

    CHECK_STATUS(ot_playback_reset(&p, 10.0, 30.0), OT_PLAYBACK_OK);
    CHECK(p.state == OT_PLAYBACK_PAUSED);
    CHECK(p.position == 0.0);
    CHECK(p.anchor_time == 10.0);
    CHECK(p.duration == 30.0);
    CHECK_POS(&p, 10.0, 0.0);
    CHECK_POS(&p, 11.0, 0.0);

    CHECK_STATUS(ot_playback_play(&p, 10.0), OT_PLAYBACK_OK);
    CHECK(p.state == OT_PLAYBACK_PLAYING);
    CHECK_POS(&p, 10.5, 0.5);
    CHECK_POS(&p, 11.0, 1.0);
    CHECK_STATUS(ot_playback_play(&p, 11.0), OT_PLAYBACK_OK);
    CHECK(p.state == OT_PLAYBACK_PLAYING);
    CHECK_POS(&p, 12.0, 2.0);

    CHECK_STATUS(ot_playback_pause(&p, 12.0), OT_PLAYBACK_OK);
    CHECK(p.state == OT_PLAYBACK_PAUSED);
    CHECK(p.position == 2.0);
    CHECK_POS(&p, 12.0, 2.0);
    CHECK_POS(&p, 100.0, 2.0);
    CHECK_STATUS(ot_playback_pause(&p, 15.0), OT_PLAYBACK_OK);
    CHECK_POS(&p, 100.0, 2.0);

    CHECK_STATUS(ot_playback_play(&p, 100.0), OT_PLAYBACK_OK);
    CHECK(p.state == OT_PLAYBACK_PLAYING);
    CHECK(p.position == 2.0);
    CHECK_POS(&p, 101.5, 3.5);
    CHECK_POS(&p, 102.25, 4.25);
    CHECK_POS(&p, 99.0, 2.0);
    CHECK_POS(&p, NAN, 2.0);

    CHECK_STATUS(ot_playback_reset(&p, 0.0, 0.0), OT_PLAYBACK_OK);
    CHECK(p.state == OT_PLAYBACK_PAUSED);
    CHECK(p.duration == 0.0);
    CHECK_STATUS(ot_playback_play(&p, 0.0), OT_PLAYBACK_OK);
    CHECK_POS(&p, 5.0, 5.0);
}

static void test_buffering(void) {
    ot_playback_t p;

    CHECK_STATUS(ot_playback_reset(&p, 0.0, 60.0), OT_PLAYBACK_OK);
    CHECK_STATUS(ot_playback_play(&p, 0.0), OT_PLAYBACK_OK);
    CHECK_POS(&p, 1.5, 1.5);

    CHECK_STATUS(ot_playback_report_buffering(&p, 1.5, 1), OT_PLAYBACK_OK);
    CHECK(p.state == OT_PLAYBACK_BUFFERING);
    CHECK(p.position == 1.5);
    CHECK_POS(&p, 1.5, 1.5);
    CHECK_POS(&p, 5.0, 1.5);
    CHECK_POS(&p, 100.0, 1.5);
    CHECK_STATUS(ot_playback_report_progress(&p, 5.0, 2.0), OT_PLAYBACK_ERR_STATE);
    CHECK(p.state == OT_PLAYBACK_BUFFERING);
    CHECK_POS(&p, 5.0, 1.5);

    CHECK_STATUS(ot_playback_report_buffering(&p, 5.0, 1), OT_PLAYBACK_OK);
    CHECK(p.state == OT_PLAYBACK_BUFFERING);
    CHECK(p.anchor_time == 5.0);
    CHECK_POS(&p, 10.0, 1.5);

    CHECK_STATUS(ot_playback_report_buffering(&p, 5.0, 0), OT_PLAYBACK_OK);
    CHECK(p.state == OT_PLAYBACK_PLAYING);
    CHECK(p.position == 1.5);
    CHECK_POS(&p, 6.0, 2.5);
    CHECK_POS(&p, 7.0, 3.5);
    CHECK_STATUS(ot_playback_report_buffering(&p, 7.0, 0), OT_PLAYBACK_OK);
    CHECK(p.state == OT_PLAYBACK_PLAYING);
    CHECK_POS(&p, 8.0, 4.5);

    CHECK_STATUS(ot_playback_report_buffering(&p, 8.0, 1), OT_PLAYBACK_OK);
    CHECK(p.state == OT_PLAYBACK_BUFFERING);
    CHECK(p.position == 4.5);
    CHECK_POS(&p, 20.0, 4.5);

    CHECK_STATUS(ot_playback_pause(&p, 20.0), OT_PLAYBACK_OK);
    CHECK(p.state == OT_PLAYBACK_PAUSED);
    CHECK(p.position == 4.5);
    CHECK_STATUS(ot_playback_report_buffering(&p, 30.0, 1), OT_PLAYBACK_ERR_STATE);
    CHECK_STATUS(ot_playback_report_buffering(&p, 30.0, 0), OT_PLAYBACK_ERR_STATE);
    CHECK(p.state == OT_PLAYBACK_PAUSED);
    CHECK_POS(&p, 30.0, 4.5);

    CHECK_STATUS(ot_playback_play(&p, 30.0), OT_PLAYBACK_OK);
    CHECK_STATUS(ot_playback_report_buffering(&p, 30.0, 1), OT_PLAYBACK_OK);
    CHECK(p.state == OT_PLAYBACK_BUFFERING);
    CHECK(p.position == 4.5);
    CHECK_STATUS(ot_playback_report_buffering(&p, 31.0, 0), OT_PLAYBACK_OK);
    CHECK(p.state == OT_PLAYBACK_PLAYING);
    CHECK_POS(&p, 32.0, 5.5);
}

static void test_progress_and_stale(void) {
    ot_playback_t p;

    CHECK_STATUS(ot_playback_reset(&p, 0.0, 10.0), OT_PLAYBACK_OK);
    CHECK_STATUS(ot_playback_play(&p, 0.0), OT_PLAYBACK_OK);
    CHECK_STATUS(ot_playback_report_progress(&p, 0.0, 0.25), OT_PLAYBACK_OK);
    CHECK_POS(&p, 0.5, 0.75);
    CHECK_POS(&p, 1.0, 1.25);

    CHECK_STATUS(ot_playback_report_progress(&p, 1.0, 0.5), OT_PLAYBACK_ERR_STALE);
    CHECK_POS(&p, 1.0, 1.25);
    CHECK_STATUS(ot_playback_report_progress(&p, 1.0, 1.25), OT_PLAYBACK_OK);
    CHECK_POS(&p, 1.0, 1.25);
    CHECK_POS(&p, 2.0, 2.25);
    CHECK_STATUS(ot_playback_report_progress(&p, 2.0, 5.0), OT_PLAYBACK_OK);
    CHECK_POS(&p, 2.0, 5.0);
    CHECK_POS(&p, 3.0, 6.0);
    CHECK_STATUS(ot_playback_report_progress(&p, 3.0, 6.5), OT_PLAYBACK_OK);
    CHECK_POS(&p, 3.0, 6.5);
    CHECK_POS(&p, 4.0, 7.5);

    CHECK_STATUS(ot_playback_report_progress(&p, 3.5, -0.1), OT_PLAYBACK_ERR_ARG);
    CHECK_STATUS(ot_playback_report_progress(&p, 3.5, NAN), OT_PLAYBACK_ERR_ARG);
    CHECK_STATUS(ot_playback_report_progress(&p, 3.5, INFINITY), OT_PLAYBACK_ERR_ARG);
    CHECK_POS(&p, 3.5, 7.0);
    CHECK_STATUS(ot_playback_pause(&p, 4.0), OT_PLAYBACK_OK);
    CHECK(p.position == 7.5);
    CHECK_STATUS(ot_playback_report_progress(&p, 5.0, 8.0), OT_PLAYBACK_ERR_STATE);
    CHECK(p.state == OT_PLAYBACK_PAUSED);
    CHECK_POS(&p, 5.0, 7.5);

    CHECK_STATUS(ot_playback_reset(&p, 0.0, 10.0), OT_PLAYBACK_OK);
    CHECK_STATUS(ot_playback_play(&p, 0.0), OT_PLAYBACK_OK);
    CHECK_STATUS(ot_playback_report_progress(&p, 0.0, 50.0), OT_PLAYBACK_OK);
    CHECK(p.state == OT_PLAYBACK_PLAYING);
    CHECK_POS(&p, 0.0, 10.0);
    CHECK_POS(&p, 5.0, 10.0);
    CHECK_STATUS(ot_playback_report_progress(&p, 6.0, 5.0), OT_PLAYBACK_ERR_STALE);
    CHECK_POS(&p, 6.0, 10.0);
}

static void test_seek(void) {
    ot_playback_t p;

    CHECK_STATUS(ot_playback_reset(&p, 0.0, 10.0), OT_PLAYBACK_OK);
    CHECK_STATUS(ot_playback_play(&p, 0.0), OT_PLAYBACK_OK);
    CHECK_STATUS(ot_playback_seek(&p, 2.0, 5.0), OT_PLAYBACK_OK);
    CHECK(p.state == OT_PLAYBACK_PLAYING);
    CHECK_POS(&p, 2.0, 5.0);
    CHECK_POS(&p, 3.0, 6.0);
    CHECK_STATUS(ot_playback_seek(&p, 3.0, 1.0), OT_PLAYBACK_OK);
    CHECK(p.state == OT_PLAYBACK_PLAYING);
    CHECK_POS(&p, 3.0, 1.0);
    CHECK_POS(&p, 4.0, 2.0);
    CHECK_STATUS(ot_playback_seek(&p, 4.0, 100.0), OT_PLAYBACK_OK);
    CHECK_POS(&p, 4.0, 10.0);
    CHECK_POS(&p, 5.0, 10.0);
    CHECK_STATUS(ot_playback_seek(&p, 5.0, -5.0), OT_PLAYBACK_OK);
    CHECK_POS(&p, 5.0, 0.0);
    CHECK_POS(&p, 6.0, 1.0);

    CHECK_STATUS(ot_playback_pause(&p, 6.0), OT_PLAYBACK_OK);
    CHECK_POS(&p, 20.0, 1.0);
    CHECK_STATUS(ot_playback_seek(&p, 7.0, 4.0), OT_PLAYBACK_OK);
    CHECK(p.state == OT_PLAYBACK_PAUSED);
    CHECK_POS(&p, 20.0, 4.0);
    CHECK_STATUS(ot_playback_play(&p, 20.0), OT_PLAYBACK_OK);
    CHECK_POS(&p, 20.0, 4.0);
    CHECK_POS(&p, 21.0, 5.0);

    CHECK_STATUS(ot_playback_reset(&p, 0.0, 10.0), OT_PLAYBACK_OK);
    CHECK_STATUS(ot_playback_play(&p, 0.0), OT_PLAYBACK_OK);
    CHECK_STATUS(ot_playback_report_buffering(&p, 1.0, 1), OT_PLAYBACK_OK);
    CHECK_POS(&p, 5.0, 1.0);
    CHECK_STATUS(ot_playback_seek(&p, 2.0, 3.0), OT_PLAYBACK_OK);
    CHECK(p.state == OT_PLAYBACK_BUFFERING);
    CHECK_POS(&p, 10.0, 3.0);
    CHECK_STATUS(ot_playback_report_buffering(&p, 10.0, 0), OT_PLAYBACK_OK);
    CHECK(p.state == OT_PLAYBACK_PLAYING);
    CHECK_POS(&p, 11.0, 4.0);

    CHECK_STATUS(ot_playback_report_end(&p, 11.0), OT_PLAYBACK_OK);
    CHECK(p.state == OT_PLAYBACK_ENDED);
    CHECK_POS(&p, 100.0, 10.0);
    CHECK_STATUS(ot_playback_seek(&p, 12.0, 2.0), OT_PLAYBACK_OK);
    CHECK(p.state == OT_PLAYBACK_PAUSED);
    CHECK_POS(&p, 20.0, 2.0);
    CHECK_STATUS(ot_playback_play(&p, 20.0), OT_PLAYBACK_OK);
    CHECK_POS(&p, 21.0, 3.0);
    CHECK_STATUS(ot_playback_report_failure(&p, 21.0), OT_PLAYBACK_OK);
    CHECK(p.state == OT_PLAYBACK_FAILED);
    CHECK_STATUS(ot_playback_seek(&p, 22.0, 1.0), OT_PLAYBACK_ERR_STATE);
    CHECK(p.state == OT_PLAYBACK_FAILED);
    CHECK_POS(&p, 30.0, 3.0);

    CHECK_STATUS(ot_playback_reset(&p, 0.0, 10.0), OT_PLAYBACK_OK);
    CHECK_STATUS(ot_playback_play(&p, 0.0), OT_PLAYBACK_OK);
    CHECK_STATUS(ot_playback_seek(&p, 1.0, NAN), OT_PLAYBACK_ERR_ARG);
    CHECK_STATUS(ot_playback_seek(&p, 1.0, INFINITY), OT_PLAYBACK_ERR_ARG);
    CHECK_STATUS(ot_playback_seek(&p, NAN, 1.0), OT_PLAYBACK_ERR_ARG);
    CHECK_STATUS(ot_playback_seek(NULL, 1.0, 1.0), OT_PLAYBACK_ERR_ARG);
    CHECK(p.state == OT_PLAYBACK_PLAYING);
    CHECK_POS(&p, 1.0, 1.0);
}

static void test_duration(void) {
    ot_playback_t p;

    CHECK_STATUS(ot_playback_reset(&p, 0.0, 10.0), OT_PLAYBACK_OK);
    CHECK_STATUS(ot_playback_play(&p, 0.0), OT_PLAYBACK_OK);
    CHECK_POS(&p, 2.0, 2.0);
    CHECK_STATUS(ot_playback_report_duration(&p, 2.0, 4.0), OT_PLAYBACK_OK);
    CHECK(p.duration == 4.0);
    CHECK(p.state == OT_PLAYBACK_PLAYING);
    CHECK_POS(&p, 2.0, 2.0);
    CHECK_POS(&p, 3.0, 3.0);
    CHECK_POS(&p, 4.0, 4.0);
    CHECK_POS(&p, 5.0, 4.0);
    CHECK_STATUS(ot_playback_report_duration(&p, 4.0, 1.0), OT_PLAYBACK_OK);
    CHECK(p.duration == 1.0);
    CHECK_POS(&p, 4.0, 1.0);
    CHECK_POS(&p, 5.0, 1.0);
    CHECK_STATUS(ot_playback_report_duration(&p, 5.0, 10.0), OT_PLAYBACK_OK);
    CHECK(p.duration == 10.0);
    CHECK_POS(&p, 5.0, 1.0);
    CHECK_POS(&p, 6.0, 2.0);
    CHECK(p.state == OT_PLAYBACK_PLAYING);

    CHECK_STATUS(ot_playback_reset(&p, 0.0, 10.0), OT_PLAYBACK_OK);
    CHECK_STATUS(ot_playback_play(&p, 0.0), OT_PLAYBACK_OK);
    CHECK_STATUS(ot_playback_pause(&p, 2.0), OT_PLAYBACK_OK);
    CHECK_STATUS(ot_playback_report_duration(&p, 3.0, 1.0), OT_PLAYBACK_OK);
    CHECK(p.state == OT_PLAYBACK_PAUSED);
    CHECK(p.duration == 1.0);
    CHECK_POS(&p, 100.0, 1.0);
    CHECK_STATUS(ot_playback_report_duration(&p, 4.0, 8.0), OT_PLAYBACK_OK);
    CHECK(p.state == OT_PLAYBACK_PAUSED);
    CHECK_POS(&p, 100.0, 1.0);

    CHECK_STATUS(ot_playback_reset(&p, 0.0, 0.0), OT_PLAYBACK_OK);
    CHECK_STATUS(ot_playback_play(&p, 0.0), OT_PLAYBACK_OK);
    CHECK_POS(&p, 5.0, 5.0);
    CHECK_STATUS(ot_playback_report_duration(&p, 5.0, 3.0), OT_PLAYBACK_OK);
    CHECK_POS(&p, 6.0, 3.0);
    CHECK_STATUS(ot_playback_report_duration(&p, 6.0, 0.0), OT_PLAYBACK_OK);
    CHECK(p.duration == 0.0);
    CHECK_POS(&p, 7.0, 4.0);
    CHECK(p.state == OT_PLAYBACK_PLAYING);

    CHECK_STATUS(ot_playback_reset(&p, 0.0, 10.0), OT_PLAYBACK_OK);
    CHECK_STATUS(ot_playback_play(&p, 0.0), OT_PLAYBACK_OK);
    CHECK_STATUS(ot_playback_report_end(&p, 2.0), OT_PLAYBACK_OK);
    CHECK(p.state == OT_PLAYBACK_ENDED);
    CHECK_POS(&p, 100.0, 10.0);
    CHECK_STATUS(ot_playback_report_duration(&p, 3.0, 20.0), OT_PLAYBACK_OK);
    CHECK(p.state == OT_PLAYBACK_ENDED);
    CHECK_POS(&p, 100.0, 20.0);
    CHECK_STATUS(ot_playback_report_duration(&p, 4.0, 5.0), OT_PLAYBACK_OK);
    CHECK_POS(&p, 100.0, 5.0);

    CHECK_STATUS(ot_playback_reset(&p, 0.0, 10.0), OT_PLAYBACK_OK);
    CHECK_STATUS(ot_playback_play(&p, 0.0), OT_PLAYBACK_OK);
    CHECK_POS(&p, 2.0, 2.0);
    CHECK_STATUS(ot_playback_report_duration(&p, 2.0, -1.0), OT_PLAYBACK_ERR_ARG);
    CHECK_STATUS(ot_playback_report_duration(&p, 2.0, NAN), OT_PLAYBACK_ERR_ARG);
    CHECK_STATUS(ot_playback_report_duration(&p, 2.0, INFINITY), OT_PLAYBACK_ERR_ARG);
    CHECK_STATUS(ot_playback_report_duration(NULL, 2.0, 3.0), OT_PLAYBACK_ERR_ARG);
    CHECK(p.duration == 10.0);
    CHECK(p.state == OT_PLAYBACK_PLAYING);
    CHECK_POS(&p, 3.0, 3.0);
}

static void test_end_failure_recovery(void) {
    ot_playback_t p;

    CHECK_STATUS(ot_playback_reset(&p, 0.0, 10.0), OT_PLAYBACK_OK);
    CHECK_STATUS(ot_playback_play(&p, 0.0), OT_PLAYBACK_OK);
    CHECK_POS(&p, 2.0, 2.0);
    CHECK_STATUS(ot_playback_report_end(&p, 2.0), OT_PLAYBACK_OK);
    CHECK(p.state == OT_PLAYBACK_ENDED);
    CHECK(p.position == 10.0);
    CHECK_POS(&p, 100.0, 10.0);
    CHECK_STATUS(ot_playback_play(&p, 3.0), OT_PLAYBACK_ERR_STATE);
    CHECK_STATUS(ot_playback_pause(&p, 3.0), OT_PLAYBACK_ERR_STATE);
    CHECK_STATUS(ot_playback_report_progress(&p, 3.0, 1.0), OT_PLAYBACK_ERR_STATE);
    CHECK_STATUS(ot_playback_report_buffering(&p, 3.0, 1), OT_PLAYBACK_ERR_STATE);
    CHECK_STATUS(ot_playback_report_buffering(&p, 3.0, 0), OT_PLAYBACK_ERR_STATE);
    CHECK(p.state == OT_PLAYBACK_ENDED);
    CHECK_STATUS(ot_playback_report_end(&p, 3.0), OT_PLAYBACK_OK);
    CHECK(p.state == OT_PLAYBACK_ENDED);
    CHECK_POS(&p, 100.0, 10.0);
    CHECK_STATUS(ot_playback_seek(&p, 3.0, 1.0), OT_PLAYBACK_OK);
    CHECK(p.state == OT_PLAYBACK_PAUSED);
    CHECK_POS(&p, 4.0, 1.0);
    CHECK_STATUS(ot_playback_play(&p, 3.0), OT_PLAYBACK_OK);
    CHECK_POS(&p, 4.0, 2.0);

    CHECK_STATUS(ot_playback_report_failure(&p, 4.0), OT_PLAYBACK_OK);
    CHECK(p.state == OT_PLAYBACK_FAILED);
    CHECK(p.position == 2.0);
    CHECK_POS(&p, 100.0, 2.0);
    CHECK_STATUS(ot_playback_play(&p, 5.0), OT_PLAYBACK_ERR_STATE);
    CHECK_STATUS(ot_playback_pause(&p, 5.0), OT_PLAYBACK_ERR_STATE);
    CHECK_STATUS(ot_playback_report_progress(&p, 5.0, 1.0), OT_PLAYBACK_ERR_STATE);
    CHECK_STATUS(ot_playback_report_buffering(&p, 5.0, 1), OT_PLAYBACK_ERR_STATE);
    CHECK_STATUS(ot_playback_report_buffering(&p, 5.0, 0), OT_PLAYBACK_ERR_STATE);
    CHECK_STATUS(ot_playback_report_end(&p, 5.0), OT_PLAYBACK_ERR_STATE);
    CHECK_STATUS(ot_playback_seek(&p, 5.0, 1.0), OT_PLAYBACK_ERR_STATE);
    CHECK_STATUS(ot_playback_report_failure(&p, 5.0), OT_PLAYBACK_OK);
    CHECK(p.state == OT_PLAYBACK_FAILED);
    CHECK_POS(&p, 100.0, 2.0);
    CHECK_STATUS(ot_playback_report_end(&p, 6.0), OT_PLAYBACK_ERR_STATE);

    CHECK_STATUS(ot_playback_reset(&p, 6.0, 5.0), OT_PLAYBACK_OK);
    CHECK(p.state == OT_PLAYBACK_PAUSED);
    CHECK(p.position == 0.0);
    CHECK(p.duration == 5.0);
    CHECK_POS(&p, 7.0, 0.0);
    CHECK_STATUS(ot_playback_play(&p, 6.0), OT_PLAYBACK_OK);
    CHECK_POS(&p, 7.0, 1.0);

    CHECK_STATUS(ot_playback_reset(&p, 0.0, 0.0), OT_PLAYBACK_OK);
    CHECK_STATUS(ot_playback_play(&p, 0.0), OT_PLAYBACK_OK);
    CHECK_POS(&p, 3.0, 3.0);
    CHECK_STATUS(ot_playback_report_end(&p, 3.0), OT_PLAYBACK_OK);
    CHECK(p.state == OT_PLAYBACK_ENDED);
    CHECK_POS(&p, 100.0, 3.0);

    CHECK_STATUS(ot_playback_reset(&p, 0.0, 10.0), OT_PLAYBACK_OK);
    CHECK_STATUS(ot_playback_play(&p, 0.0), OT_PLAYBACK_OK);
    CHECK_STATUS(ot_playback_pause(&p, 2.0), OT_PLAYBACK_OK);
    CHECK_STATUS(ot_playback_report_end(&p, 3.0), OT_PLAYBACK_OK);
    CHECK(p.state == OT_PLAYBACK_ENDED);
    CHECK_POS(&p, 100.0, 10.0);
}

static void test_arguments_and_time(void) {
    ot_playback_t p;

    CHECK_STATUS(ot_playback_reset(&p, 5.0, 10.0), OT_PLAYBACK_OK);
    CHECK_STATUS(ot_playback_reset(&p, NAN, 1.0), OT_PLAYBACK_ERR_ARG);
    CHECK_STATUS(ot_playback_reset(&p, -1.0, 1.0), OT_PLAYBACK_ERR_ARG);
    CHECK_STATUS(ot_playback_reset(&p, 5.0, NAN), OT_PLAYBACK_ERR_ARG);
    CHECK_STATUS(ot_playback_reset(&p, 5.0, -1.0), OT_PLAYBACK_ERR_ARG);
    CHECK(p.state == OT_PLAYBACK_PAUSED);
    CHECK(p.position == 0.0);
    CHECK(p.anchor_time == 5.0);
    CHECK(p.duration == 10.0);
    CHECK_STATUS(ot_playback_reset(NULL, 5.0, 10.0), OT_PLAYBACK_ERR_ARG);

    CHECK_STATUS(ot_playback_play(NULL, 5.0), OT_PLAYBACK_ERR_ARG);
    CHECK_STATUS(ot_playback_pause(NULL, 5.0), OT_PLAYBACK_ERR_ARG);
    CHECK_STATUS(ot_playback_report_buffering(NULL, 5.0, 1), OT_PLAYBACK_ERR_ARG);
    CHECK_STATUS(ot_playback_report_progress(NULL, 5.0, 1.0), OT_PLAYBACK_ERR_ARG);
    CHECK_STATUS(ot_playback_report_end(NULL, 5.0), OT_PLAYBACK_ERR_ARG);
    CHECK_STATUS(ot_playback_report_failure(NULL, 5.0), OT_PLAYBACK_ERR_ARG);

    CHECK_STATUS(ot_playback_play(&p, NAN), OT_PLAYBACK_ERR_ARG);
    CHECK_STATUS(ot_playback_play(&p, -1.0), OT_PLAYBACK_ERR_ARG);
    CHECK_STATUS(ot_playback_play(&p, 4.0), OT_PLAYBACK_ERR_ARG);
    CHECK(p.state == OT_PLAYBACK_PAUSED);
    CHECK_STATUS(ot_playback_play(&p, 5.0), OT_PLAYBACK_OK);
    CHECK_STATUS(ot_playback_pause(&p, 4.0), OT_PLAYBACK_ERR_ARG);
    CHECK_STATUS(ot_playback_pause(&p, NAN), OT_PLAYBACK_ERR_ARG);
    CHECK(p.state == OT_PLAYBACK_PLAYING);
    CHECK_STATUS(ot_playback_pause(&p, 6.0), OT_PLAYBACK_OK);
    CHECK(p.state == OT_PLAYBACK_PAUSED);
    CHECK_POS(&p, 100.0, 1.0);
    CHECK_STATUS(ot_playback_play(&p, 7.0), OT_PLAYBACK_OK);
    CHECK_POS(&p, 8.0, 2.0);
    CHECK_POS(&p, 6.0, 1.0);
    CHECK_POS(&p, NAN, 1.0);
    CHECK(ot_playback_effective_position(NULL, 0.0) == 0.0);
}

int main(void) {
    test_reset_play_pause();
    test_buffering();
    test_progress_and_stale();
    test_seek();
    test_duration();
    test_end_failure_recovery();
    test_arguments_and_time();
    if (failures != 0) {
        fprintf(stderr, "test_playback: %d failures\n", failures);
        return 1;
    }
    printf("test_playback: ok\n");
    return 0;
}
