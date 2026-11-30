# DESIGN.md — ddesktop

Single source of truth for the ddesktop website and the desktop's own theme ("Chart").
If CSS or components disagree with this file, this file wins.

Changelog
- 0.2 (2026-12-01): de-slop pass. Same nautical-chart idea; tokens moved to OKLCH, 3 families, edge-only elevation, magenta limited to caution, transform-only motion, plain copy.
- 0.1 (2026-11-30): first version.

## 1. Discovery

| | |
|---|---|
| Artifact type | Portfolio / project site for open-source systems software, with an interactive product mock-up |
| Audience | Linux desktop users and developers who read RSS/PSS numbers and know what a compositor is |
| Positioning | A full desktop with blur and animations that stays under a memory budget by design |
| Primary action | Understand the design and its memory budget; follow the project |
| Adjectives | exact, calm, measured, plain, a little dry |
| Aesthetic essence | **survey chart print** |

## 2. Aesthetic and signature move

Direction: a printed nautical chart. Depth zones are flat tints, isobaths are hairlines, soundings are small
italic numbers, land is buff. Memory is treated as depth: ddesktop sits in shallow water, labwc's RSS goes deep.

**Signature move: the graduated neatline.** The hero mock-up is framed like a chart sheet, with an
alternating ink/paper scale on the top and left edges, labelled in logical pixels (0–1280, 0–800).
Two magenta pins on the scale track the focused window's `x` and `y`, the same values shown in the
128-byte `struct Win` hex dump under it. The decoration is a working measurement.

Supporting conventions taken from real charts:
- Title block (cartouche): centred, edition line, name, italic subtitle, double rule.
- Italic serif for anything "water": soundings, scale labels, notes.
- Magenta only for navigational caution: the driver budget (largest unknown), release gates, changed bytes.

## 3. Typography

| Role | Family | Notes |
|---|---|---|
| Titles, prose, water labels | Newsreader (opsz 6–72, 400–600, italic) | Upright for titles; italic only for "water" text |
| Labels, UI, the desktop | IBM Plex Sans 400/500/600 | Continuity with bar |
| Data, code, numbers | IBM Plex Mono 400/500 | tabular figures everywhere numbers align |

Scale: ratio 1.333 (perfect fourth), base 17px.

| Token | Size | Use |
|---|---|---|
| `--t-1` | 12.75px | captions, edition line |
| `--t0` | 17px | body |
| `--t1` | 22.7px | lead, h3, cartouche subtitle |
| `--t2` | 30.2px | reserved |
| `--t3` | 40.3px | h2 (short noun headings: Soundings, Construction, Rules, Motion, Course) |
| `--t4` | 53.7px | cartouche title only |

Rules: no full-sentence display headlines; letter-spacing no tighter than −0.015em; body measure ≤ 68ch.
The desktop UI itself uses Plex Sans 13px and Plex Mono for numbers (product spec, not the site scale).

## 4. Colour (OKLCH)

60 / 30 / 10: chart white and ink (60), water tints (30), magenta caution (10, used sparingly).
Hue band 250–320 avoided; blues sit at 230–245, magenta at 355.

| Role | Day | Night (ECDIS-style) |
|---|---|---|
| `bg` | `oklch(.985 .004 230)` | `oklch(.165 .02 240)` |
| `surface` | `oklch(.998 .002 230)` | `oklch(.205 .022 240)` |
| `fg` | `oklch(.24 .025 245)` | `oklch(.91 .012 235)` |
| `muted` | `oklch(.47 .025 240)` | `oklch(.71 .02 235)` |
| `border` | `oklch(.83 .02 235)` | `oklch(.34 .025 240)` |
| `w1` shallow water | `oklch(.895 .04 230)` | `oklch(.255 .04 235)` |
| `w2` mid water | `oklch(.945 .022 230)` | `oklch(.205 .03 235)` |
| `iso` isobath line | `oklch(.72 .06 232)` | `oklch(.42 .05 235)` |
| `land` | `oklch(.915 .075 95)` | `oklch(.29 .035 95)` |
| `accent` magenta | `oklch(.52 .19 355)` | `oklch(.74 .13 355)` |
| `accent-fg` | `oklch(.99 0 0)` | same |
| `focus` | `oklch(.52 .13 235)` | `oklch(.76 .1 235)` |
| `water` text | `oklch(.47 .1 240)` | `oklch(.75 .08 235)` |
| success / warning / error | not used on the site; desktop uses `oklch(.55 .12 150)` / `oklch(.70 .14 75)` / `oklch(.55 .19 25)` |

