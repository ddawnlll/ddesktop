// core.goose - Pure desktop state machine (no C, GPU, or Wayland calls).
//
// Events go in via handle_ev(), side effects are queued as named Action
// records for the main loop to execute, and build_cmds() produces the flat
// draw-command list for one output. Because this file is pure, test_core.goose
// can test every rule without a display or GPU.
namespace core;

import src.zar;
import src.theme;
import src.anim;
import src.editor;
import src.archiver;

let MAX_WINS: i32        = 256;
let MAX_OUTS: i32        = 8;
let WORKSPACE_COUNT: i32 = 4;
let BAR_H: i32           = 30;
let TITLE_H: i32         = 32;
let APP_COUNT: i32       = 8;

// Window state flags.
let FLAG_MAPPED: u16     = 1;
let FLAG_FOCUSED: u16    = 2;
let FLAG_MAXIMIZED: u16  = 4;
let FLAG_FULLSCREEN: u16 = 8;
let FLAG_MINIMIZED: u16  = 16;

// Interactive pointer drag modes.
let DRAG_NONE: i32   = 0;
let DRAG_MOVE: i32   = 1;
let DRAG_RESIZE: i32 = 2;

// Side-effect actions emitted by core for ddesktop.goose to run on C zar.
let ACT_FOCUS: i32      = 1;
let ACT_CONFIGURE: i32  = 2;
let ACT_CLOSE: i32      = 3;
let ACT_SPAWN_TERM: i32 = 4;
let ACT_QUIT: i32       = 5;
let ACT_PTR_ENTER: i32  = 6;
let ACT_PTR_MOTION: i32 = 7;
let ACT_PTR_BUTTON: i32 = 8;
let ACT_PTR_AXIS: i32    = 9;
let ACT_PTR_CLEAR: i32   = 10;
let ACT_FETCH_TITLE: i32 = 11;
let ACT_SPAWN_APP: i32   = 12;
let ACT_SAVE_CFG: i32    = 13;
let ACT_SET_SCALE: i32   = 14;
let ACT_EDIT_LOAD: i32   = 15;
let ACT_EDIT_SAVE: i32   = 16;
let ACT_ARC_LIST: i32    = 17;
let ACT_ARC_EXTRACT: i32 = 18;
let ACT_ARC_TEST: i32    = 19;
let ACT_ARC_CREATE: i32  = 20;

struct Rect {
    x: i32,
    y: i32,
    w: i32,
    h: i32,
}

// One mapped client window (fixed-capacity table in CoreState).
struct Win {
    id: u32,
    box: Rect,
    saved: Rect, // Pre-maximize / pre-fullscreen geometry for clean restore.
    ws: u8,
    flags: u16,
    open_ms: u32,
    title_len: u8,
    title: u8[96],
}

// One connected monitor / headless output.
struct Out {
    id: u32,
    w: i32,
    h: i32,
    active: bool,
    damaged: bool,
}

// Deferred C side-effect emitted during handle_ev().
struct Action {
    kind: i32,
    id: u32,
    a: i32,
    b: i32,
    c: i32,
    d: i32,
}

struct CoreState {
    wins: Win[256],
    win_order: i32[256], // Z-order indices into wins[], bottom to top.
    win_count: i32,
    outs: Out[8],
    out_count: i32,
    focus_id: u32,
    cur_ws: u8,
    ptr_x: i32,
    ptr_y: i32,
    ptr_win_id: u32,
    drag_mode: i32,
    drag_win_id: u32,
    drag_start_x: i32,
    drag_start_y: i32,
    drag_orig: Rect,
    night: bool,
    running: bool,
    reduce_motion: bool,
    now_ms: u32,
    ws_anim_ms: u32,
    ws_anim_dir: i32,
    launcher_anim_ms: u32,
    // In-scene bar status & launcher state.
    clock_hm: i32,
    mem_pct: i32,
    self_rss_kib: i32,
    launcher_open: bool,
    launcher_sel: i32,
    search: u8[64],
    search_len: i32,
    // v0.0.5 Everyday Desktop: Settings, Notifications, Lock Screen, Activity Monitor, OSD.
    settings_open: bool,
    settings_sel: i32,
    activity_open: bool,
    locked: bool,
    dnd: bool,
    ffm: bool,
    scale_pct: i32,
    app_count_dyn: i32,
    notif_active: bool,
    notif_expire_ms: u32,
    osd_expire_ms: u32,
    osd_val: i32,
    ed: editor::EditorState,
    arc: archiver::ArcState,
    actions: Action[64],
    action_count: i32,
}

fn pack_cfg(st: CoreState&) -> i32 {
    var p: i32 = 0;
    if st.night { p = p | 1; }
    if st.reduce_motion { p = p | 2; }
    if st.dnd { p = p | 4; }
    if st.ffm { p = p | 8; }
    let sc = if st.scale_pct == 125 || st.scale_pct == 150 { st.scale_pct } else { 100 };
    return p | ((sc & 255) << 8);
}

