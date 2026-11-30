/*
 * dd_zar.h - C/Goose ABI for ddesktop's thin Wayland/GPU layer ("zar").
 *
 * Control is inverted because Goose does not accept C callbacks:
 *   - C listeners push 32-byte dd_ev_t records into a flat ring buffer.
 *   - Goose drains events, updates desktop state, and returns 64-byte dd_cmd_t
 *     draw commands for C to render. C makes no window-manager decisions.
 */
#ifndef DD_ZAR_H
#define DD_ZAR_H

#include <stdbool.h>
#include <stdint.h>

/* Goose slice ABI: { pointer, length }. */
typedef struct {
    const uint8_t *data;
    int64_t len;
} dd_str_t;

typedef struct {
    uint8_t *data;
    int64_t len;
} dd_bytes_t;

/* 32-byte event pushed by C listeners and drained by Goose. */
typedef struct {
    uint16_t kind;     /* DD_EV_* */
    uint16_t sub;      /* pressed/released, axis orientation, etc. */
    uint32_t id;       /* output or window handle */
    int32_t  a;
    int32_t  b;
    int32_t  c;
    int32_t  d;
    uint32_t time_ms;
    uint32_t rsv;      /* explicit padding to 32 bytes */
} dd_ev_t;

typedef struct {
    dd_ev_t *data;
    int64_t len;
} dd_ev_slice_t;

/* 64-byte draw command emitted by Goose and executed by C. */
typedef struct {
    uint16_t kind;     /* DD_CMD_* */
    uint16_t flags;
    uint32_t id;       /* window handle for DD_CMD_QUAD */
    int32_t  x;
    int32_t  y;
    int32_t  w;
    int32_t  h;
    uint32_t color;    /* RGBA8888 fill or primary color */
    uint32_t color2;   /* RGBA8888 border or secondary color */
    float    f0;       /* corner radius or tide seconds */
    float    f1;       /* border width or opacity */
    float    f2;
    float    f3;
    int32_t  i0;       /* night flag (0=day, 1=night) or extra */
    int32_t  i1;
    int32_t  i2;
    int32_t  i3;
} dd_cmd_t;

typedef struct {
    const dd_cmd_t *data;
    int64_t len;
} dd_cmd_slice_t;

/* Event kinds (C -> Goose). */
enum {
    DD_EV_NONE          = 0,
    DD_EV_OUTPUT_ADD    = 1,  /* id=out, a=w, b=h, c=scale*100, d=refresh_mhz */
    DD_EV_OUTPUT_REMOVE = 2,  /* id=out */
    DD_EV_OUTPUT_FRAME  = 3,  /* id=out */
    DD_EV_MAP           = 4,  /* id=win, a=w, b=h, d=ssd */
    DD_EV_UNMAP         = 5,  /* id=win */
    DD_EV_COMMIT        = 6,  /* id=win, a=w, b=h */
    DD_EV_TITLE         = 7,  /* id=win */
    DD_EV_REQ_MAX       = 8,  /* id=win, a=want_max */
    DD_EV_REQ_FULL      = 9,  /* id=win, a=want_full */
    DD_EV_REQ_MOVE      = 10, /* id=win */
    DD_EV_REQ_RESIZE    = 11, /* id=win, a=edges */
    DD_EV_KEY           = 12, /* sub=pressed, a=keysym, b=mods, c=keycode, d=utf32 */
    DD_EV_MOTION        = 13, /* a=x, b=y */
    DD_EV_BUTTON        = 14, /* sub=pressed, a=button, b=x, c=y, d=mods */
    DD_EV_AXIS          = 15, /* sub=orientation, a=delta*10, b=x, c=y */
    DD_EV_QUIT          = 16, /* SIGTERM/SIGINT or explicit quit */
};

/* Draw command kinds (Goose -> C). */
enum {
    DD_CMD_SOUNDING  = 1, /* procedural nautical-chart wallpaper */
    DD_CMD_RECT      = 2, /* SDF rounded rectangle with optional border */
    DD_CMD_QUAD      = 3, /* client Wayland surface texture */
    DD_CMD_TEXT      = 4, /* FreeType glyph run from per-frame text arena */
    DD_CMD_BLUR_RECT = 5, /* frosted panel over pre-blurred Sounding wallpaper */
    DD_CMD_CURSOR    = 9, /* procedural software cursor */
};

/* Text style flags (passed in dd_cmd_t.i3). */
enum {
    DD_TXT_MONO   = 1 << 0,
    DD_TXT_BOLD   = 1 << 1,
    DD_TXT_ITALIC = 1 << 2,
    DD_TXT_CENTER = 1 << 4,
    DD_TXT_RIGHT  = 1 << 5,
};

/* Lifecycle and single-poll event loop. */
bool     dd_init(void);
void     dd_shutdown(void);
int32_t  dd_wait(int32_t timeout_ms);
int32_t  dd_drain(dd_ev_slice_t out);
uint32_t dd_now_ms(void);
void     dd_request_quit(void);

/* Window management actions executed by C on Goose's behalf. */
int32_t  dd_title(uint32_t id, dd_bytes_t out);
int32_t  dd_configure(uint32_t id, int32_t w, int32_t h, bool maximized, bool fullscreen, bool activated);
int32_t  dd_focus(uint32_t id);
int32_t  dd_close(uint32_t id);

/* Pointer focus and event forwarding. */
void     dd_pointer_enter(uint32_t id, double sx, double sy);
void     dd_pointer_motion(double sx, double sy, uint32_t time_ms);
void     dd_pointer_button(uint32_t button, bool pressed, uint32_t time_ms);
void     dd_pointer_axis(int32_t orientation, double delta, uint32_t time_ms);
void     dd_pointer_clear(void);

/* Output rendering, text arena, and system status. */
void     dd_text_reset(void);
int32_t  dd_text_push(dd_str_t s);
int32_t  dd_frame(uint32_t out_id, dd_cmd_slice_t cmds);
void     dd_damage_output(uint32_t out_id);
void     dd_screenshot(dd_str_t path);
int32_t  dd_spawn(dd_str_t cmd);
int32_t  dd_clock_hm(void);
int32_t  dd_ms_to_next_min(void);
int32_t  dd_mem_pct(void);
int32_t  dd_proc_rss_kib(void);
int32_t  dd_cfg_load(void);
void     dd_cfg_save(int32_t packed);
void     dd_output_set_scale(uint32_t out_id, int32_t scale_pct);
void     dd_output_set_vrr(uint32_t out_id, bool enabled);
int32_t  dd_apps_count(void);
int32_t  dd_apps_name(int32_t idx, dd_bytes_t out);
int32_t  dd_apps_cat(int32_t idx, dd_bytes_t out);
int32_t  dd_apps_launch(int32_t idx);
int32_t  dd_file_read(dd_str_t path, dd_bytes_t out);
int32_t  dd_file_write(dd_str_t path, dd_str_t data);
int32_t  dd_arc_list(dd_str_t archive_path, dd_bytes_t out);
int32_t  dd_arc_extract(dd_str_t archive_path, dd_str_t dest_dir);
int32_t  dd_arc_create(dd_str_t out_archive, dd_str_t src_path);
int32_t  dd_arc_test(dd_str_t archive_path);

#endif
