#ifndef DD_TOOLS_H
#define DD_TOOLS_H

#include "dd_zar.h"

/* Minimal file I/O for built-in Chart Code Editor. */
int32_t dd_file_read(dd_str_t path, dd_bytes_t out);
int32_t dd_file_write(dd_str_t path, dd_str_t data);

/* Minimal bsdtar-backed archiver helpers (WinRAR-like built-in tool). */
int32_t dd_arc_list(dd_str_t archive_path, dd_bytes_t out);
int32_t dd_arc_extract(dd_str_t archive_path, dd_str_t dest_dir);
int32_t dd_arc_create(dd_str_t out_archive, dd_str_t src_path);
int32_t dd_arc_test(dd_str_t archive_path);

#endif
