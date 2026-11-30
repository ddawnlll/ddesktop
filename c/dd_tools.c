/*
 * dd_tools.c - Minimal C I/O for ddesktop's built-in Code Editor and Archiver.
 * Uses standard POSIX FILE* and system bsdtar (libarchive) so ddesktop links
 * zero extra libraries (Ponytail / wu wei).
 */
#define _GNU_SOURCE
#include "dd_tools.h"

#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

static void str_to_c(dd_str_t s, char *buf, size_t cap) {
    size_t n = (s.data && s.len > 0) ? (size_t)s.len : 0;
    if (n >= cap) n = cap - 1;
    if (n > 0) memcpy(buf, s.data, n);
    buf[n] = '\0';
}

int32_t dd_file_read(dd_str_t path, dd_bytes_t out) {
    if (!out.data || out.len <= 0) return -1;
    char p[256];
    str_to_c(path, p, sizeof(p));
    if (!p[0]) return -1;
    FILE *f = fopen(p, "rb");
    if (!f) return -1;
    size_t n = fread(out.data, 1, (size_t)out.len, f);
    fclose(f);
    return (int32_t)n;
}

int32_t dd_file_write(dd_str_t path, dd_str_t data) {
    char p[256];
    str_to_c(path, p, sizeof(p));
    if (!p[0]) return -1;
    FILE *f = fopen(p, "wb");
    if (!f) return -1;
    size_t n = (data.data && data.len > 0) ? fwrite(data.data, 1, (size_t)data.len, f) : 0;
    fclose(f);
    return (int32_t)n;
}

/* Safe fork+execvp runner with no shell interpolation (prevents command injection). */
static int32_t run_argv(char *const argv[]) {
    pid_t pid = fork();
    if (pid < 0) return -1;
    if (pid == 0) {
        int devnull = open("/dev/null", O_RDWR);
        if (devnull >= 0) {
            dup2(devnull, 1);
            dup2(devnull, 2);
            close(devnull);
        }
        execvp(argv[0], argv);
        _exit(127);
    }
    int status = 0;
    if (waitpid(pid, &status, 0) < 0) return -1;
    return (WIFEXITED(status) && WEXITSTATUS(status) == 0) ? 0 : -1;
}

int32_t dd_arc_list(dd_str_t archive_path, dd_bytes_t out) {
    if (!out.data || out.len <= 0) return -1;
    char p[256];
    str_to_c(archive_path, p, sizeof(p));
    if (!p[0]) return -1;

    int pipefd[2];
    if (pipe(pipefd) != 0) return -1;
    pid_t pid = fork();
    if (pid < 0) {
        close(pipefd[0]);
        close(pipefd[1]);
        return -1;
    }
    if (pid == 0) {
        close(pipefd[0]);
        dup2(pipefd[1], 1);
        dup2(pipefd[1], 2);
        close(pipefd[1]);
        char *argv[] = { "bsdtar", "-tvf", p, NULL };
        execvp("bsdtar", argv);
        _exit(127);
    }
    close(pipefd[1]);
    int32_t total = 0;
    while (total < out.len) {
        ssize_t r = read(pipefd[0], out.data + total, (size_t)(out.len - total));
        if (r <= 0) break;
        total += (int32_t)r;
    }
    close(pipefd[0]);
    int status = 0;
    waitpid(pid, &status, 0);
    return (WIFEXITED(status) && WEXITSTATUS(status) == 0) ? total : -1;
}

int32_t dd_arc_extract(dd_str_t archive_path, dd_str_t dest_dir) {
    char p[256], d[256];
    str_to_c(archive_path, p, sizeof(p));
    str_to_c(dest_dir, d, sizeof(d));
    if (!p[0] || !d[0]) return -1;
    char *argv[] = { "bsdtar", "-xf", p, "-C", d, NULL };
    return run_argv(argv);
}

int32_t dd_arc_create(dd_str_t out_archive, dd_str_t src_path) {
    char o[256], s[256];
    str_to_c(out_archive, o, sizeof(o));
    str_to_c(src_path, s, sizeof(s));
    if (!o[0] || !s[0]) return -1;
    char *argv[] = { "bsdtar", "-acf", o, s, NULL };
    return run_argv(argv);
}

int32_t dd_arc_test(dd_str_t archive_path) {
    char p[256];
    str_to_c(archive_path, p, sizeof(p));
    if (!p[0]) return -1;
    char *argv[] = { "bsdtar", "-tf", p, NULL };
    return run_argv(argv);
}
