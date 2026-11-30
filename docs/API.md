# ddesktop C / Goose ABI Reference

ddesktop splits into two layers joined by a narrow, flat-struct C ABI (`c/dd_zar.h` ↔ `src/zar.goose`). Goose never receives callbacks from C; instead, C listeners push 32-byte events into a ring, Goose drains them and updates fixed-capacity arrays, and Goose returns 64-byte draw commands.

## 1. Event Ring (`C -> Goose`, 32 bytes)

```c
typedef struct {
    uint16_t kind;     /* DD_EV_* */
    uint16_t sub;      /* pressed/released, axis orientation, etc. */
    uint32_t id;       /* output or window handle */
    int32_t  a, b, c, d;
    uint32_t time_ms;
    uint32_t rsv;
} dd_ev_t;             /* static_assert(sizeof(dd_ev_t) == 32) */
```

Capacity: `1024` entries (`32 KiB`), single-threaded, zero heap allocation.

| Event | Fields |
|---|---|
| `DD_EV_OUTPUT_ADD` (1) | `id=out`, `a=width`, `b=height`, `c=scale*100`, `d=refresh_mhz` |
| `DD_EV_OUTPUT_REMOVE` (2) | `id=out` |
| `DD_EV_OUTPUT_FRAME` (3) | `id=out` (vblank ready to draw) |
| `DD_EV_MAP` (4) | `id=win`, `a=width`, `b=height`, `d=ssd` |
| `DD_EV_UNMAP` (5) | `id=win` |
| `DD_EV_COMMIT` (6) | `id=win`, `a=width`, `b=height` |
| `DD_EV_KEY` (12) | `sub=pressed`, `a=keysym`, `b=mods`, `c=keycode`, `d=utf32` |
| `DD_EV_MOTION` (13) | `a=x`, `b=y` |
| `DD_EV_BUTTON` (14) | `sub=pressed`, `a=button`, `b=x`, `c=y`, `d=mods` |
| `DD_EV_AXIS` (15) | `sub=orientation`, `a=delta*10`, `b=x`, `c=y` |
| `DD_EV_QUIT` (16) | SIGTERM / SIGINT / quit request |

## 2. Draw Commands (`Goose -> C`, 64 bytes)

```c
typedef struct {
    uint16_t kind;     /* DD_CMD_* */
    uint16_t flags;
    uint32_t id;       /* window handle for DD_CMD_QUAD */
    int32_t  x, y, w, h;
    uint32_t color;    /* RGBA8888 fill / primary */
    uint32_t color2;   /* RGBA8888 border / secondary */
    float    f0, f1, f2, f3;
    int32_t  i0, i1, i2, i3;
} dd_cmd_t;            /* static_assert(sizeof(dd_cmd_t) == 64) */
```

| Command | Meaning |
|---|---|
| `DD_CMD_SOUNDING` (1) | Procedural nautical-chart wallpaper (`i0=night`, `f0=tide_sec`) |
| `DD_CMD_RECT` (2) | SDF rounded rectangle (`f0=radius`, `f1=border_w`, `color=fill`, `color2=border`) |
| `DD_CMD_QUAD` (3) | Client Wayland surface texture (`id=win`, `f0=radius`, `f1=opacity`) |
| `DD_CMD_TEXT` (4) | FreeType2 A8 glyph run from per-frame 32 KiB text arena (`i0=off`, `i1=len`, `i2=px`, `i3=style`) |
| `DD_CMD_BLUR_RECT` (5) | Frosted Chart panel over cached 1/2-res 2-pass Kawase blurred Sounding wallpaper |
| `DD_CMD_CURSOR` (9) | Procedural software cursor at `(x, y)` |

## 3. FFI Functions

- **Loop**: `dd_init()`, `dd_shutdown()`, `dd_wait(timeout_ms)`, `dd_drain(out[])`, `dd_now_ms()`, `dd_request_quit()`
- **Windows**: `dd_title(id, out[])`, `dd_configure(id, w, h, max, full, act)`, `dd_focus(id)`, `dd_close(id)`
- **Pointer**: `dd_pointer_enter(id, sx, sy)`, `dd_pointer_motion(sx, sy, t)`, `dd_pointer_button(btn, pressed, t)`, `dd_pointer_axis(ori, delta, t)`, `dd_pointer_clear()`
- **Render & Text**: `dd_text_reset()`, `dd_text_push(s)`, `dd_frame(out_id, cmds[])`, `dd_damage_output(out_id)`, `dd_screenshot(path)`, `dd_spawn(cmd)`
- **Outputs, Status & Config**: `dd_clock_hm()`, `dd_ms_to_next_min()`, `dd_mem_pct()`, `dd_proc_rss_kib()`, `dd_cfg_load()`, `dd_cfg_save(packed)`, `dd_output_set_scale(out_id, scale_pct)`, `dd_output_set_vrr(out_id, enabled)`

## 4. Configuration (`~/.config/ddesktop/rc`)

Plain `key=value` text loaded at startup and written immediately on change from Settings (`Super+,`):

```ini
night=0
reduce_motion=0
dnd=0
scale=100
```