Night mode is designed, not inverted: near-black blue background, off-white text, elevation by lightness
(`bg` → `surface` → `w1`), accent lighter and less saturated.

Page tokens are `light-dark(day, night)`. The desktop mock-up maps the same base tokens to `--k-*`
so its own Day/Night setting is independent of the page theme.

## 5. Spacing, radius, elevation

- Spacing base 4px: 4, 8, 12, 16, 24, 32, 48, 64, 96. Tight inside groups, 96px between sections, headings get more space above than below.
- Radius: two values only. `3px` for windows, controls, code blocks; `999px` reserved (unused on the site).
- Elevation: **defined edge only**. 1px borders; the focused window and floating surfaces (launcher, toast) get an ink edge. No diffuse drop shadows anywhere.
- Layout: 12-column grid, 1280px max, 24px gutters. Brief-specific moves: centred cartouche over a full-width chart; soundings figure at 6 of 12 columns; course drawn as a ruled log with a course line.

## 6. Craft layer

Components and states
- Buttons: default, hover (edge darkens), active (`w2` fill), focus (2px `focus` outline, offset 2), primary = ink fill. One primary per view ("Play").
- Segmented controls: selected = ink fill; hover = `w2`.
- Launcher: visible label ("Applications"), arrow keys, Enter, Escape, empty state "No matching application".
- Window buttons: 28px targets; close hover = accent.
- Tables: text left, numbers right in Plex Mono with tabular figures, 1px separators.

Motion (transform and opacity only)
| Event | Duration | Easing |
|---|---|---|
| Window open | 160ms | `cubic-bezier(.22,.8,.3,1)` from translateY 6px, scale .97, opacity 0 |
| Window close | 120ms | `cubic-bezier(.5,0,.75,.2)` to scale .98, opacity 0 |
| Maximize | 180ms | FLIP: geometry changes once, transform animates |
| Workspace switch | 220ms | critically damped spring sampled into CSS `linear()` |
| Launcher | 140ms | scale .98 → 1 from the `dd` button |
| Soundings reveal | 900ms, once | ease-out cubic, canvas fill |
Reduced motion: all of the above become 120ms opacity fades. No looping or decorative motion.
"Tide" (moving wallpaper) is off by default and labelled with its cost.

Icons: one set, 14px grid, 1.25 stroke, round caps (tray, window buttons). No emoji.
Imagery: none. The product mock-up and the procedural chart are the only visuals.

Accessibility
- Focus visible on every control; mock-up is focusable and arrow keys move the focused window (non-drag alternative).
- Colour is never the only signal: gates have a diamond and text, changed bytes are also legible as values, legend lists sizes.
- Targets ≥ 24px (window buttons 28px, page buttons 40–44px). Body 17px, line-height 1.6.

## 7. Slop audit (0.2)

Checklist from `frontend-design-deslop/references/slop-checklist.md`, items that fired in 0.1 and what changed:

| # | Item | 0.1 | 0.2 |
|---|---|---|---|
| 10 | Distinct display/body faces, 2–3 families | 4 families | 3 families |
| 15–16 | Full-sentence display headlines | fired | short noun headings, finding moved to lead |
| 31 | Hairline border + diffuse shadow | windows, frame | edge only |
| 33 | Decorative glass | bar and launcher | blur only where it is the product setting |
| 41 | Animate width/height/top/left | maximize | FLIP with transform |
| 43–45 | Perpetual decorative motion | packet loop, headline squeeze | removed |
| 5 / 60-30-10 | Accent overuse | magenta on every control | magenta for caution only |
| 83 | Em-dashes, aphorisms in copy | fired | rewritten plainly |
| — | Scattered hex / px | many | tokens only (OKLCH) |

Remaining open items
- Fonts were not visible in the offline render used for review; check Newsreader/Plex rendering in a real browser.
- Score: 8/10. Deductions: no live font check yet; the course list is dense on phones.

Record: artifact type = project site; positioning = full desktop under a budget; adjectives = exact, calm, measured, plain, dry;
aesthetic = survey chart print; type = Newsreader + IBM Plex Sans + IBM Plex Mono, 1.333 on 17px;
palette = chart white / water tints / ink / magenta caution; signature move = graduated neatline that tracks the focused window.
