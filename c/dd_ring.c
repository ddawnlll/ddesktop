/*
 * dd_ring.c - Fixed-capacity 1024-entry event ring (32 KiB, zero heap).
 * Single-threaded by design: listeners push, Goose drains.
 */
#include "dd_ring.h"
#include <string.h>

void dd_ring_init(dd_ring_t *r) {
    memset(r, 0, sizeof(*r));
}

bool dd_ring_push(dd_ring_t *r, const dd_ev_t *ev) {
    if (!r || !ev) return false;
    if ((r->head - r->tail) >= DD_RING_CAP) {
        r->dropped++;
        return false;
    }
    r->buf[r->head & DD_RING_MASK] = *ev;
    r->head++;
    return true;
}

int32_t dd_ring_drain(dd_ring_t *r, dd_ev_t *out, int32_t max_n) {
    if (!r || !out || max_n <= 0) return 0;
    int32_t n = 0;
    while (n < max_n && r->tail != r->head) {
        out[n++] = r->buf[r->tail & DD_RING_MASK];
        r->tail++;
    }
    return n;
}

uint32_t dd_ring_count(const dd_ring_t *r) {
    return r ? (r->head - r->tail) : 0;
}
