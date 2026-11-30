/*
 * dd_zar.c - Thin C layer ("zar") bridging wlroots 0.20 to Goose.
 *
 * Rules:
 *   1. Single process, single thread, single poll() in dd_wait().
 *   2. Inverted control: every wlroots listener only appends a 32-byte dd_ev_t
 *      to g_ring. C never decides focus, placement, or keybindings.
 *   3. No wlr_scene, no layer-shell, no XCursor theme loading.
 */
#define _GNU_SOURCE
#define WLR_USE_UNSTABLE
#include "dd_apps.h"
#include "dd_gl.h"
#include "dd_ring.h"
#include "dd_text.h"
#include "dd_zar.h"

#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#include <wayland-server-core.h>
#include <xkbcommon/xkbcommon.h>
#include <wlr/backend.h>
#include <wlr/backend/headless.h>
#include <wlr/render/allocator.h>
#include <wlr/render/wlr_renderer.h>
#include <wlr/types/wlr_compositor.h>
#include <wlr/types/wlr_cursor.h>
#include <wlr/types/wlr_cursor_shape_v1.h>
#include <wlr/types/wlr_data_control_v1.h>
#include <wlr/types/wlr_data_device.h>
#include <wlr/types/wlr_fractional_scale_v1.h>
#include <wlr/types/wlr_gamma_control_v1.h>
#include <wlr/types/wlr_idle_inhibit_v1.h>
#include <wlr/types/wlr_idle_notify_v1.h>
#include <wlr/types/wlr_pointer_constraints_v1.h>
#include <wlr/types/wlr_presentation_time.h>
#include <wlr/types/wlr_primary_selection_v1.h>
#include <wlr/types/wlr_relative_pointer_v1.h>
#include <wlr/types/wlr_screencopy_v1.h>
#include <wlr/types/wlr_tearing_control_v1.h>
#include <wlr/types/wlr_viewporter.h>
#include <wlr/types/wlr_xdg_activation_v1.h>
#include <wlr/types/wlr_input_device.h>
#include <wlr/types/wlr_keyboard.h>
#include <wlr/types/wlr_output.h>
#include <wlr/types/wlr_output_layout.h>
#include <wlr/types/wlr_pointer.h>
#include <wlr/types/wlr_seat.h>
#include <wlr/types/wlr_subcompositor.h>
#include <wlr/types/wlr_xdg_decoration_v1.h>
#include <wlr/types/wlr_xdg_shell.h>
#include <wlr/util/log.h>

#define MAX_OUTS 8
#define MAX_WINS 256
#define MAX_KBDS 16

typedef struct {
    bool in_use;
    uint32_t id;
    struct wlr_output *wlr_output;
    struct wl_listener frame;
    struct wl_listener request_state;
    struct wl_listener destroy;
} dd_out_t;

typedef struct {
    bool in_use;
    bool mapped;
    uint32_t id;
    struct wlr_xdg_toplevel *toplevel;
    struct wlr_xdg_toplevel_decoration_v1 *deco;
    struct wl_listener map;
    struct wl_listener unmap;
    struct wl_listener commit;
    struct wl_listener destroy;
    struct wl_listener set_title;
    struct wl_listener req_move;
    struct wl_listener req_resize;
    struct wl_listener req_max;
    struct wl_listener req_full;
} dd_win_t;

typedef struct {
    bool in_use;
    struct wlr_keyboard *wlr_kbd;
    struct wl_listener modifiers;
    struct wl_listener key;
    struct wl_listener destroy;
} dd_kbd_t;

/* Core wlroots objects owned by this single-thread process. */
static struct wl_display        *g_dpy        = NULL;
static struct wl_event_loop     *g_loop       = NULL;
static struct wlr_backend       *g_backend    = NULL;
static struct wlr_renderer      *g_renderer   = NULL;
static struct wlr_allocator     *g_allocator  = NULL;
static struct wlr_output_layout *g_layout     = NULL;
static struct wlr_xdg_shell     *g_xdg_shell  = NULL;
static struct wlr_seat          *g_seat       = NULL;
static struct wlr_cursor        *g_cursor     = NULL;
static struct wlr_xdg_decoration_manager_v1 *g_deco_mgr = NULL;

/* Global wlroots listeners (must be removed before wl_display_destroy). */
static struct wl_listener g_new_output;
static struct wl_listener g_new_input;
static struct wl_listener g_new_toplevel;
static struct wl_listener g_new_deco;
static struct wl_listener g_cursor_motion;
static struct wl_listener g_cursor_motion_abs;
static struct wl_listener g_cursor_button;
static struct wl_listener g_cursor_axis;
static struct wl_listener g_cursor_frame;
static struct wl_listener g_req_cursor;
static struct wl_listener g_req_set_sel;

/* Fixed-capacity tables: zero dynamic allocation during normal operation. */
static dd_out_t  g_outs[MAX_OUTS];
static dd_win_t  g_wins[MAX_WINS];
static dd_kbd_t  g_kbds[MAX_KBDS];
static dd_ring_t g_ring;

static uint32_t  g_next_out_id = 1;
static uint32_t  g_next_win_id = 1;
static char      g_socket_name[128] = {0};
static int       g_sig_pipe[2] = { -1, -1 }; /* self-pipe to wake poll() on SIGTERM/SIGINT */
static bool      g_quit_requested = false;
static uint32_t  g_cur_mods = 0;

/* ---------------- Helpers ---------------- */

