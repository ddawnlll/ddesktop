/*
 * dd_gl.h - Scene renderer for ddesktop's draw-command list.
 *
 * Uses custom GLES2 shaders when running on wlr_gles2_renderer, and falls back
 * to wlroots's render-pass primitives under WLR_RENDERER=pixman.
 */
#ifndef DD_GL_H
#define DD_GL_H

#define WLR_USE_UNSTABLE
#include "dd_zar.h"
#include <wlr/render/pass.h>
#include <wlr/render/wlr_renderer.h>
#include <wlr/types/wlr_compositor.h>

/* Callback supplied by dd_zar.c to look up a mapped window's current texture. */
typedef struct wlr_texture *(*dd_win_tex_fn)(uint32_t win_id);

void dd_gfx_shutdown(void);
void dd_gfx_request_screenshot(const char *path);

void dd_gfx_render(
    struct wlr_renderer *renderer,
    struct wlr_render_pass *pass,
    int32_t out_w,
    int32_t out_h,
    float scale,
    const dd_cmd_t *cmds,
    int64_t cmd_count,
    dd_win_tex_fn get_win_tex
);

#endif
