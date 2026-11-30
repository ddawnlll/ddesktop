/*
 * dd_gl.c - Minimal GLES2 shader renderer + Pixman fallback for ddesktop.
 *
 * Renders Goose's flat dd_cmd_t list in one pass directly into the active
 * wlroots output FBO. Shaders are kept plain and readable:
 *   1. Sounding: procedural nautical-chart depth zones & hairline isobaths.
 *   2. Rect:     SDF rounded box with crisp 1-2px defined-edge border.
 *   3. Quad:     Client Wayland surface texture with rounded-corner clip.
 */
#define WLR_USE_UNSTABLE
#include "dd_gl.h"
#include "dd_text.h"

#include <GLES2/gl2.h>
#include <GLES2/gl2ext.h>
#include <png.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wlr/render/gles2.h>

static bool   g_gl_ready       = false;
static GLuint g_prog_sounding  = 0;
static GLuint g_prog_rect      = 0;
static GLuint g_prog_quad_2d   = 0;
static GLuint g_prog_quad_ext  = 0;
static GLuint g_prog_kawase    = 0;
static GLuint g_prog_blur_rect = 0;
static char   g_shot_path[256] = {0};

/* Cached 1/2-res 2-pass Kawase blurred wallpaper (rebuilt only on resize or day/night). */
static GLuint  g_blur_fbo[2] = {0, 0};
static GLuint  g_blur_tex[2] = {0, 0};
static int32_t g_blur_w      = 0;
static int32_t g_blur_h      = 0;
static int     g_blur_night  = -1;

static const float UNIT_QUAD[8] = { 0, 0,  1, 0,  0, 1,  1, 1 };
static const float FULL_TRI[6]  = { -1, -1,  3, -1,  -1, 3 };

/* ---------------- Shaders (wlroots GLES2 FBO is top-down: Y=0 at top) ---------------- */

static const char *VS_FULL =
    "attribute vec2 a_pos;\n"
    "void main() {\n"
    "    gl_Position = vec4(a_pos, 0.0, 1.0);\n"
    "}\n";

static const char *VS_QUAD =
    "attribute vec2 a_pos;\n"
    "uniform vec4 u_rect;\n"
    "uniform vec2 u_res;\n"
    "varying vec2 v_local;\n"
    "varying vec2 v_uv;\n"
    "void main() {\n"
    "    vec2 px = u_rect.xy + a_pos * u_rect.zw;\n"
    "    vec2 ndc = (px / u_res) * 2.0 - 1.0;\n"
    "    v_local = a_pos * u_rect.zw;\n"
    "    v_uv = a_pos;\n"
    "    gl_Position = vec4(ndc, 0.0, 1.0);\n"
    "}\n";

/* Procedural nautical chart wallpaper (matches site/index.html FS). */
static const char *FS_SOUNDING =
    "#extension GL_OES_standard_derivatives : enable\n"
    "precision highp float;\n"
    "uniform vec2 R;\n"
    "uniform float T;\n"
    "uniform vec3 cBg, cW1, cW2, cIso, cLand, cCoast;\n"
    "\n"
    "float hash(vec2 p) {\n"
    "    p = fract(p * vec2(123.34, 456.21));\n"
    "    p += dot(p, p + 45.32);\n"
    "    return fract(p.x * p.y);\n"
    "}\n"
    "float vnoise(vec2 p) {\n"
    "    vec2 i = floor(p);\n"
    "    vec2 f = fract(p);\n"
    "    vec2 u = f * f * (3.0 - 2.0 * f);\n"
    "    float a = mix(hash(i), hash(i + vec2(1.0, 0.0)), u.x);\n"
    "    float b = mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), u.x);\n"
    "    return mix(a, b, u.y);\n"
    "}\n"
    "float fbm(vec2 p) {\n"
    "    float s = 0.0, amp = 0.5;\n"
    "    for (int k = 0; k < 5; k++) {\n"
    "        s += amp * vnoise(p);\n"
    "        p = p * 2.02 + vec2(1.7, 9.2);\n"
    "        amp *= 0.5;\n"
    "    }\n"
    "    return s;\n"
    "}\n"
    "float iso(float d, float level, float w) {\n"
    "    return 1.0 - smoothstep(0.55, 1.25, abs(d - level) / w);\n"
    "}\n"
    "void main() {\n"
    "    vec2 uv = vec2(gl_FragCoord.x, R.y - gl_FragCoord.y) / R.y * 1.6;\n"
    "    vec2 q = uv * 1.15 + vec2(2.3, 0.4) + vec2(T * 0.004, T * 0.0015);\n"
    "    float d = fbm(q + 0.55 * vec2(fbm(q * 0.5 + 3.1), fbm(q * 0.5 + 7.3)));\n"
    "    float w = max(fwidth(d), 1e-5);\n"
    "\n"
    "    vec3 col = cBg;\n"
    "    col = mix(col, cW2,   step(0.53,  d));\n"
    "    col = mix(col, cW1,   step(0.60,  d));\n"
    "    col = mix(col, cLand, step(0.665, d));\n"
    "\n"
    "    float lines = max(max(iso(d, 0.47, w), iso(d, 0.53, w)),\n"
    "                      max(iso(d, 0.565, w), iso(d, 0.60, w)));\n"
    "    lines = max(lines, iso(d, 0.635, w));\n"
    "    col = mix(col, cIso,   lines * step(d, 0.66));\n"
    "    col = mix(col, cCoast, iso(d, 0.665, w * 0.8));\n"
    "    gl_FragColor = vec4(col, 1.0);\n"
    "}\n";

