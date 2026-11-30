// core.goose - Pure desktop state machine (no C, GPU, or Wayland calls).
//
// Events go in via handle_ev(), side effects are queued as named Action
// records for the main loop to execute, and build_cmds() produces the flat
// draw-command list for one output. Because this file is pure, test_core.goose
// can test every rule without a display or GPU.
namespace core;

import src.zar;
import src.theme;

let MAX_WINS: i32 = 256;
let MAX_OUTS: i32 = 8;

// Window state flags.
let FLAG_MAPPED: u16  = 1;
let FLAG_FOCUSED: u16 = 2;

// Side-effect actions emitted by core for ddesktop.goose to run on C zar.
let ACT_FOCUS: i32      = 1;
let ACT_CONFIGURE: i32  = 2;
let ACT_CLOSE: i32      = 3;
let ACT_SPAWN_TERM: i32 = 4;
let ACT_QUIT: i32       = 5;
let ACT_PTR_ENTER: i32  = 6;
let ACT_PTR_MOTION: i32 = 7;
let ACT_PTR_BUTTON: i32 = 8;
let ACT_PTR_AXIS: i32   = 9;
let ACT_PTR_CLEAR: i32  = 10;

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
    ws: u8,
    flags: u16,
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
    night: bool,
    running: bool,
    actions: Action[64],
    action_count: i32,
}

fn core_init(st: CoreState&) {
    st.ptr_x = 640;
    st.ptr_y = 400;
    st.running = true;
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

// Switch keyboard focus and active decoration state to window `id` (0 clears).
fn focus_win(st: CoreState&, id: u32) {
    let old = find_win_idx(st, st.focus_id);
    if old >= 0 && st.wins[old].id != id {
        st.wins[old].flags = st.wins[old].flags & ~FLAG_FOCUSED;
        push_action(st, ACT_CONFIGURE, st.wins[old].id, st.wins[old].box.w, st.wins[old].box.h, 0, 0);
    }

    st.focus_id = id;
    let idx = find_win_idx(st, id);
    if idx >= 0 {
        st.wins[idx].flags = st.wins[idx].flags | FLAG_FOCUSED;
        raise_win(st, idx);
        push_action(st, ACT_FOCUS, id, 0, 0, 0, 0);
        push_action(st, ACT_CONFIGURE, id, st.wins[idx].box.w, st.wins[idx].box.h, 0, 1);
    } else {
        push_action(st, ACT_FOCUS, 0, 0, 0, 0, 0);
    }
    damage_all(st);
}

// Topmost mapped window on the current workspace containing (px, py).
fn hit_win(st: CoreState&, px: i32, py: i32) -> i32 {
    var i: i32 = st.win_count - 1;
    while i >= 0 {
        let idx = st.win_order[i];
        if idx >= 0 && (st.wins[idx].flags & FLAG_MAPPED) != 0 && st.wins[idx].ws == st.cur_ws {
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
        if wy < 40 { wy = 40; }

        st.wins[slot] = Win {
            id: ev.id,
            box: Rect { x: wx, y: wy, w: w, h: h },
            ws: st.cur_ws,
            flags: FLAG_MAPPED,
        };
        st.win_order[st.win_count] = slot;
        st.win_count = st.win_count + 1;
        focus_win(st, ev.id);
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
            let next_id = if st.win_count > 0 { st.wins[st.win_order[st.win_count - 1]].id } else { 0 };
            focus_win(st, next_id);
        }
        damage_all(st);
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

        if has_super && sym == zar::KEY_Return {
            push_action(st, ACT_SPAWN_TERM, 0, 0, 0, 0, 0);
        } else if has_super && (sym == zar::KEY_Escape || (has_shift && (sym == 81 || sym == 113))) {
            st.running = false;
            push_action(st, ACT_QUIT, 0, 0, 0, 0, 0);
        } else if (has_super && (sym == 113 || sym == 81)) || (has_alt && sym == zar::KEY_F4) {
            if st.focus_id != 0 { push_action(st, ACT_CLOSE, st.focus_id, 0, 0, 0, 0); }
        }
        return;
    }

    if ev.kind == zar::EV_MOTION {
        st.ptr_x = ev.a;
        st.ptr_y = ev.b;
        let idx = hit_win(st, st.ptr_x, st.ptr_y);
        if idx >= 0 {
            let wid = st.wins[idx].id;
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
        let idx = hit_win(st, ev.b, ev.c);
        if ev.sub == 1 && idx >= 0 {
            let wid = st.wins[idx].id;
            if st.focus_id != wid { focus_win(st, wid); }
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
