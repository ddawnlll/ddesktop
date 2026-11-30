// archiver.goose - Built-in WinRAR-style Chart Archiver (Super+A).
// Backed by system bsdtar (zip, tar.gz, tar.xz, tar.zst, 7z, rar, iso) with zero extra libs.
namespace archiver;

let MAX_LIST: i32 = 16384;

struct ArcState {
    open: bool,
    path: u8[128],
    path_len: i32,
    listing: u8[16384],
    list_len: i32,
    sel: i32,
    scroll: i32,
    status: i32, // 0=ready, 1=extracted ok, 2=integrity ok, 3=created ok, -1=error
}

fn set_path(a: ArcState&, s: const u8[:]) {
    var n = s.len as i32;
    if n > 127 { n = 127; }
    for i: i32 in 0..n { a.path[i] = s[i]; }
    a.path_len = n;
}

fn line_count(a: ArcState&) -> i32 {
    if a.list_len <= 0 { return 0; }
    var c: i32 = 0;
    for i: i32 in 0..a.list_len {
        if a.listing[i] == 10 { c = c + 1; }
    }
    if a.listing[a.list_len - 1] != 10 { c = c + 1; }
    return c;
}

fn move_sel(a: ArcState&, delta: i32) {
    let total = line_count(a);
    if total <= 0 { a.sel = 0; return; }
    var ns = a.sel + delta;
    if ns < 0 { ns = 0; }
    if ns >= total { ns = total - 1; }
    a.sel = ns;
    if a.sel < a.scroll { a.scroll = a.sel; }
    if a.sel >= a.scroll + 16 { a.scroll = a.sel - 15; }
}
