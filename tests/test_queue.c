#include "../core/ot_queue.h"

#include <stdio.h>
#include <string.h>

static int failures;

static void check_status(ot_queue_status_t got, ot_queue_status_t want, int line) {
    if (got != want) {
        fprintf(stderr, "line %d: status %d, want %d\n", line, (int)got, (int)want);
        ++failures;
    }
}

static void check_id(const char *label, ot_queue_id_t got, ot_queue_id_t want, int line) {
    if (got != want) {
        fprintf(stderr, "line %d: %s %lld, want %lld\n", line, label, (long long)got,
                (long long)want);
        ++failures;
    }
}

static void check_size(const char *label, size_t got, size_t want, int line) {
    if (got != want) {
        fprintf(stderr, "line %d: %s %lu, want %lu\n", line, label, (unsigned long)got,
                (unsigned long)want);
        ++failures;
    }
}

static void check_order(const ot_queue_t *q, const ot_queue_id_t *want, size_t count,
                        int line) {
    size_t i;
    if (q->count != count) {
        fprintf(stderr, "line %d: count %lu, want %lu\n", line, (unsigned long)q->count,
                (unsigned long)count);
        ++failures;
    }
    for (i = 0; i < count; ++i) {
        ot_queue_id_t id = 0;
        ot_queue_status_t status = ot_queue_at(q, i, &id);
        if (status != OT_QUEUE_OK || id != want[i]) {
            fprintf(stderr, "line %d: playback %lu status %d id %lld, want %lld\n", line,
                    (unsigned long)i, (int)status, (long long)id, (long long)want[i]);
            ++failures;
        }
    }
}

static void check_current(const ot_queue_t *q, ot_queue_id_t want_id, size_t want_index,
                          int line) {
    ot_queue_id_t id = 0;
    size_t index = 0;
    ot_queue_status_t status = ot_queue_current(q, &id, &index);
    if (status != OT_QUEUE_OK || id != want_id || index != want_index) {
        fprintf(stderr, "line %d: current status %d id %lld index %lu, want %lld index %lu\n",
                line, (int)status, (long long)id, (unsigned long)index, (long long)want_id,
                (unsigned long)want_index);
        ++failures;
    }
}

static int order_equal(const ot_queue_t *q, const ot_queue_id_t *want, size_t count) {
    size_t i;
    if (q->count != count) return 0;
    for (i = 0; i < count; ++i) {
        ot_queue_id_t id = 0;
        if (ot_queue_at(q, i, &id) != OT_QUEUE_OK || id != want[i]) return 0;
    }
    return 1;
}

#define CHECK(cond) do { if (!(cond)) { fprintf(stderr, "line %d: %s\n", __LINE__, #cond); ++failures; } } while (0)
#define CHECK_STATUS(got, want) check_status((got), (want), __LINE__)
#define CHECK_ID(got, want) check_id(#got, (got), (want), __LINE__)
#define CHECK_SIZE(got, want) check_size(#got, (got), (want), __LINE__)
#define CHECK_ORDER(q, want, count) check_order((q), (want), (count), __LINE__)
#define CHECK_CURRENT(q, id, index) check_current((q), (id), (index), __LINE__)

