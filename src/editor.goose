// editor.goose - Built-in small Chart Code Editor (Super+E).
// Pure Goose buffer & cursor engine: zero heap, 100% unit-testable.
namespace editor;

let MAX_BUF: i32 = 32768;

struct EditorState {
    open: bool,
    dirty: bool,
    buf: u8[32768],
    len: i32,
    cursor: i32,
    scroll: i32,
    path: u8[128],
    path_len: i32,
    saved_ms: u32,
}

fn set_path(ed: EditorState&, s: const u8[:]) {
    var n = s.len as i32;
    if n > 127 { n = 127; }
    for i: i32 in 0..n { ed.path[i] = s[i]; }
    ed.path_len = n;
}

fn load_bytes(ed: EditorState&, data: const u8[:]) {
    var n = data.len as i32;
    if n > MAX_BUF { n = MAX_BUF; }
    for i: i32 in 0..n { ed.buf[i] = data[i]; }
    ed.len = n;
    ed.cursor = 0;
    ed.scroll = 0;
    ed.dirty = false;
}

fn insert_byte(ed: EditorState&, ch: u8) {
    if ed.len >= MAX_BUF { return; }
    var i = ed.len;
    while i > ed.cursor {
        ed.buf[i] = ed.buf[i - 1];
        i = i - 1;
    }
    ed.buf[ed.cursor] = ch;
    ed.len = ed.len + 1;
    ed.cursor = ed.cursor + 1;
    ed.dirty = true;
}

fn backspace(ed: EditorState&) {
    if ed.cursor <= 0 || ed.len <= 0 { return; }
    var i = ed.cursor - 1;
    while i + 1 < ed.len {
        ed.buf[i] = ed.buf[i + 1];
        i = i + 1;
    }
    ed.len = ed.len - 1;
    ed.cursor = ed.cursor - 1;
    ed.dirty = true;
}

// Compute 0-based (line, col) of ed.cursor.
fn cursor_line(ed: EditorState&) -> i32 {
    var ln: i32 = 0;
    for i: i32 in 0..ed.cursor {
        if i < ed.len && ed.buf[i] == 10 { ln = ln + 1; }
    }
    return ln;
}

fn cursor_col(ed: EditorState&) -> i32 {
    var col: i32 = 0;
    var i = ed.cursor - 1;
    while i >= 0 && ed.buf[i] != 10 {
        col = col + 1;
        i = i - 1;
    }
    return col;
}

fn total_lines(ed: EditorState&) -> i32 {
    var ln: i32 = 1;
    for i: i32 in 0..ed.len {
        if ed.buf[i] == 10 { ln = ln + 1; }
    }
    return ln;
}

// Move cursor vertically by delta lines (-1 up, +1 down), keeping column where possible.
fn move_vert(ed: EditorState&, delta: i32) {
    let cur_ln = cursor_line(ed);
    let col = cursor_col(ed);
    var target_ln = cur_ln + delta;
    if target_ln < 0 { target_ln = 0; }

    var ln: i32 = 0;
    var pos: i32 = 0;
    while pos < ed.len && ln < target_ln {
        if ed.buf[pos] == 10 { ln = ln + 1; }
        pos = pos + 1;
    }
    var c: i32 = 0;
    while pos < ed.len && ed.buf[pos] != 10 && c < col {
        pos = pos + 1;
        c = c + 1;
    }
    ed.cursor = pos;
    let new_ln = cursor_line(ed);
    if new_ln < ed.scroll { ed.scroll = new_ln; }
    if new_ln >= ed.scroll + 20 { ed.scroll = new_ln - 19; }
}

// Lightweight line classifier: 0=normal, 1=comment (// or #), 2=keyword line.
fn line_kind(buf: const u8[:], start: i32, end: i32) -> i32 {
    var i = start;
    while i < end && (buf[i] == 32 || buf[i] == 9) { i = i + 1; }
    if i >= end { return 0; }
    if buf[i] == 35 { return 1; } // '#'
    if buf[i] == 47 && i + 1 < end && buf[i + 1] == 47 { return 1; } // '//'
    // Check common keywords: fn, let, var, struct, import, return, if, for, while
    if i + 2 < end && buf[i] == 102 && buf[i + 1] == 110 && buf[i + 2] == 32 { return 2; }
    if i + 3 < end && buf[i] == 108 && buf[i + 1] == 101 && buf[i + 2] == 116 && buf[i + 3] == 32 { return 2; }
    if i + 6 < end && buf[i] == 115 && buf[i + 1] == 116 && buf[i + 2] == 114 && buf[i + 3] == 117 { return 2; }
    if i + 6 < end && buf[i] == 105 && buf[i + 1] == 109 && buf[i + 2] == 112 && buf[i + 3] == 111 { return 2; }
    if i + 6 < end && buf[i] == 114 && buf[i + 1] == 101 && buf[i + 2] == 116 && buf[i + 3] == 117 { return 2; }
    return 0;
}
