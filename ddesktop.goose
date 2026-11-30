// ddesktop.goose - Main entry point and single-poll event loop.
import os;
import src.zar;
import src.core;

let VERSION = "0.0.2";

// Execute deferred C side-effects produced by pure core::handle_ev().
fn run_actions(st: core::CoreState&) {
    for i: i32 in 0..st.action_count {
        let a = st.actions[i];
        if a.kind == core::ACT_FOCUS {
            zar::dd_focus(a.id);
        } else if a.kind == core::ACT_CONFIGURE {
            zar::dd_configure(a.id, a.a, a.b, (a.c & 1) != 0, (a.c & 2) != 0, a.d != 0);
        } else if a.kind == core::ACT_CLOSE {
            zar::dd_close(a.id);
        } else if a.kind == core::ACT_SPAWN_TERM {
            zar::dd_spawn("foot");
        } else if a.kind == core::ACT_QUIT {
            zar::dd_request_quit();
        } else if a.kind == core::ACT_PTR_ENTER {
            zar::dd_pointer_enter(a.id, a.a, a.b);
        } else if a.kind == core::ACT_PTR_MOTION {
            zar::dd_pointer_motion(a.a, a.b, a.c as u32);
        } else if a.kind == core::ACT_PTR_BUTTON {
            zar::dd_pointer_button(a.a as u32, a.b != 0, a.c as u32);
        } else if a.kind == core::ACT_PTR_AXIS {
            zar::dd_pointer_axis(a.a, a.b / 10.0, a.c as u32);
        } else if a.kind == core::ACT_PTR_CLEAR {
            zar::dd_pointer_clear();
        }
    }
    st.action_count = 0;
}

fn main() {
    let argv = args();
    var startup_cmd: const u8[:] = "";
    var shot_path: const u8[:] = "";
    var quit_ms: u32 = 0;

    var i: i32 = 1;
    while i < argv.len as i32 {
        if argv[i] == "-V" || argv[i] == "--version" {
            print(VERSION);
            exit(0);
        } else if argv[i] == "-h" || argv[i] == "--help" {
            print("usage: ddesktop [-s <cmd>] [--screenshot <path.png>] [--quit-ms] [--version]");
            exit(0);
        } else if argv[i] == "-s" && i + 1 < argv.len as i32 {
            startup_cmd = argv[i + 1];
            i = i + 1;
        } else if argv[i] == "--screenshot" && i + 1 < argv.len as i32 {
            shot_path = argv[i + 1];
            i = i + 1;
        } else if argv[i] == "--quit-ms" {
            quit_ms = 1200;
        }
        i = i + 1;
    }

    if !zar::dd_init() {
        print("ddesktop: failed to initialize Wayland backend");
        exit(1);
    }

    var st = default<core::CoreState>();
    core::core_init(st);
    let start_ms = zar::dd_now_ms();
    var shot_taken = false;

    if startup_cmd.len > 0 { zar::dd_spawn(startup_cmd); }

    var evs  = default<zar::Ev[256]>();
    var cmds = default<zar::Cmd[1024]>();

    while st.running {
        // Sleep indefinitely (-1) when idle; only wake periodically for scripted screenshot/quit.
        let timeout: i32 = if (shot_path.len > 0 && !shot_taken) || quit_ms > 0 { 50 } else { -1 };
        zar::dd_wait(timeout);

        let now = zar::dd_now_ms();
        if shot_path.len > 0 && !shot_taken && (now - start_ms) >= 900 {
            shot_taken = true;
            zar::dd_screenshot(shot_path);
            core::damage_all(st);
        }
        if quit_ms > 0 && (now - start_ms) >= quit_ms {
            st.running = false;
        }

        let n = zar::dd_drain(evs);
        for k: i32 in 0..n {
            let ev = evs[k];
            if ev.kind == zar::EV_OUTPUT_FRAME {
                let oi = core::find_out_idx(st, ev.id);
                if oi >= 0 && st.outs[oi].damaged {
                    let cn = core::build_cmds(st, oi, cmds);
                    zar::dd_frame(ev.id, cmds[0..cn]);
                    st.outs[oi].damaged = false;
                }
            } else {
                core::handle_ev(st, ev);
            }
        }
        run_actions(st);

        // Request a vblank only for outputs whose scene actually changed.
        for oi: i32 in 0..core::MAX_OUTS {
            if st.outs[oi].active && st.outs[oi].damaged {
                zar::dd_damage_output(st.outs[oi].id);
            }
        }
    }

    zar::dd_shutdown();
}
