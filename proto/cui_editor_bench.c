#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <windows.h>
#include <psapi.h>
#include <cui/cui.h>
#include <cui/cui_app.h>

static double cpu_ms(void) {
    FILETIME c, e, k, u;
    if (!GetProcessTimes(GetCurrentProcess(), &c, &e, &k, &u)) return 0;
    ULARGE_INTEGER kk, uu;
    kk.LowPart = k.dwLowDateTime; kk.HighPart = k.dwHighDateTime;
    uu.LowPart = u.dwLowDateTime; uu.HighPart = u.dwHighDateTime;
    return (double)(kk.QuadPart + uu.QuadPart) / 10000.0;
}
static void mem_mb(double *ws, double *peak) {
    PROCESS_MEMORY_COUNTERS pmc;
    memset(&pmc, 0, sizeof pmc);
    pmc.cb = sizeof pmc;
    if (GetProcessMemoryInfo(GetCurrentProcess(), &pmc, sizeof pmc)) {
        *ws = pmc.WorkingSetSize / (1024.0 * 1024.0);
        *peak = pmc.PeakWorkingSetSize / (1024.0 * 1024.0);
    } else { *ws = *peak = 0; }
}
int main(int argc, char **argv) {
    const char *path = argc > 1 ? argv[1] : "testdata/large_3mb.rs";
    int frames = argc > 2 ? atoi(argv[2]) : 200;
    FILE *f = fopen(path, "rb");
    if (!f) { printf("missing file\n"); return 1; }
    fseek(f, 0, SEEK_END); long sz = ftell(f); fseek(f, 0, SEEK_SET);
    size_t cap = 8 * 1024 * 1024;
    char *buf = calloc(1, cap);
    if (fread(buf, 1, (size_t)sz, f) != (size_t)sz) { printf("read fail\n"); return 1; }
    fclose(f);
    cui_app *app = cui_app_create(&(cui_app_desc){
        .title = "CUI code editor bench", .width = 1100, .height = 720,
        .hidden = true, .continuous = true, .no_vsync = true,
        .theme = CUI_THEME_DARK, .renderer = CUI_RENDERER_SOFTWARE });
    if (!app) { printf("app create failed\n"); return 1; }
    double c0 = 0, wall0 = 0;
    int warm = 0, total = 0;
    LARGE_INTEGER freq, t0, t1;
    QueryPerformanceFrequency(&freq);
    while (cui_app_frame(app)) {
        cui_ctx *ui = cui_app_ui(app);
        cui_column(ui, .width = CUI_FILL, .height = CUI_FILL, .pad = 0, .gap = 0) {
            cui_code_editor(ui, "editor", buf, cap, .lang = "rust", .width = CUI_FILL, .height = -1);
        }
        warm++;
        if (warm == 4) {
            c0 = cpu_ms();
            QueryPerformanceCounter(&t0);
        } else if (warm > 4) {
            total++;
            if (total >= frames) {
                double c1 = cpu_ms();
                QueryPerformanceCounter(&t1);
                double wall = (double)(t1.QuadPart - t0.QuadPart) * 1000.0 / (double)freq.QuadPart;
                double ws, peak; mem_mb(&ws, &peak);
                printf("cui_code_editor bench frames=%d cpu_ms_per_frame=%.4f wall_ms_per_frame=%.4f working_set_mb=%.2f peak_working_set_mb=%.2f buf_cap_bytes=%zu\n",
                       total, (c1 - c0) / total, wall / total, ws, peak, cap);
                break;
            }
        }
    }
    cui_app_destroy(app);
    free(buf);
    return 0;
}
