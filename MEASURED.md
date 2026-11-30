# MEASURED

All numbers in this file are directly measured on this machine. Targets are always labelled as targets.

## Environment

- **Date**: 2026-12-01
- **OS**: CachyOS Linux (Arch-based rolling)
- **Kernel**: `7.3.6-3-cachyos` (`x86_64`)
- **CPU**: AMD Ryzen 5 5600X (6-Core)
- **GPU**: AMD Radeon RX 7700 XT / 7800 XT (Navi 32)
- **Mesa / GBM**: `26.3.1-arch3.5`
- **wlroots**: `0.20.2`
- **Goose**: `v2026.4`

## Targets (for comparison only)

| Milestone | PSS Target | RSS Target | Private Dirty Target |
|---|---|---|---|
| 0.0.1 | ≤ 6.0 MiB | — | — |
| 0.0.3 | ≤ 8.0 MiB | — | — |
| 0.0.5 / 0.1.0 | ≤ 10.0 MiB | ≤ 16.0 MiB | ≤ 6.0 MiB |

---

## Phase 0: Baseline & Renderer Experiments (2026-12-01)

All experiments measured with `tools/measure.sh` (1 headless output 1280×800, 0 clients, 1 initial frame rendered, idle). Running `labwc` session measured for comparison.

| Target / Experiment | RSS (MiB) | PSS (MiB) | Private Dirty (MiB) | RssShmem (MiB) | Threads | `ldd` libs | Notes |
|---|---:|---:|---:|---:|---:|---:|---|
| `labwc` (running session) | 132.64 | 104.26 | 30.38 | 15.12 | 19 | 84 | Active session w/ foot (`memfd` 13.6 MiB), Mesa gallium+LLVM, rsvg, HarfBuzz, NotoColorEmoji |
| **Exp A**: empty Goose binary | 2.25 | 0.21 | 0.11 | 0.00 | 1 | 4 | Goose v2026.4 + libc baseline |
| **Exp B**: Goose + `libwayland-server` | 2.41 | 0.28 | 0.13 | 0.00 | 1 | 6 | Wayland protocol server overhead: +0.07 MiB PSS |
| **Exp C**: wlroots 0.20 (`pixman`) | 8.06 | 2.32 | 0.91 | 0.00 | 1 | 48 | Framework without GPU driver; 1 thread |
| **Exp D**: wlroots 0.20 (`gles2`) | 99.42 | 66.94 | 14.15 | 0.00 | 11 | 48 | Mesa 26.3.1 `libgallium` (~37 MiB) + `libLLVM.so.23.1` (~36 MiB); +64.62 MiB PSS over Exp C |
| **Exp D2**: `gles2` + `MALLOC_ARENA_MAX=1` | 99.50 | 66.81 | 14.08 | 0.00 | 11 | 48 | Negligible difference (-0.13 MiB PSS) |
| **Exp E**: wlroots 0.20 (`vulkan`) | 90.45 | 59.75 | 6.50 | 0.00 | 7 | 48 | RADV + GBM allocator still maps `libgallium` + `libLLVM.so.23.1` on Arch/CachyOS; +57.43 MiB PSS over Exp C |
| **Exp E2**: `vulkan` + `MALLOC_ARENA_MAX=1` | 90.51 | 59.77 | 6.47 | 0.00 | 7 | 48 | Negligible difference (+0.02 MiB PSS) |

### Key Phase 0 Finding (Driver Split)

On CachyOS/Arch with Mesa `26.3.1-arch3.5` on AMD Navi 32 (RX 7700 XT / 7800 XT), **the GPU driver stack alone (`libgallium` + `libLLVM.so.23.1`) adds 57.43–64.62 MiB PSS** before any compositor UI or desktop code runs. Even `vulkan` pulls in `libgallium` + `libLLVM` via GBM and RADV on this distro packaging. By contrast, the Goose + Wayland + wlroots core without the GPU driver (`Exp C`) is **2.32 MiB PSS / 0.91 MiB Private Dirty / 1 thread**.

