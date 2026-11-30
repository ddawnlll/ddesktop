// shell.goose - In-scene Chart UI (top 30px bar, 32px title bars, Super launcher).
//
// Draws directly into the same dd_cmd_t list as client windows: zero separate
// Wayland surfaces, zero layer-shell, zero per-window CPU buffers.
namespace shell;

import src.zar;
import src.theme;
import src.core;
import src.anim;

let BAR_H: i32   = 30;
let TITLE_H: i32 = 32;

// Push a UTF-8 string into the per-frame C text arena and emit a CMD_TEXT.
fn emit_text(cmds: zar::Cmd[:], n: i32&, x: i32, y: i32, w: i32, h: i32,
             color: u32, px: i32, style: i32, s: const u8[:]) {
    if s.len <= 0 || n >= cmds.len as i32 { return; }
    let off = zar::dd_text_push(s);
    cmds[n] = zar::Cmd {
        kind: zar::CMD_TEXT, flags: 0, id: 0,
        x: x, y: y, w: w, h: h,
        color: color, color2: 0,
        f0: 0.0, f1: 0.0, f2: 0.0, f3: 0.0,
        i0: off, i1: s.len as i32, i2: px, i3: style,
    };
    n = n + 1;
}

fn emit_rect(cmds: zar::Cmd[:], n: i32&, x: i32, y: i32, w: i32, h: i32,
             fill: u32, border: u32, radius: f32, bw: f32) {
    if n >= cmds.len as i32 { return; }
    cmds[n] = zar::Cmd {
        kind: zar::CMD_RECT, flags: 0, id: 0,
        x: x, y: y, w: w, h: h,
        color: fill, color2: border,
        f0: radius, f1: bw, f2: 0.0, f3: 0.0,
        i0: 0, i1: 0, i2: 0, i3: 0,
    };
    n = n + 1;
}

fn emit_blur(cmds: zar::Cmd[:], n: i32&, x: i32, y: i32, w: i32, h: i32,
             tint: u32, border: u32, radius: f32, bw: f32) {
    if n >= cmds.len as i32 { return; }
    cmds[n] = zar::Cmd {
        kind: zar::CMD_BLUR_RECT, flags: 0, id: 0,
        x: x, y: y, w: w, h: h,
        color: tint, color2: border,
        f0: radius, f1: bw, f2: 0.0, f3: 0.0,
        i0: 0, i1: 0, i2: 0, i3: 0,
    };
    n = n + 1;
}

// Format two-digit decimal into dst[off..off+2].
fn put_2d(dst: u8[:], off: i32, v: i32) {
    let clamped = if v < 0 { 0 } else if v > 99 { 99 } else { v };
    dst[off]     = (48 + (clamped / 10)) as u8;
    dst[off + 1] = (48 + (clamped % 10)) as u8;
}

// Top 30px Chart bar: dd button, 4 workspace sounding ticks, focused title, Mem + Theme + HH:MM.
fn draw_bar(st: core::CoreState&, ow: i32, cmds: zar::Cmd[:], n: i32&) {
    let th = theme::get_theme(st.night);

    // Full-width frosted Kawase-blurred bar + crisp 1px bottom hairline.
    let bar_tint: u32 = if st.night { 0x0C131CD4 } else { 0xF7FAFBD4 };
    emit_blur(cmds, n, 0, 0, ow, BAR_H, bar_tint, 0, 0.0, 0.0);
    emit_rect(cmds, n, 0, BAR_H - 1, ow, 1, th.border, 0, 0.0, 0.0);

    // Left: `dd` launcher button (ink fill when launcher is open).
    let dd_bg = if st.launcher_open { th.fg } else { th.w2 };
    let dd_fg = if st.launcher_open { th.surface } else { th.fg };
    emit_rect(cmds, n, 6, 4, 34, 22, dd_bg, th.border, 3.0, 1.0);
    emit_text(cmds, n, 6, 4, 34, 22, dd_fg, 12, zar::TXT_MONO | zar::TXT_CENTER, "dd");

    // 4 workspace sounding ticks: solid ink = active, hollow = occupied, faint = empty.
    for ws: i32 in 0..core::WORKSPACE_COUNT {
        let tx = 50 + ws * 22;
        let active = (st.cur_ws as i32) == ws;
        var has_win = false;
        for i: i32 in 0..st.win_count {
            let idx = st.win_order[i];
            if idx >= 0 && (st.wins[idx].flags & core::FLAG_MAPPED) != 0 && (st.wins[idx].ws as i32) == ws {
                has_win = true;
                break;
            }
        }
        if active {
            emit_rect(cmds, n, tx, 11, 16, 8, th.fg, 0, 2.0, 0.0);
        } else if has_win {
            emit_rect(cmds, n, tx, 11, 16, 8, 0, th.fg, 2.0, 1.5);
        } else {
            emit_rect(cmds, n, tx + 5, 13, 6, 4, th.iso, 0, 2.0, 0.0);
        }
    }

    // Center: focused window title (or "ddesktop" when empty).
    let fidx = core::find_win_idx(st, st.focus_id);
    if fidx >= 0 && st.wins[fidx].title_len > 0 {
        let tlen = st.wins[fidx].title_len as i32;
        emit_text(cmds, n, ow / 2 - 200, 0, 400, BAR_H, th.fg, 13, zar::TXT_CENTER, st.wins[fidx].title[0..tlen]);
    } else {
        emit_text(cmds, n, ow / 2 - 120, 0, 240, BAR_H, th.muted, 13, zar::TXT_CENTER, "ddesktop");
    }

    // Right: Mem XX%, Day/Night toggle chip, tabular mono HH:MM clock.
    var mem_buf: u8[8] = ['M', 'e', 'm', ' ', '0', '0', '%', ' '];
    put_2d(mem_buf, 4, st.mem_pct);
    emit_text(cmds, n, ow - 196, 0, 68, BAR_H, th.muted, 12, zar::TXT_MONO | zar::TXT_RIGHT, mem_buf[0..7]);

    let mode_lbl = if st.night { "Night" } else { "Day" };
    emit_rect(cmds, n, ow - 118, 5, 48, 20, th.w2, th.border, 3.0, 1.0);
    emit_text(cmds, n, ow - 118, 5, 48, 20, th.fg, 11, zar::TXT_CENTER, mode_lbl);

    var clk_buf: u8[5] = ['0', '0', ':', '0', '0'];
    put_2d(clk_buf, 0, st.clock_hm / 100);
    put_2d(clk_buf, 3, st.clock_hm % 100);
    emit_text(cmds, n, ow - 64, 0, 54, BAR_H, th.fg, 13, zar::TXT_MONO | zar::TXT_RIGHT, clk_buf[0..5]);
}