fn apply_cfg(st: CoreState&, packed: i32) {
    st.night = (packed & 1) != 0;
    st.reduce_motion = (packed & 2) != 0;
    st.dnd = (packed & 4) != 0;
    st.ffm = (packed & 8) != 0;
    let sc = (packed >> 8) & 255;
    st.scale_pct = if sc == 125 || sc == 150 { sc } else { 100 };
}

fn trigger_osd(st: CoreState&, val: i32) {
    st.osd_val = val;
    st.osd_expire_ms = st.now_ms + 1500;
    damage_all(st);
}

fn toggle_setting(st: CoreState&, row: i32) {
    if row == 0 {
        st.night = !st.night;
    } else if row == 1 {
        st.reduce_motion = !st.reduce_motion;
    } else if row == 2 {
        st.scale_pct = if st.scale_pct == 100 { 125 } else if st.scale_pct == 125 { 150 } else { 100 };
        for i: i32 in 0..st.out_count {
            push_action(st, ACT_SET_SCALE, st.outs[i].id, st.scale_pct, 0, 0, 0);
        }
    } else if row == 3 {
        st.dnd = !st.dnd;
    }
    push_action(st, ACT_SAVE_CFG, 0, pack_cfg(st), 0, 0, 0);
    damage_all(st);
}

// shortcut: static 8-app catalog for v0.0.3, scan /usr/share/applications when expanding launcher.
fn app_name(i: i32) -> const u8[:] {
    if i == 0 { return "foot"; }
    if i == 1 { return "firefox"; }
    if i == 2 { return "chromium"; }
    if i == 3 { return "nautilus"; }
    if i == 4 { return "code"; }
    if i == 5 { return "gimp"; }
    if i == 6 { return "htop"; }
    return "pavucontrol";
}

fn app_cat(i: i32) -> const u8[:] {
    if i == 0 { return "Terminal"; }
    if i == 1 { return "Browser"; }
    if i == 2 { return "Browser"; }
    if i == 3 { return "Files"; }
    if i == 4 { return "Editor"; }
    if i == 5 { return "Graphics"; }
    if i == 6 { return "System"; }
    return "Audio";
}

fn app_cmd(i: i32) -> const u8[:] {
    if i == 6 { return "foot -e htop"; }
    return app_name(i);
}

// Case-insensitive substring match for launcher search.
fn app_matches(st: CoreState&, app_idx: i32) -> bool {
    if st.search_len <= 0 { return true; }
    let nm = app_name(app_idx);
    let nlen = nm.len as i32;
    let qlen = st.search_len;
    if qlen > nlen { return false; }
    for start: i32 in 0..(nlen - qlen + 1) {
        var ok = true;
        for k: i32 in 0..qlen {
            var a = nm[start + k];
            var b = st.search[k];
            if a >= 65 && a <= 90 { a = a + 32; }
            if b >= 65 && b <= 90 { b = b + 32; }
            if a != b { ok = false; break; }
        }
        if ok { return true; }
    }
    return false;
}

fn launcher_match_count(st: CoreState&) -> i32 {
    var c: i32 = 0;
    for i: i32 in 0..APP_COUNT {
        if app_matches(st, i) { c = c + 1; }
    }
    return c;
}

fn launcher_nth_app(st: CoreState&, nth: i32) -> i32 {
    var seen: i32 = 0;
    for i: i32 in 0..APP_COUNT {
        if app_matches(st, i) {
            if seen == nth { return i; }
            seen = seen + 1;
        }
    }
    return -1;
}

// True only while an animation is actively in flight (0 wakeups when idle).
fn any_anim_active(st: CoreState&) -> bool {
    if st.reduce_motion { return false; }
    if anim::is_active(st.now_ms, st.ws_anim_ms, anim::WS_SLIDE_MS, false) { return true; }
    if st.launcher_open && anim::is_active(st.now_ms, st.launcher_anim_ms, anim::LAUNCH_MS, false) { return true; }
    for i: i32 in 0..st.win_count {
        let idx = st.win_order[i];
        if idx >= 0 && (st.wins[idx].flags & FLAG_MAPPED) != 0 &&
           anim::is_active(st.now_ms, st.wins[idx].open_ms, anim::WIN_OPEN_MS, false) {
            return true;
        }
    }
    return false;
}

fn core_init(st: CoreState&) {
    st.ptr_x = 640;
    st.ptr_y = 400;
    st.running = true;
    st.scale_pct = 100;
    for i: i32 in 0..MAX_WINS {
        st.win_order[i] = -1;
    }
}

fn push_action(st: CoreState&, kind: i32, id: u32, a: i32, b: i32, c: i32, d: i32) {
    if st.action_count >= 64 { return; }
    st.actions[st.action_count] = Action { kind: kind, id: id, a: a, b: b, c: c, d: d };
    st.action_count = st.action_count + 1;
}

// Mark every active output dirty so the main loop schedules a repaint.
fn damage_all(st: CoreState&) {
    for i: i32 in 0..MAX_OUTS {
        if st.outs[i].active { st.outs[i].damaged = true; }
    }
}

fn find_win_idx(st: CoreState&, id: u32) -> i32 {
    if id == 0 { return -1; }
    for i: i32 in 0..MAX_WINS {
        if st.wins[i].id == id && (st.wins[i].flags & FLAG_MAPPED) != 0 { return i; }
    }
    return -1;
}