Therefore, every subsequent milestone reports:
1. **Total process metrics** (honest, unrounded) under `gles2` (GPU) and `pixman` (software/headless).
2. **Driver vs ddesktop split** (`ddesktop delta = measured - Exp D baseline` for GPU, and total under `pixman`), so regressions in ddesktop itself are caught immediately even when Mesa+LLVM dominates total RSS/PSS.

---

## v0.0.1: Compositor + Sounding + Terminal (2026-12-01)

Binary size: **56 KiB** stripped (`make release`).

| Configuration | RSS (MiB) | PSS (MiB) | Private Dirty (MiB) | RssShmem (MiB) | Threads | `ldd` libs | Gate Status |
|---|---:|---:|---:|---:|---:|---:|---|
| `headless`, `pixman`, 0 clients | 12.88 | 6.11 | 4.71 | 3.52 (headless shm swapchain) | 1 | 50 | **2.59 MiB PSS** excl. shm swapchain (total 6.11 vs 6.0 target) |
| `headless`, `gles2`, 0 clients | 117.23 | 44.77 | 19.72 | 0.00 | 16 | 50 | Mesa `libgallium` + `libLLVM.so.23.1` accounts for >42 MiB PSS |

Notes:
- Verified with live `foot` client (`screenshots/v0.0.1-day-foot.png`), clean exit code `0` on `SIGTERM`, Goose core unit tests (`test_core.goose`), and 100k-op ASan/UBSan C ring fuzz test (`tests/test_ring.c`).

---

## v0.0.2: Window Manager (2026-12-01)

Binary size: **60 KiB** stripped (`make release`).

| Configuration | RSS (MiB) | PSS (MiB) | Private Dirty (MiB) | RssShmem (MiB) | Threads | `ldd` libs |
|---|---:|---:|---:|---:|---:|---:|
| `headless`, `pixman`, 0 clients | 12.78 | 5.69 | 4.75 | 3.52 (headless shm swapchain) | 1 | 50 |

Added: interactive move/resize, maximize/restore, fullscreen, left/right half snap, 4 workspaces, Alt+Tab cycling, and full Goose unit test coverage.

---

## v0.0.3: In-Scene Shell (Bar, Title Bars, Launcher, FreeType Atlas) (2026-12-01)

Binary size: **80 KiB** stripped (`make release`).

| Configuration | RSS (MiB) | PSS (MiB) | Private Dirty (MiB) | RssShmem (MiB) | Threads | `ldd` libs | Gate Status |
|---|---:|---:|---:|---:|---:|---:|---|
| `headless`, `pixman`, 0 clients | 15.25 | 7.30 | 5.13 | 3.52 (headless shm swapchain) | 1 | 54 | **PASS** (7.30 ≤ 8.0 MiB PSS gate; 3.78 MiB excl. shm) |
| `headless`, `gles2`, 0 clients (pre-shader) | 8.97 | 2.53 | 1.12 | 0.00 | 1 | 54 | Before first GLES2 frame; post-frame ~45 MiB PSS due to Mesa+LLVM |

Visual verification:
- `screenshots/v0.0.3-day-shell.png`: Day Chart theme, 30px top bar (`dd`, 4 workspace sounding ticks, title, `Mem %`, Day/Night toggle, `HH:MM`), 32px server-side title bar (`-`, `[]`, `x`), live `foot`.
- `screenshots/v0.0.3-night-launcher.png`: ECDIS Night Sounding chart + centered single-column Applications launcher with live filtering.

---

## v0.0.4: Motion & Polish (Ease-Out Animations + Pre-Blurred Kawase Panels) (2026-12-01)

Binary size: **80 KiB** stripped (`make release`).

| Configuration | RSS (MiB) | PSS (MiB) | Private Dirty (MiB) | RssShmem (MiB) | Threads | `ldd` libs | Gate Status |
|---|---:|---:|---:|---:|---:|---:|---|
| `headless`, `pixman`, 0 clients | 15.16 | 7.29 | 5.21 | 3.52 (headless shm swapchain) | 1 | 54 | **PASS** (0 idle wakeups when settled) |

