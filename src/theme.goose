namespace theme;

// Chart theme tokens (DESIGN.md OKLCH -> sRGB RGBA8888)
struct ChartTheme {
    night: bool,
    bg: u32,
    surface: u32,
    fg: u32,
    muted: u32,
    border: u32,
    w1: u32,
    w2: u32,
    iso: u32,
    land: u32,
    accent: u32,
    accent_fg: u32,
    focus: u32,
    water: u32,
    bar_tint: u32,
    ok: u32,
    warn: u32,
    err: u32,
}

fn chart_day() -> ChartTheme {
    return ChartTheme {
        night: false,
        bg:        0xF7FAFBFF, // oklch(.985 .004 230)
        surface:   0xFDFEFEFF, // oklch(.998 .002 230)
        fg:        0x1B2230FF, // oklch(.24  .025 245)
        muted:     0x525D6DFF, // oklch(.47  .025 240)
        border:    0xC4CDD7FF, // oklch(.83  .02  235)
        w1:        0xCBE2ECFF, // oklch(.895 .04  230)
        w2:        0xE3EFF4FF, // oklch(.945 .022 230)
        iso:       0x86B0C2FF, // oklch(.72  .06  232)
        land:      0xF0E5BEFF, // oklch(.915 .075 95)
        accent:    0xB62B5CFF, // oklch(.52  .19  355) magenta caution only
        accent_fg: 0xFCFCFCFF,
        focus:     0x3B73A8FF, // oklch(.52  .13  235)
        water:     0x3B6488FF, // oklch(.47  .1   240)
        bar_tint:  0xF7FAFBD8, // translucent chart white over blur
        ok:        0x3F8A5BFF,
        warn:      0xC28B2EFF,
        err:       0xC23D36FF,
    };
}

fn chart_night() -> ChartTheme {
    return ChartTheme {
        night: true,
        bg:        0x0C131CFF, // oklch(.165 .02  240)
        surface:   0x141E2BFF, // oklch(.205 .022 240)
        fg:        0xDCE4ECFF, // oklch(.91  .012 235)
        muted:     0x95A4B4FF, // oklch(.71  .02  235)
        border:    0x334152FF, // oklch(.34  .025 240)
        w1:        0x182A3AFF, // oklch(.255 .04  235)
        w2:        0x111C28FF, // oklch(.205 .03  235)
        iso:       0x39576DFF, // oklch(.42  .05  235)
        land:      0x322D20FF, // oklch(.29  .035 95)
        accent:    0xE07A9EFF, // oklch(.74  .13  355)
        accent_fg: 0xFCFCFCFF,
        focus:     0x8EB8DCFF, // oklch(.76  .1   235)
        water:     0x8BB2CCFF, // oklch(.75  .08  235)
        bar_tint:  0x141E2BD8, // translucent ECDIS night over blur
        ok:        0x52A872FF,
        warn:      0xD9A244FF,
        err:       0xDF5C56FF,
    };
}

fn get_theme(night: bool) -> ChartTheme {
    if night { return chart_night(); }
    return chart_day();
}
