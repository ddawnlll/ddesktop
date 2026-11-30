/*
 * dd_text.c - FreeType2 direct glyph rasterizer + 512x512 A8 OpenGL ES 2 atlas.
 *
 * Memory footprint: 256 KiB CPU mirror + 256 KiB GPU A8 texture + 32 KiB text
 * arena. When the atlas fills, it clears and refills from the next frame.
 */
#include "dd_text.h"

#include <GLES2/gl2.h>
#include <ft2build.h>
#include FT_FREETYPE_H
#include <math.h>
#include <string.h>

#define TEXT_ARENA_CAP  32768
#define ATLAS_SIZE      512
#define GLYPH_CACHE_CAP 512 /* power of two for open-address hashing */

typedef struct {
    uint32_t cp;
    uint8_t  face;
    uint8_t  px;
    uint16_t ax, ay, aw, ah;
    int16_t  bx, by, adv;
    uint8_t  used;
} dd_glyph_t;

static uint8_t    g_arena[TEXT_ARENA_CAP];
static int32_t    g_arena_used = 0;

static FT_Library g_ft = NULL;
static FT_Face    g_faces[4] = {0}; /* 0=sans, 1=mono, 2=bold, 3=serif-italic */
static uint8_t    g_atlas[ATLAS_SIZE * ATLAS_SIZE];
static dd_glyph_t g_cache[GLYPH_CACHE_CAP];
static int32_t    g_pen_x = 1, g_pen_y = 1, g_row_h = 0;
static GLuint     g_tex = 0;
static GLuint     g_prog = 0;
static bool       g_dirty = false;

static const float UNIT_QUAD[8] = { 0, 0,  1, 0,  0, 1,  1, 1 };

static const char *VS_GLYPH =
    "attribute vec2 a_pos;\n"
    "uniform vec4 u_rect;\n"
    "uniform vec2 u_res;\n"
    "uniform vec4 u_uv;\n"
    "varying vec2 v_uv;\n"
    "void main() {\n"
    "    vec2 px = u_rect.xy + a_pos * u_rect.zw;\n"
    "    vec2 ndc = (px / u_res) * 2.0 - 1.0;\n"
    "    v_uv = mix(u_uv.xy, u_uv.zw, a_pos);\n"
    "    gl_Position = vec4(ndc, 0.0, 1.0);\n"
    "}\n";

static const char *FS_GLYPH =
    "precision mediump float;\n"
    "uniform sampler2D u_tex;\n"
    "uniform vec4 u_color;\n"
    "varying vec2 v_uv;\n"
    "void main() {\n"
    "    float a = texture2D(u_tex, v_uv).a;\n"
    "    gl_FragColor = vec4(u_color.rgb, u_color.a * a);\n"
    "}\n";

/* Fixed font paths keep Fontconfig out of our address space. */
void dd_text_init(void) {
    if (g_ft || FT_Init_FreeType(&g_ft) != 0) return;

    static const char *SANS[] = { "/usr/share/fonts/TTF/IBMPlexSans-Regular.ttf",  "/usr/share/fonts/TTF/DejaVuSans.ttf", NULL };
    static const char *MONO[] = { "/usr/share/fonts/TTF/IBMPlexMono-Regular.ttf",  "/usr/share/fonts/TTF/DejaVuSansMono.ttf", NULL };
    static const char *BOLD[] = { "/usr/share/fonts/TTF/IBMPlexSans-SemiBold.ttf", "/usr/share/fonts/TTF/DejaVuSans-Bold.ttf", NULL };
    static const char *ITAL[] = { "/usr/share/fonts/TTF/IBMPlexSerif-Italic.ttf",  "/usr/share/fonts/TTF/DejaVuSerif-Italic.ttf", NULL };
    const char **lists[4] = { SANS, MONO, BOLD, ITAL };

    for (int f = 0; f < 4; f++) {
        for (int i = 0; lists[f][i]; i++) {
            if (FT_New_Face(g_ft, lists[f][i], 0, &g_faces[f]) == 0) break;
        }
    }
    memset(g_atlas, 0, sizeof(g_atlas));
    memset(g_cache, 0, sizeof(g_cache));
}

void dd_text_shutdown(void) {
    for (int f = 0; f < 4; f++) {
        if (g_faces[f]) { FT_Done_Face(g_faces[f]); g_faces[f] = NULL; }
    }
    if (g_ft) { FT_Done_FreeType(g_ft); g_ft = NULL; }
    g_tex = 0;
    g_prog = 0;
}

