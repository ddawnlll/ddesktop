#ifndef DD_RING_H
#define DD_RING_H

#include "dd_zar.h"

#define DD_RING_CAP 1024u
#define DD_RING_MASK (DD_RING_CAP - 1u)

typedef struct {
    dd_ev_t  buf[DD_RING_CAP];
    uint32_t head;
    uint32_t tail;
    uint32_t dropped;
} dd_ring_t;

void     dd_ring_init(dd_ring_t *r);
bool     dd_ring_push(dd_ring_t *r, const dd_ev_t *ev);
int32_t  dd_ring_drain(dd_ring_t *r, dd_ev_t *out, int32_t max_n);
uint32_t dd_ring_count(const dd_ring_t *r);

#endif