fn find_out_idx(st: CoreState&, id: u32) -> i32 {
    for i: i32 in 0..MAX_OUTS {
        if st.outs[i].active && st.outs[i].id == id { return i; }
    }
    return -1;
}

fn primary_out_w(st: CoreState&) -> i32 {
    for i: i32 in 0..MAX_OUTS {
        if st.outs[i].active && st.outs[i].w > 0 { return st.outs[i].w; }
    }
    return 1280;
}

fn primary_out_h(st: CoreState&) -> i32 {
    for i: i32 in 0..MAX_OUTS {
        if st.outs[i].active && st.outs[i].h > 0 { return st.outs[i].h; }
    }
    return 800;
}

// Move a window slot to the top of the Z-order stack.
fn raise_win(st: CoreState&, slot: i32) {
    var pos: i32 = -1;
    for i: i32 in 0..st.win_count {
        if st.win_order[i] == slot { pos = i; break; }
    }
    if pos < 0 { return; }
    for i: i32 in pos..(st.win_count - 1) {
        st.win_order[i] = st.win_order[i + 1];
    }
    st.win_order[st.win_count - 1] = slot;
}

// Emit a configure action matching the window's current box and flags.
fn send_configure(st: CoreState&, idx: i32) {
    let w = st.wins[idx];
    let is_max: i32  = if (w.flags & FLAG_MAXIMIZED)  != 0 { 1 } else { 0 };
    let is_full: i32 = if (w.flags & FLAG_FULLSCREEN) != 0 { 2 } else { 0 };
    let is_act: i32  = if (w.flags & FLAG_FOCUSED)    != 0 { 1 } else { 0 };
    push_action(st, ACT_CONFIGURE, w.id, w.box.w, w.box.h, is_max | is_full, is_act);
}

// Switch keyboard focus and active decoration state to window `id` (0 clears).
fn focus_win(st: CoreState&, id: u32) {
    let old = find_win_idx(st, st.focus_id);
    if old >= 0 && st.wins[old].id != id {
        st.wins[old].flags = st.wins[old].flags & ~FLAG_FOCUSED;
        send_configure(st, old);
    }

    st.focus_id = id;
    let idx = find_win_idx(st, id);
    if idx >= 0 {
        st.wins[idx].flags = st.wins[idx].flags | FLAG_FOCUSED;
        raise_win(st, idx);
        push_action(st, ACT_FOCUS, id, 0, 0, 0, 0);
        send_configure(st, idx);
    } else {
        push_action(st, ACT_FOCUS, 0, 0, 0, 0, 0);
    }
    damage_all(st);
}

// Focus the topmost mapped window on the active workspace (or clear if empty).
fn focus_top_on_ws(st: CoreState&) {
    var i: i32 = st.win_count - 1;
    while i >= 0 {
        let idx = st.win_order[i];
        if idx >= 0 && (st.wins[idx].flags & FLAG_MAPPED) != 0 && st.wins[idx].ws == st.cur_ws {
            focus_win(st, st.wins[idx].id);
            return;
        }
        i = i - 1;
    }
    focus_win(st, 0);
}

// Toggle maximized state, saving and restoring the window's floating box.
fn set_maximized(st: CoreState&, id: u32, want: bool) {
    let idx = find_win_idx(st, id);
    if idx < 0 { return; }
    let already = (st.wins[idx].flags & FLAG_MAXIMIZED) != 0;
    if want == already { return; }
    if want {
        st.wins[idx].saved = st.wins[idx].box;
        st.wins[idx].box = Rect { x: 0, y: BAR_H + TITLE_H, w: primary_out_w(st), h: primary_out_h(st) - BAR_H - TITLE_H };
        st.wins[idx].flags = st.wins[idx].flags | FLAG_MAXIMIZED;
    } else {
        st.wins[idx].box = st.wins[idx].saved;
        st.wins[idx].flags = st.wins[idx].flags & ~FLAG_MAXIMIZED;
    }
    send_configure(st, idx);
    damage_all(st);
}

// Toggle fullscreen state, saving and restoring geometry.
fn set_fullscreen(st: CoreState&, id: u32, want: bool) {
    let idx = find_win_idx(st, id);
    if idx < 0 { return; }
    let already = (st.wins[idx].flags & FLAG_FULLSCREEN) != 0;
    if want == already { return; }
    if want {
        if (st.wins[idx].flags & FLAG_MAXIMIZED) == 0 {
            st.wins[idx].saved = st.wins[idx].box;
        }
        st.wins[idx].box = Rect { x: 0, y: 0, w: primary_out_w(st), h: primary_out_h(st) };
        st.wins[idx].flags = st.wins[idx].flags | FLAG_FULLSCREEN;
    } else {
        st.wins[idx].box = st.wins[idx].saved;
        st.wins[idx].flags = st.wins[idx].flags & ~FLAG_FULLSCREEN;
    }
    send_configure(st, idx);
    damage_all(st);
}