uint32_t dd_now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint32_t)((uint64_t)ts.tv_sec * 1000u + (uint64_t)ts.tv_nsec / 1000000u);
}

static void push_ev(dd_ev_t ev) {
    if (ev.time_ms == 0) ev.time_ms = dd_now_ms();
    dd_ring_push(&g_ring, &ev);
}

static void on_signal(int sig) {
    (void)sig;
    g_quit_requested = true;
    if (g_sig_pipe[1] >= 0) {
        uint8_t b = 1;
        ssize_t ignored = write(g_sig_pipe[1], &b, 1);
        (void)ignored;
    }
}

static dd_out_t *find_out(uint32_t id) {
    for (int i = 0; i < MAX_OUTS; i++) {
        if (g_outs[i].in_use && g_outs[i].id == id) return &g_outs[i];
    }
    return NULL;
}

static dd_win_t *find_win(uint32_t id) {
    for (int i = 0; i < MAX_WINS; i++) {
        if (g_wins[i].in_use && g_wins[i].id == id) return &g_wins[i];
    }
    return NULL;
}

/* ---------------- Output listeners ---------------- */

static void on_out_frame(struct wl_listener *l, void *data) {
    (void)data;
    dd_out_t *o = wl_container_of(l, o, frame);
    push_ev((dd_ev_t){ .kind = DD_EV_OUTPUT_FRAME, .id = o->id });
}

static void on_out_request_state(struct wl_listener *l, void *data) {
    dd_out_t *o = wl_container_of(l, o, request_state);
    const struct wlr_output_event_request_state *ev = data;
    wlr_output_commit_state(o->wlr_output, ev->state);

    int w = 0, h = 0;
    wlr_output_effective_resolution(o->wlr_output, &w, &h);
    push_ev((dd_ev_t){
        .kind = DD_EV_OUTPUT_ADD,
        .id = o->id,
        .a = w, .b = h,
        .c = (int32_t)(o->wlr_output->scale * 100.0f),
        .d = o->wlr_output->refresh,
    });
}

static void on_out_destroy(struct wl_listener *l, void *data) {
    (void)data;
    dd_out_t *o = wl_container_of(l, o, destroy);
    wl_list_remove(&o->frame.link);
    wl_list_remove(&o->request_state.link);
    wl_list_remove(&o->destroy.link);
    uint32_t id = o->id;
    o->in_use = false;
    o->wlr_output = NULL;
    push_ev((dd_ev_t){ .kind = DD_EV_OUTPUT_REMOVE, .id = id });
}

static void on_new_output(struct wl_listener *l, void *data) {
    (void)l;
    struct wlr_output *wlr_out = data;
    wlr_output_init_render(wlr_out, g_allocator, g_renderer);

    struct wlr_output_state state;
    wlr_output_state_init(&state);
    wlr_output_state_set_enabled(&state, true);
    struct wlr_output_mode *mode = wlr_output_preferred_mode(wlr_out);
    if (mode) wlr_output_state_set_mode(&state, mode);
    wlr_output_commit_state(wlr_out, &state);
    wlr_output_state_finish(&state);

    wlr_output_layout_add_auto(g_layout, wlr_out);

    dd_out_t *slot = NULL;
    for (int i = 0; i < MAX_OUTS; i++) {
        if (!g_outs[i].in_use) { slot = &g_outs[i]; break; }
    }
    if (!slot) return;

    memset(slot, 0, sizeof(*slot));
    slot->in_use = true;
    slot->id = g_next_out_id++;
    slot->wlr_output = wlr_out;

    slot->frame.notify = on_out_frame;
    wl_signal_add(&wlr_out->events.frame, &slot->frame);
    slot->request_state.notify = on_out_request_state;
    wl_signal_add(&wlr_out->events.request_state, &slot->request_state);
    slot->destroy.notify = on_out_destroy;
    wl_signal_add(&wlr_out->events.destroy, &slot->destroy);

    int w = 0, h = 0;
    wlr_output_effective_resolution(wlr_out, &w, &h);
    push_ev((dd_ev_t){
        .kind = DD_EV_OUTPUT_ADD,
        .id = slot->id,
        .a = w, .b = h,
        .c = (int32_t)(wlr_out->scale * 100.0f),
        .d = wlr_out->refresh,
    });
}

/* ---------------- XDG Toplevel listeners ---------------- */

static void on_win_map(struct wl_listener *l, void *data) {
    (void)data;
    dd_win_t *w = wl_container_of(l, w, map);
    w->mapped = true;
    struct wlr_box geo = w->toplevel->base->geometry;
    int bw = geo.width  > 0 ? geo.width  : w->toplevel->base->surface->current.width;
    int bh = geo.height > 0 ? geo.height : w->toplevel->base->surface->current.height;
    push_ev((dd_ev_t){ .kind = DD_EV_MAP, .id = w->id, .a = bw, .b = bh, .d = 1 });
}

static void on_win_unmap(struct wl_listener *l, void *data) {
    (void)data;
    dd_win_t *w = wl_container_of(l, w, unmap);
    w->mapped = false;
    push_ev((dd_ev_t){ .kind = DD_EV_UNMAP, .id = w->id });
}