// 32px server-side Chart title bar above a floating or maximized window.
fn draw_titlebar(st: core::CoreState&, idx: i32, cmds: zar::Cmd[:], n: i32&) {
    let th = theme::get_theme(st.night);
    let w = st.wins[idx];
    let focused = (w.flags & core::FLAG_FOCUSED) != 0;

    let tx = w.box.x;
    let ty = w.box.y - TITLE_H;
    let tw = w.box.w;
    let bar_bg = if focused { th.w2 } else { th.surface };
    let bcol   = if focused { th.fg } else { th.border };
    let bw: f32 = if focused { 2.0 } else { 1.0 };

    // Outer Chart frame wrapping title bar + client surface.
    emit_rect(cmds, n, tx - 1, ty - 1, tw + 2, w.box.h + TITLE_H + 2, th.surface, bcol, 3.0, bw);
    // Title bar fill + 1px separator below.
    emit_rect(cmds, n, tx, ty, tw, TITLE_H, bar_bg, 0, 2.0, 0.0);
    emit_rect(cmds, n, tx, w.box.y - 1, tw, 1, th.border, 0, 0.0, 0.0);

    // Left-aligned window title.
    if w.title_len > 0 {
        emit_text(cmds, n, tx + 10, ty, tw - 104, TITLE_H, th.fg, 13, 0, w.title[0..(w.title_len as i32)]);
    } else {
        emit_text(cmds, n, tx + 10, ty, tw - 104, TITLE_H, th.muted, 13, 0, "Window");
    }

    // Three 28px Chart buttons on the right: minimize (-), maximize ([]), close (x).
    let bx_close = tx + tw - 30;
    let bx_max   = tx + tw - 60;
    let bx_min   = tx + tw - 90;
    let by = ty + 2;

    let hover_close = st.ptr_x >= bx_close && st.ptr_x < bx_close + 28 && st.ptr_y >= by && st.ptr_y < by + 28;
    let close_bg = if hover_close { th.accent } else { 0 };
    let close_fg = if hover_close { th.accent_fg } else { th.fg };

    emit_text(cmds, n, bx_min, by, 28, 28, th.muted, 13, zar::TXT_MONO | zar::TXT_CENTER, "-");
    emit_text(cmds, n, bx_max, by, 28, 28, th.fg,    12, zar::TXT_MONO | zar::TXT_CENTER, "[]");
    if hover_close {
        emit_rect(cmds, n, bx_close, by, 28, 28, close_bg, 0, 3.0, 0.0);
    }
    emit_text(cmds, n, bx_close, by, 28, 28, close_fg, 13, zar::TXT_MONO | zar::TXT_CENTER, "x");
}