// Snap focused window to left (right_half=false) or right (right_half=true) half.
fn snap_win(st: CoreState&, id: u32, right_half: bool) {
    let idx = find_win_idx(st, id);
    if idx < 0 { return; }
    let ow = primary_out_w(st);
    let oh = primary_out_h(st);
    let half_w = ow / 2;
    let x = if right_half { half_w } else { 0 };
    st.wins[idx].flags = st.wins[idx].flags & ~(FLAG_MAXIMIZED | FLAG_FULLSCREEN);
    st.wins[idx].box = Rect { x: x, y: BAR_H + TITLE_H, w: half_w, h: oh - BAR_H - TITLE_H };
    send_configure(st, idx);
    damage_all(st);
}

// Switch active workspace (0..3) and focus its topmost window.
fn switch_ws(st: CoreState&, ws: u8) {
    if ws >= WORKSPACE_COUNT || ws == st.cur_ws { return; }
    st.ws_anim_dir = if ws > st.cur_ws { 1 } else { -1 };
    st.ws_anim_ms = st.now_ms;
    st.cur_ws = ws;
    st.drag_mode = DRAG_NONE;
    focus_top_on_ws(st);
    damage_all(st);
}

// Move focused window to another workspace.
fn move_focused_to_ws(st: CoreState&, ws: u8) {
    let idx = find_win_idx(st, st.focus_id);
    if idx < 0 || ws >= WORKSPACE_COUNT { return; }
    st.wins[idx].ws = ws;
    if ws != st.cur_ws { focus_top_on_ws(st); }
    damage_all(st);
}

// Alt+Tab: cycle focus to the bottom-most window on the current workspace.
fn cycle_focus_ws(st: CoreState&) {
    for i: i32 in 0..st.win_count {
        let idx = st.win_order[i];
        if idx >= 0 && (st.wins[idx].flags & FLAG_MAPPED) != 0 &&
           st.wins[idx].ws == st.cur_ws && st.wins[idx].id != st.focus_id {
            focus_win(st, st.wins[idx].id);
            return;
        }
    }
}

// Begin an interactive move or resize drag on window `id`.
fn begin_drag(st: CoreState&, id: u32, mode: i32) {
    let idx = find_win_idx(st, id);
    if idx < 0 { return; }
    st.drag_mode = mode;
    st.drag_win_id = id;
    st.drag_start_x = st.ptr_x;
    st.drag_start_y = st.ptr_y;
    st.drag_orig = st.wins[idx].box;
}

// Topmost mapped window on the current workspace containing (px, py).
// Minimize or restore a window.
fn set_minimized(st: CoreState&, id: u32, want: bool) {
    let idx = find_win_idx(st, id);
    if idx < 0 { return; }
    if want {
        st.wins[idx].flags = (st.wins[idx].flags | FLAG_MINIMIZED) & ~FLAG_FOCUSED;
        if st.focus_id == id {
            st.focus_id = 0;
            focus_top_on_ws(st);
        }
    } else {
        st.wins[idx].flags = st.wins[idx].flags & ~FLAG_MINIMIZED;
        focus_win(st, id);
    }
    damage_all(st);
}

fn hit_win(st: CoreState&, px: i32, py: i32) -> i32 {
    var i: i32 = st.win_count - 1;
    while i >= 0 {
        let idx = st.win_order[i];
        if idx >= 0 && (st.wins[idx].flags & FLAG_MAPPED) != 0 &&
           (st.wins[idx].flags & FLAG_MINIMIZED) == 0 && st.wins[idx].ws == st.cur_ws {
            let b = st.wins[idx].box;
            if px >= b.x && px < b.x + b.w && py >= b.y && py < b.y + b.h { return idx; }
        }
        i = i - 1;
    }
    return -1;
}

