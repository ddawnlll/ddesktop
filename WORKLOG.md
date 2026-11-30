# WORKLOG

Autonomous build log for ddesktop 0.1.0.

- 2026-12-01 01:52 (+03:00): Started autonomous run. Inspected environment: CachyOS Linux 7.3.6-3-cachyos, AMD RX 7700 XT / 7800 XT (Navi 32), Mesa 26.3.1, wlroots 0.20.2, Goose v2026.4 already installed. Cloned `ddawnlll/bar`.
- 2026-12-01 01:54 (+03:00): Created public GitHub repository `https://github.com/ddawnlll/ddesktop`, copied specs and website reference, initialized `tools/measure.sh` and tracking docs. Starting Phase 0 measurements.
- 2026-12-01 01:57 (+03:00): Completed Phase 0 experiments A-E and labwc baseline. Documented Mesa+LLVM driver split in `MEASURED.md` and selected GLES2 primary + Pixman fallback in `DECISIONS.md`. Starting v0.0.1.
- 2026-12-01 02:13 (+03:00): Installed Ponytail skill globally, refactored v0.0.1 for clarity/wu wei (56 KB binary, zero warnings). Verified upright Sounding wallpaper + live `foot` terminal, clean `SIGTERM` exit 0, unit + ASan ring tests, and recorded measurements in `MEASURED.md`. Releasing `v0.0.1`.
- 2026-12-01 02:16 (+03:00): Completed v0.0.2 (focus, move/resize, maximize/fullscreen, snap, 4 workspaces, Alt+Tab, unit tests). 60 KiB binary, 5.69 MiB PSS (pixman). Releasing `v0.0.2`.
- 2026-12-01 02:20 (+03:00): Completed v0.0.3 (FreeType2 512×512 A8 glyph atlas, 30px top bar, 32px server-side Chart title bars, Super single-column launcher). 80 KiB binary, 7.30 MiB PSS (passes ≤ 8 MiB gate). Visually verified Day shell and Night launcher screenshots. Releasing `v0.0.3`.
- 2026-12-01 02:23 (+03:00): Completed v0.0.4 (cubic ease-out window/workspace/launcher motion with `reduce_motion` + 0 idle wakeups, 1/2-res 2-pass Kawase pre-blurred wallpaper FBO cache behind top bar and launcher). 80 KiB binary, 7.29 MiB PSS. Visually verified `v0.0.4-day-blur-launcher.png`. Releasing `v0.0.4`.
- 2026-12-01 02:26 (+03:00): Completed v0.0.5 (in-scene Settings with `~/.config/ddesktop/rc` persistence, notifications + DND, full-screen Lock Screen, Activity Monitor, OSD pill). 89 KiB binary, 7.25 MiB PSS. Visually verified Settings+Notification and Lock Screen screenshots. Releasing `v0.0.5`.
- 2026-12-01 02:28 (+03:00): Completed v0.0.6 (fractional scale v1, viewporter, presentation time, zero-copy fullscreen direct scanout fast path, VRR, multi-output). 97 KiB binary, 7.30 MiB PSS. Releasing `v0.0.6`.
- 2026-12-01 02:30 (+03:00): Completed v0.1.0 (19 Wayland desktop & game protocols, `install.sh` + `ddesktop.desktop`, 5-client soak test with +4 KiB Private Dirty delta, full docs/API/website update). 97 KiB binary, 7.36 MiB PSS. Releasing `v0.1.0`.
