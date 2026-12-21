#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "cui_internal.h"

static double now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec * 1000.0 + ts.tv_nsec / 1e6;
}

static const char *lang_for_name(const char *name) {
    const char *dot = strrchr(name, '.');
    if (strstr(name, "COMMIT_EDITMSG")) return NULL;
    if (strstr(name, "git-rebase-todo")) return NULL;
    if (!dot) return NULL;
    if (!strcmp(dot, ".c")) return "c";
    if (!strcmp(dot, ".cpp")) return "cpp";
    if (!strcmp(dot, ".go")) return "go";
    if (!strcmp(dot, ".js")) return "js";
    if (!strcmp(dot, ".json")) return "json";
    if (!strcmp(dot, ".py")) return "python";
    if (!strcmp(dot, ".rs")) return "rust";
    if (!strcmp(dot, ".sh")) return "shell";
    if (!strcmp(dot, ".sql")) return "sql";
    if (!strcmp(dot, ".html")) return NULL;
    if (!strcmp(dot, ".md")) return NULL;
    if (!strcmp(dot, ".toml")) return NULL;
    if (!strcmp(dot, ".yml")) return NULL;
    if (!strcmp(dot, ".xml")) return NULL;
    return NULL;
}

int main(void) {
    const char *names[] = {
        "COMMIT_EDITMSG","batch.bat","c.c","cpp.cpp","csharp.cs","diff.diff","fsharp.fsx",
        "git-rebase-todo","go.go","html.html","java.java","javascript.js","json.json","lua.lua",
        "markdown.md","odin.odin","powershell.ps1","properties.conf","python.py","ruby.rb",
        "rust.rs","shellscript.sh","sql.sql","toml.toml","xml.xml","yaml.yml","zig.zig"
    };
    int nfiles = sizeof(names)/sizeof(names[0]);
    int covered = 0;
    long total_bytes = 0, total_lines = 0;
    double total_ms = 0;
    for (int f = 0; f < nfiles; f++) {
        char path[512];
        snprintf(path, sizeof path, "Z:/playground/edit/assets/highlighting-tests/%s", names[f]);
        FILE *fp = fopen(path, "rb");
        if (!fp) { printf("MISSING %s\n", names[f]); continue; }
        fseek(fp, 0, SEEK_END);
        long sz = ftell(fp);
        fseek(fp, 0, SEEK_SET);
        char *buf = malloc((size_t)sz + 1);
        fread(buf, 1, (size_t)sz, fp);
        fclose(fp);
        buf[sz] = 0;
        const char *lang = lang_for_name(names[f]);
        long lines = 0, spans = 0;
        for (long i = 0; i < sz; i++) if (buf[i] == '\n') lines++;
        lines++;
        double ms = 0;
        long sp = 0;
        for (int it = 0; it < 20; it++) {
            double t0 = now_ms();
            bool in_block = false;
            long count = 0;
            long i = 0;
            cui__tok toks[256];
            while (i <= sz) {
                if (i == sz && sz > 0 && buf[sz-1] == '\n') break;
                long e = i;
                while (e < sz && buf[e] != '\n') e++;
                int nt = cui__tokenize_lang(lang, buf + i, (int)(e - i), &in_block, toks, 256);
                for (int k = 0; k < nt; k++) {
                    if (toks[k].kind != 0 && toks[k].kind != 8) count++;
                }
                if (e >= sz) break;
                i = e + 1;
            }
            if (it == 0) { ms = now_ms() - t0; sp = count; }
        }
        bool ok = sp > 0;
        if (ok) covered++;
        total_bytes += sz;
        total_lines += lines;
        total_ms += ms;
        printf("%s %s lang=%s bytes=%ld lines=%ld spans=%ld ms=%.3f per80=%.3f\n",
               ok ? "OK" : "MISS", names[f], lang ? lang : "-", sz, lines, sp, ms, ms * 80.0 / lines);
        free(buf);
    }
    printf("TOTAL files=%d covered=%d bytes=%ld lines=%ld ms=%.3f per80=%.3f\n",
           nfiles, covered, total_bytes, total_lines, total_ms, total_ms * 80.0 / total_lines);
    return 0;
}