static void on_win_commit(struct wl_listener *l, void *data) {
    (void)data;
    dd_win_t *w = wl_container_of(l, w, commit);
    if (w->toplevel->base->initial_commit) {
        /* wlroots 0.20 requires waiting until initial_commit before sending decoration mode. */
        if (w->deco) {
            wlr_xdg_toplevel_decoration_v1_set_mode(
                w->deco, WLR_XDG_TOPLEVEL_DECORATION_V1_MODE_SERVER_SIDE);
        }
        wlr_xdg_toplevel_set_size(w->toplevel, 0, 0);
        return;
    }
    if (!w->mapped) return;
    struct wlr_box geo = w->toplevel->base->geometry;
    int bw = geo.width  > 0 ? geo.width  : w->toplevel->base->surface->current.width;
    int bh = geo.height > 0 ? geo.height : w->toplevel->base->surface->current.height;
    push_ev((dd_ev_t){ .kind = DD_EV_COMMIT, .id = w->id, .a = bw, .b = bh });
}

static void on_win_title(struct wl_listener *l, void *data) {
    (void)data;
    dd_win_t *w = wl_container_of(l, w, set_title);
    push_ev((dd_ev_t){ .kind = DD_EV_TITLE, .id = w->id });
}

static void on_win_req_move(struct wl_listener *l, void *data) {
    (void)data;
    dd_win_t *w = wl_container_of(l, w, req_move);
    push_ev((dd_ev_t){ .kind = DD_EV_REQ_MOVE, .id = w->id });
}

static void on_win_req_resize(struct wl_listener *l, void *data) {
    dd_win_t *w = wl_container_of(l, w, req_resize);
    struct wlr_xdg_toplevel_resize_event *ev = data;
    push_ev((dd_ev_t){ .kind = DD_EV_REQ_RESIZE, .id = w->id, .a = (int32_t)ev->edges });
}

static void on_win_req_max(struct wl_listener *l, void *data) {
    (void)data;
    dd_win_t *w = wl_container_of(l, w, req_max);
    if (w->toplevel->base->initialized) {
        push_ev((dd_ev_t){ .kind = DD_EV_REQ_MAX, .id = w->id, .a = w->toplevel->requested.maximized ? 1 : 0 });
    }
}

static void on_win_req_full(struct wl_listener *l, void *data) {
    (void)data;
    dd_win_t *w = wl_container_of(l, w, req_full);
    if (w->toplevel->base->initialized) {
        push_ev((dd_ev_t){ .kind = DD_EV_REQ_FULL, .id = w->id, .a = w->toplevel->requested.fullscreen ? 1 : 0 });
    }
}

static void on_win_destroy(struct wl_listener *l, void *data) {
    (void)data;
    dd_win_t *w = wl_container_of(l, w, destroy);
    wl_list_remove(&w->map.link);
    wl_list_remove(&w->unmap.link);
    wl_list_remove(&w->commit.link);
    wl_list_remove(&w->destroy.link);
    wl_list_remove(&w->set_title.link);
    wl_list_remove(&w->req_move.link);
    wl_list_remove(&w->req_resize.link);
    wl_list_remove(&w->req_max.link);
    wl_list_remove(&w->req_full.link);
    uint32_t id = w->id;
    bool was_mapped = w->mapped;
    w->in_use = false;
    w->mapped = false;
    w->toplevel = NULL;
    w->deco = NULL;
    if (was_mapped) push_ev((dd_ev_t){ .kind = DD_EV_UNMAP, .id = id });
}

static void on_new_toplevel(struct wl_listener *l, void *data) {
    (void)l;
    struct wlr_xdg_toplevel *tl = data;
    dd_win_t *slot = NULL;
    for (int i = 0; i < MAX_WINS; i++) {
        if (!g_wins[i].in_use) { slot = &g_wins[i]; break; }
    }
    if (!slot) return;

    memset(slot, 0, sizeof(*slot));
    slot->in_use = true;
    slot->id = g_next_win_id++;
    slot->toplevel = tl;
    tl->base->data = slot;

    slot->map.notify = on_win_map;
    wl_signal_add(&tl->base->surface->events.map, &slot->map);
    slot->unmap.notify = on_win_unmap;
    wl_signal_add(&tl->base->surface->events.unmap, &slot->unmap);
    slot->commit.notify = on_win_commit;
    wl_signal_add(&tl->base->surface->events.commit, &slot->commit);
    slot->destroy.notify = on_win_destroy;
    wl_signal_add(&tl->events.destroy, &slot->destroy);
    slot->set_title.notify = on_win_title;
    wl_signal_add(&tl->events.set_title, &slot->set_title);
    slot->req_move.notify = on_win_req_move;
    wl_signal_add(&tl->events.request_move, &slot->req_move);
    slot->req_resize.notify = on_win_req_resize;
    wl_signal_add(&tl->events.request_resize, &slot->req_resize);
    slot->req_max.notify = on_win_req_max;
    wl_signal_add(&tl->events.request_maximize, &slot->req_max);
    slot->req_full.notify = on_win_req_full;
    wl_signal_add(&tl->events.request_fullscreen, &slot->req_full);
}

static void on_new_deco(struct wl_listener *l, void *data) {
    (void)l;
    struct wlr_xdg_toplevel_decoration_v1 *deco = data;
    if (!deco->toplevel || !deco->toplevel->base) return;
    if (deco->toplevel->base->data) {
        ((dd_win_t *)deco->toplevel->base->data)->deco = deco;
    }
    if (deco->toplevel->base->initialized) {
        wlr_xdg_toplevel_decoration_v1_set_mode(
            deco, WLR_XDG_TOPLEVEL_DECORATION_V1_MODE_SERVER_SIDE);
    }
}