/* SDF rounded rectangle with optional crisp border (Chart defined-edge elevation). */
static const char *FS_RECT =
    "precision mediump float;\n"
    "uniform vec2  u_size;\n"
    "uniform vec4  u_fill;\n"
    "uniform vec4  u_border;\n"
    "uniform float u_radius;\n"
    "uniform float u_bw;\n"
    "varying vec2  v_local;\n"
    "\n"
    "float sd_round_box(vec2 p, vec2 half_size, float r) {\n"
    "    vec2 q = abs(p) - half_size + r;\n"
    "    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;\n"
    "}\n"
    "void main() {\n"
    "    float d = sd_round_box(v_local - u_size * 0.5, u_size * 0.5, u_radius);\n"
    "    float outer = 1.0 - smoothstep(-0.75, 0.75, d);\n"
    "    if (outer <= 0.001) discard;\n"
    "    vec4 col = u_fill;\n"
    "    if (u_bw > 0.0 && u_border.a > 0.0) {\n"
    "        float inner = 1.0 - smoothstep(-0.75, 0.75, d + u_bw);\n"
    "        col = mix(u_border, u_fill, inner);\n"
    "    }\n"
    "    gl_FragColor = vec4(col.rgb, col.a * outer);\n"
    "}\n";

/* Client surface quad (2D texture). */
static const char *FS_QUAD_2D =
    "precision mediump float;\n"
    "uniform sampler2D u_tex;\n"
    "uniform vec2  u_size;\n"
    "uniform float u_radius;\n"
    "uniform float u_alpha;\n"
    "varying vec2  v_local;\n"
    "varying vec2  v_uv;\n"
    "\n"
    "float sd_round_box(vec2 p, vec2 half_size, float r) {\n"
    "    vec2 q = abs(p) - half_size + r;\n"
    "    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;\n"
    "}\n"
    "void main() {\n"
    "    float outer = 1.0;\n"
    "    if (u_radius > 0.0) {\n"
    "        float d = sd_round_box(v_local - u_size * 0.5, u_size * 0.5, u_radius);\n"
    "        outer = 1.0 - smoothstep(-0.75, 0.75, d);\n"
    "        if (outer <= 0.001) discard;\n"
    "    }\n"
    "    vec4 tex = texture2D(u_tex, v_uv);\n"
    "    gl_FragColor = vec4(tex.rgb, tex.a * u_alpha * outer);\n"
    "}\n";

