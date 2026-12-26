#include "ot_http_workers.h"
#include <assert.h>

int main(void) {
    ot_http_workers workers = { OT_HTTP_WORKER_LIMIT, 0, 0 };
    ot_http_workers api = { 1, 0, 0 };
    size_t queued;

    assert(ot_http_reserve_worker(&api, 1));
    api.busy++;
    assert(!ot_http_reserve_worker(&api, 1));

    /* a burst can arrive before any thread starts */
    for (queued = 1; queued <= OT_HTTP_WORKER_LIMIT; queued++) {
        assert(ot_http_reserve_worker(&workers, queued));
    }
    assert(!ot_http_reserve_worker(&workers, OT_HTTP_WORKER_LIMIT + 1));
    workers.busy = OT_HTTP_WORKER_LIMIT;
    assert(!ot_http_reserve_worker(&workers, 1));

    /* reuse idle threads and replace only those that timed out */
    workers.busy = 2;
    workers.live = 3;
    assert(!ot_http_reserve_worker(&workers, 1));
    assert(ot_http_reserve_worker(&workers, 2));
    assert(workers.live == 4);
    return 0;
}