static void test_init_and_null(void) {
    ot_queue_t q;
    ot_queue_id_t id = 7;
    size_t index = 9;

    CHECK_STATUS(ot_queue_init(&q, 4), OT_QUEUE_OK);
    CHECK_SIZE(q.count, 0);
    CHECK_SIZE(q.capacity, 4);
    CHECK_SIZE(q.current, 0);
    CHECK(q.shuffle == 0);
    CHECK(q.repeat == OT_QUEUE_REPEAT_OFF);
    CHECK_STATUS(ot_queue_current(&q, &id, &index), OT_QUEUE_ERR_EMPTY);
    CHECK_ID(id, 0);
    CHECK_SIZE(index, 0);
    CHECK_STATUS(ot_queue_at(&q, 0, &id), OT_QUEUE_ERR_EMPTY);
    CHECK_ID(id, 0);
    CHECK_STATUS(ot_queue_next(&q), OT_QUEUE_ERR_EMPTY);
    CHECK_STATUS(ot_queue_previous(&q), OT_QUEUE_ERR_EMPTY);
    CHECK_STATUS(ot_queue_skip_next(&q), OT_QUEUE_ERR_EMPTY);
    CHECK_STATUS(ot_queue_skip_previous(&q), OT_QUEUE_ERR_EMPTY);
    CHECK_STATUS(ot_queue_set_current(&q, 0), OT_QUEUE_ERR_EMPTY);

    CHECK_STATUS(ot_queue_init(&q, OT_QUEUE_LIMIT), OT_QUEUE_OK);
    CHECK_SIZE(q.capacity, OT_QUEUE_LIMIT);

    memset(&q, 0x5a, sizeof q);
    CHECK_STATUS(ot_queue_init(&q, OT_QUEUE_LIMIT + 1u), OT_QUEUE_ERR_LIMIT);
    CHECK_SIZE(q.capacity, 0);
    CHECK_SIZE(q.count, 0);
    CHECK(q.shuffle == 0);

    CHECK_STATUS(ot_queue_init(NULL, 4), OT_QUEUE_ERR_ARG);
    CHECK_STATUS(ot_queue_init(&q, 0), OT_QUEUE_OK);
    CHECK_SIZE(q.capacity, 0);
    CHECK_STATUS(ot_queue_set_list(&q, NULL, 0, 0), OT_QUEUE_OK);
    id = 1;
    CHECK_STATUS(ot_queue_append(&q, 1), OT_QUEUE_ERR_CAPACITY);
    CHECK_STATUS(ot_queue_set_list(&q, &id, 1, 0), OT_QUEUE_ERR_CAPACITY);

    CHECK_STATUS(ot_queue_set_list(NULL, NULL, 0, 0), OT_QUEUE_ERR_ARG);
    CHECK_STATUS(ot_queue_current(NULL, NULL, NULL), OT_QUEUE_ERR_ARG);
    CHECK_STATUS(ot_queue_at(NULL, 0, &id), OT_QUEUE_ERR_ARG);
    CHECK_STATUS(ot_queue_at(&q, 0, NULL), OT_QUEUE_ERR_ARG);
    CHECK_STATUS(ot_queue_set_current(NULL, 0), OT_QUEUE_ERR_ARG);
    CHECK_STATUS(ot_queue_set_repeat(NULL, OT_QUEUE_REPEAT_LIST), OT_QUEUE_ERR_ARG);
    CHECK_STATUS(ot_queue_set_shuffle(NULL, 1), OT_QUEUE_ERR_ARG);
    CHECK_STATUS(ot_queue_set_seed(NULL, 0), OT_QUEUE_ERR_ARG);
    CHECK_STATUS(ot_queue_append(NULL, 1), OT_QUEUE_ERR_ARG);
    CHECK_STATUS(ot_queue_insert(NULL, 0, 1), OT_QUEUE_ERR_ARG);
    CHECK_STATUS(ot_queue_remove(NULL, 0), OT_QUEUE_ERR_ARG);
    CHECK_STATUS(ot_queue_move(NULL, 0, 0), OT_QUEUE_ERR_ARG);
    CHECK_STATUS(ot_queue_clear(NULL), OT_QUEUE_ERR_ARG);
    CHECK_STATUS(ot_queue_next(NULL), OT_QUEUE_ERR_ARG);
    CHECK_STATUS(ot_queue_previous(NULL), OT_QUEUE_ERR_ARG);
    CHECK_STATUS(ot_queue_skip_next(NULL), OT_QUEUE_ERR_ARG);
    CHECK_STATUS(ot_queue_skip_previous(NULL), OT_QUEUE_ERR_ARG);
}

static void test_set_list(void) {
    ot_queue_t q;
    ot_queue_id_t ids[3] = {10, 20, 30};
    ot_queue_id_t dup[3] = {7, 7, 7};
    ot_queue_status_t status;

    CHECK_STATUS(ot_queue_init(&q, 3), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_repeat(&q, OT_QUEUE_REPEAT_LIST), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_seed(&q, 123), OT_QUEUE_OK);
    status = ot_queue_set_list(&q, ids, 3, 1);
    CHECK_STATUS(status, OT_QUEUE_OK);
    CHECK_SIZE(q.count, 3);
    CHECK_SIZE(q.current, 1);
    CHECK(q.shuffle == 0);
    CHECK(q.repeat == OT_QUEUE_REPEAT_LIST);
    CHECK_SIZE(q.capacity, 3);
    CHECK(q.rng == 123);
    CHECK_ORDER(&q, ids, 3);
    CHECK_CURRENT(&q, 20, 1);

    CHECK_STATUS(ot_queue_set_current(&q, 2), OT_QUEUE_OK);
    CHECK_CURRENT(&q, 30, 2);
    CHECK_STATUS(ot_queue_set_current(&q, 3), OT_QUEUE_ERR_INDEX);
    CHECK_CURRENT(&q, 30, 2);

    CHECK_STATUS(ot_queue_set_list(&q, ids, 4, 0), OT_QUEUE_ERR_CAPACITY);
    CHECK_SIZE(q.count, 3);
    CHECK_SIZE(q.current, 2);
    CHECK_STATUS(ot_queue_set_list(&q, ids, 3, 3), OT_QUEUE_ERR_INDEX);
    CHECK_SIZE(q.count, 3);
    CHECK_SIZE(q.current, 2);
    CHECK_STATUS(ot_queue_set_list(&q, NULL, 1, 0), OT_QUEUE_ERR_ARG);
    CHECK_SIZE(q.count, 3);

    CHECK_STATUS(ot_queue_set_list(&q, NULL, 0, 0), OT_QUEUE_OK);
    CHECK_SIZE(q.count, 0);
    CHECK_SIZE(q.current, 0);
    CHECK_STATUS(ot_queue_set_list(&q, ids, 0, 1), OT_QUEUE_ERR_INDEX);
    CHECK_SIZE(q.count, 0);
    CHECK_STATUS(ot_queue_current(&q, NULL, NULL), OT_QUEUE_ERR_EMPTY);

    CHECK_STATUS(ot_queue_set_shuffle(&q, 1), OT_QUEUE_OK);
    CHECK(q.shuffle == 1);
    CHECK_STATUS(ot_queue_set_list(&q, dup, 3, 2), OT_QUEUE_OK);
    CHECK(q.shuffle == 0);
    CHECK(q.repeat == OT_QUEUE_REPEAT_LIST);
    CHECK_SIZE(q.current, 2);
    CHECK_ORDER(&q, dup, 3);
    CHECK_CURRENT(&q, 7, 2);
    CHECK_STATUS(ot_queue_set_current(&q, 0), OT_QUEUE_OK);
    CHECK_CURRENT(&q, 7, 0);
    CHECK_STATUS(ot_queue_set_list(&q, dup, 2, 1), OT_QUEUE_OK);
    CHECK_SIZE(q.count, 2);
    CHECK_CURRENT(&q, 7, 1);
}