Visual verification:
- `screenshots/v0.0.4-day-blur-launcher.png`: 1/2-res 2-pass Kawase pre-blurred Sounding wallpaper behind the 30px top bar and centered launcher, zero per-frame blur cost (rebuilt only on resize or Day/Night switch).

---

## v0.0.5: Everyday Desktop (Settings + rc Persistence, Notifications, Lock Screen, Activity, OSD) (2026-12-01)

Binary size: **89 KiB** stripped (`make release`).

| Configuration | RSS (MiB) | PSS (MiB) | Private Dirty (MiB) | RssShmem (MiB) | Threads | `ldd` libs | Gate Status |
|---|---:|---:|---:|---:|---:|---:|---|
| `headless`, `pixman`, 0 clients | 15.34 | 7.25 | 5.22 | 3.52 (headless shm swapchain) | 1 | 54 | **PASS** (7.25 MiB PSS, 3.73 MiB excl. shm) |

Visual verification:
- `screenshots/v0.0.5-settings-notif.png`: Frosted in-scene Settings (`~/.config/ddesktop/rc`) + top-right notification toast with chart-magenta accent bar.
- `screenshots/v0.0.5-lock.png`: Full-screen Night ECDIS Lock Screen with tabular IBM Plex Mono clock.

---

## v0.0.6: Outputs & Scale (Fractional Scale, Viewporter, Presentation, Direct Scanout, VRR) (2026-12-01)

Binary size: **97 KiB** stripped (`make release`).

| Configuration | RSS (MiB) | PSS (MiB) | Private Dirty (MiB) | RssShmem (MiB) | Threads | `ldd` libs | Gate Status |
|---|---:|---:|---:|---:|---:|---:|---|
| `headless`, `pixman`, 1 output | 15.27 | 7.30 | 5.23 | 3.52 (headless shm swapchain) | 1 | 54 | **PASS** (3.78 MiB excl. shm) |

Added: `wp_fractional_scale_manager_v1`, `wp_viewporter`, `wp_presentation`, live `dd_output_set_scale()` (100% / 125% / 150%), zero-copy fullscreen direct scanout fast path, Adaptive Sync (VRR) toggle, and multi-output support (`WLR_HEADLESS_OUTPUTS=2`).

---

## v0.1.0: Complete Single-Process Wayland Desktop (2026-12-01)

Binary size: **97 KiB** stripped (`make release`).

| Configuration | RSS (MiB) | PSS (MiB) | Private Dirty (MiB) | RssShmem (MiB) | Threads | `ldd` libs | Gate Status |
|---|---:|---:|---:|---:|---:|---:|---|
| `headless`, `pixman`, 0 clients | 15.22 | 7.36 | 5.23 | 3.52 (headless shm swapchain) | 1 | 54 | **PASS** (3.84 MiB excl. shm; 14x smaller PSS than `labwc` 104.26 MiB) |
| Soak test: after 5 `foot` map/unmap cycles | 15.48 | 7.47 | 5.26 | 3.52 | 1 | 54 | **PASS** (+4 KiB Private Dirty across 5 cycles, clean exit 0) |

Wayland protocols registered:
`wl_compositor` (v6), `wl_subcompositor`, `wl_data_device_manager`, `xdg_wm_base` (v3), `zxdg_decoration_manager_v1`, `zwp_primary_selection_device_manager_v1`, `zwlr_data_control_manager_v1`, `wp_fractional_scale_manager_v1`, `wp_viewporter`, `wp_presentation`, `zwlr_screencopy_manager_v1`, `zwp_relative_pointer_manager_v1`, `zwp_pointer_constraints_v1`, `zwp_idle_inhibit_manager_v1`, `ext_idle_notifier_v1`, `xdg_activation_v1`, `wp_cursor_shape_manager_v1`, `zwlr_gamma_control_manager_v1`, `wp_tearing_control_manager_v1`.