// Main event dispatcher: updates CoreState and queues any C side-effects.
fn handle_ev(st: CoreState&, ev: zar::Ev) {
    if ev.kind == zar::EV_QUIT {
        st.running = false;
        push_action(st, ACT_QUIT, 0, 0, 0, 0, 0);
        return;
    }

    if ev.kind == zar::EV_OUTPUT_ADD {
        var idx = find_out_idx(st, ev.id);
        if idx < 0 {
            for i: i32 in 0..MAX_OUTS {
                if !st.outs[i].active { idx = i; st.out_count = st.out_count + 1; break; }
            }
        }
        if idx >= 0 {
            st.outs[idx] = Out { id: ev.id, w: ev.a, h: ev.b, active: true, damaged: true };
        }
        return;
    }

    if ev.kind == zar::EV_OUTPUT_REMOVE {
        let idx = find_out_idx(st, ev.id);
        if idx >= 0 {
            st.outs[idx].active = false;
            st.out_count = st.out_count - 1;
        }
        return;
    }

    if ev.kind == zar::EV_MAP {
        var slot: i32 = -1;
        for i: i32 in 0..MAX_WINS {
            if st.wins[i].id == 0 { slot = i; break; }
        }
        if slot < 0 { return; }

        var w = if ev.a > 0 { ev.a } else { 720 };
        var h = if ev.b > 0 { ev.b } else { 480 };
        let cascade = (st.win_count % 6) * 28;
        var wx = (primary_out_w(st) - w) / 2 + cascade;
        var wy = (primary_out_h(st) - h) / 2 + cascade;
        if wx < 24 { wx = 24; }
        if wy < BAR_H + TITLE_H + 12 { wy = BAR_H + TITLE_H + 12; }

        let init_box = Rect { x: wx, y: wy, w: w, h: h };
        st.wins[slot] = default<Win>();
        st.wins[slot].id = ev.id;
        st.wins[slot].box = init_box;
        st.wins[slot].saved = init_box;
        st.wins[slot].ws = st.cur_ws;
        st.wins[slot].flags = FLAG_MAPPED;
        st.wins[slot].open_ms = st.now_ms;
        st.win_order[st.win_count] = slot;
        st.win_count = st.win_count + 1;
        push_action(st, ACT_FETCH_TITLE, ev.id, 0, 0, 0, 0);
        focus_win(st, ev.id);
        return;
    }

    if ev.kind == zar::EV_TITLE {
        push_action(st, ACT_FETCH_TITLE, ev.id, 0, 0, 0, 0);
        damage_all(st);
        return;
    }

    if ev.kind == zar::EV_UNMAP {
        let idx = find_win_idx(st, ev.id);
        if idx < 0 { return; }
        st.wins[idx].id = 0;
        st.wins[idx].flags = 0;

        var pos: i32 = -1;
        for i: i32 in 0..st.win_count {
            if st.win_order[i] == idx { pos = i; break; }
        }
        if pos >= 0 {
            for i: i32 in pos..(st.win_count - 1) {
                st.win_order[i] = st.win_order[i + 1];
            }
            st.win_count = st.win_count - 1;
        }
        if st.focus_id == ev.id {
            focus_top_on_ws(st);
        }
        if st.drag_win_id == ev.id { st.drag_mode = DRAG_NONE; }
        damage_all(st);
        return;
    }

    if ev.kind == zar::EV_REQ_MAX {
        set_maximized(st, ev.id, ev.a != 0);
        return;
    }
    if ev.kind == zar::EV_REQ_FULL {
        set_fullscreen(st, ev.id, ev.a != 0);
        return;
    }
    if ev.kind == zar::EV_REQ_MOVE {
        begin_drag(st, ev.id, DRAG_MOVE);
        return;
    }
    if ev.kind == zar::EV_REQ_RESIZE {
        begin_drag(st, ev.id, DRAG_RESIZE);
        return;
    }

    if ev.kind == zar::EV_COMMIT {
        let idx = find_win_idx(st, ev.id);
        if idx >= 0 {
            if ev.a > 0 && ev.b > 0 {
                st.wins[idx].box.w = ev.a;
                st.wins[idx].box.h = ev.b;
            }
            damage_all(st);
        }
        return;
    }

    if ev.kind == zar::EV_KEY && ev.sub == 1 {
        let sym = ev.a;
        let mods = ev.b;
        let has_super = (mods & zar::MOD_SUPER) != 0;
        let has_shift = (mods & zar::MOD_SHIFT) != 0;
        let has_alt   = (mods & zar::MOD_ALT)   != 0;

        // While locked, only Enter unlocks; all other keys are blocked from clients.
        if st.locked {
            if sym == zar::KEY_Return {
                st.locked = false;
                damage_all(st);
            }
            return;
        }

        // When Archiver is open, capture Up/Down, E (extract), T (test), C (create), Esc (close).
        if st.arc.open {
            if sym == zar::KEY_Escape {
                st.arc.open = false;
                damage_all(st);
            } else if sym == zar::KEY_Up {
                archiver::move_sel(st.arc, -1);
                damage_all(st);
            } else if sym == zar::KEY_Down {
                archiver::move_sel(st.arc, 1);
                damage_all(st);
            } else if sym == 101 || sym == 69 {
                push_action(st, ACT_ARC_EXTRACT, 0, 0, 0, 0, 0);
                damage_all(st);
            } else if sym == 116 || sym == 84 {
                push_action(st, ACT_ARC_TEST, 0, 0, 0, 0, 0);
                damage_all(st);
            } else if sym == 99 || sym == 67 {
                push_action(st, ACT_ARC_CREATE, 0, 0, 0, 0, 0);
                damage_all(st);
            }
            return;
        }

        // When Code Editor is open, capture typing, arrows, Ctrl+S save, and Esc close.
        if st.ed.open {
            let has_ctrl = (mods & 4) != 0;
            if sym == zar::KEY_Escape {
                st.ed.open = false;
                damage_all(st);
            } else if has_ctrl && (sym == 115 || sym == 83) {
                st.ed.dirty = false;
                st.ed.saved_ms = st.now_ms;
                push_action(st, ACT_EDIT_SAVE, 0, 0, 0, 0, 0);
                damage_all(st);
            } else if sym == zar::KEY_Left && st.ed.cursor > 0 {
                st.ed.cursor = st.ed.cursor - 1;
                damage_all(st);
            } else if sym == zar::KEY_Right && st.ed.cursor < st.ed.len {
                st.ed.cursor = st.ed.cursor + 1;
                damage_all(st);
            } else if sym == zar::KEY_Up {
                editor::move_vert(st.ed, -1);
                damage_all(st);
            } else if sym == zar::KEY_Down {
                editor::move_vert(st.ed, 1);
                damage_all(st);
            } else if sym == zar::KEY_BackSpace {
                editor::backspace(st.ed);
                damage_all(st);
            } else if sym == zar::KEY_Return {
                editor::insert_byte(st.ed, 10);
                damage_all(st);
            } else if sym == zar::KEY_Tab {
                for sp: i32 in 0..4 { editor::insert_byte(st.ed, 32); }
                damage_all(st);
            } else if !has_ctrl && ev.d >= 32 && ev.d < 127 {
                editor::insert_byte(st.ed, ev.d as u8);
                damage_all(st);
            }
            return;
        }

        // When Settings is open, capture Up/Down/Enter/Space/Escape.
        if st.settings_open {
            if sym == zar::KEY_Escape {
                st.settings_open = false;
                damage_all(st);
            } else if sym == zar::KEY_Up && st.settings_sel > 0 {
                st.settings_sel = st.settings_sel - 1;
                damage_all(st);
            } else if sym == zar::KEY_Down && st.settings_sel < 3 {
                st.settings_sel = st.settings_sel + 1;
                damage_all(st);
            } else if sym == zar::KEY_Return || sym == 32 {
                toggle_setting(st, st.settings_sel);
            }
            return;
        }

        // When the launcher is open, it captures navigation and typing.
        if st.launcher_open {
            if sym == zar::KEY_Escape {
                st.launcher_open = false;
                damage_all(st);
            } else if sym == zar::KEY_Up && st.launcher_sel > 0 {
                st.launcher_sel = st.launcher_sel - 1;
                damage_all(st);
            } else if sym == zar::KEY_Down {
                let mc = launcher_match_count(st);
                if st.launcher_sel + 1 < mc { st.launcher_sel = st.launcher_sel + 1; }
                damage_all(st);
            } else if sym == zar::KEY_Return {
                let app = launcher_nth_app(st, st.launcher_sel);
                st.launcher_open = false;
                if app >= 0 { push_action(st, ACT_SPAWN_APP, 0, app, 0, 0, 0); }
                damage_all(st);
            } else if sym == zar::KEY_BackSpace && st.search_len > 0 {
                st.search_len = st.search_len - 1;
                st.launcher_sel = 0;
                damage_all(st);
            } else if ev.d >= 32 && ev.d < 127 && st.search_len < 63 {
                st.search[st.search_len] = ev.d as u8;
                st.search_len = st.search_len + 1;
                st.launcher_sel = 0;
                damage_all(st);
            }
            return;
        }

        // Super+Space or Super+D toggles the launcher.
        if has_super && (sym == 32 || sym == 100 || sym == 68) {
            st.launcher_open = true;
            st.settings_open = false;
            st.launcher_anim_ms = st.now_ms;
            st.search_len = 0;
            st.launcher_sel = 0;
            damage_all(st);
        } else if has_super && sym == 44 {
            // Super+, toggles in-scene Settings.
            st.settings_open = !st.settings_open;
            st.launcher_open = false;
            damage_all(st);
        } else if has_super && (sym == 108 || sym == 76) {
            // Super+L locks the screen in-scene.
            st.locked = true;
            st.launcher_open = false;
            st.settings_open = false;
            damage_all(st);
        } else if has_super && (sym == 110 || sym == 78) {
            // Super+N shows/dismisses a notification toast (suppressed in DND).
            if !st.dnd {
                st.notif_active = !st.notif_active;
                st.notif_expire_ms = st.now_ms + 5000;
                damage_all(st);
            }
        } else if has_super && has_shift && (sym == 77 || sym == 109) {
            // Super+Shift+M toggles Activity Monitor.
            st.activity_open = !st.activity_open;
            damage_all(st);
        } else if has_super && (sym == 97 || sym == 65) {
            // Super+A toggles built-in WinRAR-style Chart Archiver.
            st.arc.open = !st.arc.open;
            st.launcher_open = false;
            st.settings_open = false;
            st.ed.open = false;
            if st.arc.open && st.arc.path_len > 0 {
                push_action(st, ACT_ARC_LIST, 0, 0, 0, 0, 0);
            }
            damage_all(st);
        } else if has_super && (sym == 101 || sym == 69) {
            // Super+E toggles built-in Chart Code Editor.
            st.ed.open = !st.ed.open;
            st.launcher_open = false;
            st.settings_open = false;
            if st.ed.open && st.ed.path_len == 0 {
                editor::set_path(st.ed, "README.md");
                push_action(st, ACT_EDIT_LOAD, 0, 0, 0, 0, 0);
            }
            damage_all(st);
        } else if has_super && (sym == 104 || sym == 72) {
            // Super+H minimizes the focused window.
            if st.focus_id != 0 { set_minimized(st, st.focus_id, true); }
        } else if has_super && sym == zar::KEY_Return {
            push_action(st, ACT_SPAWN_TERM, 0, 0, 0, 0, 0);
        } else if has_super && (sym == zar::KEY_Escape || (has_shift && (sym == 81 || sym == 113))) {
            st.running = false;
            push_action(st, ACT_QUIT, 0, 0, 0, 0, 0);
        } else if (has_super && (sym == 113 || sym == 81)) || (has_alt && sym == zar::KEY_F4) {
            if st.focus_id != 0 { push_action(st, ACT_CLOSE, st.focus_id, 0, 0, 0, 0); }
        } else if has_alt && sym == zar::KEY_Tab {
            cycle_focus_ws(st);
        } else if has_super && (sym == 109 || sym == 77) { // Super+M: toggle maximize
            let idx = find_win_idx(st, st.focus_id);
            if idx >= 0 { set_maximized(st, st.focus_id, (st.wins[idx].flags & FLAG_MAXIMIZED) == 0); }
        } else if (has_super && (sym == 102 || sym == 70)) || sym == zar::KEY_F11 { // Super+F / F11: fullscreen
            let idx = find_win_idx(st, st.focus_id);
            if idx >= 0 { set_fullscreen(st, st.focus_id, (st.wins[idx].flags & FLAG_FULLSCREEN) == 0); }
        } else if has_super && sym == zar::KEY_Left {
            snap_win(st, st.focus_id, false);
        } else if has_super && sym == zar::KEY_Right {
            snap_win(st, st.focus_id, true);
        } else if has_super && sym >= 49 && sym <= 52 { // Super+1..4: switch workspace
            switch_ws(st, (sym - 49) as u8);
        } else if has_super && has_shift && (sym == 33 || sym == 64 || sym == 35 || sym == 36) {
            // Super+Shift+1..4 (! @ # $): move focused window to workspace
            let ws: u8 = if sym == 33 { 0 } else if sym == 64 { 1 } else if sym == 35 { 2 } else { 3 };
            move_focused_to_ws(st, ws);
        }
        return;
    }

    if ev.kind == zar::EV_MOTION {
        st.ptr_x = ev.a;
        st.ptr_y = ev.b;

        if st.drag_mode != DRAG_NONE {
            let idx = find_win_idx(st, st.drag_win_id);
            if idx >= 0 {
                let dx = st.ptr_x - st.drag_start_x;
                let dy = st.ptr_y - st.drag_start_y;
                if st.drag_mode == DRAG_MOVE {
                    st.wins[idx].box.x = st.drag_orig.x + dx;
                    st.wins[idx].box.y = st.drag_orig.y + dy;
                } else if st.drag_mode == DRAG_RESIZE {
                    var nw = st.drag_orig.w + dx;
                    var nh = st.drag_orig.h + dy;
                    if nw < 200 { nw = 200; }
                    if nh < 140 { nh = 140; }
                    st.wins[idx].box.w = nw;
                    st.wins[idx].box.h = nh;
                    send_configure(st, idx);
                }
                damage_all(st);
            }
            return;
        }

        let idx = hit_win(st, st.ptr_x, st.ptr_y);
        if idx >= 0 {
            let wid = st.wins[idx].id;
            if st.ffm && wid != st.focus_id { focus_win(st, wid); }
            let sx = st.ptr_x - st.wins[idx].box.x;
            let sy = st.ptr_y - st.wins[idx].box.y;
            if st.ptr_win_id != wid {
                st.ptr_win_id = wid;
                push_action(st, ACT_PTR_ENTER, wid, sx, sy, 0, 0);
            } else {
                push_action(st, ACT_PTR_MOTION, wid, sx, sy, ev.time_ms as i32, 0);
            }
        } else if st.ptr_win_id != 0 {
            st.ptr_win_id = 0;
            push_action(st, ACT_PTR_CLEAR, 0, 0, 0, 0, 0);
        }
        damage_all(st);
        return;
    }

    if ev.kind == zar::EV_BUTTON {
        if ev.sub == 0 && st.drag_mode != DRAG_NONE {
            st.drag_mode = DRAG_NONE;
            return;
        }
        // Top 30px bar clicks: dd button, workspace ticks, Day/Night toggle.
        if ev.sub == 1 && ev.a == zar::BTN_LEFT && ev.c < BAR_H {
            let ow = primary_out_w(st);
            if ev.b >= 6 && ev.b < 40 {
                st.launcher_open = !st.launcher_open;
                st.search_len = 0;
                st.launcher_sel = 0;
                damage_all(st);
                return;
            }
            for ws: i32 in 0..WORKSPACE_COUNT {
                let tx = 50 + ws * 22;
                if ev.b >= tx && ev.b < tx + 20 {
                    switch_ws(st, ws as u8);
                    return;
                }
            }
            if ev.b >= ow - 196 && ev.b < ow - 124 {
                st.activity_open = !st.activity_open;
                damage_all(st);
                return;
            }
            if ev.b >= ow - 118 && ev.b < ow - 70 {
                st.night = !st.night;
                push_action(st, ACT_SAVE_CFG, 0, pack_cfg(st), 0, 0, 0);
                trigger_osd(st, if st.night { 1 } else { 0 });
                return;
            }
            return;
        }

        // Server-side 32px title bar clicks: drag to move, [] maximize, x close.
        if ev.sub == 1 && ev.a == zar::BTN_LEFT {
            var i: i32 = st.win_count - 1;
            while i >= 0 {
                let idx = st.win_order[i];
                if idx >= 0 && (st.wins[idx].flags & FLAG_MAPPED) != 0 &&
                   st.wins[idx].ws == st.cur_ws && (st.wins[idx].flags & FLAG_FULLSCREEN) == 0 {
                    let b = st.wins[idx].box;
                    if ev.b >= b.x && ev.b < b.x + b.w && ev.c >= b.y - TITLE_H && ev.c < b.y {
                        let wid = st.wins[idx].id;
                        focus_win(st, wid);
                        if ev.b >= b.x + b.w - 30 {
                            push_action(st, ACT_CLOSE, wid, 0, 0, 0, 0);
                        } else if ev.b >= b.x + b.w - 60 {
                            set_maximized(st, wid, (st.wins[idx].flags & FLAG_MAXIMIZED) == 0);
                        } else if ev.b >= b.x + b.w - 90 {
                            set_minimized(st, wid, true);
                        } else {
                            begin_drag(st, wid, DRAG_MOVE);
                        }
                        return;
                    }
                }
                i = i - 1;
            }
        }

        let idx = hit_win(st, ev.b, ev.c);
        let has_super = (ev.d & zar::MOD_SUPER) != 0;
        if ev.sub == 1 && idx >= 0 {
            let wid = st.wins[idx].id;
            if st.focus_id != wid { focus_win(st, wid); }
            if has_super && ev.a == zar::BTN_LEFT {
                begin_drag(st, wid, DRAG_MOVE);
                return;
            }
            if has_super && ev.a == zar::BTN_RIGHT {
                begin_drag(st, wid, DRAG_RESIZE);
                return;
            }
            if st.ptr_win_id != wid {
                st.ptr_win_id = wid;
                push_action(st, ACT_PTR_ENTER, wid, ev.b - st.wins[idx].box.x, ev.c - st.wins[idx].box.y, 0, 0);
            }
        }
        if st.ptr_win_id != 0 {
            push_action(st, ACT_PTR_BUTTON, st.ptr_win_id, ev.a, ev.sub, ev.time_ms as i32, 0);
        }
        return;
    }

    if ev.kind == zar::EV_AXIS && st.ptr_win_id != 0 {
        push_action(st, ACT_PTR_AXIS, st.ptr_win_id, ev.sub, ev.a, ev.time_ms as i32, 0);
    }
}