static void test_repeat_and_navigation(void) {
    ot_queue_t q;
    ot_queue_id_t ids[3] = {10, 20, 30};
    ot_queue_id_t one[1] = {5};
    ot_queue_repeat_t bad = (ot_queue_repeat_t)99;

    CHECK_STATUS(ot_queue_init(&q, 3), OT_QUEUE_OK);
    CHECK(!ot_queue_has_next_track(NULL));
    CHECK(!ot_queue_has_next_track(&q));
    CHECK_STATUS(ot_queue_set_list(&q, ids, 3, 0), OT_QUEUE_OK);
    CHECK(ot_queue_has_next_track(&q));

    CHECK_STATUS(ot_queue_next(&q), OT_QUEUE_OK);
    CHECK_CURRENT(&q, 20, 1);
    CHECK_STATUS(ot_queue_next(&q), OT_QUEUE_OK);
    CHECK_CURRENT(&q, 30, 2);
    CHECK(!ot_queue_has_next_track(&q));
    CHECK_STATUS(ot_queue_next(&q), OT_QUEUE_ERR_END);
    CHECK_CURRENT(&q, 30, 2);
    CHECK_STATUS(ot_queue_previous(&q), OT_QUEUE_OK);
    CHECK_CURRENT(&q, 20, 1);
    CHECK_STATUS(ot_queue_previous(&q), OT_QUEUE_OK);
    CHECK_CURRENT(&q, 10, 0);
    CHECK_STATUS(ot_queue_previous(&q), OT_QUEUE_ERR_START);
    CHECK_CURRENT(&q, 10, 0);

    CHECK_STATUS(ot_queue_set_repeat(&q, OT_QUEUE_REPEAT_ONE), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_current(&q, 1), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_next(&q), OT_QUEUE_OK);
    CHECK_CURRENT(&q, 20, 1);
    CHECK_STATUS(ot_queue_previous(&q), OT_QUEUE_OK);
    CHECK_CURRENT(&q, 20, 1);
    CHECK_STATUS(ot_queue_skip_next(&q), OT_QUEUE_OK);
    CHECK_CURRENT(&q, 30, 2);
    CHECK(!ot_queue_has_next_track(&q));
    CHECK_STATUS(ot_queue_skip_next(&q), OT_QUEUE_ERR_END);
    CHECK_CURRENT(&q, 30, 2);
    CHECK_STATUS(ot_queue_skip_previous(&q), OT_QUEUE_OK);
    CHECK_CURRENT(&q, 20, 1);
    CHECK_STATUS(ot_queue_skip_previous(&q), OT_QUEUE_OK);
    CHECK_CURRENT(&q, 10, 0);
    CHECK_STATUS(ot_queue_skip_previous(&q), OT_QUEUE_ERR_START);
    CHECK_CURRENT(&q, 10, 0);
    CHECK_STATUS(ot_queue_set_current(&q, 2), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_next(&q), OT_QUEUE_OK);
    CHECK_CURRENT(&q, 30, 2);
    CHECK_STATUS(ot_queue_previous(&q), OT_QUEUE_OK);
    CHECK_CURRENT(&q, 30, 2);
    CHECK_STATUS(ot_queue_set_current(&q, 0), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_next(&q), OT_QUEUE_OK);
    CHECK_CURRENT(&q, 10, 0);

    CHECK_STATUS(ot_queue_set_repeat(&q, OT_QUEUE_REPEAT_LIST), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_current(&q, 2), OT_QUEUE_OK);
    CHECK(ot_queue_has_next_track(&q));
    CHECK_STATUS(ot_queue_next(&q), OT_QUEUE_OK);
    CHECK_CURRENT(&q, 10, 0);
    CHECK_STATUS(ot_queue_previous(&q), OT_QUEUE_OK);
    CHECK_CURRENT(&q, 30, 2);
    CHECK_STATUS(ot_queue_skip_next(&q), OT_QUEUE_OK);
    CHECK_CURRENT(&q, 10, 0);
    CHECK_STATUS(ot_queue_skip_previous(&q), OT_QUEUE_OK);
    CHECK_CURRENT(&q, 30, 2);
    CHECK_STATUS(ot_queue_set_repeat(&q, bad), OT_QUEUE_ERR_MODE);
    CHECK(q.repeat == OT_QUEUE_REPEAT_LIST);

    CHECK_STATUS(ot_queue_init(&q, 1), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_list(&q, one, 1, 0), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_next(&q), OT_QUEUE_ERR_END);
    CHECK_CURRENT(&q, 5, 0);
    CHECK_STATUS(ot_queue_previous(&q), OT_QUEUE_ERR_START);
    CHECK_STATUS(ot_queue_skip_next(&q), OT_QUEUE_ERR_END);
    CHECK_STATUS(ot_queue_skip_previous(&q), OT_QUEUE_ERR_START);
    CHECK_STATUS(ot_queue_set_repeat(&q, OT_QUEUE_REPEAT_ONE), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_next(&q), OT_QUEUE_OK);
    CHECK_CURRENT(&q, 5, 0);
    CHECK_STATUS(ot_queue_previous(&q), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_skip_next(&q), OT_QUEUE_ERR_END);
    CHECK_STATUS(ot_queue_skip_previous(&q), OT_QUEUE_ERR_START);
    CHECK_STATUS(ot_queue_set_repeat(&q, OT_QUEUE_REPEAT_LIST), OT_QUEUE_OK);
    CHECK(!ot_queue_has_next_track(&q));
    CHECK_STATUS(ot_queue_next(&q), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_previous(&q), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_skip_next(&q), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_skip_previous(&q), OT_QUEUE_OK);
    CHECK_CURRENT(&q, 5, 0);

    CHECK_STATUS(ot_queue_set_list(&q, NULL, 0, 0), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_repeat(&q, OT_QUEUE_REPEAT_ONE), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_next(&q), OT_QUEUE_ERR_EMPTY);
    CHECK_STATUS(ot_queue_previous(&q), OT_QUEUE_ERR_EMPTY);
    CHECK_STATUS(ot_queue_skip_next(&q), OT_QUEUE_ERR_EMPTY);
    CHECK_STATUS(ot_queue_skip_previous(&q), OT_QUEUE_ERR_EMPTY);
}