/* ---------------- Input listeners (keyboard & pointer) ---------------- */

static void on_kbd_modifiers(struct wl_listener *l, void *data) {
    (void)data;
    dd_kbd_t *k = wl_container_of(l, k, modifiers);
    g_cur_mods = wlr_keyboard_get_modifiers(k->wlr_kbd);
    wlr_seat_set_keyboard(g_seat, k->wlr_kbd);
    wlr_seat_keyboard_notify_modifiers(g_seat, &k->wlr_kbd->modifiers);
}

static void on_kbd_key(struct wl_listener *l, void *data) {
    dd_kbd_t *k = wl_container_of(l, k, key);
    struct wlr_keyboard_key_event *ev = data;
    uint32_t mods = wlr_keyboard_get_modifiers(k->wlr_kbd);
    g_cur_mods = mods;

    xkb_keysym_t sym = xkb_state_key_get_one_sym(k->wlr_kbd->xkb_state, ev->keycode + 8);
    uint32_t utf32   = xkb_state_key_get_utf32(k->wlr_kbd->xkb_state, ev->keycode + 8);

    push_ev((dd_ev_t){
        .kind = DD_EV_KEY,
        .sub  = (ev->state == WL_KEYBOARD_KEY_STATE_PRESSED) ? 1 : 0,
        .a = (int32_t)sym,
        .b = (int32_t)mods,
        .c = (int32_t)ev->keycode,
        .d = (int32_t)utf32,
        .time_ms = ev->time_msec,
    });

    /* Forward non-WM keys directly to the focused client. */
    bool is_wm_combo = (mods & WLR_MODIFIER_LOGO) != 0 ||
                       ((mods & WLR_MODIFIER_ALT) && (sym == XKB_KEY_Tab || sym == XKB_KEY_F4));
    if (!is_wm_combo) {
        wlr_seat_set_keyboard(g_seat, k->wlr_kbd);
        wlr_seat_keyboard_notify_key(g_seat, ev->time_msec, ev->keycode, ev->state);
    }
}

static void on_kbd_destroy(struct wl_listener *l, void *data) {
    (void)data;
    dd_kbd_t *k = wl_container_of(l, k, destroy);
    wl_list_remove(&k->modifiers.link);
    wl_list_remove(&k->key.link);
    wl_list_remove(&k->destroy.link);
    k->in_use = false;
    k->wlr_kbd = NULL;
}

static void on_cursor_motion(struct wl_listener *l, void *data) {
    (void)l;
    struct wlr_pointer_motion_event *ev = data;
    wlr_cursor_move(g_cursor, &ev->pointer->base, ev->delta_x, ev->delta_y);
    push_ev((dd_ev_t){
        .kind = DD_EV_MOTION,
        .a = (int32_t)g_cursor->x,
        .b = (int32_t)g_cursor->y,
        .time_ms = ev->time_msec,
    });
}

static void on_cursor_motion_abs(struct wl_listener *l, void *data) {
    (void)l;
    struct wlr_pointer_motion_absolute_event *ev = data;
    wlr_cursor_warp_absolute(g_cursor, &ev->pointer->base, ev->x, ev->y);
    push_ev((dd_ev_t){
        .kind = DD_EV_MOTION,
        .a = (int32_t)g_cursor->x,
        .b = (int32_t)g_cursor->y,
        .time_ms = ev->time_msec,
    });
}

static void on_cursor_button(struct wl_listener *l, void *data) {
    (void)l;
    struct wlr_pointer_button_event *ev = data;
    push_ev((dd_ev_t){
        .kind = DD_EV_BUTTON,
        .sub  = (ev->state == WL_POINTER_BUTTON_STATE_PRESSED) ? 1 : 0,
        .a = (int32_t)ev->button,
        .b = (int32_t)g_cursor->x,
        .c = (int32_t)g_cursor->y,
        .d = (int32_t)g_cur_mods,
        .time_ms = ev->time_msec,
    });
}

static void on_cursor_axis(struct wl_listener *l, void *data) {
    (void)l;
    struct wlr_pointer_axis_event *ev = data;
    push_ev((dd_ev_t){
        .kind = DD_EV_AXIS,
        .sub  = (uint16_t)ev->orientation,
        .a = (int32_t)(ev->delta * 10.0),
        .b = (int32_t)g_cursor->x,
        .c = (int32_t)g_cursor->y,
        .time_ms = ev->time_msec,
    });
}

static void on_cursor_frame(struct wl_listener *l, void *data) {
    (void)l; (void)data;
    wlr_seat_pointer_notify_frame(g_seat);
}