/* Client surface quad (dmabuf external OES texture). */
static const char *FS_QUAD_EXT =
    "#extension GL_OES_EGL_image_external : require\n"
    "precision mediump float;\n"
    "uniform samplerExternalOES u_tex;\n"
    "uniform vec2  u_size;\n"
    "uniform float u_radius;\n"
    "uniform float u_alpha;\n"
    "varying vec2  v_local;\n"
    "varying vec2  v_uv;\n"
    "\n"
    "float sd_round_box(vec2 p, vec2 half_size, float r) {\n"
    "    vec2 q = abs(p) - half_size + r;\n"
    "    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;\n"
    "}\n"
    "void main() {\n"
    "    float outer = 1.0;\n"
    "    if (u_radius > 0.0) {\n"
    "        float d = sd_round_box(v_local - u_size * 0.5, u_size * 0.5, u_radius);\n"
    "        outer = 1.0 - smoothstep(-0.75, 0.75, d);\n"
    "        if (outer <= 0.001) discard;\n"
    "    }\n"
    "    vec4 tex = texture2D(u_tex, v_uv);\n"
    "    gl_FragColor = vec4(tex.rgb, tex.a * u_alpha * outer);\n"
    "}\n";

/* 4-tap Kawase blur pass over a fullscreen texture. */
static const char *FS_KAWASE =
    "precision mediump float;\n"
    "uniform sampler2D u_tex;\n"
    "uniform vec2 u_texel;\n"
    "uniform float u_off;\n"
    "varying vec2 v_uv;\n"
    "void main() {\n"
    "    vec2 d = u_texel * u_off;\n"
    "    vec4 s = texture2D(u_tex, v_uv + vec2(-d.x, -d.y));\n"
    "    s += texture2D(u_tex, v_uv + vec2( d.x, -d.y));\n"
    "    s += texture2D(u_tex, v_uv + vec2(-d.x,  d.y));\n"
    "    s += texture2D(u_tex, v_uv + vec2( d.x,  d.y));\n"
    "    gl_FragColor = s * 0.25;\n"
    "}\n";

/* Frosted Chart panel: samples pre-blurred wallpaper + blends tint + crisp SDF border. */
static const char *FS_BLUR_RECT =
    "precision mediump float;\n"
    "uniform sampler2D u_blur;\n"
    "uniform vec4  u_rect;\n"
    "uniform vec2  u_res;\n"
    "uniform vec2  u_size;\n"
    "uniform vec4  u_fill;\n"
    "uniform vec4  u_border;\n"
    "uniform float u_radius;\n"
    "uniform float u_bw;\n"
    "varying vec2  v_local;\n"
    "\n"
    "float sd_round_box(vec2 p, vec2 half_size, float r) {\n"
    "    vec2 q = abs(p) - half_size + r;\n"
    "    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;\n"
    "}\n"
    "void main() {\n"
    "    float d = sd_round_box(v_local - u_size * 0.5, u_size * 0.5, u_radius);\n"
    "    float outer = 1.0 - smoothstep(-0.75, 0.75, d);\n"
    "    if (outer <= 0.001) discard;\n"
    "    vec2 suv = (u_rect.xy + v_local) / u_res;\n"
    "    vec3 bg = texture2D(u_blur, suv).rgb;\n"
    "    vec4 col = vec4(mix(bg, u_fill.rgb, u_fill.a), 1.0);\n"
    "    if (u_bw > 0.0 && u_border.a > 0.0) {\n"
    "        float inner = 1.0 - smoothstep(-0.75, 0.75, d + u_bw);\n"
    "        col = mix(u_border, col, inner);\n"
    "    }\n"
    "    gl_FragColor = vec4(col.rgb, col.a * outer);\n"
    "}\n";

/* ---------------- Shader compilation & helpers ---------------- */

static GLuint compile_shader(GLenum type, const char *src) {
    GLuint s = glCreateShader(type);
    glShaderSource(s, 1, &src, NULL);
    glCompileShader(s);
    GLint ok = 0;
    glGetShaderiv(s, GL_COMPILE_STATUS, &ok);
    if (!ok) {
        char log[512];
        glGetShaderInfoLog(s, sizeof(log), NULL, log);
        fprintf(stderr, "ddesktop: shader compile error: %s\n", log);
        glDeleteShader(s);
        return 0;
    }
    return s;
}