static void test_append_and_insert(void) {
    ot_queue_t q;
    ot_queue_id_t ids3[3] = {10, 20, 30};
    ot_queue_id_t ids6[6] = {10, 20, 30, 40, 50, 60};
    ot_queue_id_t one[1] = {5};
    ot_queue_id_t expect4[4] = {5, 10, 20, 30};
    ot_queue_id_t expect6[6] = {10, 15, 20, 25, 30, 35};
    ot_queue_id_t shuffle6[6] = {10, 20, 50, 30, 60, 40};
    ot_queue_id_t inserted7[7] = {10, 70, 20, 50, 30, 60, 40};
    ot_queue_id_t original7[7] = {10, 20, 30, 40, 50, 60, 70};
    ot_queue_id_t appended7[7] = {10, 20, 50, 30, 60, 40, 70};

    CHECK_STATUS(ot_queue_init(&q, 4), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_list(&q, ids3, 3, 1), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_insert(&q, 0, 5), OT_QUEUE_OK);
    CHECK_SIZE(q.count, 4);
    CHECK_ORDER(&q, expect4, 4);
    CHECK_CURRENT(&q, 20, 2);
    CHECK_STATUS(ot_queue_append(&q, 40), OT_QUEUE_ERR_CAPACITY);
    CHECK_SIZE(q.count, 4);
    CHECK_STATUS(ot_queue_insert(&q, 0, 40), OT_QUEUE_ERR_CAPACITY);
    CHECK_STATUS(ot_queue_insert(&q, 5, 40), OT_QUEUE_ERR_INDEX);
    CHECK_ORDER(&q, expect4, 4);

    CHECK_STATUS(ot_queue_init(&q, 2), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_list(&q, NULL, 0, 0), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_insert(&q, 1, 7), OT_QUEUE_ERR_INDEX);
    CHECK_STATUS(ot_queue_insert(&q, 0, 7), OT_QUEUE_OK);
    CHECK_SIZE(q.count, 1);
    CHECK_CURRENT(&q, 7, 0);
    CHECK_STATUS(ot_queue_append(&q, 7), OT_QUEUE_OK);
    CHECK_SIZE(q.count, 2);
    CHECK_CURRENT(&q, 7, 0);
    CHECK_STATUS(ot_queue_append(&q, 7), OT_QUEUE_ERR_CAPACITY);

    CHECK_STATUS(ot_queue_init(&q, 6), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_list(&q, ids3, 3, 1), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_insert(&q, 1, 15), OT_QUEUE_OK);
    CHECK_SIZE(q.count, 4);
    CHECK_CURRENT(&q, 20, 2);
    CHECK_STATUS(ot_queue_insert(&q, 3, 25), OT_QUEUE_OK);
    CHECK_CURRENT(&q, 20, 2);
    CHECK_STATUS(ot_queue_insert(&q, 5, 35), OT_QUEUE_OK);
    CHECK_ORDER(&q, expect6, 6);
    CHECK_CURRENT(&q, 20, 2);
    CHECK_STATUS(ot_queue_insert(&q, 7, 99), OT_QUEUE_ERR_INDEX);

    CHECK_STATUS(ot_queue_init(&q, 1), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_list(&q, one, 1, 0), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_insert(&q, 0, 5), OT_QUEUE_ERR_CAPACITY);
    CHECK_SIZE(q.count, 1);
    CHECK_STATUS(ot_queue_insert(&q, 1, 6), OT_QUEUE_ERR_CAPACITY);

    CHECK_STATUS(ot_queue_init(&q, 8), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_list(&q, ids6, 6, 1), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_seed(&q, 1), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_shuffle(&q, 1), OT_QUEUE_OK);
    CHECK_ORDER(&q, shuffle6, 6);
    CHECK_CURRENT(&q, 20, 1);
    CHECK_STATUS(ot_queue_insert(&q, 1, 70), OT_QUEUE_OK);
    CHECK_SIZE(q.count, 7);
    CHECK_ORDER(&q, inserted7, 7);
    CHECK_CURRENT(&q, 20, 2);
    CHECK_STATUS(ot_queue_set_shuffle(&q, 0), OT_QUEUE_OK);
    CHECK_ORDER(&q, original7, 7);
    CHECK_CURRENT(&q, 20, 1);

    CHECK_STATUS(ot_queue_init(&q, 7), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_list(&q, ids6, 6, 1), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_seed(&q, 1), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_shuffle(&q, 1), OT_QUEUE_OK);
    CHECK_ORDER(&q, shuffle6, 6);
    CHECK_CURRENT(&q, 20, 1);
    CHECK_STATUS(ot_queue_append(&q, 70), OT_QUEUE_OK);
    CHECK_SIZE(q.count, 7);
    CHECK_ORDER(&q, appended7, 7);
    CHECK_CURRENT(&q, 20, 1);
    CHECK_STATUS(ot_queue_set_shuffle(&q, 0), OT_QUEUE_OK);
    CHECK_ORDER(&q, original7, 7);
    CHECK_CURRENT(&q, 20, 1);
}

