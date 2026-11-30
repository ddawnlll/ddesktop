/*
 * dd_text.h - FreeType2 direct text renderer with a bounded 512x512 A8 atlas.
 *
 * Uses fixed IBM Plex TTF paths (no Fontconfig, Pango, or HarfBuzz).
 * Per-frame strings live in a 32 KiB arena reset before each frame.
 */
#ifndef DD_TEXT_H
#define DD_TEXT_H

#include "dd_zar.h"

void    dd_text_init(void);
void    dd_text_shutdown(void);
void    dd_text_reset(void);
int32_t dd_text_push(dd_str_t s);
void    dd_text_draw_gl(int32_t out_w, int32_t out_h, const dd_cmd_t *cmd, float scale);

#endif