static GLuint link_program(const char *vs_src, const char *fs_src) {
    GLuint vs = compile_shader(GL_VERTEX_SHADER, vs_src);
    GLuint fs = compile_shader(GL_FRAGMENT_SHADER, fs_src);
    if (!vs || !fs) {
        if (vs) glDeleteShader(vs);
        if (fs) glDeleteShader(fs);
        return 0;
    }
    GLuint prog = glCreateProgram();
    glAttachShader(prog, vs);
    glAttachShader(prog, fs);
    glBindAttribLocation(prog, 0, "a_pos");
    glLinkProgram(prog);
    glDeleteShader(vs);
    glDeleteShader(fs);

    GLint ok = 0;
    glGetProgramiv(prog, GL_LINK_STATUS, &ok);
    if (!ok) {
        glDeleteProgram(prog);
        return 0;
    }
    return prog;
}

static void init_gl_once(void) {
    if (g_gl_ready) return;
    g_prog_sounding  = link_program(VS_FULL, FS_SOUNDING);
    g_prog_rect      = link_program(VS_QUAD, FS_RECT);
    g_prog_quad_2d   = link_program(VS_QUAD, FS_QUAD_2D);
    g_prog_quad_ext  = link_program(VS_QUAD, FS_QUAD_EXT);
    g_prog_kawase    = link_program(VS_FULL, FS_KAWASE);
    g_prog_blur_rect = link_program(VS_QUAD, FS_BLUR_RECT);
    g_gl_ready = true;
}

void dd_gfx_shutdown(void) {
    g_gl_ready = false;
    g_blur_w = 0;
    g_blur_h = 0;
    g_blur_night = -1;
}

void dd_gfx_request_screenshot(const char *path) {
    if (!path) {
        g_shot_path[0] = '\0';
        return;
    }
    snprintf(g_shot_path, sizeof(g_shot_path), "%s", path);
}

static void rgba_to_f4(uint32_t rgba, float out[4]) {
    out[0] = ((rgba >> 24) & 0xFF) / 255.0f;
    out[1] = ((rgba >> 16) & 0xFF) / 255.0f;
    out[2] = ((rgba >>  8) & 0xFF) / 255.0f;
    out[3] = ((rgba >>  0) & 0xFF) / 255.0f;
}

/* ---------------- Individual GL draw primitives ---------------- */

static void draw_sounding(int32_t w, int32_t h, int night, float tide_sec) {
    glDisable(GL_BLEND);
    glUseProgram(g_prog_sounding);
    glUniform2f(glGetUniformLocation(g_prog_sounding, "R"), (float)w, (float)h);
    glUniform1f(glGetUniformLocation(g_prog_sounding, "T"), tide_sec);

    /* Chart palette from DESIGN.md (OKLCH -> sRGB). */
    if (!night) {
        glUniform3f(glGetUniformLocation(g_prog_sounding, "cBg"),    0.969f, 0.980f, 0.984f);
        glUniform3f(glGetUniformLocation(g_prog_sounding, "cW2"),    0.890f, 0.937f, 0.957f);
        glUniform3f(glGetUniformLocation(g_prog_sounding, "cW1"),    0.796f, 0.886f, 0.925f);
        glUniform3f(glGetUniformLocation(g_prog_sounding, "cIso"),   0.525f, 0.690f, 0.761f);
        glUniform3f(glGetUniformLocation(g_prog_sounding, "cLand"),  0.941f, 0.898f, 0.745f);
        glUniform3f(glGetUniformLocation(g_prog_sounding, "cCoast"), 0.353f, 0.376f, 0.373f);
    } else {
        glUniform3f(glGetUniformLocation(g_prog_sounding, "cBg"),    0.047f, 0.075f, 0.110f);
        glUniform3f(glGetUniformLocation(g_prog_sounding, "cW2"),    0.067f, 0.110f, 0.157f);
        glUniform3f(glGetUniformLocation(g_prog_sounding, "cW1"),    0.094f, 0.165f, 0.227f);
        glUniform3f(glGetUniformLocation(g_prog_sounding, "cIso"),   0.224f, 0.341f, 0.427f);
        glUniform3f(glGetUniformLocation(g_prog_sounding, "cLand"),  0.196f, 0.176f, 0.125f);
        glUniform3f(glGetUniformLocation(g_prog_sounding, "cCoast"), 0.663f, 0.710f, 0.745f);
    }

    glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 0, FULL_TRI);
    glEnableVertexAttribArray(0);
    glDrawArrays(GL_TRIANGLES, 0, 3);
    glEnable(GL_BLEND);
}