static void test_remove(void) {
    ot_queue_t q;
    ot_queue_id_t ids5[5] = {10, 20, 30, 40, 50};
    ot_queue_id_t ids3[3] = {10, 20, 30};
    ot_queue_id_t ids6[6] = {10, 20, 30, 40, 50, 60};
    ot_queue_id_t dup[4] = {5, 5, 7, 5};
    ot_queue_id_t expect4[4] = {20, 30, 40, 50};
    ot_queue_id_t expect3[3] = {20, 30, 50};
    ot_queue_id_t expect2[2] = {20, 50};
    ot_queue_id_t expect1[1] = {20};
    ot_queue_id_t dup3[3] = {5, 7, 5};
    ot_queue_id_t dup2[2] = {5, 5};
    ot_queue_id_t shuffle6[6] = {10, 20, 50, 30, 60, 40};
    ot_queue_id_t after_remove0[5] = {20, 50, 30, 60, 40};
    ot_queue_id_t after_remove1[5] = {10, 50, 30, 60, 40};
    ot_queue_id_t remaining0[5] = {20, 30, 40, 50, 60};
    ot_queue_id_t remaining1[5] = {10, 30, 40, 50, 60};

    CHECK_STATUS(ot_queue_init(&q, 5), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_list(&q, ids5, 5, 2), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_remove(&q, 0), OT_QUEUE_OK);
    CHECK_SIZE(q.count, 4);
    CHECK_ORDER(&q, expect4, 4);
    CHECK_CURRENT(&q, 30, 1);
    CHECK_STATUS(ot_queue_remove(&q, 2), OT_QUEUE_OK);
    CHECK_SIZE(q.count, 3);
    CHECK_ORDER(&q, expect3, 3);
    CHECK_CURRENT(&q, 30, 1);
    CHECK_STATUS(ot_queue_remove(&q, 1), OT_QUEUE_OK);
    CHECK_SIZE(q.count, 2);
    CHECK_ORDER(&q, expect2, 2);
    CHECK_CURRENT(&q, 50, 1);
    CHECK_STATUS(ot_queue_remove(&q, 1), OT_QUEUE_OK);
    CHECK_SIZE(q.count, 1);
    CHECK_ORDER(&q, expect1, 1);
    CHECK_CURRENT(&q, 20, 0);
    CHECK_STATUS(ot_queue_remove(&q, 0), OT_QUEUE_OK);
    CHECK_SIZE(q.count, 0);
    CHECK_SIZE(q.current, 0);
    CHECK_STATUS(ot_queue_current(&q, NULL, NULL), OT_QUEUE_ERR_EMPTY);
    CHECK_STATUS(ot_queue_remove(&q, 0), OT_QUEUE_ERR_EMPTY);

    CHECK_STATUS(ot_queue_init(&q, 3), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_list(&q, ids3, 3, 1), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_remove(&q, 3), OT_QUEUE_ERR_INDEX);
    CHECK_SIZE(q.count, 3);
    CHECK_CURRENT(&q, 20, 1);

    CHECK_STATUS(ot_queue_init(&q, 4), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_list(&q, dup, 4, 3), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_remove(&q, 0), OT_QUEUE_OK);
    CHECK_SIZE(q.count, 3);
    CHECK_ORDER(&q, dup3, 3);
    CHECK_CURRENT(&q, 5, 2);
    CHECK_STATUS(ot_queue_remove(&q, 1), OT_QUEUE_OK);
    CHECK_SIZE(q.count, 2);
    CHECK_ORDER(&q, dup2, 2);
    CHECK_CURRENT(&q, 5, 1);
    CHECK_STATUS(ot_queue_remove(&q, 0), OT_QUEUE_OK);
    CHECK_SIZE(q.count, 1);
    CHECK_CURRENT(&q, 5, 0);
    CHECK_STATUS(ot_queue_remove(&q, 0), OT_QUEUE_OK);
    CHECK_SIZE(q.count, 0);

    CHECK_STATUS(ot_queue_init(&q, 6), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_list(&q, ids6, 6, 1), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_seed(&q, 1), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_shuffle(&q, 1), OT_QUEUE_OK);
    CHECK_ORDER(&q, shuffle6, 6);
    CHECK_CURRENT(&q, 20, 1);
    CHECK_STATUS(ot_queue_remove(&q, 0), OT_QUEUE_OK);
    CHECK_SIZE(q.count, 5);
    CHECK_ORDER(&q, after_remove0, 5);
    CHECK_CURRENT(&q, 20, 0);
    CHECK_STATUS(ot_queue_set_shuffle(&q, 0), OT_QUEUE_OK);
    CHECK_ORDER(&q, remaining0, 5);
    CHECK_CURRENT(&q, 20, 0);

    CHECK_STATUS(ot_queue_init(&q, 6), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_list(&q, ids6, 6, 1), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_seed(&q, 1), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_shuffle(&q, 1), OT_QUEUE_OK);
    CHECK_ORDER(&q, shuffle6, 6);
    CHECK_CURRENT(&q, 20, 1);
    CHECK_STATUS(ot_queue_remove(&q, 1), OT_QUEUE_OK);
    CHECK_SIZE(q.count, 5);
    CHECK_ORDER(&q, after_remove1, 5);
    CHECK_CURRENT(&q, 50, 1);
    CHECK_STATUS(ot_queue_set_shuffle(&q, 0), OT_QUEUE_OK);
    CHECK_ORDER(&q, remaining1, 5);
    CHECK_CURRENT(&q, 50, 3);
}