static void on_new_input(struct wl_listener *l, void *data) {
    (void)l;
    struct wlr_input_device *dev = data;
    if (dev->type == WLR_INPUT_DEVICE_KEYBOARD) {
        struct wlr_keyboard *kbd = wlr_keyboard_from_input_device(dev);
        struct xkb_context *ctx = xkb_context_new(XKB_CONTEXT_NO_FLAGS);
        struct xkb_keymap  *km  = xkb_keymap_new_from_names(ctx, NULL, XKB_KEYMAP_COMPILE_NO_FLAGS);
        wlr_keyboard_set_keymap(kbd, km);
        xkb_keymap_unref(km);
        xkb_context_unref(ctx);
        wlr_keyboard_set_repeat_info(kbd, 25, 400);

        for (int i = 0; i < MAX_KBDS; i++) {
            if (!g_kbds[i].in_use) {
                g_kbds[i].in_use = true;
                g_kbds[i].wlr_kbd = kbd;
                g_kbds[i].modifiers.notify = on_kbd_modifiers;
                wl_signal_add(&kbd->events.modifiers, &g_kbds[i].modifiers);
                g_kbds[i].key.notify = on_kbd_key;
                wl_signal_add(&kbd->events.key, &g_kbds[i].key);
                g_kbds[i].destroy.notify = on_kbd_destroy;
                wl_signal_add(&dev->events.destroy, &g_kbds[i].destroy);
                break;
            }
        }
        wlr_seat_set_keyboard(g_seat, kbd);
    } else if (dev->type == WLR_INPUT_DEVICE_POINTER) {
        wlr_cursor_attach_input_device(g_cursor, dev);
    }
    wlr_seat_set_capabilities(g_seat, WL_SEAT_CAPABILITY_POINTER | WL_SEAT_CAPABILITY_KEYBOARD);
}

static void on_req_cursor(struct wl_listener *l, void *data) {
    (void)l;
    struct wlr_seat_pointer_request_set_cursor_event *ev = data;
    if (g_seat->pointer_state.focused_client == ev->seat_client) {
        wlr_cursor_set_surface(g_cursor, ev->surface, ev->hotspot_x, ev->hotspot_y);
    }
}

static void on_req_set_sel(struct wl_listener *l, void *data) {
    (void)l;
    struct wlr_seat_request_set_selection_event *ev = data;
    wlr_seat_set_selection(g_seat, ev->source, ev->serial);
}

/* ---------------- Public FFI API ---------------- */

bool dd_init(void) {
    wlr_log_init(WLR_ERROR, NULL);
    dd_ring_init(&g_ring);
    memset(g_outs, 0, sizeof(g_outs));
    memset(g_wins, 0, sizeof(g_wins));
    memset(g_kbds, 0, sizeof(g_kbds));
    g_quit_requested = false;

    if (pipe2(g_sig_pipe, O_NONBLOCK | O_CLOEXEC) == 0) {
        signal(SIGTERM, on_signal);
        signal(SIGINT, on_signal);
    }
    signal(SIGCHLD, SIG_IGN);

    g_dpy = wl_display_create();
    if (!g_dpy) return false;
    g_loop = wl_display_get_event_loop(g_dpy);

    g_backend = wlr_backend_autocreate(g_loop, NULL);
    if (!g_backend) return false;

    g_renderer = wlr_renderer_autocreate(g_backend);
    if (!g_renderer) return false;
    wlr_renderer_init_wl_display(g_renderer, g_dpy);

    g_allocator = wlr_allocator_autocreate(g_backend, g_renderer);
    if (!g_allocator) return false;

    wlr_compositor_create(g_dpy, 6, g_renderer);
    wlr_subcompositor_create(g_dpy);
    wlr_data_device_manager_create(g_dpy);
    wlr_primary_selection_v1_device_manager_create(g_dpy);
    wlr_data_control_manager_v1_create(g_dpy);
    wlr_fractional_scale_manager_v1_create(g_dpy, 1);
    wlr_viewporter_create(g_dpy);
    wlr_presentation_create(g_dpy, g_backend, 2);
    wlr_screencopy_manager_v1_create(g_dpy);
    wlr_relative_pointer_manager_v1_create(g_dpy);
    wlr_pointer_constraints_v1_create(g_dpy);
    wlr_idle_inhibit_v1_create(g_dpy);
    wlr_idle_notifier_v1_create(g_dpy);
    wlr_xdg_activation_v1_create(g_dpy);
    wlr_cursor_shape_manager_v1_create(g_dpy, 1);
    wlr_gamma_control_manager_v1_create(g_dpy);
    wlr_tearing_control_manager_v1_create(g_dpy, 1);

    g_layout = wlr_output_layout_create(g_dpy);
    g_new_output.notify = on_new_output;
    wl_signal_add(&g_backend->events.new_output, &g_new_output);

    g_xdg_shell = wlr_xdg_shell_create(g_dpy, 3);
    g_new_toplevel.notify = on_new_toplevel;
    wl_signal_add(&g_xdg_shell->events.new_toplevel, &g_new_toplevel);

    g_deco_mgr = wlr_xdg_decoration_manager_v1_create(g_dpy);
    g_new_deco.notify = on_new_deco;
    wl_signal_add(&g_deco_mgr->events.new_toplevel_decoration, &g_new_deco);

    g_cursor = wlr_cursor_create();
    wlr_cursor_attach_output_layout(g_cursor, g_layout);
    g_cursor_motion.notify = on_cursor_motion;
    wl_signal_add(&g_cursor->events.motion, &g_cursor_motion);
    g_cursor_motion_abs.notify = on_cursor_motion_abs;
    wl_signal_add(&g_cursor->events.motion_absolute, &g_cursor_motion_abs);
    g_cursor_button.notify = on_cursor_button;
    wl_signal_add(&g_cursor->events.button, &g_cursor_button);
    g_cursor_axis.notify = on_cursor_axis;
    wl_signal_add(&g_cursor->events.axis, &g_cursor_axis);
    g_cursor_frame.notify = on_cursor_frame;
    wl_signal_add(&g_cursor->events.frame, &g_cursor_frame);

    g_seat = wlr_seat_create(g_dpy, "seat0");
    g_req_cursor.notify = on_req_cursor;
    wl_signal_add(&g_seat->events.request_set_cursor, &g_req_cursor);
    g_req_set_sel.notify = on_req_set_sel;
    wl_signal_add(&g_seat->events.request_set_selection, &g_req_set_sel);

    g_new_input.notify = on_new_input;
    wl_signal_add(&g_backend->events.new_input, &g_new_input);

    dd_text_init();
    dd_apps_scan();

    const char *sock = wl_display_add_socket_auto(g_dpy);
    if (!sock) return false;
    snprintf(g_socket_name, sizeof(g_socket_name), "%s", sock);
    setenv("WAYLAND_DISPLAY", g_socket_name, 1);

    if (!wlr_backend_start(g_backend)) return false;

    /* Headless backend starts with 0 outputs; add a default 1280x800 screen. */
    if (wlr_backend_is_headless(g_backend)) {
        wlr_headless_add_output(g_backend, 1280, 800);
    }
    return true;
}