fn push_cmd(cmds: zar::Cmd[:], count: i32&, c: zar::Cmd) {
    if count >= cmds.len as i32 { return; }
    cmds[count] = c;
    count = count + 1;
}

// Build the flat draw-command list for one output (Sounding -> windows -> cursor).
fn build_cmds(st: CoreState&, out_idx: i32, cmds: zar::Cmd[:]) -> i32 {
    var n: i32 = 0;
    let th = theme::get_theme(st.night);
    let ow = st.outs[out_idx].w;
    let oh = st.outs[out_idx].h;

    push_cmd(cmds, n, zar::Cmd {
        kind: zar::CMD_SOUNDING, flags: 0, id: 0,
        x: 0, y: 0, w: ow, h: oh,
        color: th.bg, color2: th.land,
        f0: 0.0, f1: 1.0, f2: 0.0, f3: 0.0,
        i0: if st.night { 1 } else { 0 }, i1: 0, i2: 0, i3: 0,
    });

    for i: i32 in 0..st.win_count {
        let idx = st.win_order[i];
        if idx < 0 { continue; }
        let w = st.wins[idx];
        if (w.flags & FLAG_MAPPED) == 0 || w.ws != st.cur_ws { continue; }

        let focused = (w.flags & FLAG_FOCUSED) != 0;
        let bcol = if focused { th.fg } else { th.border };
        let bw: f32 = if focused { 2.0 } else { 1.0 };

        // 1-2px defined-edge Chart frame behind the client surface.
        push_cmd(cmds, n, zar::Cmd {
            kind: zar::CMD_RECT, flags: 0, id: w.id,
            x: w.box.x - 1, y: w.box.y - 1, w: w.box.w + 2, h: w.box.h + 2,
            color: th.surface, color2: bcol,
            f0: 3.0, f1: bw, f2: 0.0, f3: 0.0,
            i0: 0, i1: 0, i2: 0, i3: 0,
        });
        // Client Wayland surface texture.
        push_cmd(cmds, n, zar::Cmd {
            kind: zar::CMD_QUAD, flags: 0, id: w.id,
            x: w.box.x, y: w.box.y, w: w.box.w, h: w.box.h,
            color: 0xFFFFFFFF, color2: 0,
            f0: 3.0, f1: 1.0, f2: 0.0, f3: 0.0,
            i0: 0, i1: 0, i2: 0, i3: 0,
        });
    }

    push_cmd(cmds, n, zar::Cmd {
        kind: zar::CMD_CURSOR, flags: 0, id: 0,
        x: st.ptr_x, y: st.ptr_y, w: 10, h: 10,
        color: th.fg, color2: th.surface,
        f0: 0.0, f1: 0.0, f2: 0.0, f3: 0.0,
        i0: 0, i1: 0, i2: 0, i3: 0,
    });

    return n;
}
