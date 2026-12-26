#ifndef OT_HTTP_WORKERS_H
#define OT_HTTP_WORKERS_H

#include <stddef.h>

enum { OT_HTTP_WORKER_LIMIT = 6 };

/* count starting threads as available until they take a request */
typedef struct {
    size_t limit;
    size_t live;
    size_t busy;
} ot_http_workers;

static inline int ot_http_reserve_worker(ot_http_workers *workers, size_t queued) {
    if (workers->live >= workers->limit || queued <= workers->live - workers->busy) return 0;
    workers->live++;
    return 1;
}

#endif