void dd_shutdown(void) {
    dd_text_shutdown();
    dd_gfx_shutdown();
    if (g_dpy) {
        wl_display_destroy_clients(g_dpy);
        /* wlroots asserts all listener lists are empty when the display tears down. */
        wl_list_remove(&g_new_output.link);
        wl_list_remove(&g_new_input.link);
        wl_list_remove(&g_new_toplevel.link);
        wl_list_remove(&g_new_deco.link);
        wl_list_remove(&g_cursor_motion.link);
        wl_list_remove(&g_cursor_motion_abs.link);
        wl_list_remove(&g_cursor_button.link);
        wl_list_remove(&g_cursor_axis.link);
        wl_list_remove(&g_cursor_frame.link);
        wl_list_remove(&g_req_cursor.link);
        wl_list_remove(&g_req_set_sel.link);
        if (g_cursor) { wlr_cursor_destroy(g_cursor); g_cursor = NULL; }
        wl_display_destroy(g_dpy);
        g_dpy = NULL;
    }
    if (g_sig_pipe[0] >= 0) { close(g_sig_pipe[0]); g_sig_pipe[0] = -1; }
    if (g_sig_pipe[1] >= 0) { close(g_sig_pipe[1]); g_sig_pipe[1] = -1; }
}

void dd_request_quit(void) {
    g_quit_requested = true;
    push_ev((dd_ev_t){ .kind = DD_EV_QUIT });
}

/* Single poll() blocking until Wayland activity, a signal, or timeout_ms. */
int32_t dd_wait(int32_t timeout_ms) {
    if (g_quit_requested) {
        push_ev((dd_ev_t){ .kind = DD_EV_QUIT });
        return 1;
    }
    wl_display_flush_clients(g_dpy);
    wl_event_loop_dispatch(g_loop, 0);
    if (dd_ring_count(&g_ring) > 0) return (int32_t)dd_ring_count(&g_ring);

    struct pollfd pfds[2] = {
        { .fd = wl_event_loop_get_fd(g_loop), .events = POLLIN },
        { .fd = g_sig_pipe[0],                .events = POLLIN },
    };
    nfds_t nfds = (g_sig_pipe[0] >= 0) ? 2 : 1;

    if (poll(pfds, nfds, timeout_ms) > 0) {
        if (nfds == 2 && (pfds[1].revents & POLLIN)) {
            uint8_t sink[16];
            ssize_t ignored = read(g_sig_pipe[0], sink, sizeof(sink));
            (void)ignored;
            push_ev((dd_ev_t){ .kind = DD_EV_QUIT });
        }
        if (pfds[0].revents & POLLIN) {
            wl_event_loop_dispatch(g_loop, 0);
        }
    }
    wl_display_flush_clients(g_dpy);
    return (int32_t)dd_ring_count(&g_ring);
}

int32_t dd_drain(dd_ev_slice_t out) {
    return dd_ring_drain(&g_ring, out.data, (int32_t)out.len);
}

int32_t dd_title(uint32_t id, dd_bytes_t out) {
    dd_win_t *w = find_win(id);
    if (!w || !w->toplevel || !w->toplevel->title || !out.data || out.len <= 0) return 0;
    size_t n = strlen(w->toplevel->title);
    if ((int64_t)n > out.len) n = (size_t)out.len;
    memcpy(out.data, w->toplevel->title, n);
    return (int32_t)n;
}

int32_t dd_configure(uint32_t id, int32_t w_px, int32_t h_px,
                     bool maximized, bool fullscreen, bool activated) {
    dd_win_t *w = find_win(id);
    if (!w || !w->toplevel || !w->toplevel->base->initialized) return 0;
    wlr_xdg_toplevel_set_maximized(w->toplevel, maximized);
    wlr_xdg_toplevel_set_fullscreen(w->toplevel, fullscreen);
    wlr_xdg_toplevel_set_activated(w->toplevel, activated);
    return (int32_t)wlr_xdg_toplevel_set_size(w->toplevel, w_px, h_px);
}

int32_t dd_focus(uint32_t id) {
    if (id == 0) {
        wlr_seat_keyboard_clear_focus(g_seat);
        return 0;
    }
    dd_win_t *w = find_win(id);
    if (!w || !w->toplevel || !w->mapped) return -1;
    struct wlr_keyboard *kbd = wlr_seat_get_keyboard(g_seat);
    if (kbd) {
        wlr_seat_keyboard_notify_enter(g_seat, w->toplevel->base->surface,
            kbd->keycodes, kbd->num_keycodes, &kbd->modifiers);
    }
    return 0;
}

