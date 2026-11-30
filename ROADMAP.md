# ddesktop Roadmap to 1.0.0 Stable

Philosophy: **Ponytail & *wu wei*** — build the smallest, cleanest, rock-solid implementation that genuinely works as a daily-driver Wayland desktop. Zero external GUI toolkits, zero daemon sprawl, zero over-engineering, zero compiler warnings.

## Milestones

| Version | Focus | Key Deliverables | Gate |
|---|---|---|---|
| **v0.2.0** | Real Desktop Launcher & WM Polish | Real `.desktop` scanner (`/usr/share/applications` + `~/.local/share/applications`), window minimize/restore + taskbar window pills in top bar, focus-follows-mouse option, keyboard repeat | All unit tests + real `.desktop` scan verified |
| **v0.3.0** | Built-in Chart Code Editor (`Super+E`) | In-scene mono code editor with line numbers, syntax-tinted comments/keywords, cursor navigation, editing, scroll, open/save files (`Ctrl+S`), dirty indicator — zero external toolkit | Edit + save round-trip test + GLES2 screenshot |
| **v0.4.0** | Built-in WinRAR-style Archiver (`Super+A`) | In-scene archive browser powered by `bsdtar` (`.zip`, `.tar.gz`, `.tar.xz`, `.tar.zst`, `.7z`, `.rar`): directory/entry list with sizes, Extract Here (`E`), Create Archive (`C`), Integrity Test (`T`) | Real `.zip` & `.tar.zst` create/list/extract/test round-trip + GLES2 screenshot |
| **v0.5.0** | Full Tabbed Settings & Production Hardening | Multi-tab Settings (`Appearance`, `Display`, `Behavior`, `Keys`, `System`), keyboard repeat rate, VRR toggle, focus-follows-mouse, persistent `~/.config/ddesktop/rc`, audit & fix any edge cases | Config round-trip + Settings screenshot |
| **v0.6.0** | Battle-Testing & Experiments | Intensive stress/soak suite (sustained multi-window churn, rapid workspace/focus/minimize cycling, editor buffer fuzz, archiver fuzz, ASan/UBSan on all C modules, memory/CPU/wakeup experiments) | 0 crashes, 0 ASan/UBSan errors, flat Private Dirty memory |
| **v1.0.0** | Production Stable Release, Visual README & GitHub Pages | Human-readable Chart-designed `README.md` with comparison charts & screenshots, full GitHub Pages site (`site/` deployed live with every screenshot), complete docs/API, signed-off `v1.0.0` release | Live GitHub Pages URL + clean `v1.0.0` release |