void dd_text_reset(void) {
    g_arena_used = 0;
}

int32_t dd_text_push(dd_str_t s) {
    if (!s.data || s.len <= 0) return 0;
    int64_t avail = TEXT_ARENA_CAP - g_arena_used;
    int64_t n = s.len < avail ? s.len : avail;
    if (n <= 0) return 0;
    int32_t off = g_arena_used;
    memcpy(g_arena + off, s.data, (size_t)n);
    g_arena_used += (int32_t)n;
    return off;
}

/* Decode one UTF-8 codepoint and advance *pos. */
static uint32_t utf8_next(const uint8_t *s, int64_t len, int64_t *pos) {
    if (*pos >= len) return 0;
    uint8_t c = s[(*pos)++];
    if (c < 0x80) return c;
    uint32_t cp = 0;
    int extra = 0;
    if ((c & 0xE0) == 0xC0)      { cp = c & 0x1F; extra = 1; }
    else if ((c & 0xF0) == 0xE0) { cp = c & 0x0F; extra = 2; }
    else if ((c & 0xF8) == 0xF0) { cp = c & 0x07; extra = 3; }
    else return '?';
    while (extra-- > 0 && *pos < len && (s[*pos] & 0xC0) == 0x80) {
        cp = (cp << 6) | (s[(*pos)++] & 0x3F);
    }
    return cp;
}

static uint8_t style_to_face(int32_t style) {
    if (style & DD_TXT_ITALIC) return 3;
    if (style & DD_TXT_MONO)   return 1;
    if (style & DD_TXT_BOLD)   return 2;
    return 0;
}

/* Look up or rasterize a single glyph into the 512x512 A8 atlas. */
static dd_glyph_t *glyph_get(uint32_t cp, uint8_t face_idx, uint8_t px) {
    if (px < 8) px = 8;
    if (px > 48) px = 48;
    uint32_t h = (cp * 2654435761u ^ ((uint32_t)face_idx << 16) ^ ((uint32_t)px << 8)) & (GLYPH_CACHE_CAP - 1);

    for (uint32_t i = 0; i < 16; i++) {
        dd_glyph_t *g = &g_cache[(h + i) & (GLYPH_CACHE_CAP - 1)];
        if (g->used && g->cp == cp && g->face == face_idx && g->px == px) return g;
        if (g->used) continue;

        FT_Face face = g_faces[face_idx] ? g_faces[face_idx] : g_faces[0];
        if (!face) return NULL;
        FT_Set_Pixel_Sizes(face, 0, px);
        if (FT_Load_Char(face, cp, FT_LOAD_RENDER) != 0) return NULL;

        FT_GlyphSlot slot = face->glyph;
        int w  = (int)slot->bitmap.width;
        int bh = (int)slot->bitmap.rows;

        if (g_pen_x + w + 1 >= ATLAS_SIZE) {
            g_pen_x = 1;
            g_pen_y += g_row_h + 1;
            g_row_h = 0;
        }
        if (g_pen_y + bh + 1 >= ATLAS_SIZE) {
            /* Bounded atlas: wipe and start fresh rather than growing GPU RAM. */
            memset(g_atlas, 0, sizeof(g_atlas));
            memset(g_cache, 0, sizeof(g_cache));
            g_pen_x = 1; g_pen_y = 1; g_row_h = 0;
            g = &g_cache[h];
        }
        for (int row = 0; row < bh; row++) {
            memcpy(g_atlas + (g_pen_y + row) * ATLAS_SIZE + g_pen_x,
                   slot->bitmap.buffer + row * slot->bitmap.pitch, (size_t)w);
        }

        g->cp = cp; g->face = face_idx; g->px = px;
        g->ax = (uint16_t)g_pen_x; g->ay = (uint16_t)g_pen_y;
        g->aw = (uint16_t)w;       g->ah = (uint16_t)bh;
        g->bx = (int16_t)slot->bitmap_left;
        g->by = (int16_t)slot->bitmap_top;
        g->adv = (int16_t)(slot->advance.x >> 6);
        g->used = 1;

        g_pen_x += w + 1;
        if (bh > g_row_h) g_row_h = bh;
        g_dirty = true;
        return g;
    }
    return NULL;
}

static int32_t measure_run(const uint8_t *s, int64_t len, uint8_t fi, uint8_t px) {
    int64_t pos = 0;
    int32_t w = 0;
    while (pos < len) {
        dd_glyph_t *g = glyph_get(utf8_next(s, len, &pos), fi, px);
        if (g) w += g->adv;
    }
    return w;
}

