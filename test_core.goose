// test_core.goose - Pure unit tests for ddesktop's Goose core (no GPU or Wayland).
import os;
import src.zar;
import src.core;

fn assert_eq(got: i32, want: i32, msg: const u8[:]) {
    if got != want {
        print("FAIL:", msg, "got", got, "want", want);
        exit(1);
    }
}

fn main() {
    var st = default<core::CoreState>();
    core::core_init(st);

    // Output registration.
    core::handle_ev(st, zar::Ev { kind: zar::EV_OUTPUT_ADD, sub: 0, id: 1, a: 1280, b: 800, c: 100, d: 60000, time_ms: 1, rsv: 0 });
    assert_eq(st.out_count, 1, "out_count after OUTPUT_ADD");
    assert_eq(core::primary_out_w(st), 1280, "primary_out_w");

    // Mapping a window focuses it and emits Sounding + frame + quad + cursor.
    core::handle_ev(st, zar::Ev { kind: zar::EV_MAP, sub: 0, id: 10, a: 640, b: 400, c: 0, d: 1, time_ms: 2, rsv: 0 });
    assert_eq(st.win_count, 1, "win_count after MAP");
    assert_eq(st.focus_id as i32, 10, "focus_id after MAP");

    var cmds = default<zar::Cmd[64]>();
    let n = core::build_cmds(st, 0, cmds);
    assert_eq(n, 4, "cmd count with 1 window");
    assert_eq(cmds[0].kind, zar::CMD_SOUNDING, "cmd[0] is SOUNDING");
    assert_eq(cmds[1].kind, zar::CMD_RECT, "cmd[1] is window frame RECT");
    assert_eq(cmds[2].kind, zar::CMD_QUAD, "cmd[2] is window QUAD");
    assert_eq(cmds[3].kind, zar::CMD_CURSOR, "cmd[3] is CURSOR");

    // Super+Return queues ACT_SPAWN_TERM.
    st.action_count = 0;
    core::handle_ev(st, zar::Ev { kind: zar::EV_KEY, sub: 1, id: 0, a: zar::KEY_Return, b: zar::MOD_SUPER, c: 28, d: 0, time_ms: 3, rsv: 0 });
    assert_eq(st.action_count, 1, "action_count after Super+Return");
    assert_eq(st.actions[0].kind, core::ACT_SPAWN_TERM, "Super+Return emits ACT_SPAWN_TERM");

    // Unmapping clears window list and focus.
    core::handle_ev(st, zar::Ev { kind: zar::EV_UNMAP, sub: 0, id: 10, a: 0, b: 0, c: 0, d: 0, time_ms: 4, rsv: 0 });
    assert_eq(st.win_count, 0, "win_count after UNMAP");
    assert_eq(st.focus_id as i32, 0, "focus_id after UNMAP");

    // v0.0.2 WM tests: two windows, Alt+Tab, maximize/restore, snap, workspaces, drag move/resize.
    core::handle_ev(st, zar::Ev { kind: zar::EV_MAP, sub: 0, id: 20, a: 500, b: 300, c: 0, d: 1, time_ms: 5, rsv: 0 });
    core::handle_ev(st, zar::Ev { kind: zar::EV_MAP, sub: 0, id: 21, a: 500, b: 300, c: 0, d: 1, time_ms: 6, rsv: 0 });
    assert_eq(st.focus_id as i32, 21, "second window gets focus");

    // Alt+Tab cycles focus back to window 20.
    core::handle_ev(st, zar::Ev { kind: zar::EV_KEY, sub: 1, id: 0, a: zar::KEY_Tab, b: zar::MOD_ALT, c: 15, d: 0, time_ms: 7, rsv: 0 });
    assert_eq(st.focus_id as i32, 20, "Alt+Tab cycles to window 20");

    // Super+M maximizes window 20 to 1280x800, second Super+M restores 500x300.
    core::handle_ev(st, zar::Ev { kind: zar::EV_KEY, sub: 1, id: 0, a: 109, b: zar::MOD_SUPER, c: 50, d: 0, time_ms: 8, rsv: 0 });
    let idx20 = core::find_win_idx(st, 20);
    assert_eq(st.wins[idx20].box.w, 1280, "maximize sets width to output width");
    core::handle_ev(st, zar::Ev { kind: zar::EV_KEY, sub: 1, id: 0, a: 109, b: zar::MOD_SUPER, c: 50, d: 0, time_ms: 9, rsv: 0 });
    assert_eq(st.wins[idx20].box.w, 500, "second Super+M restores width");

    // Super+Right snaps to right half (x=640, w=640).
    core::handle_ev(st, zar::Ev { kind: zar::EV_KEY, sub: 1, id: 0, a: zar::KEY_Right, b: zar::MOD_SUPER, c: 106, d: 0, time_ms: 10, rsv: 0 });
    assert_eq(st.wins[idx20].box.x, 640, "snap right sets x=640");
    assert_eq(st.wins[idx20].box.w, 640, "snap right sets w=640");

    // Super+2 switches to empty workspace 1 -> focus clears to 0; Super+1 returns -> focus 20.
    core::handle_ev(st, zar::Ev { kind: zar::EV_KEY, sub: 1, id: 0, a: 50, b: zar::MOD_SUPER, c: 3, d: 0, time_ms: 11, rsv: 0 });
    assert_eq(st.cur_ws, 1, "Super+2 switches to workspace 1");
    assert_eq(st.focus_id as i32, 0, "empty workspace clears focus");
    core::handle_ev(st, zar::Ev { kind: zar::EV_KEY, sub: 1, id: 0, a: 49, b: zar::MOD_SUPER, c: 2, d: 0, time_ms: 12, rsv: 0 });
    assert_eq(st.focus_id as i32, 20, "returning to ws 0 restores focus");

    // Super+Left-drag moves window 20 by (+30, +40).
    let ox = st.wins[idx20].box.x;
    let oy = st.wins[idx20].box.y;
    core::handle_ev(st, zar::Ev { kind: zar::EV_MOTION, sub: 0, id: 0, a: ox + 10, b: oy + 10, c: 0, d: 0, time_ms: 13, rsv: 0 });
    core::handle_ev(st, zar::Ev { kind: zar::EV_BUTTON, sub: 1, id: 0, a: zar::BTN_LEFT, b: ox + 10, c: oy + 10, d: zar::MOD_SUPER, time_ms: 14, rsv: 0 });
    core::handle_ev(st, zar::Ev { kind: zar::EV_MOTION, sub: 0, id: 0, a: ox + 40, b: oy + 50, c: 0, d: 0, time_ms: 15, rsv: 0 });
    core::handle_ev(st, zar::Ev { kind: zar::EV_BUTTON, sub: 0, id: 0, a: zar::BTN_LEFT, b: ox + 40, c: oy + 50, d: zar::MOD_SUPER, time_ms: 16, rsv: 0 });
    assert_eq(st.wins[idx20].box.x, ox + 30, "drag move updates x");
    assert_eq(st.wins[idx20].box.y, oy + 40, "drag move updates y");

    // v0.0.3 Shell tests: launcher open, live filter "foo" -> matches only "foot", bar Day/Night toggle.
    core::handle_ev(st, zar::Ev { kind: zar::EV_KEY, sub: 1, id: 0, a: 32, b: zar::MOD_SUPER, c: 57, d: 0, time_ms: 17, rsv: 0 });
    assert_eq(if st.launcher_open { 1 } else { 0 }, 1, "Super+Space opens launcher");
    core::handle_ev(st, zar::Ev { kind: zar::EV_KEY, sub: 1, id: 0, a: 102, b: 0, c: 33, d: 102, time_ms: 18, rsv: 0 });
    core::handle_ev(st, zar::Ev { kind: zar::EV_KEY, sub: 1, id: 0, a: 111, b: 0, c: 24, d: 111, time_ms: 19, rsv: 0 });
    assert_eq(core::launcher_match_count(st), 2, "filter 'fo' matches foot and firefox");
    core::handle_ev(st, zar::Ev { kind: zar::EV_KEY, sub: 1, id: 0, a: 111, b: 0, c: 24, d: 111, time_ms: 20, rsv: 0 });
    assert_eq(core::launcher_match_count(st), 1, "filter 'foo' matches only foot");
    st.action_count = 0;
    core::handle_ev(st, zar::Ev { kind: zar::EV_KEY, sub: 1, id: 0, a: zar::KEY_Return, b: 0, c: 28, d: 0, time_ms: 20, rsv: 0 });
    assert_eq(if st.launcher_open { 1 } else { 0 }, 0, "Enter closes launcher");
    assert_eq(st.actions[0].kind, core::ACT_SPAWN_APP, "Enter emits ACT_SPAWN_APP");

    // Clicking Day/Night chip in top bar toggles night theme.
    core::handle_ev(st, zar::Ev { kind: zar::EV_BUTTON, sub: 1, id: 0, a: zar::BTN_LEFT, b: 1280 - 100, c: 12, d: 0, time_ms: 21, rsv: 0 });
    assert_eq(if st.night { 1 } else { 0 }, 1, "clicking Day/Night chip toggles night");

    // v0.0.4 Animation tests: active during flight, settles to false, reduce_motion snaps immediately.
    st.now_ms = 1000;
    core::handle_ev(st, zar::Ev { kind: zar::EV_KEY, sub: 1, id: 0, a: 50, b: zar::MOD_SUPER, c: 3, d: 0, time_ms: 1000, rsv: 0 });
    assert_eq(if core::any_anim_active(st) { 1 } else { 0 }, 1, "ws switch starts animation");
    st.now_ms = 1250;
    assert_eq(if core::any_anim_active(st) { 1 } else { 0 }, 0, "ws animation settles after 180ms");
    st.now_ms = 2000;
    st.reduce_motion = true;
    core::handle_ev(st, zar::Ev { kind: zar::EV_KEY, sub: 1, id: 0, a: 49, b: zar::MOD_SUPER, c: 2, d: 0, time_ms: 2000, rsv: 0 });
    assert_eq(if core::any_anim_active(st) { 1 } else { 0 }, 0, "reduce_motion skips animation");

    // v0.0.5 Everyday Desktop tests: Settings + cfg pack/unpack, Lock blocks keys, Notifications + DND.
    core::handle_ev(st, zar::Ev { kind: zar::EV_KEY, sub: 1, id: 0, a: 44, b: zar::MOD_SUPER, c: 51, d: 0, time_ms: 2100, rsv: 0 });
    assert_eq(if st.settings_open { 1 } else { 0 }, 1, "Super+, opens settings");
    st.action_count = 0;
    core::handle_ev(st, zar::Ev { kind: zar::EV_KEY, sub: 1, id: 0, a: zar::KEY_Return, b: 0, c: 28, d: 0, time_ms: 2101, rsv: 0 });
    assert_eq(st.actions[0].kind, core::ACT_SAVE_CFG, "toggling setting emits ACT_SAVE_CFG");
    let packed = core::pack_cfg(st);
    var st2 = default<core::CoreState>();
    core::apply_cfg(st2, packed);
    assert_eq(if st2.night == st.night { 1 } else { 0 }, 1, "cfg round-trip preserves night");
    assert_eq(if st2.reduce_motion == st.reduce_motion { 1 } else { 0 }, 1, "cfg round-trip preserves reduce_motion");
    core::handle_ev(st, zar::Ev { kind: zar::EV_KEY, sub: 1, id: 0, a: zar::KEY_Escape, b: 0, c: 1, d: 0, time_ms: 2102, rsv: 0 });
    assert_eq(if st.settings_open { 1 } else { 0 }, 0, "Esc closes settings");

    core::handle_ev(st, zar::Ev { kind: zar::EV_KEY, sub: 1, id: 0, a: 108, b: zar::MOD_SUPER, c: 38, d: 0, time_ms: 2200, rsv: 0 });
    assert_eq(if st.locked { 1 } else { 0 }, 1, "Super+L locks session");
    core::handle_ev(st, zar::Ev { kind: zar::EV_KEY, sub: 1, id: 0, a: zar::KEY_Return, b: 0, c: 28, d: 0, time_ms: 2201, rsv: 0 });
    assert_eq(if st.locked { 1 } else { 0 }, 0, "Enter unlocks session");

    core::handle_ev(st, zar::Ev { kind: zar::EV_KEY, sub: 1, id: 0, a: 110, b: zar::MOD_SUPER, c: 49, d: 0, time_ms: 2300, rsv: 0 });
    assert_eq(if st.notif_active { 1 } else { 0 }, 1, "Super+N shows notification");

    // v0.0.6 Outputs & Scale tests: multi-output add + fractional scale 125% action emission.
    core::handle_ev(st, zar::Ev { kind: zar::EV_OUTPUT_ADD, sub: 0, id: 2, a: 1920, b: 1080, c: 125, d: 144000, time_ms: 2400, rsv: 0 });
    assert_eq(st.out_count, 2, "second output registered");
    st.action_count = 0;
    core::toggle_setting(st, 2);
    assert_eq(st.scale_pct, 125, "scale cycles 100 -> 125");
    assert_eq(st.actions[0].kind, core::ACT_SET_SCALE, "scale change emits ACT_SET_SCALE for output 1");
    assert_eq(st.actions[1].kind, core::ACT_SET_SCALE, "scale change emits ACT_SET_SCALE for output 2");

    // v0.2.0 Minimize/restore & focus-follows-mouse tests.
    core::set_minimized(st, 20, true);
    assert_eq(st.wins[idx20].flags & core::FLAG_MINIMIZED, core::FLAG_MINIMIZED, "window 20 minimized");
    assert_eq(core::hit_win(st, st.wins[idx20].box.x + 10, st.wins[idx20].box.y + 10), -1, "minimized window skipped in hit test");
    core::set_minimized(st, 20, false);
    assert_eq(st.wins[idx20].flags & core::FLAG_MINIMIZED, 0, "window 20 restored");
    assert_eq(st.focus_id as i32, 20, "restored window regains focus");

    // v0.3.0 Built-in Chart Code Editor tests: type, newline, vertical move, backspace, Ctrl+S save.
    core::handle_ev(st, zar::Ev { kind: zar::EV_KEY, sub: 1, id: 0, a: 101, b: zar::MOD_SUPER, c: 18, d: 0, time_ms: 2500, rsv: 0 });
    assert_eq(if st.ed.open { 1 } else { 0 }, 1, "Super+E opens Code Editor");
    core::handle_ev(st, zar::Ev { kind: zar::EV_KEY, sub: 1, id: 0, a: 104, b: 0, c: 35, d: 104, time_ms: 2501, rsv: 0 });
    core::handle_ev(st, zar::Ev { kind: zar::EV_KEY, sub: 1, id: 0, a: 105, b: 0, c: 23, d: 105, time_ms: 2502, rsv: 0 });
    core::handle_ev(st, zar::Ev { kind: zar::EV_KEY, sub: 1, id: 0, a: zar::KEY_Return, b: 0, c: 28, d: 0, time_ms: 2503, rsv: 0 });
    core::handle_ev(st, zar::Ev { kind: zar::EV_KEY, sub: 1, id: 0, a: 120, b: 0, c: 45, d: 120, time_ms: 2504, rsv: 0 });
    assert_eq(st.ed.len, 4, "editor buffer has 4 bytes ('hi\\nx')");
    assert_eq(if st.ed.dirty { 1 } else { 0 }, 1, "editor marks dirty on edit");
    st.action_count = 0;
    core::handle_ev(st, zar::Ev { kind: zar::EV_KEY, sub: 1, id: 0, a: 115, b: 4, c: 31, d: 0, time_ms: 2505, rsv: 0 });
    assert_eq(st.actions[0].kind, core::ACT_EDIT_SAVE, "Ctrl+S emits ACT_EDIT_SAVE");
    assert_eq(if st.ed.dirty { 1 } else { 0 }, 0, "Ctrl+S clears dirty flag");
    core::handle_ev(st, zar::Ev { kind: zar::EV_KEY, sub: 1, id: 0, a: zar::KEY_Escape, b: 0, c: 1, d: 0, time_ms: 2506, rsv: 0 });
    assert_eq(if st.ed.open { 1 } else { 0 }, 0, "Esc closes Code Editor");

    // v0.4.0 Built-in WinRAR-style Archiver tests: Super+A open, E extract, T test, Esc close.
    core::handle_ev(st, zar::Ev { kind: zar::EV_KEY, sub: 1, id: 0, a: 97, b: zar::MOD_SUPER, c: 30, d: 0, time_ms: 2600, rsv: 0 });
    assert_eq(if st.arc.open { 1 } else { 0 }, 1, "Super+A opens Archiver");
    st.action_count = 0;
    core::handle_ev(st, zar::Ev { kind: zar::EV_KEY, sub: 1, id: 0, a: 116, b: 0, c: 20, d: 0, time_ms: 2601, rsv: 0 });
    assert_eq(st.actions[0].kind, core::ACT_ARC_TEST, "T emits ACT_ARC_TEST");
    st.action_count = 0;
    core::handle_ev(st, zar::Ev { kind: zar::EV_KEY, sub: 1, id: 0, a: 101, b: 0, c: 18, d: 0, time_ms: 2602, rsv: 0 });
    assert_eq(st.actions[0].kind, core::ACT_ARC_EXTRACT, "E emits ACT_ARC_EXTRACT");
    core::handle_ev(st, zar::Ev { kind: zar::EV_KEY, sub: 1, id: 0, a: zar::KEY_Escape, b: 0, c: 1, d: 0, time_ms: 2603, rsv: 0 });
    assert_eq(if st.arc.open { 1 } else { 0 }, 0, "Esc closes Archiver");

    print("PASS: test_core (all assertions)");
}