static void draw_rect(int32_t out_w, int32_t out_h,
                      float x, float y, float w, float h,
                      uint32_t fill, uint32_t border, float radius, float bw) {
    float fc[4], bc[4];
    rgba_to_f4(fill, fc);
    rgba_to_f4(border, bc);

    glUseProgram(g_prog_rect);
    glUniform4f(glGetUniformLocation(g_prog_rect, "u_rect"), x, y, w, h);
    glUniform2f(glGetUniformLocation(g_prog_rect, "u_res"), (float)out_w, (float)out_h);
    glUniform2f(glGetUniformLocation(g_prog_rect, "u_size"), w, h);
    glUniform4fv(glGetUniformLocation(g_prog_rect, "u_fill"), 1, fc);
    glUniform4fv(glGetUniformLocation(g_prog_rect, "u_border"), 1, bc);
    glUniform1f(glGetUniformLocation(g_prog_rect, "u_radius"), radius);
    glUniform1f(glGetUniformLocation(g_prog_rect, "u_bw"), bw);
    glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 0, UNIT_QUAD);
    glEnableVertexAttribArray(0);
    glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
}

/* Rebuild 1/2-res 2-pass Kawase blurred wallpaper only when size or Day/Night changes. */
static void ensure_blur_cache(int32_t out_w, int32_t out_h, int night) {
    int32_t bw = out_w / 2;
    int32_t bh = out_h / 2;
    if (bw < 16 || bh < 16) return;
    if (g_blur_w == bw && g_blur_h == bh && g_blur_night == night && g_blur_tex[0]) return;

    GLint prev_fbo = 0;
    glGetIntegerv(GL_FRAMEBUFFER_BINDING, &prev_fbo);

    if (!g_blur_fbo[0]) {
        glGenFramebuffers(2, g_blur_fbo);
        glGenTextures(2, g_blur_tex);
    }
    for (int i = 0; i < 2; i++) {
        glBindTexture(GL_TEXTURE_2D, g_blur_tex[i]);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
        glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, bw, bh, 0, GL_RGBA, GL_UNSIGNED_BYTE, NULL);
        glBindFramebuffer(GL_FRAMEBUFFER, g_blur_fbo[i]);
        glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, g_blur_tex[i], 0);
    }

    glViewport(0, 0, bw, bh);
    glBindFramebuffer(GL_FRAMEBUFFER, g_blur_fbo[0]);
    draw_sounding(bw, bh, night, 0.0f);

    glDisable(GL_BLEND);
    glUseProgram(g_prog_kawase);
    glActiveTexture(GL_TEXTURE0);
    glUniform1i(glGetUniformLocation(g_prog_kawase, "u_tex"), 0);
    glUniform2f(glGetUniformLocation(g_prog_kawase, "u_texel"), 1.0f / (float)bw, 1.0f / (float)bh);
    glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 0, FULL_TRI);
    glEnableVertexAttribArray(0);

    glBindFramebuffer(GL_FRAMEBUFFER, g_blur_fbo[1]);
    glBindTexture(GL_TEXTURE_2D, g_blur_tex[0]);
    glUniform1f(glGetUniformLocation(g_prog_kawase, "u_off"), 1.5f);
    glDrawArrays(GL_TRIANGLES, 0, 3);

    glBindFramebuffer(GL_FRAMEBUFFER, g_blur_fbo[0]);
    glBindTexture(GL_TEXTURE_2D, g_blur_tex[1]);
    glUniform1f(glGetUniformLocation(g_prog_kawase, "u_off"), 2.5f);
    glDrawArrays(GL_TRIANGLES, 0, 3);

    glEnable(GL_BLEND);
    glBindFramebuffer(GL_FRAMEBUFFER, (GLuint)prev_fbo);
    glViewport(0, 0, out_w, out_h);

    g_blur_w = bw;
    g_blur_h = bh;
    g_blur_night = night;
}

