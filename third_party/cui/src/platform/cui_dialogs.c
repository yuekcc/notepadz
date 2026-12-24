/* Native file dialogs and URL opening, shared by every backend on a given
 * operating system: Win32 common dialogs, AppleScript on macOS, and zenity or
 * kdialog on Linux and BSD. Android (no dialogs, no URLs from the backend) and
 * iOS (its own delegate provides both) define these in their backend file. */
#include "cui_platform.h"

#if defined(__APPLE__)
#include <TargetConditionals.h>
#endif

#if defined(__ANDROID__) || TARGET_OS_IPHONE
/* both functions are in the android / ios backend */
#elif defined(_WIN32)
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#define COBJMACROS
#include <windows.h>
#include <commdlg.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <shellapi.h>
#include <wchar.h>

/* UTF-8 to UTF-16; always terminated, empty on failure. */
static bool cui__to_wide(const char *s, WCHAR *out, int cap) {
    if (cap <= 0) return false;
    int n = MultiByteToWideChar(CP_UTF8, 0, s ? s : "", -1, out, cap);
    if (n <= 0) { out[0] = 0; return false; }
    out[cap - 1] = 0;
    return true;
}

typedef struct {
    HWND owner;
    const cui_file_dialog_opts *opts;
    const WCHAR *title;
    WCHAR default_name[MAX_PATH * 4];
    char *out;
    size_t cap;
} cui__file_dialog;

/* Runs the Common Item Dialog on an STA thread and writes the
 * chosen UTF-8 path to d->out. Returns S_OK, S_FALSE on cancel, or an HRESULT. */