static void test_move(void) {
    ot_queue_t q;
    ot_queue_id_t ids5[5] = {10, 20, 30, 40, 50};
    ot_queue_id_t ids6[6] = {10, 20, 30, 40, 50, 60};
    ot_queue_id_t moved1[5] = {10, 30, 40, 20, 50};
    ot_queue_id_t moved2[5] = {30, 40, 10, 20, 50};
    ot_queue_id_t moved3[5] = {50, 30, 40, 10, 20};
    ot_queue_id_t shuffle6[6] = {10, 20, 50, 30, 60, 40};
    ot_queue_id_t moved_shuffle_a[6] = {20, 50, 10, 30, 60, 40};
    ot_queue_id_t moved_shuffle_b[6] = {10, 50, 30, 60, 20, 40};
    ot_queue_id_t moved_shuffle_c[6] = {50, 10, 30, 60, 20, 40};
    ot_queue_id_t original6[6] = {10, 20, 30, 40, 50, 60};

    CHECK_STATUS(ot_queue_init(&q, 5), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_list(&q, ids5, 5, 0), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_move(&q, 1, 3), OT_QUEUE_OK);
    CHECK_ORDER(&q, moved1, 5);
    CHECK_CURRENT(&q, 10, 0);
    CHECK_STATUS(ot_queue_move(&q, 0, 2), OT_QUEUE_OK);
    CHECK_ORDER(&q, moved2, 5);
    CHECK_CURRENT(&q, 10, 2);
    CHECK_STATUS(ot_queue_move(&q, 4, 0), OT_QUEUE_OK);
    CHECK_ORDER(&q, moved3, 5);
    CHECK_CURRENT(&q, 10, 3);
    CHECK_STATUS(ot_queue_move(&q, 1, 1), OT_QUEUE_OK);
    CHECK_ORDER(&q, moved3, 5);
    CHECK_CURRENT(&q, 10, 3);
    CHECK_STATUS(ot_queue_move(&q, 5, 0), OT_QUEUE_ERR_INDEX);
    CHECK_STATUS(ot_queue_move(&q, 0, 5), OT_QUEUE_ERR_INDEX);
    CHECK_SIZE(q.count, 5);
    CHECK_STATUS(ot_queue_move(&q, 0, 1), OT_QUEUE_OK);

    CHECK_STATUS(ot_queue_init(&q, 5), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_move(&q, 0, 0), OT_QUEUE_ERR_EMPTY);

    CHECK_STATUS(ot_queue_init(&q, 6), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_list(&q, ids6, 6, 1), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_seed(&q, 1), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_shuffle(&q, 1), OT_QUEUE_OK);
    CHECK_ORDER(&q, shuffle6, 6);
    CHECK_CURRENT(&q, 20, 1);
    CHECK_STATUS(ot_queue_move(&q, 0, 2), OT_QUEUE_OK);
    CHECK_ORDER(&q, moved_shuffle_a, 6);
    CHECK_CURRENT(&q, 20, 0);
    CHECK_STATUS(ot_queue_move(&q, 0, 4), OT_QUEUE_OK);
    CHECK_ORDER(&q, moved_shuffle_c, 6);
    CHECK_CURRENT(&q, 20, 4);
    CHECK_STATUS(ot_queue_set_shuffle(&q, 0), OT_QUEUE_OK);
    CHECK_ORDER(&q, original6, 6);
    CHECK_CURRENT(&q, 20, 1);

    CHECK_STATUS(ot_queue_init(&q, 6), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_list(&q, ids6, 6, 1), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_seed(&q, 1), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_shuffle(&q, 1), OT_QUEUE_OK);
    CHECK_ORDER(&q, shuffle6, 6);
    CHECK_STATUS(ot_queue_move(&q, 1, 4), OT_QUEUE_OK);
    CHECK_ORDER(&q, moved_shuffle_b, 6);
    CHECK_CURRENT(&q, 20, 4);
    CHECK_STATUS(ot_queue_move(&q, 4, 1), OT_QUEUE_OK);
    CHECK_ORDER(&q, shuffle6, 6);
    CHECK_CURRENT(&q, 20, 1);
}

