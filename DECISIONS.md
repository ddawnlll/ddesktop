# DECISIONS

Design and implementation decisions made during the ddesktop 0.1.0 build.

- **2026-12-01 | Goose v2026.4 preinstalled**: Using existing `/home/cutie/.local/bin/goose` (v2026.4) with system GCC (`goose build`); `sudo` requires an interactive password so we work entirely in userspace with already-installed wlroots 0.20.2, Mesa 26.3.1, FreeType 2, D-Bus, libpng, Xwayland.
- **2026-12-01 | Public repo & website**: Hosting website and docs directly in `site/` and `docs/` of `ddawnlll/ddesktop` so GitHub Pages and releases always stay in sync with every tagged version.
- **2026-12-01 | Renderer choice (GLES2 primary + Pixman fallback)**: Phase 0 showed Arch/CachyOS Mesa 26.3.1 pulls `libgallium` + `libLLVM.so.23.1` into both `gles2` (66.94 MiB PSS) and `vulkan` (59.75 MiB PSS). Choosing **GLES2** as the primary GPU renderer because `wlr_gles2_renderer` exposes direct EGL/GL texture interop for all 6 custom shaders (`quad`, `rect`, `shadow`, `glyph`, `blur`, `sounding`) with zero SPIR-V/pipeline boilerplate, while also supporting `WLR_RENDERER=pixman` (2.32 MiB PSS baseline) for headless testing and low-RAM environments.
- **2026-12-01 | System wlroots-0.20 shared library**: Using installed `wlroots-0.20` (0.20.2) with `WLR_USE_UNSTABLE` and our own custom GLES2 scene renderer (no `wlr_scene`, no `layer-shell`, no XCursor manager, no Cairo/Pango/GLib/libxml2/Fontconfig/librsvg in ddesktop).
