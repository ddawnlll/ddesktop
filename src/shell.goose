// shell.goose - In-scene Chart UI (top 30px bar, 32px title bars, Super launcher).
//
// Draws directly into the same dd_cmd_t list as client windows: zero separate
// Wayland surfaces, zero layer-shell, zero per-window CPU buffers.
namespace shell;

import src.zar;
import src.theme;
import src.core;
import src.anim;
import src.editor;
import src.archiver;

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
        let active = st.cur_ws == ws;
        var has_win = false;
        for i: i32 in 0..st.win_count {
            let idx = st.win_order[i];
            if idx >= 0 && (st.wins[idx].flags & core::FLAG_MAPPED) != 0 && st.wins[idx].ws == ws {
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

// Format a small positive integer (0..9999) into dst[off..off+4] and return start offset.
fn fmt_u4(dst: u8[:], v: i32) -> i32 {
    var x = if v < 0 { 0 } else if v > 9999 { 9999 } else { v };
    dst[3] = (48 + (x % 10)) as u8; x = x / 10;
    dst[2] = (48 + (x % 10)) as u8; x = x / 10;
    dst[1] = (48 + (x % 10)) as u8; x = x / 10;
    dst[0] = (48 + (x % 10)) as u8;
    if v >= 1000 { return 0; }
    if v >= 100  { return 1; }
    if v >= 10   { return 2; }
    return 3;
}

// In-scene Settings panel (Super+,) backed by ~/.config/ddesktop/rc.
fn draw_settings(st: core::CoreState&, ow: i32, oh: i32, cmds: zar::Cmd[:], n: i32&) {
    if !st.settings_open { return; }
    let th = theme::get_theme(st.night);
    let sw: i32 = 440;
    let sh: i32 = 240;
    let sx = (ow - sw) / 2;
    let sy = (oh - sh) / 2 - 20;
    let tint: u32 = if st.night { 0x0C131CE6 } else { 0xF7FAFBE6 };
    emit_blur(cmds, n, sx, sy, sw, sh, tint, th.fg, 3.0, 1.5);
    emit_text(cmds, n, sx + 18, sy + 12, sw - 36, 22, th.muted, 12, zar::TXT_BOLD, "Settings  (~/.config/ddesktop/rc)");
    emit_rect(cmds, n, sx + 1, sy + 40, sw - 2, 1, th.border, 0, 0.0, 0.0);

    for r: i32 in 0..4 {
        let ry = sy + 52 + r * 40;
        let sel = r == st.settings_sel;
        if sel { emit_rect(cmds, n, sx + 12, ry, sw - 24, 34, th.fg, 0, 3.0, 0.0); }
        let fg = if sel { th.surface } else { th.fg };
        let vf = if sel { th.w1 } else { th.muted };
        let lbl = if r == 0 { "Chart Theme" } else if r == 1 { "Reduce Motion" } else if r == 2 { "Display Scale" } else { "Do Not Disturb" };
        let val = if r == 0 { (if st.night { "Night" } else { "Day" }) }
                  else if r == 1 { (if st.reduce_motion { "On" } else { "Off" }) }
                  else if r == 2 { (if st.scale_pct == 150 { "150%" } else if st.scale_pct == 125 { "125%" } else { "100%" }) }
                  else { (if st.dnd { "On" } else { "Off" }) };
        emit_text(cmds, n, sx + 24, ry, 220, 34, fg, 13, 0, lbl);
        emit_text(cmds, n, sx + 240, ry, sw - 264, 34, vf, 12, zar::TXT_MONO | zar::TXT_RIGHT, val);
    }
    emit_text(cmds, n, sx + 18, sy + sh - 24, sw - 36, 18, th.muted, 11, zar::TXT_MONO, "Up/Down select  Enter toggle  Esc close");
}

// In-scene Activity Monitor panel (Super+Shift+M or click Mem % in bar).
fn draw_activity(st: core::CoreState&, ow: i32, cmds: zar::Cmd[:], n: i32&) {
    if !st.activity_open { return; }
    let th = theme::get_theme(st.night);
    let aw: i32 = 260;
    let ah: i32 = 132;
    let ax = ow - aw - 12;
    let ay = BAR_H + 10;
    let tint: u32 = if st.night { 0x0C131CE4 } else { 0xF7FAFBE4 };
    emit_blur(cmds, n, ax, ay, aw, ah, tint, th.fg, 3.0, 1.5);
    emit_text(cmds, n, ax + 14, ay + 10, aw - 28, 20, th.muted, 12, zar::TXT_BOLD, "Activity");
    emit_rect(cmds, n, ax + 1, ay + 34, aw - 2, 1, th.border, 0, 0.0, 0.0);

    var rbuf: u8[4] = ['0', '0', '0', '0'];
    let rmb = (st.self_rss_kib + 512) / 1024;
    let r0 = fmt_u4(rbuf, rmb);
    emit_text(cmds, n, ax + 14, ay + 42, 140, 24, th.fg, 12, 0, "ddesktop RSS (MiB)");
    emit_text(cmds, n, ax + 160, ay + 42, 86, 24, th.fg, 12, zar::TXT_MONO | zar::TXT_RIGHT, rbuf[r0..4]);

    var wbuf: u8[4] = ['0', '0', '0', '0'];
    let w0 = fmt_u4(wbuf, st.win_count);
    emit_text(cmds, n, ax + 14, ay + 68, 140, 24, th.fg, 12, 0, "Mapped windows");
    emit_text(cmds, n, ax + 160, ay + 68, 86, 24, th.fg, 12, zar::TXT_MONO | zar::TXT_RIGHT, wbuf[w0..4]);

    var mbuf: u8[4] = ['0', '0', '0', '0'];
    let m0 = fmt_u4(mbuf, st.mem_pct);
    emit_text(cmds, n, ax + 14, ay + 94, 140, 24, th.fg, 12, 0, "System memory (%)");
    emit_text(cmds, n, ax + 160, ay + 94, 86, 24, th.fg, 12, zar::TXT_MONO | zar::TXT_RIGHT, mbuf[m0..4]);
}

// Top-right frosted notification toast.
fn draw_notif(st: core::CoreState&, ow: i32, cmds: zar::Cmd[:], n: i32&) {
    if !st.notif_active || st.dnd { return; }
    let th = theme::get_theme(st.night);
    let nw: i32 = 310;
    let nh: i32 = 64;
    let nx = ow - nw - 12;
    let ny = BAR_H + 10;
    let tint: u32 = if st.night { 0x0C131CE6 } else { 0xF7FAFBE6 };
    emit_blur(cmds, n, nx, ny, nw, nh, tint, th.fg, 3.0, 1.5);
    emit_rect(cmds, n, nx, ny, 4, nh, th.accent, 0, 2.0, 0.0);
    emit_text(cmds, n, nx + 14, ny + 10, nw - 24, 20, th.fg, 13, zar::TXT_BOLD, "ddesktop");
    emit_text(cmds, n, nx + 14, ny + 32, nw - 24, 22, th.muted, 12, 0, "In-scene notification ready (Super+N)");
}

// Bottom-center frosted OSD pill.
fn draw_osd(st: core::CoreState&, ow: i32, oh: i32, cmds: zar::Cmd[:], n: i32&) {
    if st.osd_expire_ms == 0 || st.now_ms >= st.osd_expire_ms { return; }
    let th = theme::get_theme(st.night);
    let pw: i32 = 180;
    let ph: i32 = 32;
    let px = (ow - pw) / 2;
    let py = oh - 64;
    let tint: u32 = if st.night { 0x0C131CE4 } else { 0xF7FAFBE4 };
    emit_blur(cmds, n, px, py, pw, ph, tint, th.fg, 3.0, 1.5);
    let msg = if st.osd_val != 0 { "Theme: Night" } else { "Theme: Day" };
    emit_text(cmds, n, px, py, pw, ph, th.fg, 12, zar::TXT_MONO | zar::TXT_CENTER, msg);
}

// Built-in Chart Code Editor (Super+E): line numbers, syntax tinting, cursor, status bar.
fn draw_editor(st: core::CoreState&, ow: i32, oh: i32, cmds: zar::Cmd[:], n: i32&) {
    if !st.ed.open { return; }
    let th = theme::get_theme(st.night);
    let ew: i32 = 820;
    let eh: i32 = 520;
    let ex = (ow - ew) / 2;
    let ey = BAR_H + (oh - BAR_H - eh) / 2;
    let tint: u32 = if st.night { 0x0C131CF0 } else { 0xF7FAFBF0 };

    // Outer frosted frame + 32px Chart title bar.
    emit_blur(cmds, n, ex, ey, ew, eh, tint, th.fg, 3.0, 1.5);
    emit_rect(cmds, n, ex + 1, ey + 1, ew - 2, 30, th.w2, 0, 2.0, 0.0);
    emit_rect(cmds, n, ex + 1, ey + 31, ew - 2, 1, th.border, 0, 0.0, 0.0);
    emit_text(cmds, n, ex + 14, ey + 1, 130, 30, th.fg, 12, zar::TXT_BOLD, "Code Editor");
    if st.ed.path_len > 0 {
        emit_text(cmds, n, ex + 120, ey + 1, 360, 30, th.muted, 12, zar::TXT_MONO, st.ed.path[0..st.ed.path_len]);
    }
    let hint = if st.ed.dirty { "* Modified   Ctrl+S Save   Esc Close" } else { "Saved   Ctrl+S Save   Esc Close" };
    emit_text(cmds, n, ex + ew - 300, ey + 1, 286, 30, th.muted, 11, zar::TXT_MONO | zar::TXT_RIGHT, hint);

    // 44px line-number gutter.
    let gx = ex + 1;
    let gy = ey + 32;
    let gh = eh - 58;
    emit_rect(cmds, n, gx, gy, 44, gh, th.w2, 0, 0.0, 0.0);
    emit_rect(cmds, n, gx + 44, gy, 1, gh, th.border, 0, 0.0, 0.0);

    // Render up to 22 visible lines from st.ed.scroll.
    let cur_ln = editor::cursor_line(st.ed);
    let cur_col = editor::cursor_col(st.ed);
    var ln: i32 = 0;
    var pos: i32 = 0;
    let max_vis: i32 = 22;
    let lh: i32 = 20;

    while pos <= st.ed.len && ln < st.ed.scroll + max_vis {
        let start = pos;
        while pos < st.ed.len && st.ed.buf[pos] != 10 { pos = pos + 1; }
        let end = pos;
        if pos < st.ed.len && st.ed.buf[pos] == 10 { pos = pos + 1; }

        if ln >= st.ed.scroll {
            let row = ln - st.ed.scroll;
            let ry = gy + 8 + row * lh;
            if ln == cur_ln {
                emit_rect(cmds, n, gx + 45, ry, ew - 47, lh, th.w2, 0, 0.0, 0.0);
                // Crisp 2px cursor bar at approximate mono column (~7.8px per char at 13px).
                let cx = gx + 54 + (cur_col * 78) / 10;
                if cx < ex + ew - 8 {
                    emit_rect(cmds, n, cx, ry + 2, 2, lh - 4, th.accent, 0, 0.0, 0.0);
                }
            }
            var nbuf: u8[4] = ['0', '0', '0', '0'];
            let n0 = fmt_u4(nbuf, ln + 1);
            emit_text(cmds, n, gx + 2, ry, 36, lh, th.muted, 11, zar::TXT_MONO | zar::TXT_RIGHT, nbuf[n0..4]);

            if end > start {
                var disp_end = end;
                if disp_end - start > 92 { disp_end = start + 92; }
                let kind = editor::line_kind(st.ed.buf[0..st.ed.len], start, disp_end);
                let col = if kind == 1 { th.muted } else if kind == 2 { th.focus } else { th.fg };
                emit_text(cmds, n, gx + 54, ry, ew - 64, lh, col, 13, zar::TXT_MONO, st.ed.buf[start..disp_end]);
            }
        }
        ln = ln + 1;
        if pos >= st.ed.len && (st.ed.len == 0 || st.ed.buf[st.ed.len - 1] != 10) { break; }
    }

    // Bottom 26px status bar.
    let sy = ey + eh - 26;
    emit_rect(cmds, n, ex + 1, sy, ew - 2, 1, th.border, 0, 0.0, 0.0);
    emit_rect(cmds, n, ex + 1, sy + 1, ew - 2, 24, th.w2, 0, 0.0, 0.0);
    var lbuf: u8[4] = ['0', '0', '0', '0'];
    let l0 = fmt_u4(lbuf, cur_ln + 1);
    emit_text(cmds, n, ex + 14, sy + 1, 30, 24, th.muted, 11, zar::TXT_MONO, "Ln");
    emit_text(cmds, n, ex + 36, sy + 1, 40, 24, th.fg, 11, zar::TXT_MONO, lbuf[l0..4]);
    var cbuf: u8[4] = ['0', '0', '0', '0'];
    let c0 = fmt_u4(cbuf, cur_col + 1);
    emit_text(cmds, n, ex + 84, sy + 1, 36, 24, th.muted, 11, zar::TXT_MONO, "Col");
    emit_text(cmds, n, ex + 112, sy + 1, 40, 24, th.fg, 11, zar::TXT_MONO, cbuf[c0..4]);
    emit_text(cmds, n, ex + ew - 160, sy + 1, 146, 24, th.muted, 11, zar::TXT_MONO | zar::TXT_RIGHT, "UTF-8   IBM Plex Mono");
}

// Built-in WinRAR-style Chart Archiver (Super+A): toolbar, entry table, status bar.
fn draw_archiver(st: core::CoreState&, ow: i32, oh: i32, cmds: zar::Cmd[:], n: i32&) {
    if !st.arc.open { return; }
    let th = theme::get_theme(st.night);
    let aw: i32 = 760;
    let ah: i32 = 460;
    let ax = (ow - aw) / 2;
    let ay = BAR_H + (oh - BAR_H - ah) / 2;
    let tint: u32 = if st.night { 0x0C131CF0 } else { 0xF7FAFBF0 };

    // Outer frosted panel + title bar.
    emit_blur(cmds, n, ax, ay, aw, ah, tint, th.fg, 3.0, 1.5);
    emit_rect(cmds, n, ax + 1, ay + 1, aw - 2, 30, th.w2, 0, 2.0, 0.0);
    emit_rect(cmds, n, ax + 1, ay + 31, aw - 2, 1, th.border, 0, 0.0, 0.0);
    emit_text(cmds, n, ax + 14, ay + 1, 120, 30, th.fg, 12, zar::TXT_BOLD, "Archiver");
    if st.arc.path_len > 0 {
        emit_text(cmds, n, ax + 100, ay + 1, 440, 30, th.muted, 12, zar::TXT_MONO, st.arc.path[0..st.arc.path_len]);
    }

    // WinRAR-style action toolbar: [E] Extract  [T] Test  [C] Create .tar.zst  [Esc] Close.
    let ty = ay + 38;
    emit_rect(cmds, n, ax + 12, ty, 112, 26, th.w2, th.border, 3.0, 1.0);
    emit_text(cmds, n, ax + 12, ty, 112, 26, th.fg, 11, zar::TXT_MONO | zar::TXT_CENTER, "[E] Extract");
    emit_rect(cmds, n, ax + 132, ty, 96, 26, th.w2, th.border, 3.0, 1.0);
    emit_text(cmds, n, ax + 132, ty, 96, 26, th.fg, 11, zar::TXT_MONO | zar::TXT_CENTER, "[T] Test");
    emit_rect(cmds, n, ax + 236, ty, 152, 26, th.w2, th.border, 3.0, 1.0);
    emit_text(cmds, n, ax + 236, ty, 152, 26, th.fg, 11, zar::TXT_MONO | zar::TXT_CENTER, "[C] Create .tar.zst");
    emit_text(cmds, n, ax + aw - 210, ty, 196, 26, th.muted, 11, zar::TXT_MONO | zar::TXT_RIGHT, "zip / tar.zst / 7z / rar");
    emit_rect(cmds, n, ax + 1, ty + 32, aw - 2, 1, th.border, 0, 0.0, 0.0);

    // Entry rows (up to 16 visible from st.arc.scroll).
    let list_y = ty + 38;
    let lh: i32 = 21;
    var ln: i32 = 0;
    var pos: i32 = 0;
    while pos < st.arc.list_len && ln < st.arc.scroll + 16 {
        let start = pos;
        while pos < st.arc.list_len && st.arc.listing[pos] != 10 { pos = pos + 1; }
        let end = pos;
        if pos < st.arc.list_len && st.arc.listing[pos] == 10 { pos = pos + 1; }
        if ln >= st.arc.scroll {
            let row = ln - st.arc.scroll;
            let ry = list_y + row * lh;
            let sel = ln == st.arc.sel;
            if sel { emit_rect(cmds, n, ax + 10, ry, aw - 20, lh, th.fg, 0, 2.0, 0.0); }
            let fg = if sel { th.surface } else { th.fg };
            var dend = end;
            if dend - start > 86 { dend = start + 86; }
            if dend > start {
                emit_text(cmds, n, ax + 18, ry, aw - 36, lh, fg, 12, zar::TXT_MONO, st.arc.listing[start..dend]);
            }
        }
        ln = ln + 1;
    }
    if st.arc.list_len == 0 {
        emit_text(cmds, n, ax + 20, list_y + 40, aw - 40, 26, th.muted, 13, zar::TXT_CENTER, "No archive loaded (launch with --archive <file> or press [C])");
    }

    // Bottom status bar.
    let sy = ay + ah - 26;
    emit_rect(cmds, n, ax + 1, sy, aw - 2, 1, th.border, 0, 0.0, 0.0);
    emit_rect(cmds, n, ax + 1, sy + 1, aw - 2, 24, th.w2, 0, 0.0, 0.0);
    var ebuf: u8[4] = ['0', '0', '0', '0'];
    let e0 = fmt_u4(ebuf, archiver::line_count(st.arc));
    emit_text(cmds, n, ax + 14, sy + 1, 44, 24, th.fg, 11, zar::TXT_MONO, ebuf[e0..4]);
    emit_text(cmds, n, ax + 50, sy + 1, 90, 24, th.muted, 11, zar::TXT_MONO, "entries");
    let smsg = if st.arc.status == 1 { "Extracted OK" }
               else if st.arc.status == 2 { "Integrity OK" }
               else if st.arc.status == 3 { "Archive Created" }
               else if st.arc.status < 0 { "Operation Failed" }
               else { "Ready (bsdtar / libarchive)" };
    emit_text(cmds, n, ax + aw - 250, sy + 1, 236, 24, th.fg, 11, zar::TXT_MONO | zar::TXT_RIGHT, smsg);
}

// Full-screen in-scene Lock Screen (Super+L).
fn draw_lock(st: core::CoreState&, ow: i32, oh: i32, cmds: zar::Cmd[:], n: i32&) {
    let th = theme::get_theme(true);
    let lw: i32 = 300;
    let lh: i32 = 136;
    let lx = (ow - lw) / 2;
    let ly = (oh - lh) / 2;
    emit_blur(cmds, n, lx, ly, lw, lh, 0x0C131CE6, th.fg, 4.0, 1.5);

    var clk: u8[5] = ['0', '0', ':', '0', '0'];
    put_2d(clk, 0, st.clock_hm / 100);
    put_2d(clk, 3, st.clock_hm % 100);
    emit_text(cmds, n, lx, ly + 18, lw, 48, th.fg, 36, zar::TXT_MONO | zar::TXT_CENTER, clk[0..5]);
    emit_text(cmds, n, lx, ly + 74, lw, 22, th.muted, 12, zar::TXT_CENTER, "Session Locked");
    emit_text(cmds, n, lx, ly + 100, lw, 22, th.w1, 11, zar::TXT_MONO | zar::TXT_CENTER, "Press Enter to unlock");
}

// Complete scene draw-command builder: Sounding -> windows + titlebars -> bar -> launcher -> cursor.
fn build_scene(st: core::CoreState&, out_idx: i32, cmds: zar::Cmd[:]) -> i32 {
    var n: i32 = 0;
    let th = theme::get_theme(st.night);
    let ow = st.outs[out_idx].w;
    let oh = st.outs[out_idx].h;

    // 1. Procedural Sounding wallpaper (always Night when locked).
    let night_bg = st.night || st.locked;
    cmds[n] = zar::Cmd {
        kind: zar::CMD_SOUNDING, flags: 0, id: 0,
        x: 0, y: 0, w: ow, h: oh,
        color: th.bg, color2: th.land,
        f0: 0.0, f1: 1.0, f2: 0.0, f3: 0.0,
        i0: if night_bg { 1 } else { 0 }, i1: 0, i2: 0, i3: 0,
    };
    n = n + 1;

    if st.locked {
        draw_lock(st, ow, oh, cmds, n);
        return n;
    }

    // 2. Mapped, non-minimized windows on current workspace (bottom -> top).
    for i: i32 in 0..st.win_count {
        let idx = st.win_order[i];
        if idx < 0 { continue; }
        let w = st.wins[idx];
        if (w.flags & core::FLAG_MAPPED) == 0 || (w.flags & core::FLAG_MINIMIZED) != 0 || w.ws != st.cur_ws { continue; }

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

    // 3. Top 30px bar + in-scene overlays (launcher, settings, activity, toast, OSD).
    draw_bar(st, ow, cmds, n);
    draw_editor(st, ow, oh, cmds, n);
    draw_archiver(st, ow, oh, cmds, n);
    draw_launcher(st, ow, oh, cmds, n);
    draw_settings(st, ow, oh, cmds, n);
    draw_activity(st, ow, cmds, n);
    draw_notif(st, ow, cmds, n);
    draw_osd(st, ow, oh, cmds, n);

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