// Centered single-column Chart launcher (Super or `dd` button).
fn draw_launcher(st: core::CoreState&, ow: i32, oh: i32, cmds: zar::Cmd[:], n: i32&) {
    if !st.launcher_open { return; }
    let th = theme::get_theme(st.night);

    let lt = anim::progress(st.now_ms, st.launcher_anim_ms, anim::LAUNCH_MS, st.reduce_motion);
    let lw: i32 = 420;
    let lh: i32 = 340;
    let lx = (ow - lw) / 2;
    let ly = (oh - lh) / 2 - 20 + (((1.0 - lt) * 14.0) as i32);

    // Defined-edge frosted Kawase panel with 1px ink border.
    let panel_tint: u32 = if st.night { 0x0C131CE2 } else { 0xF7FAFBE2 };
    emit_blur(cmds, n, lx, ly, lw, lh, panel_tint, th.fg, 3.0, 1.5);
    emit_text(cmds, n, lx + 16, ly + 10, lw - 32, 22, th.muted, 12, zar::TXT_BOLD, "Applications");

    // Search input box.
    emit_rect(cmds, n, lx + 16, ly + 36, lw - 32, 32, th.bg, th.focus, 3.0, 1.5);
    if st.search_len > 0 {
        emit_text(cmds, n, lx + 24, ly + 36, lw - 48, 32, th.fg, 13, zar::TXT_MONO, st.search[0..st.search_len]);
    } else {
        emit_text(cmds, n, lx + 24, ly + 36, lw - 48, 32, th.muted, 13, 0, "Type to filter...");
    }

    // Filtered result rows (up to 8).
    var shown: i32 = 0;
    for i: i32 in 0..core::APP_COUNT {
        if !core::app_matches(st, i) { continue; }
        let ry = ly + 78 + shown * 30;
        let selected = shown == st.launcher_sel;
        let row_bg = if selected { th.fg } else { 0 };
        let row_fg = if selected { th.surface } else { th.fg };
        let cat_fg = if selected { th.w1 } else { th.muted };
        if selected {
            emit_rect(cmds, n, lx + 12, ry, lw - 24, 28, row_bg, 0, 3.0, 0.0);
        }
        emit_text(cmds, n, lx + 22, ry, 220, 28, row_fg, 13, 0, core::app_name(i));
        emit_text(cmds, n, lx + 240, ry, lw - 262, 28, cat_fg, 11, zar::TXT_MONO | zar::TXT_RIGHT, core::app_cat(i));
        shown = shown + 1;
        if shown >= 8 { break; }
    }

    if shown == 0 {
        emit_text(cmds, n, lx + 16, ly + 120, lw - 32, 28, th.muted, 13, zar::TXT_CENTER, "No matching application");
    }
}

// Complete scene draw-command builder: Sounding -> windows + titlebars -> bar -> launcher -> cursor.
fn build_scene(st: core::CoreState&, out_idx: i32, cmds: zar::Cmd[:]) -> i32 {
    var n: i32 = 0;
    let th = theme::get_theme(st.night);
    let ow = st.outs[out_idx].w;
    let oh = st.outs[out_idx].h;

    // 1. Procedural Sounding wallpaper.
    cmds[n] = zar::Cmd {
        kind: zar::CMD_SOUNDING, flags: 0, id: 0,
        x: 0, y: 0, w: ow, h: oh,
        color: th.bg, color2: th.land,
        f0: 0.0, f1: 1.0, f2: 0.0, f3: 0.0,
        i0: if st.night { 1 } else { 0 }, i1: 0, i2: 0, i3: 0,
    };
    n = n + 1;

    // 2. Mapped windows on current workspace (bottom -> top).
    for i: i32 in 0..st.win_count {
        let idx = st.win_order[i];
        if idx < 0 { continue; }
        let w = st.wins[idx];
        if (w.flags & core::FLAG_MAPPED) == 0 || w.ws != st.cur_ws { continue; }

        let is_full = (w.flags & core::FLAG_FULLSCREEN) != 0;
        if !is_full {
            draw_titlebar(st, idx, cmds, n);
        }
        if n < cmds.len as i32 {
            cmds[n] = zar::Cmd {
                kind: zar::CMD_QUAD, flags: 0, id: w.id,
                x: w.box.x, y: w.box.y, w: w.box.w, h: w.box.h,
                color: 0xFFFFFFFF, color2: 0,
                f0: if is_full { 0.0 } else { 2.0 }, f1: 1.0, f2: 0.0, f3: 0.0,
                i0: 0, i1: 0, i2: 0, i3: 0,
            };
            n = n + 1;
        }
    }

    // 3. Top 30px bar + centered Super launcher.
    draw_bar(st, ow, cmds, n);
    draw_launcher(st, ow, oh, cmds, n);

    // 4. Procedural software cursor.
    if n < cmds.len as i32 {
        cmds[n] = zar::Cmd {
            kind: zar::CMD_CURSOR, flags: 0, id: 0,
            x: st.ptr_x, y: st.ptr_y, w: 10, h: 10,
            color: th.fg, color2: th.surface,
            f0: 0.0, f1: 0.0, f2: 0.0, f3: 0.0,
            i0: 0, i1: 0, i2: 0, i3: 0,
        };
        n = n + 1;
    }
    return n;
}
