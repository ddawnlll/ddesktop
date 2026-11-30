// zar.goose - Goose FFI declarations mirroring c/dd_zar.h byte-for-byte.
namespace zar;

// Event kinds pushed by C listeners into the ring.
let EV_NONE: u16          = 0;
let EV_OUTPUT_ADD: u16    = 1;
let EV_OUTPUT_REMOVE: u16 = 2;
let EV_OUTPUT_FRAME: u16  = 3;
let EV_MAP: u16           = 4;
let EV_UNMAP: u16         = 5;
let EV_COMMIT: u16        = 6;
let EV_TITLE: u16         = 7;
let EV_REQ_MAX: u16       = 8;
let EV_REQ_FULL: u16      = 9;
let EV_REQ_MOVE: u16      = 10;
let EV_REQ_RESIZE: u16    = 11;
let EV_KEY: u16           = 12;
let EV_MOTION: u16        = 13;
let EV_BUTTON: u16        = 14;
let EV_AXIS: u16          = 15;
let EV_QUIT: u16          = 16;

// Keyboard modifier bitmask (matches wlr_keyboard_modifier).
let MOD_SHIFT: i32 = 1;
let MOD_ALT: i32   = 8;
let MOD_SUPER: i32 = 64;

// Mouse buttons (Linux input-event-codes).
let BTN_LEFT: i32  = 272;
let BTN_RIGHT: i32 = 273;

// XKB keysyms handled by the compositor.
let KEY_Escape: i32    = 0xFF1B;
let KEY_Return: i32    = 0xFF0D;
let KEY_BackSpace: i32 = 0xFF08;
let KEY_Tab: i32       = 0xFF09;
let KEY_Left: i32      = 0xFF51;
let KEY_Up: i32        = 0xFF52;
let KEY_Right: i32     = 0xFF53;
let KEY_Down: i32      = 0xFF54;
let KEY_F4: i32        = 0xFFC1;
let KEY_F11: i32       = 0xFFC8;
let KEY_Super_L: i32   = 0xFFEB;
let KEY_Super_R: i32   = 0xFFEC;

// Draw command kinds emitted by Goose for C to render.
let CMD_SOUNDING: u16  = 1;
let CMD_RECT: u16      = 2;
let CMD_QUAD: u16      = 3;
let CMD_TEXT: u16      = 4;
let CMD_BLUR_RECT: u16 = 5;
let CMD_CURSOR: u16    = 9;

// Text style flags (passed in Cmd.i3).
let TXT_MONO: i32   = 1;
let TXT_BOLD: i32   = 2;
let TXT_ITALIC: i32 = 4;
let TXT_CENTER: i32 = 16;
let TXT_RIGHT: i32  = 32;

// 32-byte event record (matches dd_ev_t).
struct Ev {
    kind: u16,
    sub: u16,
    id: u32,
    a: i32,
    b: i32,
    c: i32,
    d: i32,
    time_ms: u32,
    rsv: u32,
}

// 64-byte draw command (matches dd_cmd_t).
struct Cmd {
    kind: u16,
    flags: u16,
    id: u32,
    x: i32,
    y: i32,
    w: i32,
    h: i32,
    color: u32,
    color2: u32,
    f0: f32,
    f1: f32,
    f2: f32,
    f3: f32,
    i0: i32,
    i1: i32,
    i2: i32,
    i3: i32,
}

extern fn dd_init() -> bool;
extern fn dd_shutdown();
extern fn dd_wait(timeout_ms: i32) -> i32;
extern fn dd_drain(out: Ev[:]) -> i32;
extern fn dd_now_ms() -> u32;
extern fn dd_request_quit();

extern fn dd_title(id: u32, out: u8[:]) -> i32;
extern fn dd_configure(id: u32, w: i32, h: i32, maximized: bool, fullscreen: bool, activated: bool) -> i32;
extern fn dd_focus(id: u32) -> i32;
extern fn dd_close(id: u32) -> i32;

extern fn dd_pointer_enter(id: u32, sx: f64, sy: f64);
extern fn dd_pointer_motion(sx: f64, sy: f64, time_ms: u32);
extern fn dd_pointer_button(button: u32, pressed: bool, time_ms: u32);
extern fn dd_pointer_axis(orientation: i32, delta: f64, time_ms: u32);
extern fn dd_pointer_clear();

extern fn dd_text_reset();
extern fn dd_text_push(s: const u8[:]) -> i32;
extern fn dd_frame(out_id: u32, cmds: const Cmd[:]) -> i32;
extern fn dd_damage_output(out_id: u32);
extern fn dd_screenshot(path: const u8[:]);
extern fn dd_spawn(cmd: const u8[:]) -> i32;
extern fn dd_clock_hm() -> i32;
extern fn dd_ms_to_next_min() -> i32;
extern fn dd_mem_pct() -> i32;
extern fn dd_proc_rss_kib() -> i32;
extern fn dd_cfg_load() -> i32;
extern fn dd_cfg_save(packed: i32);
extern fn dd_output_set_scale(out_id: u32, scale_pct: i32);
extern fn dd_output_set_vrr(out_id: u32, enabled: bool);
extern fn dd_apps_count() -> i32;
extern fn dd_apps_name(idx: i32, out: u8[:]) -> i32;
extern fn dd_apps_cat(idx: i32, out: u8[:]) -> i32;
extern fn dd_apps_launch(idx: i32) -> i32;
extern fn dd_file_read(path: const u8[:], out: u8[:]) -> i32;
extern fn dd_file_write(path: const u8[:], data: const u8[:]) -> i32;
extern fn dd_arc_list(archive_path: const u8[:], out: u8[:]) -> i32;
extern fn dd_arc_extract(archive_path: const u8[:], dest_dir: const u8[:]) -> i32;
extern fn dd_arc_create(out_archive: const u8[:], src_path: const u8[:]) -> i32;
extern fn dd_arc_test(archive_path: const u8[:]) -> i32;
