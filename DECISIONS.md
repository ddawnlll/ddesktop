# DECISIONS

Design and implementation decisions made during the ddesktop 0.1.0 build.

- **2026-12-01 | Goose v2026.4 preinstalled**: Using existing `/home/cutie/.local/bin/goose` (v2026.4) with system GCC (`goose build`); `sudo` requires an interactive password so we work entirely in userspace with already-installed wlroots 0.20.2, Mesa 26.3.1, FreeType 2, D-Bus, libpng, Xwayland.
- **2026-12-01 | Public repo & website**: Hosting website and docs directly in `site/` and `docs/` of `ddawnlll/ddesktop` so GitHub Pages and releases always stay in sync with every tagged version.
