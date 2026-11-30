# ddesktop

A single-process, single-thread Wayland desktop where the compositor, window manager, bar, launcher, settings, notifications, and lock screen draw in one scene.

- **Core**: [Goose](https://github.com/aardappel/goose) (flat fixed-capacity tables, zero heap per frame, pure unit-testable state machine)
- **Thin C layer ("zar")**: `wlroots 0.20` (DRM/KMS, libinput, xdg-shell, protocols) + custom GLES2 shaders (with `WLR_RENDERER=pixman` fallback)
- **Visual language**: Chart theme (`docs/DESIGN.md`) and procedural *Sounding* nautical-chart wallpaper

## Build, Install & Test

```sh
make release   # builds stripped ./ddesktop binary (97 KiB)
make test      # runs Goose core unit tests + ASan/UBSan 100k-op C ring fuzz test
./install.sh   # installs binary + ddesktop.desktop to ~/.local (or PREFIX=/usr/local)
```

## Measured Footprint (v0.1.0)

- **Binary**: **97 KiB** stripped (`make release`)
- **Memory**: **7.36 MiB PSS** (`headless`, `pixman`, 0 clients; **3.84 MiB** excl. headless shm swapchain; **14x** smaller PSS than `labwc` 104.26 MiB)
- **Threads**: **1** (single process, single `poll()`, 0 idle wakeups between minute ticks)
- **Soak test**: +4 KiB Private Dirty across 5 `foot` map/unmap cycles, clean exit `0` on `SIGTERM`
- **Wayland protocols**: 19 registered (`wl_compositor` v6, `xdg_wm_base` v3, `zxdg_decoration_manager_v1`, `wp_fractional_scale_manager_v1`, `wp_viewporter`, `wp_presentation`, `zwlr_screencopy_manager_v1`, `zwp_relative_pointer_manager_v1`, `zwp_pointer_constraints_v1`, `zwp_idle_inhibit_manager_v1`, `ext_idle_notifier_v1`, `zwp_primary_selection_device_manager_v1`, `zwlr_data_control_manager_v1`, `xdg_activation_v1`, `wp_cursor_shape_manager_v1`, `zwlr_gamma_control_manager_v1`, `wp_tearing_control_manager_v1`, `wl_subcompositor`, `wl_data_device_manager`)

## Run

```sh
# From a TTY (DRM/KMS + libinput):
./ddesktop

# Nested inside an existing Wayland session:
WLR_BACKENDS=wayland ./ddesktop -s foot

# Headless screenshot verification:
WLR_BACKENDS=headless WLR_RENDERER=gles2 ./ddesktop -s foot --screenshot out.png --quit-ms
```

## Keybindings (v0.1.0)

| Binding | Action |
|---|---|
| `Super + Space` / `Super + D` | Toggle in-scene application launcher |
| `Super + ,` | Toggle in-scene Settings (`~/.config/ddesktop/rc`) |
| `Super + L` | Lock screen in-scene (`Enter` to unlock) |
| `Super + N` | Toggle notification toast (respects Do Not Disturb) |
| `Super + Shift + M` | Toggle Activity Monitor (or click `Mem %` in bar) |
| `Super + Enter` | Launch `foot` terminal |
| `Super + Q` / `Alt + F4` | Close focused window |
| `Super + M` | Toggle maximize |
| `Super + F` / `F11` | Toggle fullscreen |
| `Super + Left` / `Right` | Snap window to left / right half |
| `Super + 1..4` | Switch workspace (1–4) |
| `Super + Shift + 1..4` | Move focused window to workspace |
| `Super + Left-drag` / `Right-drag` | Move / resize window |
| `Alt + Tab` | Cycle windows on current workspace |
| `Super + Escape` / `Super + Shift + Q` | Quit cleanly |

## Documentation

- `docs/design-tr.md` — Architecture, memory budget, and roadmap
- `docs/DESIGN.md` — Chart visual system (OKLCH tokens, typography, motion)
- `docs/API.md` — C/Goose ABI (`dd_ev_t`, `dd_cmd_t`, FFI functions)
- `MEASURED.md` — Measured RSS / PSS / Private Dirty at every milestone
- `DECISIONS.md` — Architecture and engineering decisions
- `site/index.html` — Project website and interactive desktop mock-up