int32_t dd_close(uint32_t id) {
    dd_win_t *w = find_win(id);
    if (!w || !w->toplevel) return -1;
    wlr_xdg_toplevel_send_close(w->toplevel);
    return 0;
}

void dd_pointer_enter(uint32_t id, double sx, double sy) {
    dd_win_t *w = find_win(id);
    if (!w || !w->toplevel || !w->mapped) {
        wlr_seat_pointer_clear_focus(g_seat);
        return;
    }
    double sub_x = sx, sub_y = sy;
    struct wlr_surface *surf = wlr_xdg_surface_surface_at(w->toplevel->base, sx, sy, &sub_x, &sub_y);
    wlr_seat_pointer_notify_enter(g_seat, surf ? surf : w->toplevel->base->surface, sub_x, sub_y);
}

void dd_pointer_motion(double sx, double sy, uint32_t time_ms) {
    wlr_seat_pointer_notify_motion(g_seat, time_ms, sx, sy);
}

void dd_pointer_button(uint32_t button, bool pressed, uint32_t time_ms) {
    wlr_seat_pointer_notify_button(g_seat, time_ms, button,
        pressed ? WL_POINTER_BUTTON_STATE_PRESSED : WL_POINTER_BUTTON_STATE_RELEASED);
}

void dd_pointer_axis(int32_t orientation, double delta, uint32_t time_ms) {
    wlr_seat_pointer_notify_axis(g_seat, time_ms, (enum wl_pointer_axis)orientation,
        delta, 0, WL_POINTER_AXIS_SOURCE_WHEEL, WL_POINTER_AXIS_RELATIVE_DIRECTION_IDENTICAL);
}

void dd_pointer_clear(void) {
    wlr_seat_pointer_clear_focus(g_seat);
}

static struct wlr_texture *get_win_texture(uint32_t win_id) {
    dd_win_t *w = find_win(win_id);
    if (!w || !w->toplevel || !w->mapped) return NULL;
    return wlr_surface_get_texture(w->toplevel->base->surface);
}

int32_t dd_frame(uint32_t out_id, dd_cmd_slice_t cmds) {
    dd_out_t *o = find_out(out_id);
    if (!o || !o->wlr_output) return -1;

    struct wlr_output_state state;
    wlr_output_state_init(&state);

    /* Direct scanout fast path: if the frame is a single fullscreen client quad, try zero-copy commit. */
    if (cmds.len == 1 && cmds.data[0].kind == DD_CMD_QUAD) {
        dd_win_t *w = find_win(cmds.data[0].id);
        if (w && w->mapped && w->toplevel && w->toplevel->base->surface->buffer) {
            struct wlr_surface *surf = w->toplevel->base->surface;
            wlr_output_state_set_buffer(&state, &surf->buffer->base);
            if (wlr_output_test_state(o->wlr_output, &state) &&
                wlr_output_commit_state(o->wlr_output, &state)) {
                wlr_presentation_surface_scanned_out_on_output(surf, o->wlr_output);
                wlr_output_state_finish(&state);
                struct timespec now;
                clock_gettime(CLOCK_MONOTONIC, &now);
                wlr_surface_send_frame_done(surf, &now);
                return 0;
            }
            wlr_output_state_finish(&state);
            wlr_output_state_init(&state);
        }
    }

    struct wlr_render_pass *pass = wlr_output_begin_render_pass(o->wlr_output, &state, NULL);
    if (!pass) {
        wlr_output_state_finish(&state);
        return -1;
    }

    int pw = 0, ph = 0;
    wlr_output_transformed_resolution(o->wlr_output, &pw, &ph);
    dd_gfx_render(g_renderer, pass, pw, ph, o->wlr_output->scale, cmds.data, cmds.len, get_win_texture);

    wlr_render_pass_submit(pass);
    wlr_output_commit_state(o->wlr_output, &state);
    wlr_output_state_finish(&state);

    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);
    for (int i = 0; i < MAX_WINS; i++) {
        if (g_wins[i].in_use && g_wins[i].mapped && g_wins[i].toplevel) {
            struct wlr_surface *surf = g_wins[i].toplevel->base->surface;
            wlr_presentation_surface_textured_on_output(surf, o->wlr_output);
            wlr_surface_send_frame_done(surf, &now);
        }
    }
    return 0;
}

void dd_output_set_scale(uint32_t out_id, int32_t scale_pct) {
    dd_out_t *o = find_out(out_id);
    if (!o || !o->wlr_output) return;
    float sc = (scale_pct >= 50 && scale_pct <= 300) ? (float)scale_pct / 100.0f : 1.0f;
    struct wlr_output_state st;
    wlr_output_state_init(&st);
    wlr_output_state_set_scale(&st, sc);
    wlr_output_commit_state(o->wlr_output, &st);
    wlr_output_state_finish(&st);
    for (int i = 0; i < MAX_WINS; i++) {
        if (g_wins[i].in_use && g_wins[i].mapped && g_wins[i].toplevel) {
            wlr_fractional_scale_v1_notify_scale(g_wins[i].toplevel->base->surface, sc);
        }
    }
}

void dd_output_set_vrr(uint32_t out_id, bool enabled) {
    dd_out_t *o = find_out(out_id);
    if (!o || !o->wlr_output || !o->wlr_output->adaptive_sync_supported) return;
    struct wlr_output_state st;
    wlr_output_state_init(&st);
    wlr_output_state_set_adaptive_sync_enabled(&st, enabled);
    wlr_output_commit_state(o->wlr_output, &st);
    wlr_output_state_finish(&st);
}