static void test_shuffle(void) {
    ot_queue_t q;
    ot_queue_t other;
    ot_queue_t different;
    ot_queue_id_t ids6[6] = {10, 20, 30, 40, 50, 60};
    ot_queue_id_t shuffle1[6] = {10, 20, 50, 30, 60, 40};
    ot_queue_id_t shuffle2[6] = {10, 20, 40, 50, 30, 60};
    ot_queue_id_t shuffle_seed2[6] = {10, 20, 30, 40, 60, 50};
    ot_queue_id_t original6[6] = {10, 20, 30, 40, 50, 60};
    uint64_t rng_before;

    CHECK_STATUS(ot_queue_init(&q, 6), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_list(&q, ids6, 6, 1), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_seed(&q, 1), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_shuffle(&q, 1), OT_QUEUE_OK);
    CHECK(q.shuffle == 1);
    CHECK_ORDER(&q, shuffle1, 6);
    CHECK_CURRENT(&q, 20, 1);

    rng_before = q.rng;
    CHECK_STATUS(ot_queue_set_shuffle(&q, 1), OT_QUEUE_OK);
    CHECK(q.rng == rng_before);
    CHECK_ORDER(&q, shuffle1, 6);
    CHECK_STATUS(ot_queue_set_shuffle(&q, 0), OT_QUEUE_OK);
    CHECK(q.shuffle == 0);
    CHECK_ORDER(&q, original6, 6);
    CHECK_CURRENT(&q, 20, 1);

    CHECK_STATUS(ot_queue_set_shuffle(&q, 1), OT_QUEUE_OK);
    CHECK_ORDER(&q, shuffle2, 6);
    CHECK_CURRENT(&q, 20, 1);
    CHECK_STATUS(ot_queue_set_shuffle(&q, 0), OT_QUEUE_OK);
    CHECK_ORDER(&q, original6, 6);

    CHECK_STATUS(ot_queue_init(&q, 6), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_list(&q, ids6, 6, 1), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_seed(&q, 1), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_shuffle(&q, 1), OT_QUEUE_OK);
    CHECK_ORDER(&q, shuffle1, 6);
    CHECK_STATUS(ot_queue_set_current(&q, 5), OT_QUEUE_OK);
    CHECK_CURRENT(&q, 40, 5);
    CHECK_STATUS(ot_queue_set_repeat(&q, OT_QUEUE_REPEAT_OFF), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_next(&q), OT_QUEUE_ERR_END);
    CHECK_CURRENT(&q, 40, 5);
    CHECK_STATUS(ot_queue_set_repeat(&q, OT_QUEUE_REPEAT_LIST), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_next(&q), OT_QUEUE_OK);
    CHECK_CURRENT(&q, 10, 0);
    CHECK_STATUS(ot_queue_previous(&q), OT_QUEUE_OK);
    CHECK_CURRENT(&q, 40, 5);
    CHECK_STATUS(ot_queue_set_repeat(&q, OT_QUEUE_REPEAT_ONE), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_next(&q), OT_QUEUE_OK);
    CHECK_CURRENT(&q, 40, 5);
    CHECK_STATUS(ot_queue_previous(&q), OT_QUEUE_OK);
    CHECK_CURRENT(&q, 40, 5);
    CHECK_STATUS(ot_queue_skip_next(&q), OT_QUEUE_ERR_END);
    CHECK_STATUS(ot_queue_set_current(&q, 1), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_skip_next(&q), OT_QUEUE_OK);
    CHECK_CURRENT(&q, 50, 2);
    CHECK_STATUS(ot_queue_set_repeat(&q, OT_QUEUE_REPEAT_OFF), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_current(&q, 0), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_previous(&q), OT_QUEUE_ERR_START);
    CHECK_CURRENT(&q, 10, 0);

    CHECK_STATUS(ot_queue_init(&q, 6), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_list(&q, ids6, 6, 1), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_seed(&q, 1), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_shuffle(&q, 1), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_next(&q), OT_QUEUE_OK);
    CHECK_CURRENT(&q, 50, 2);
    CHECK_STATUS(ot_queue_set_shuffle(&q, 0), OT_QUEUE_OK);
    CHECK(q.shuffle == 0);
    CHECK_ORDER(&q, original6, 6);
    CHECK_CURRENT(&q, 50, 4);

    CHECK_STATUS(ot_queue_init(&other, 6), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_list(&other, ids6, 6, 1), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_seed(&other, 1), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_shuffle(&other, 1), OT_QUEUE_OK);
    CHECK_ORDER(&other, shuffle1, 6);
    CHECK(order_equal(&q, original6, 6));
    CHECK_CURRENT(&other, 20, 1);

    CHECK_STATUS(ot_queue_init(&different, 6), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_list(&different, ids6, 6, 1), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_seed(&different, 2), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_shuffle(&different, 1), OT_QUEUE_OK);
    CHECK_ORDER(&different, shuffle_seed2, 6);
    CHECK(!order_equal(&different, shuffle1, 6));
}

