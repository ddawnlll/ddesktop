// ddesktop.goose - Main entry point and single-poll event loop.
import os;
import src.zar;
import src.core;
import src.shell;
import src.editor;
import src.archiver;

let VERSION = "0.4.0";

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
        } else if a.kind == core::ACT_FETCH_TITLE {
            let idx = core::find_win_idx(st, a.id);
            if idx >= 0 {
                let n = zar::dd_title(a.id, st.wins[idx].title);
                st.wins[idx].title_len = n as u8;
            }
        } else if a.kind == core::ACT_SPAWN_APP {
            zar::dd_spawn(core::app_cmd(a.a));
        } else if a.kind == core::ACT_SAVE_CFG {
            zar::dd_cfg_save(a.a);
        } else if a.kind == core::ACT_SET_SCALE {
            zar::dd_output_set_scale(a.id, a.a);
        } else if a.kind == core::ACT_EDIT_LOAD {
            let n = zar::dd_file_read(st.ed.path[0..st.ed.path_len], st.ed.buf);
            if n >= 0 {
                st.ed.len = n;
                st.ed.cursor = 0;
                st.ed.scroll = 0;
                st.ed.dirty = false;
            }
        } else if a.kind == core::ACT_EDIT_SAVE {
            zar::dd_file_write(st.ed.path[0..st.ed.path_len], st.ed.buf[0..st.ed.len]);
        } else if a.kind == core::ACT_ARC_LIST {
            let n = zar::dd_arc_list(st.arc.path[0..st.arc.path_len], st.arc.listing);
            if n >= 0 { st.arc.list_len = n; st.arc.status = 0; } else { st.arc.status = -1; }
        } else if a.kind == core::ACT_ARC_EXTRACT {
            let rc = zar::dd_arc_extract(st.arc.path[0..st.arc.path_len], ".");
            st.arc.status = if rc == 0 { 1 } else { -1 };
        } else if a.kind == core::ACT_ARC_TEST {
            let rc = zar::dd_arc_test(st.arc.path[0..st.arc.path_len]);
            st.arc.status = if rc == 0 { 2 } else { -1 };
        } else if a.kind == core::ACT_ARC_CREATE {
            let rc = zar::dd_arc_create("ddesktop-backup.tar.zst", "README.md");
            st.arc.status = if rc == 0 { 3 } else { -1 };
        }
    }
    st.action_count = 0;
}

fn main() {
    let argv = args();
    var startup_cmd: const u8[:] = "";
    var shot_path: const u8[:] = "";
    var quit_ms: u32 = 0;
    var start_night = false;
    var night_override = false;
    var start_launcher = false;
    var start_settings = false;
    var start_lock = false;
    var start_activity = false;
    var start_notif = false;
    var start_editor_path: const u8[:] = "";
    var start_arc_path: const u8[:] = "";

    var i: i32 = 1;
    while i < argv.len as i32 {
        if argv[i] == "-V" || argv[i] == "--version" {
            print(VERSION);
            exit(0);
        } else if argv[i] == "-h" || argv[i] == "--help" {
            print("usage: ddesktop [-s <cmd>] [--night] [--launcher] [--screenshot <path.png>] [--quit-ms] [--version]");
            exit(0);
        } else if argv[i] == "-s" && i + 1 < argv.len as i32 {
            startup_cmd = argv[i + 1];
            i = i + 1;
        } else if argv[i] == "--screenshot" && i + 1 < argv.len as i32 {
            shot_path = argv[i + 1];
            i = i + 1;
        } else if argv[i] == "--quit-ms" {
            quit_ms = 1200;
        } else if argv[i] == "--night" {
            start_night = true;
            night_override = true;
        } else if argv[i] == "--launcher" {
            start_launcher = true;
        } else if argv[i] == "--settings" {
            start_settings = true;
        } else if argv[i] == "--lock" {
            start_lock = true;
        } else if argv[i] == "--activity" {
            start_activity = true;
        } else if argv[i] == "--demo-notif" {
            start_notif = true;
        } else if argv[i] == "--editor" && i + 1 < argv.len as i32 {
            start_editor_path = argv[i + 1];
            i = i + 1;
        } else if argv[i] == "--archive" && i + 1 < argv.len as i32 {
            start_arc_path = argv[i + 1];
            i = i + 1;
        }
        i = i + 1;
    }

    if !zar::dd_init() {
        print("ddesktop: failed to initialize Wayland backend");
        exit(1);
    }

    var st = default<core::CoreState>();
    core::core_init(st);
    core::apply_cfg(st, zar::dd_cfg_load());
    if night_override { st.night = start_night; }
    st.launcher_open = start_launcher;
    st.settings_open = start_settings;
    st.locked = start_lock;
    st.activity_open = start_activity;
    st.notif_active = start_notif;
    st.clock_hm = zar::dd_clock_hm();
    st.mem_pct  = zar::dd_mem_pct();
    st.self_rss_kib = zar::dd_proc_rss_kib();
    st.app_count_dyn = zar::dd_apps_count();
    if start_editor_path.len > 0 {
        st.ed.open = true;
        editor::set_path(st.ed, start_editor_path);
        let n = zar::dd_file_read(st.ed.path[0..st.ed.path_len], st.ed.buf);
        if n >= 0 { st.ed.len = n; }
    }
    if start_arc_path.len > 0 {
        st.arc.open = true;
        archiver::set_path(st.arc, start_arc_path);
        let n = zar::dd_arc_list(st.arc.path[0..st.arc.path_len], st.arc.listing);
        if n >= 0 { st.arc.list_len = n; }
    }
    let start_ms = zar::dd_now_ms();
    var shot_taken = false;

    if startup_cmd.len > 0 { zar::dd_spawn(startup_cmd); }

    var evs  = default<zar::Ev[256]>();
    var cmds = default<zar::Cmd[1024]>();

    while st.running {
        // Tick at 60Hz only while an animation is active; otherwise sleep until the next minute.
        let animating = core::any_anim_active(st);
        let timeout: i32 = if animating {
            16
        } else if (shot_path.len > 0 && !shot_taken) || quit_ms > 0 {
            50
        } else {
            zar::dd_ms_to_next_min()
        };
        zar::dd_wait(timeout);

        let now = zar::dd_now_ms();
        st.now_ms = now;
        if core::any_anim_active(st) { core::damage_all(st); }

        let cur_hm = zar::dd_clock_hm();
        if cur_hm != st.clock_hm {
            st.clock_hm = cur_hm;
            st.mem_pct  = zar::dd_mem_pct();
            st.self_rss_kib = zar::dd_proc_rss_kib();
            core::damage_all(st);
        }
        if st.notif_active && st.notif_expire_ms > 0 && now >= st.notif_expire_ms {
            st.notif_active = false;
            core::damage_all(st);
        }
        if st.osd_expire_ms > 0 && now >= st.osd_expire_ms {
            st.osd_expire_ms = 0;
            core::damage_all(st);
        }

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
                    zar::dd_text_reset();
                    let cn = shell::build_scene(st, oi, cmds);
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