static DWORD WINAPI cui__file_dialog_thread(void *data) {
    cui__file_dialog *d = data;
    HRESULT com = CoInitializeEx(NULL, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
    if (FAILED(com)) return (DWORD)com;

    IFileDialog *dialog = NULL;
    if (d->opts->kind == CUI_FILE_SAVE) {
        IFileSaveDialog *save = NULL;
        if (SUCCEEDED(CoCreateInstance(&CLSID_FileSaveDialog, NULL, CLSCTX_INPROC_SERVER, &IID_IFileSaveDialog, (void **)&save)) && save)
            dialog = (IFileDialog *)save;
    } else {
        IFileOpenDialog *open = NULL;
        if (SUCCEEDED(CoCreateInstance(&CLSID_FileOpenDialog, NULL, CLSCTX_INPROC_SERVER, &IID_IFileOpenDialog, (void **)&open)) && open)
            dialog = (IFileDialog *)open;
    }
    if (!dialog) { CoUninitialize(); return (DWORD)E_FAIL; }

    IFileDialog_SetTitle(dialog, d->title);

    DWORD flags = 0;
    if (SUCCEEDED(IFileDialog_GetOptions(dialog, &flags))) {
        flags |= FOS_FORCEFILESYSTEM | FOS_PATHMUSTEXIST;
        if (d->opts->kind == CUI_FILE_FOLDER) flags |= FOS_PICKFOLDERS;
        else if (d->opts->kind == CUI_FILE_SAVE) flags |= FOS_OVERWRITEPROMPT | FOS_NOREADONLYRETURN;
        else flags |= FOS_FILEMUSTEXIST;
        IFileDialog_SetOptions(dialog, flags);
    }

    if (d->opts->kind != CUI_FILE_FOLDER && d->opts->filter && *d->opts->filter) {
        WCHAR spec[512];
        int n = 0;
        const char *p = d->opts->filter;
        while (*p && n + 8 < 511) {
            const char *e = strchr(p, ';');
            size_t l = e ? (size_t)(e - p) : strlen(p);
            if (n) spec[n++] = L';';
            if (n + (int)l + 3 >= 511) break;
            spec[n++] = L'*';
            spec[n++] = L'.';
            for (size_t i = 0; i < l; i++) spec[n++] = (WCHAR)(unsigned char)p[i];
            p = e ? e + 1 : p + l;
        }
        spec[n] = 0;
        if (n > 0) {
            WCHAR name[128];
            cui__to_wide(d->opts->filter_name ? d->opts->filter_name : "Files", name, 128);
            COMDLG_FILTERSPEC types[2];
            if (d->opts->kind == CUI_FILE_OPEN) {
                types[0].pszName = L"All files";
                types[0].pszSpec = L"*.*";
                types[1].pszName = name;
                types[1].pszSpec = spec;
            } else {
                types[0].pszName = name;
                types[0].pszSpec = spec;
                types[1].pszName = L"All files";
                types[1].pszSpec = L"*.*";
            }
            IFileDialog_SetFileTypes(dialog, 2, types);
            IFileDialog_SetFileTypeIndex(dialog, 1);
        }
    }

    if (d->default_name[0]) {
        WCHAR *slash1 = wcsrchr(d->default_name, L'\\');
        WCHAR *slash2 = wcsrchr(d->default_name, L'/');
        WCHAR *slash = slash1 > slash2 ? slash1 : slash2;
        if (d->opts->kind == CUI_FILE_SAVE && slash) {
            WCHAR folder[MAX_PATH * 4];
            size_t flen = (size_t)(slash - d->default_name);
            if (flen >= MAX_PATH * 4) flen = MAX_PATH * 4 - 1;
            wmemcpy(folder, d->default_name, flen);
            folder[flen] = 0;
            IShellItem *item = NULL;
            if (SUCCEEDED(SHCreateItemFromParsingName(folder, NULL, &IID_IShellItem, (void **)&item)) && item) {
                IFileDialog_SetFolder(dialog, item);
                IShellItem_Release(item);
            }
            IFileDialog_SetFileName(dialog, slash + 1);
        } else {
            IFileDialog_SetFileName(dialog, d->default_name);
        }
    }

    DWORD result = (DWORD)S_FALSE;
    HRESULT hr = IFileDialog_Show(dialog, d->owner);
    if (SUCCEEDED(hr)) {
        IShellItem *item = NULL;
        if (SUCCEEDED(IFileDialog_GetResult(dialog, &item)) && item) {
            PWSTR path = NULL;
            if (SUCCEEDED(IShellItem_GetDisplayName(item, SIGDN_FILESYSPATH, &path)) && path) {
                if (WideCharToMultiByte(CP_UTF8, 0, path, -1, d->out, (int)d->cap, NULL, NULL) > 0)
                    result = (DWORD)S_OK;
                CoTaskMemFree(path);
            }
            IShellItem_Release(item);
        }
    } else if (hr != HRESULT_FROM_WIN32(ERROR_CANCELLED)) {
        result = (DWORD)hr;
    }

    IFileDialog_Release(dialog);
    CoUninitialize();
    return result;
}

static bool cui__choose_file(cui__file_dialog *d) {
    DWORD result = cui__file_dialog_thread(d);
    if (result == (DWORD)RPC_E_CHANGED_MODE) {
        HANDLE thread = CreateThread(NULL, 0, cui__file_dialog_thread, d, 0, NULL);
        if (!thread) return false;
        while (MsgWaitForMultipleObjects(1, &thread, FALSE, INFINITE, QS_SENDMESSAGE) == WAIT_OBJECT_0 + 1) {
            MSG message;
            PeekMessageW(&message, NULL, 0, 0, PM_NOREMOVE | PM_QS_SENDMESSAGE);
        }
        WaitForSingleObject(thread, INFINITE);
        DWORD code = (DWORD)E_FAIL;
        BOOL finished = GetExitCodeThread(thread, &code);
        CloseHandle(thread);
        result = finished ? code : (DWORD)E_FAIL;
    }
    return result == (DWORD)S_OK;
}

bool cui__plat_file_dialog(cui_app *app, const cui_file_dialog_opts *o, char *out, size_t cap) {
    (void)app;
    cui__file_dialog dialog;
    memset(&dialog, 0, sizeof dialog);
    dialog.owner = GetActiveWindow();
    dialog.opts = o;
    dialog.out = out;
    dialog.cap = cap;
    WCHAR title[256];
    cui__to_wide(o->title ? o->title : (o->kind == CUI_FILE_SAVE ? "Save" : "Open"), title, 256);
    dialog.title = title;
    if (o->default_name) cui__to_wide(o->default_name, dialog.default_name, MAX_PATH * 4);
    return cui__choose_file(&dialog);
}

bool cui__plat_open_url(const char *url) {
    WCHAR w[4096];
    if (!cui__to_wide(url, w, 4096)) return false;
    return (INT_PTR)ShellExecuteW(NULL, L"open", w, NULL, NULL, SW_SHOWNORMAL) > 32;
}

#else
#include <errno.h>
#include <sys/wait.h>
#include <unistd.h>

static void cui__shell_quote(char *dst, size_t cap, const char *src) {
    size_t o = 0;
    if (o + 1 < cap) dst[o++] = '\'';
    for (const char *p = src ? src : ""; *p && o + 5 < cap; p++) {
        if (*p == '\'') { dst[o++] = '\''; dst[o++] = '\\'; dst[o++] = '\''; dst[o++] = '\''; }
        else dst[o++] = *p;
    }
    if (o + 1 < cap) dst[o++] = '\'';
    dst[o] = 0;
}

/* Runs a command and reads the first line of its output (newline stripped). */
static bool cui__run_line(const char *cmd, char *out, size_t cap) {
    FILE *f = popen(cmd, "r");
    if (!f) return false;
    if (!fgets(out, (int)cap, f)) out[0] = 0;
    int status = pclose(f);
    size_t n = strlen(out);
    while (n && (out[n - 1] == '\n' || out[n - 1] == '\r')) out[--n] = 0;
    return status == 0 && n > 0;
}

/* Starts a program without waiting for it and without leaving a zombie:
 * the intermediate child exits at once and the grandchild is reparented. */
static bool cui__spawn_detached(const char *prog, const char *arg) {
    pid_t pid = fork();
    if (pid < 0) return false;
    if (pid == 0) {
        pid_t g = fork();
        if (g == 0) { execlp(prog, prog, arg, (char *)NULL); _exit(127); }
        _exit(g < 0 ? 1 : 0);
    }
    int status = 0;
    while (waitpid(pid, &status, 0) < 0) { if (errno != EINTR) return false; }
    return WIFEXITED(status) && WEXITSTATUS(status) == 0;
}

#if !defined(__APPLE__)
/* 1 present, 0 missing, -1 unknown; looked up once per tool. */
static bool cui__have(const char *tool) {
    static int zenity = -1, kdialog = -1, xdg = -1;
    int *slot = strcmp(tool, "zenity") == 0 ? &zenity : strcmp(tool, "kdialog") == 0 ? &kdialog : &xdg;
    if (*slot < 0) {
        char cmd[256];
        snprintf(cmd, sizeof cmd, "command -v %s >/dev/null 2>&1", tool);
        *slot = system(cmd) == 0;
    }
    return *slot == 1;
}
#endif


#if defined(__APPLE__) && !TARGET_OS_IPHONE
static void cui__applescript_quote(char *dst, size_t cap, const char *src) {
    size_t o = 0;
    for (const char *p = src ? src : ""; *p && o + 3 < cap; p++) {
        if (*p == '"' || *p == '\\') dst[o++] = '\\';
        dst[o++] = *p;
    }
    dst[o] = 0;
}

static bool cui__posix_file_dialog(const cui_file_dialog_opts *o, char *out, size_t cap) {
    char title[300], name[300], script[1400], quoted[1600], cmd[1800];
    cui__applescript_quote(title, sizeof title, o->title ? o->title : (o->kind == CUI_FILE_SAVE ? "Save" : "Open"));
    cui__applescript_quote(name, sizeof name, o->default_name ? o->default_name : "Untitled");
    if (o->kind == CUI_FILE_FOLDER) snprintf(script, sizeof script, "POSIX path of (choose folder with prompt \"%s\")", title);
    else if (o->kind == CUI_FILE_SAVE) snprintf(script, sizeof script, "POSIX path of (choose file name with prompt \"%s\" default name \"%s\")", title, name);
    else {
        char types[300] = "";
        if (o->filter && *o->filter) {
            size_t k = (size_t)snprintf(types, sizeof types, " of type {");
            for (const char *p = o->filter; *p;) {
                const char *e = strchr(p, ';');
                size_t l = e ? (size_t)(e - p) : strlen(p);
                /* the separator, the quoted name, the closing brace and the terminator must all fit */
                size_t need = (p == o->filter ? 0 : 2) + 1 + l + 1 + 1 + 1;
                if (k + need > sizeof types) { types[0] = 0; break; }   /* omit the filter rather than send a broken script */
                k += (size_t)snprintf(types + k, sizeof types - k, "%s\"%.*s\"", p == o->filter ? "" : ", ", (int)l, p);
                p = e ? e + 1 : p + l;
            }
            if (types[0]) snprintf(types + k, sizeof types - k, "}");
        }
        snprintf(script, sizeof script, "POSIX path of (choose file with prompt \"%s\"%s)", title, types);
    }
    cui__shell_quote(quoted, sizeof quoted, script);
    snprintf(cmd, sizeof cmd, "osascript -e %s 2>/dev/null", quoted);
    return cui__run_line(cmd, out, cap);
}

bool cui__plat_open_url(const char *url) { return cui__spawn_detached("open", url); }
#else
static bool cui__posix_file_dialog(const cui_file_dialog_opts *o, char *out, size_t cap) {
    char cmd[2048], title[300], name[600], filter[400];
    cui__shell_quote(title, sizeof title, o->title ? o->title : (o->kind == CUI_FILE_SAVE ? "Save" : "Open"));
    cui__shell_quote(name, sizeof name, o->default_name ? o->default_name : "");
    filter[0] = 0;
    if (cui__have("zenity")) {
        size_t n = (size_t)snprintf(cmd, sizeof cmd, "zenity --file-selection --title=%s", title);
        if (o->kind == CUI_FILE_SAVE) n += (size_t)snprintf(cmd + n, sizeof cmd - n, " --save --confirm-overwrite");
        if (o->kind == CUI_FILE_FOLDER) n += (size_t)snprintf(cmd + n, sizeof cmd - n, " --directory");
        if (o->kind == CUI_FILE_SAVE && o->default_name) n += (size_t)snprintf(cmd + n, sizeof cmd - n, " --filename=%s", name);
        if (o->filter && *o->filter && o->kind != CUI_FILE_FOLDER) {
            char spec[360];
            size_t k = (size_t)snprintf(spec, sizeof spec, "%s |", o->filter_name ? o->filter_name : "Files");
            for (const char *p = o->filter; *p && k + 8 < sizeof spec;) {
                const char *e = strchr(p, ';');
                size_t l = e ? (size_t)(e - p) : strlen(p);
                k += (size_t)snprintf(spec + k, sizeof spec - k, " *.%.*s", (int)l, p);
                p = e ? e + 1 : p + l;
            }
            cui__shell_quote(filter, sizeof filter, spec);
            n += (size_t)snprintf(cmd + n, sizeof cmd - n, " --file-filter=%s", filter);
        }
        snprintf(cmd + n, sizeof cmd - n, " 2>/dev/null");
    } else if (cui__have("kdialog")) {
        const char *mode = o->kind == CUI_FILE_SAVE ? "--getsavefilename" : o->kind == CUI_FILE_FOLDER ? "--getexistingdirectory" : "--getopenfilename";
        char spec[360] = "";
        if (o->filter && *o->filter && o->kind != CUI_FILE_FOLDER) {
            size_t k = 0;
            for (const char *p = o->filter; *p && k + 8 < sizeof spec;) {
                const char *e = strchr(p, ';');
                size_t l = e ? (size_t)(e - p) : strlen(p);
                k += (size_t)snprintf(spec + k, sizeof spec - k, "%s*.%.*s", k ? " " : "", (int)l, p);
                p = e ? e + 1 : p + l;
            }
            if (k >= sizeof spec) k = sizeof spec - 1;   /* snprintf returns the length it wanted, which can pass the end */
            snprintf(spec + k, sizeof spec - k, "|%s", o->filter_name ? o->filter_name : "Files");
            cui__shell_quote(filter, sizeof filter, spec);
        }
        snprintf(cmd, sizeof cmd, "kdialog %s %s %s --title %s 2>/dev/null", mode, o->default_name ? name : "'.'", filter, title);
    } else {
        fprintf(stderr, "cui: install zenity or kdialog for file dialogs\n");
        return false;
    }
    return cui__run_line(cmd, out, cap);
}

bool cui__plat_open_url(const char *url) {
    if (!cui__have("xdg-open")) return false;
    return cui__spawn_detached("xdg-open", url);
}

#endif

bool cui__plat_file_dialog(cui_app *app, const cui_file_dialog_opts *o, char *out, size_t cap) {
    (void)app;
    return cui__posix_file_dialog(o, out, cap);
}
#endif