static void draw_blur_rect(int32_t out_w, int32_t out_h,
                           float x, float y, float w, float h,
                           uint32_t fill, uint32_t border, float radius, float bw) {
    if (!g_blur_tex[0] || !g_prog_blur_rect) {
        draw_rect(out_w, out_h, x, y, w, h, fill, border, radius, bw);
        return;
    }
    float fc[4], bc[4];
    rgba_to_f4(fill, fc);
    rgba_to_f4(border, bc);

    glUseProgram(g_prog_blur_rect);
    glActiveTexture(GL_TEXTURE0);
    glBindTexture(GL_TEXTURE_2D, g_blur_tex[0]);
    glUniform1i(glGetUniformLocation(g_prog_blur_rect, "u_blur"), 0);
    glUniform4f(glGetUniformLocation(g_prog_blur_rect, "u_rect"), x, y, w, h);
    glUniform2f(glGetUniformLocation(g_prog_blur_rect, "u_res"), (float)out_w, (float)out_h);
    glUniform2f(glGetUniformLocation(g_prog_blur_rect, "u_size"), w, h);
    glUniform4fv(glGetUniformLocation(g_prog_blur_rect, "u_fill"), 1, fc);
    glUniform4fv(glGetUniformLocation(g_prog_blur_rect, "u_border"), 1, bc);
    glUniform1f(glGetUniformLocation(g_prog_blur_rect, "u_radius"), radius);
    glUniform1f(glGetUniformLocation(g_prog_blur_rect, "u_bw"), bw);
    glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 0, UNIT_QUAD);
    glEnableVertexAttribArray(0);
    glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
}

