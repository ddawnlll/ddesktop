/*
 * dd_apps.c - Minimal freedesktop .desktop scanner for ddesktop launcher.
 * Fixed-capacity static table (128 entries, zero heap).
 */
#define _GNU_SOURCE
#include "dd_apps.h"

#include <dirent.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define MAX_APPS 128

typedef struct {
    char name[48];
    char cat[24];
    char exec[128];
} dd_app_t;

static dd_app_t g_apps[MAX_APPS];
static int32_t  g_app_count = 0;

static void add_app(const char *name, const char *cat, const char *exec) {
    if (g_app_count >= MAX_APPS || !name[0] || !exec[0]) return;
    for (int32_t i = 0; i < g_app_count; i++) {
        if (strcasecmp(g_apps[i].name, name) == 0) return;
    }
    dd_app_t *a = &g_apps[g_app_count++];
    snprintf(a->name, sizeof(a->name), "%s", name);
    snprintf(a->cat,  sizeof(a->cat),  "%s", cat[0] ? cat : "App");
    /* Strip freedesktop field codes (%f, %F, %u, %U, etc.). */
    size_t j = 0;
    for (size_t i = 0; exec[i] && j + 1 < sizeof(a->exec); i++) {
        if (exec[i] == '%' && exec[i + 1]) { i++; continue; }
        a->exec[j++] = exec[i];
    }
    while (j > 0 && a->exec[j - 1] == ' ') j--;
    a->exec[j] = '\0';
}

static void parse_desktop_file(const char *path) {
    FILE *f = fopen(path, "r");
    if (!f) return;
    char line[256], name[48] = {0}, cat[24] = {0}, exec[128] = {0};
    bool in_entry = false, nodisplay = false;

    while (fgets(line, sizeof(line), f)) {
        size_t n = strlen(line);
        while (n > 0 && (line[n - 1] == '\n' || line[n - 1] == '\r')) line[--n] = '\0';
        if (line[0] == '[') {
            in_entry = (strcmp(line, "[Desktop Entry]") == 0);
            continue;
        }
        if (!in_entry) continue;
        if (strncmp(line, "NoDisplay=true", 14) == 0 || strncmp(line, "Hidden=true", 11) == 0) {
            nodisplay = true;
            break;
        }
        if (!name[0] && strncmp(line, "Name=", 5) == 0) {
            snprintf(name, sizeof(name), "%s", line + 5);
        } else if (!exec[0] && strncmp(line, "Exec=", 5) == 0) {
            snprintf(exec, sizeof(exec), "%s", line + 5);
        } else if (!cat[0] && strncmp(line, "Categories=", 11) == 0) {
            const char *c = line + 11;
            const char *semi = strchr(c, ';');
            size_t len = semi ? (size_t)(semi - c) : strlen(c);
            if (len >= sizeof(cat)) len = sizeof(cat) - 1;
            memcpy(cat, c, len);
            cat[len] = '\0';
        }
    }
    fclose(f);
    if (!nodisplay && name[0] && exec[0]) add_app(name, cat, exec);
}

static void scan_dir(const char *dir_path) {
    DIR *d = opendir(dir_path);
    if (!d) return;
    struct dirent *de;
    char full[512];
    while ((de = readdir(d)) != NULL && g_app_count < MAX_APPS) {
        size_t len = strlen(de->d_name);
        if (len < 9 || strcmp(de->d_name + len - 8, ".desktop") != 0) continue;
        snprintf(full, sizeof(full), "%s/%s", dir_path, de->d_name);
        parse_desktop_file(full);
    }
    closedir(d);
}

void dd_apps_scan(void) {
    g_app_count = 0;
    /* Built-in Chart tools always available at top of launcher. */
    add_app("Code Editor", "Built-in", "@editor");
    add_app("Archiver",    "Built-in", "@archiver");
    add_app("Settings",    "Built-in", "@settings");
    add_app("foot",        "Terminal", "foot");

    const char *home = getenv("HOME");
    if (home) {
        char local_dir[256];
        snprintf(local_dir, sizeof(local_dir), "%s/.local/share/applications", home);
        scan_dir(local_dir);
    }
    scan_dir("/usr/share/applications");
}

int32_t dd_apps_count(void) { return g_app_count; }

int32_t dd_apps_name(int32_t idx, dd_bytes_t out) {
    if (idx < 0 || idx >= g_app_count || !out.data || out.len <= 0) return 0;
    int32_t n = (int32_t)strlen(g_apps[idx].name);
    if (n > out.len) n = (int32_t)out.len;
    memcpy(out.data, g_apps[idx].name, (size_t)n);
    return n;
}

int32_t dd_apps_cat(int32_t idx, dd_bytes_t out) {
    if (idx < 0 || idx >= g_app_count || !out.data || out.len <= 0) return 0;
    int32_t n = (int32_t)strlen(g_apps[idx].cat);
    if (n > out.len) n = (int32_t)out.len;
    memcpy(out.data, g_apps[idx].cat, (size_t)n);
    return n;
}

int32_t dd_apps_launch(int32_t idx) {
    if (idx < 0 || idx >= g_app_count) return -1;
    dd_str_t s = { g_apps[idx].exec, (int64_t)strlen(g_apps[idx].exec) };
    return dd_spawn(s);
}