static void init_gl_once(void) {
    if (g_prog) return;
    GLuint vs = glCreateShader(GL_VERTEX_SHADER);
    glShaderSource(vs, 1, &VS_GLYPH, NULL);
    glCompileShader(vs);
    GLuint fs = glCreateShader(GL_FRAGMENT_SHADER);
    glShaderSource(fs, 1, &FS_GLYPH, NULL);
    glCompileShader(fs);
    g_prog = glCreateProgram();
    glAttachShader(g_prog, vs);
    glAttachShader(g_prog, fs);
    glBindAttribLocation(g_prog, 0, "a_pos");
    glLinkProgram(g_prog);
    glDeleteShader(vs);
    glDeleteShader(fs);

    glGenTextures(1, &g_tex);
    glBindTexture(GL_TEXTURE_2D, g_tex);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
    glPixelStorei(GL_UNPACK_ALIGNMENT, 1);
    glTexImage2D(GL_TEXTURE_2D, 0, GL_ALPHA, ATLAS_SIZE, ATLAS_SIZE, 0, GL_ALPHA, GL_UNSIGNED_BYTE, g_atlas);
    g_dirty = false;
}

void dd_text_draw_gl(int32_t out_w, int32_t out_h, const dd_cmd_t *c, float scale) {
    if (!g_ft || c->i0 < 0 || c->i1 <= 0 || c->i0 + c->i1 > g_arena_used) return;
    init_gl_once();

    const uint8_t *str = g_arena + c->i0;
    int64_t len = c->i1;
    uint8_t fi  = style_to_face(c->i3);
    uint8_t px  = (uint8_t)roundf((float)(c->i2 > 0 ? c->i2 : 13) * scale);

    /* Rasterize any missing glyphs first so the atlas uploads at most once. */
    int32_t total_w = measure_run(str, len, fi, px);
    if (g_dirty) {
        glBindTexture(GL_TEXTURE_2D, g_tex);
        glPixelStorei(GL_UNPACK_ALIGNMENT, 1);
        glTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, ATLAS_SIZE, ATLAS_SIZE, GL_ALPHA, GL_UNSIGNED_BYTE, g_atlas);
        g_dirty = false;
    }

    float x = c->x * scale;
    float w = c->w * scale;
    if (c->i3 & DD_TXT_CENTER)     x += (w - total_w) * 0.5f;
    else if (c->i3 & DD_TXT_RIGHT) x += (w - total_w);
    float baseline = floorf(c->y * scale + (c->h * scale + px * 0.72f) * 0.5f);

    float col[4] = {
        ((c->color >> 24) & 0xFF) / 255.0f,
        ((c->color >> 16) & 0xFF) / 255.0f,
        ((c->color >>  8) & 0xFF) / 255.0f,
        ((c->color >>  0) & 0xFF) / 255.0f,
    };

    glUseProgram(g_prog);
    glActiveTexture(GL_TEXTURE0);
    glBindTexture(GL_TEXTURE_2D, g_tex);
    glUniform1i(glGetUniformLocation(g_prog, "u_tex"), 0);
    glUniform2f(glGetUniformLocation(g_prog, "u_res"), (float)out_w, (float)out_h);
    glUniform4fv(glGetUniformLocation(g_prog, "u_color"), 1, col);
    glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 0, UNIT_QUAD);
    glEnableVertexAttribArray(0);

    GLint loc_rect = glGetUniformLocation(g_prog, "u_rect");
    GLint loc_uv   = glGetUniformLocation(g_prog, "u_uv");

    int64_t pos = 0;
    float pen = floorf(x);
    float max_x = c->w > 0 ? (c->x + c->w) * scale : (float)out_w;
    while (pos < len) {
        dd_glyph_t *g = glyph_get(utf8_next(str, len, &pos), fi, px);
        if (!g) continue;
        if (g->aw > 0 && g->ah > 0 && pen + g->bx + g->aw <= max_x + 2.0f) {
            glUniform4f(loc_rect, pen + g->bx, baseline - g->by, (float)g->aw, (float)g->ah);
            glUniform4f(loc_uv,
                        (float)g->ax / ATLAS_SIZE, (float)g->ay / ATLAS_SIZE,
                        (float)(g->ax + g->aw) / ATLAS_SIZE, (float)(g->ay + g->ah) / ATLAS_SIZE);
            glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
        }
        pen += g->adv;
    }
}
