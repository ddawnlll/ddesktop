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

    print("PASS: test_core (all assertions)");
}