static void test_clear(void) {
    ot_queue_t q;
    ot_queue_id_t ids3[3] = {10, 20, 30};
    ot_queue_id_t id = 0;
    size_t index = 9;

    CHECK_STATUS(ot_queue_init(&q, 4), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_list(&q, ids3, 3, 1), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_repeat(&q, OT_QUEUE_REPEAT_LIST), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_seed(&q, 77), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_set_shuffle(&q, 1), OT_QUEUE_OK);
    CHECK(q.shuffle == 1);
    CHECK_STATUS(ot_queue_clear(&q), OT_QUEUE_OK);
    CHECK_SIZE(q.count, 0);
    CHECK_SIZE(q.current, 0);
    CHECK(q.shuffle == 0);
    CHECK(q.repeat == OT_QUEUE_REPEAT_LIST);
    CHECK_SIZE(q.capacity, 4);
    CHECK(q.rng == 77);
    CHECK_STATUS(ot_queue_current(&q, &id, &index), OT_QUEUE_ERR_EMPTY);
    CHECK_ID(id, 0);
    CHECK_SIZE(index, 0);
    CHECK_STATUS(ot_queue_at(&q, 0, &id), OT_QUEUE_ERR_EMPTY);
    CHECK_STATUS(ot_queue_clear(&q), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_append(&q, 5), OT_QUEUE_OK);
    CHECK_SIZE(q.count, 1);
    CHECK_CURRENT(&q, 5, 0);
}

static void test_page_at_queue_end(void) {
    ot_queue_t q;
    ot_queue_id_t ids[] = {10, 20, 30, 40};
    CHECK_STATUS(ot_queue_init(&q, 6), OT_QUEUE_OK);
    CHECK(!ot_queue_needs_page(&q));
    CHECK_STATUS(ot_queue_set_list(&q, ids, 4, 0), OT_QUEUE_OK);
    CHECK(!ot_queue_needs_page(&q));
    CHECK_STATUS(ot_queue_skip_next(&q), OT_QUEUE_OK);
    CHECK(ot_queue_needs_page(&q));
    CHECK_STATUS(ot_queue_set_current(&q, 3), OT_QUEUE_OK);
    CHECK_STATUS(ot_queue_next(&q), OT_QUEUE_ERR_END);
    CHECK(!ot_queue_has_next_track(&q));
    CHECK(ot_queue_needs_page(&q));
    CHECK_STATUS(ot_queue_insert(&q, q.count, 50), OT_QUEUE_OK);
    CHECK_CURRENT(&q, 40, 3);
    CHECK(ot_queue_has_next_track(&q));
    CHECK_STATUS(ot_queue_skip_next(&q), OT_QUEUE_OK);
    CHECK_CURRENT(&q, 50, 4);
    CHECK_STATUS(ot_queue_append(&q, 60), OT_QUEUE_OK);
    CHECK(!ot_queue_needs_page(&q));
}

int main(void) {
    test_page_at_queue_end();
    test_init_and_null();
    test_set_list();
    test_repeat_and_navigation();
    test_append_and_insert();
    test_remove();
    test_move();
    test_shuffle();
    test_clear();
    if (failures != 0) {
        fprintf(stderr, "test_queue: %d failures\n", failures);
        return 1;
    }
    printf("test_queue: ok\n");
    return 0;
}