void dd_damage_output(uint32_t out_id) {
    dd_out_t *o = find_out(out_id);
    if (o && o->wlr_output) wlr_output_schedule_frame(o->wlr_output);
}

void dd_screenshot(dd_str_t path) {
    if (!path.data || path.len <= 0) return;
    char buf[256];
    size_t n = (size_t)path.len < sizeof(buf) - 1 ? (size_t)path.len : sizeof(buf) - 1;
    memcpy(buf, path.data, n);
    buf[n] = '\0';
    dd_gfx_request_screenshot(buf);
}

int32_t dd_spawn(dd_str_t cmd) {
    if (!cmd.data || cmd.len <= 0) return -1;
    char buf[512];
    size_t n = (size_t)cmd.len < sizeof(buf) - 1 ? (size_t)cmd.len : sizeof(buf) - 1;
    memcpy(buf, cmd.data, n);
    buf[n] = '\0';

    pid_t pid = fork();
    if (pid == 0) {
        setsid();
        setenv("WAYLAND_DISPLAY", g_socket_name, 1);
        execl("/bin/sh", "sh", "-c", buf, (char *)NULL);
        _exit(127);
    }
    return (int32_t)pid;
}

int32_t dd_clock_hm(void) {
    time_t t = time(NULL);
    struct tm tm;
    localtime_r(&t, &tm);
    return tm.tm_hour * 100 + tm.tm_min;
}

int32_t dd_ms_to_next_min(void) {
    struct timespec ts;
    clock_gettime(CLOCK_REALTIME, &ts);
    struct tm tm;
    localtime_r(&ts.tv_sec, &tm);
    int rem = (60 - tm.tm_sec) * 1000 - (int)(ts.tv_nsec / 1000000L) + 20;
    return rem > 50 ? rem : 50;
}

int32_t dd_mem_pct(void) {
    FILE *f = fopen("/proc/meminfo", "r");
    if (!f) return 0;
    int64_t total = 0, avail = 0;
    char line[128];
    while (fgets(line, sizeof(line), f)) {
        if (strncmp(line, "MemTotal:", 9) == 0)     total = strtoll(line + 9, NULL, 10);
        else if (strncmp(line, "MemAvailable:", 13) == 0) avail = strtoll(line + 13, NULL, 10);
    }
    fclose(f);
    return total > 0 ? (int32_t)(((total - avail) * 100) / total) : 0;
}

int32_t dd_proc_rss_kib(void) {
    FILE *f = fopen("/proc/self/statm", "r");
    if (!f) return 0;
    long size = 0, resident = 0;
    if (fscanf(f, "%ld %ld", &size, &resident) != 2) resident = 0;
    fclose(f);
    long pg = sysconf(_SC_PAGESIZE);
    return (int32_t)((resident * (pg > 0 ? pg : 4096)) / 1024);
}

static void cfg_path(char *out, size_t n) {
    const char *home = getenv("HOME");
    if (!home) home = "/tmp";
    snprintf(out, n, "%s/.config/ddesktop/rc", home);
}

/* Packed config: bit0=night, bit1=reduce_motion, bit2=dnd, bit3=ffm, bits 8..15=scale_pct. */
int32_t dd_cfg_load(void) {
    int night = 0, reduce = 0, dnd = 0, ffm = 0, scale = 100;
    char path[256];
    cfg_path(path, sizeof(path));
    FILE *f = fopen(path, "r");
    if (f) {
        char line[128];
        while (fgets(line, sizeof(line), f)) {
            if (strncmp(line, "night=", 6) == 0)               night  = atoi(line + 6) != 0;
            else if (strncmp(line, "reduce_motion=", 14) == 0) reduce = atoi(line + 14) != 0;
            else if (strncmp(line, "dnd=", 4) == 0)            dnd    = atoi(line + 4) != 0;
            else if (strncmp(line, "ffm=", 4) == 0)            ffm    = atoi(line + 4) != 0;
            else if (strncmp(line, "scale=", 6) == 0) {
                int s = atoi(line + 6);
                if (s == 100 || s == 125 || s == 150) scale = s;
            }
        }
        fclose(f);
    }
    return (night ? 1 : 0) | (reduce ? 2 : 0) | (dnd ? 4 : 0) | (ffm ? 8 : 0) | ((scale & 0xFF) << 8);
}

void dd_cfg_save(int32_t packed) {
    const char *home = getenv("HOME");
    if (!home) return;
    char dir[256], path[256];
    snprintf(dir, sizeof(dir), "%s/.config", home);
    mkdir(dir, 0755);
    snprintf(dir, sizeof(dir), "%s/.config/ddesktop", home);
    mkdir(dir, 0755);
    snprintf(path, sizeof(path), "%s/.config/ddesktop/rc", home);

    FILE *f = fopen(path, "w");
    if (!f) return;
    int scale = (packed >> 8) & 0xFF;
    if (scale != 100 && scale != 125 && scale != 150) scale = 100;
    fprintf(f, "night=%d\nreduce_motion=%d\ndnd=%d\nffm=%d\nscale=%d\n",
            (packed & 1) ? 1 : 0, (packed & 2) ? 1 : 0, (packed & 4) ? 1 : 0, (packed & 8) ? 1 : 0, scale);
    fclose(f);
}