static void draw_client_quad(int32_t out_w, int32_t out_h,
                             struct wlr_texture *tex,
                             float x, float y, float w, float h,
                             float radius, float alpha) {
    if (!tex || !wlr_texture_is_gles2(tex)) return;

    struct wlr_gles2_texture_attribs att;
    wlr_gles2_texture_get_attribs(tex, &att);
    GLuint prog = (att.target == GL_TEXTURE_EXTERNAL_OES) ? g_prog_quad_ext : g_prog_quad_2d;
    if (!prog) return;

    glUseProgram(prog);
    glActiveTexture(GL_TEXTURE0);
    glBindTexture(att.target, att.tex);
    glTexParameteri(att.target, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
    glTexParameteri(att.target, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
    glUniform1i(glGetUniformLocation(prog, "u_tex"), 0);
    glUniform4f(glGetUniformLocation(prog, "u_rect"), x, y, w, h);
    glUniform2f(glGetUniformLocation(prog, "u_res"), (float)out_w, (float)out_h);
    glUniform2f(glGetUniformLocation(prog, "u_size"), w, h);
    glUniform1f(glGetUniformLocation(prog, "u_radius"), radius);
    glUniform1f(glGetUniformLocation(prog, "u_alpha"), alpha > 0.0f ? alpha : 1.0f);
    glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 0, UNIT_QUAD);
    glEnableVertexAttribArray(0);
    glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
}

static void save_gl_screenshot(const char *path, int32_t w, int32_t h) {
    if (!path || !path[0] || w <= 0 || h <= 0) return;
    uint8_t *buf = malloc((size_t)w * (size_t)h * 4);
    if (!buf) return;

    glFinish();
    glPixelStorei(GL_PACK_ALIGNMENT, 1);
    glReadPixels(0, 0, w, h, GL_RGBA, GL_UNSIGNED_BYTE, buf);

    FILE *fp = fopen(path, "wb");
    if (fp) {
        png_structp png = png_create_write_struct(PNG_LIBPNG_VER_STRING, NULL, NULL, NULL);
        png_infop info  = png ? png_create_info_struct(png) : NULL;
        if (png && info && setjmp(png_jmpbuf(png)) == 0) {
            png_init_io(png, fp);
            png_set_IHDR(png, info, (png_uint_32)w, (png_uint_32)h, 8,
                         PNG_COLOR_TYPE_RGBA, PNG_INTERLACE_NONE,
                         PNG_COMPRESSION_TYPE_DEFAULT, PNG_FILTER_TYPE_DEFAULT);
            png_write_info(png, info);
            /* wlroots FBO is already top-down, so row 0 is the top scanline. */
            for (int32_t y = 0; y < h; y++) {
                png_write_row(png, buf + (size_t)y * (size_t)w * 4);
            }
            png_write_end(png, NULL);
        }
        if (png) png_destroy_write_struct(&png, info ? &info : NULL);
        fclose(fp);
    }
    free(buf);
}

/* ---------------- Main render entry point ---------------- */

static void render_pixman(struct wlr_render_pass *pass, int32_t out_w, int32_t out_h,
                          float scale, const dd_cmd_t *cmds, int64_t count,
                          dd_win_tex_fn get_win_tex) {
    for (int64_t i = 0; i < count; i++) {
        const dd_cmd_t *c = &cmds[i];
        if (c->kind == DD_CMD_SOUNDING) {
            float bg[4];
            rgba_to_f4(c->i0 ? 0x0C131CFFu : 0xF7FAFBFfu, bg);
            wlr_render_pass_add_rect(pass, &(struct wlr_render_rect_options){
                .box = { 0, 0, out_w, out_h },
                .color = { bg[0], bg[1], bg[2], 1.0f },
            });
        } else if (c->kind == DD_CMD_RECT || c->kind == DD_CMD_BLUR_RECT) {
            float col[4];
            rgba_to_f4(c->color, col);
            wlr_render_pass_add_rect(pass, &(struct wlr_render_rect_options){
                .box = { (int)(c->x * scale), (int)(c->y * scale),
                         (int)(c->w * scale), (int)(c->h * scale) },
                .color = { col[0] * col[3], col[1] * col[3], col[2] * col[3], col[3] },
            });
        } else if (c->kind == DD_CMD_QUAD && get_win_tex) {
            struct wlr_texture *tex = get_win_tex(c->id);
            if (!tex) continue;
            float alpha = c->f1 > 0.0f ? c->f1 : 1.0f;
            wlr_render_pass_add_texture(pass, &(struct wlr_render_texture_options){
                .texture = tex,
                .dst_box = { (int)(c->x * scale), (int)(c->y * scale),
                             (int)(c->w * scale), (int)(c->h * scale) },
                .alpha = &alpha,
            });
        }
    }
}

void dd_gfx_render(
    struct wlr_renderer *renderer,
    struct wlr_render_pass *pass,
    int32_t out_w, int32_t out_h,
    float scale,
    const dd_cmd_t *cmds, int64_t cmd_count,
    dd_win_tex_fn get_win_tex
) {
    if (!cmds || cmd_count <= 0) return;

    if (!wlr_renderer_is_gles2(renderer)) {
        render_pixman(pass, out_w, out_h, scale, cmds, cmd_count, get_win_tex);
        return;
    }

    init_gl_once();
    glViewport(0, 0, out_w, out_h);
    glDisable(GL_SCISSOR_TEST);
    glEnable(GL_BLEND);
    glBlendFunc(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA);

    for (int64_t i = 0; i < cmd_count; i++) {
        const dd_cmd_t *c = &cmds[i];
        switch (c->kind) {
        case DD_CMD_SOUNDING:
            ensure_blur_cache(out_w, out_h, c->i0);
            draw_sounding(out_w, out_h, c->i0, c->f0);
            break;
        case DD_CMD_RECT:
            draw_rect(out_w, out_h,
                      c->x * scale, c->y * scale, c->w * scale, c->h * scale,
                      c->color, c->color2, c->f0 * scale, c->f1 * scale);
            break;
        case DD_CMD_BLUR_RECT:
            draw_blur_rect(out_w, out_h,
                           c->x * scale, c->y * scale, c->w * scale, c->h * scale,
                           c->color, c->color2, c->f0 * scale, c->f1 * scale);
            break;
        case DD_CMD_QUAD:
            if (get_win_tex) {
                draw_client_quad(out_w, out_h, get_win_tex(c->id),
                                 c->x * scale, c->y * scale, c->w * scale, c->h * scale,
                                 c->f0 * scale, c->f1);
            }
            break;
        case DD_CMD_TEXT:
            dd_text_draw_gl(out_w, out_h, c, scale);
            break;
        case DD_CMD_CURSOR:
            draw_rect(out_w, out_h,
                      c->x * scale, c->y * scale, 10.0f * scale, 10.0f * scale,
                      c->color, c->color2, 1.5f * scale, 1.5f * scale);
            break;
        default:
            break;
        }
    }

    glUseProgram(0);
    if (g_shot_path[0]) {
        save_gl_screenshot(g_shot_path, out_w, out_h);
        g_shot_path[0] = '\0';
    }
}
