package main

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:sys/windows"
import "core:sync"
import "core:thread"
import "core:time"
import cui "../cui"
import data "../data"
import ec "../edit_core"
import hl "../highlight"

APP_TITLE :: "notepadz"

load_user_font :: proc(ui: ^cui.CUI_Ctx, filename: string) -> i32 {
    if local := os.get_env("LOCALAPPDATA", context.temp_allocator); len(local) > 0 {
        path := strings.concatenate({local, `\Microsoft\Windows\Fonts\`, filename}, context.temp_allocator)
        font := cui.cui_font_load_file(ui, strings.clone_to_cstring(path, context.temp_allocator))
        if font >= 0 do return font
    }
    path := strings.concatenate({`C:\Windows\Fonts\`, filename}, context.temp_allocator)
    return cui.cui_font_load_file(ui, strings.clone_to_cstring(path, context.temp_allocator))
}

configure_font :: proc(ui: ^cui.CUI_Ctx) {
    font := load_user_font(ui, "MapleMonoNormalNL-NF-CN-Regular.ttf")
    fallback := load_user_font(ui, "Deng.ttf")
    if font < 0 {
        if fallback < 0 {
            fmt.eprintln("failed to load font: Maple Mono Normal NL NF CN, DengXian")
            return
        }
        font = fallback
    } else if fallback >= 0 {
        cui.cui_font_add_fallback(ui, font, fallback)
    }
    cui.cui_font_set_role(ui, cui.CUI_FONT_BODY, font)
    cui.cui_font_set_role(ui, cui.CUI_FONT_MEDIUM, font)
    cui.cui_font_set_role(ui, cui.CUI_FONT_DISPLAY, font)
    cui.cui_font_set_role(ui, cui.CUI_FONT_MONO, font)
}

input_hook :: proc "c" (ui: ^cui.CUI_Ctx, ev: ^cui.CUI_Input_Event, user: rawptr) -> bool {
    _ = ui
    g := cast(^GUI)user
    if ev.kind == cui.CUI_INPUT_TEXT {
        if ev.text != nil {
            n := min(len(ev.text), len(g.pending_text) - g.pending_text_len)
            p := cast([^]u8)ev.text
            g.pending_text_len += copy(g.pending_text[g.pending_text_len:], p[:n])
        }
    } else if ev.kind == cui.CUI_INPUT_SCROLL {
        g.pending_scroll += ev.delta.y
        g.pending_scroll_x += ev.delta.x
    }
    return false
}

set_status :: proc(g: ^GUI, s: string) {
    g.status_len = copy(g.status_buf[:], transmute([]u8)s)
}

set_status_fmt :: proc(g: ^GUI, format: string, args: ..any) {
    s := fmt.bprintf(g.status_buf[:], format, ..args)
    g.status_len = len(s)
}

update_title :: proc(g: ^GUI) {
    pos := 0
    if ec.text_buffer_is_dirty(&g.buf) {
        pos = append_lit(g.title_buf[:], pos, "* ")
    }
    if g.has_file {
        pos = append_bytes(g.title_buf[:], pos, g.filename[:])
    } else {
        pos = append_lit(g.title_buf[:], pos, "Untitled")
    }
    pos = append_lit(g.title_buf[:], pos, " - ")
    pos = append_lit(g.title_buf[:], pos, APP_TITLE)
    if pos >= len(g.title_buf) - 1 do pos = len(g.title_buf) - 2
    g.title_len = pos
    g.title_buf[pos] = 0
    if pos != g.title_prev_len || string(g.title_buf[:pos]) != string(g.title_prev[:pos]) {
        copy(g.title_prev[:pos], g.title_buf[:pos])
        g.title_prev_len = pos
        cui.cui_app_set_title(g.app, cast(cstring)raw_data(g.title_buf[:]))
    }
}

language_label :: proc "contextless" (lang_id: string) -> string {
    if len(lang_id) == 0 do return "Plain Text"
    for lang in hl.LANGUAGES {
        if lang.id == lang_id do return lang.name
    }
    return lang_id
}

hl_buf_read_forward :: proc(ctx: rawptr, off: int) -> []u8 {
    return ec.text_buffer_read_forward(cast(^ec.Text_Buffer)ctx, off)
}

file_display_name :: proc(g: ^GUI) -> []u8 {
    if !g.has_file || len(g.filename) == 0 do return transmute([]u8)string("Untitled")
    path := g.filename[:]
    start := 0
    for i in 0 ..< len(path) {
        if path[i] == '/' || path[i] == '\\' do start = i + 1
    }
    return path[start:]
}

update_status :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) {
    cur := g.buf.cursor.logical_pos
    buf := g.status_buf[:]
    pos := 0
    x: f32 = 10
    sy := g.viewport.y - STATUS_H
    space_w := text_width(ui, cui.CUI_FONT_BODY, STATUS_FONT_SIZE, "  ")

    seg := pos
    pos = append_lit(buf, pos, "[")
    pos = append_lit(buf, pos, language_label(g.lang_id))
    pos = append_lit(buf, pos, "]")
    w := bytes_width(ui, cui.CUI_FONT_BODY, STATUS_FONT_SIZE, buf[seg:pos])
    g.status_rects[0] = cui.CUI_Rect{x, sy, w, STATUS_H}
    x += w + space_w
    pos = append_lit(buf, pos, "  ")

    seg = pos
    pos = append_lit(buf, pos, "[")
    pos = append_lit(buf, pos, ec.text_buffer_is_crlf(&g.buf) ? "CRLF" : "LF")
    pos = append_lit(buf, pos, "]")
    w = bytes_width(ui, cui.CUI_FONT_BODY, STATUS_FONT_SIZE, buf[seg:pos])
    g.status_rects[1] = cui.CUI_Rect{x, sy, w, STATUS_H}
    x += w + space_w
    pos = append_lit(buf, pos, "  ")

    seg = pos
    pos = append_lit(buf, pos, "[")
    pos = append_bytes(buf, pos, transmute([]u8)ec.text_buffer_encoding(&g.buf))
    pos = append_lit(buf, pos, "]")
    w = bytes_width(ui, cui.CUI_FONT_BODY, STATUS_FONT_SIZE, buf[seg:pos])
    g.status_rects[2] = cui.CUI_Rect{x, sy, w, STATUS_H}
    x += w + space_w
    pos = append_lit(buf, pos, "  ")

    seg = pos
    pos = append_lit(buf, pos, "[")
    if ec.text_buffer_indent_with_tabs(&g.buf) {
        pos = append_lit(buf, pos, "制表符:")
    } else {
        pos = append_lit(buf, pos, "空格:")
    }
    pos = int_bytes(buf, pos, int(ec.text_buffer_tab_size(&g.buf)))
    pos = append_lit(buf, pos, "]")
    w = bytes_width(ui, cui.CUI_FONT_BODY, STATUS_FONT_SIZE, buf[seg:pos])
    g.status_rects[3] = cui.CUI_Rect{x, sy, w, STATUS_H}
    x += w + space_w
    pos = append_lit(buf, pos, "  ")

    pos = int_bytes(buf, pos, int(cur.y) + 1)
    pos = append_lit(buf, pos, ":")
    pos = int_bytes(buf, pos, int(cur.x) + 1)
    if g.read_only do pos = append_lit(buf, pos, " [只读]")
    g.status_len = pos
    if pos < len(g.status_buf) do g.status_buf[pos] = 0

    rb := g.status_right_buf[:]
    rp := 0
    rp = append_lit(rb, rp, "[")
    rp = append_bytes(rb, rp, file_display_name(g))
    if ec.text_buffer_is_dirty(&g.buf) do rp = append_lit(rb, rp, " *")
    rp = append_lit(rb, rp, "]")
    if g.settings_invalid do rp = append_lit(rb, rp, " settings.json invalid")
    g.status_right_len = rp
    if rp < len(g.status_right_buf) do g.status_right_buf[rp] = 0

    if job := g.open_job; job != nil {
        done := sync.atomic_load_explicit(&job.progress_done, .Relaxed)
        total := sync.atomic_load_explicit(&job.progress_total, .Relaxed)
        s := fmt.bprintf(g.status_buf[:len(g.status_buf) - 1], "Opening %s ... %.1f / %.1f MB (Esc to cancel)", job.path, f64(done) / (1024.0 * 1024.0), f64(total) / (1024.0 * 1024.0))
        g.status_len = len(s)
        if g.status_len < len(g.status_buf) do g.status_buf[g.status_len] = 0
        g.status_right_len = 0
    }
}

ASYNC_OPEN_MIN_BYTES :: 32 * 1024 * 1024
HIGHLIGHT_REPLAY_BUDGET_PER_FRAME :: 4096
HIGHLIGHT_FRAME_REPLAY_MS :: 5.0

Open_Job :: struct {
    path: string,
    thread: ^thread.Thread,
    hwnd: windows.HWND,
    progress_done: u64,
    progress_total: u64,
    cancel: u32,
    done: u32,
    ok: bool,
    margin_enabled: bool,
    auto_indent: bool,
    trim_auto_whitespace: bool,
    result: ec.Text_Buffer,
}

open_progress_cb :: proc(ctx: rawptr, done, total: u64) -> bool {
    job := cast(^Open_Job)ctx
    sync.atomic_store_explicit(&job.progress_done, done, .Relaxed)
    sync.atomic_store_explicit(&job.progress_total, total, .Relaxed)
    return sync.atomic_load_explicit(&job.cancel, .Acquire) == 0
}

open_worker_proc :: proc(data: rawptr) {
    job := cast(^Open_Job)data
    tb, ok := ec.text_buffer_new(false)
    if !ok {
        job.ok = false
        sync.atomic_store_explicit(&job.done, 1, .Release)
        if job.hwnd != nil do windows.PostMessageW(job.hwnd, 0, 0, 0)
        return
    }
    ec.text_buffer_set_margin_enabled(&tb, job.margin_enabled)
    ec.text_buffer_set_auto_indent(&tb, job.auto_indent)
    ec.text_buffer_set_trim_auto_whitespace(&tb, job.trim_auto_whitespace)
    ec.text_buffer_set_word_wrap(&tb, false)
    ec.text_buffer_set_indent_with_tabs(&tb, false)
    ec.text_buffer_set_tab_size(&tb, 4)

    success := ec.text_buffer_read_file_path_cb(&tb, job.path, "", false, job, open_progress_cb)
    if sync.atomic_load_explicit(&job.cancel, .Acquire) != 0 do success = false

    if success {
        job.result = tb
        job.ok = true
    } else {
        ec.text_buffer_destroy(&tb)
        job.ok = false
    }
    sync.atomic_store_explicit(&job.done, 1, .Release)
    if job.hwnd != nil do windows.PostMessageW(job.hwnd, 0, 0, 0)
}

cancel_open_job_sync :: proc(g: ^GUI) {
    job := g.open_job
    if job == nil do return
    sync.atomic_store_explicit(&job.cancel, 1, .Release)
    if job.thread != nil do thread.destroy(job.thread)
    if job.ok do ec.text_buffer_destroy(&job.result)
    delete(job.path)
    free(job)
    g.open_job = nil
    g.pending_text_len = 0
}

poll_open_job :: proc(g: ^GUI) -> bool {
    job := g.open_job
    if job == nil do return false
    if sync.atomic_load_explicit(&job.done, .Acquire) == 0 do return true

    thread.destroy(job.thread)
    job.thread = nil
    if job.ok {
        old := g.buf
        g.buf = job.result
        job.result = old
        ec.text_buffer_destroy(&job.result)

        clear(&g.filename)
        append(&g.filename, ..transmute([]u8)job.path)
        g.has_file = true
        g.lang_auto = true
        g.lang_id = hl.language_id_for_path(job.path)
        g.top_line = 0
        g.h_scroll = 0
        g.editor_cols = -1
        hl.cache_clear(&g.hl_cache)
        hl.highlighter_reset(&g.hl_state)
        g.hl_lang_index = -2
        g.read_only = false
        if len(g.project_root) == 0 do quick_invalidate_index(g)
        add_recent_file(g, job.path)
        set_status_fmt(g, "Opened %s", job.path)
    } else {
        cancelled := sync.atomic_load_explicit(&job.cancel, .Acquire) != 0
        if cancelled {
            set_status(g, "Open cancelled")
        } else {
            set_status_fmt(g, "Open failed: %s", job.path)
        }
    }
    delete(job.path)
    free(job)
    g.open_job = nil
    g.pending_text_len = 0
    return false
}

gui_open_path :: proc(g: ^GUI, path: string) -> bool {
    if g.open_job != nil do cancel_open_job_sync(g)

    size64: i64 = 0
    f, err := os.open(path, os.O_RDONLY)
    if err != nil {
        set_status_fmt(g, "Open failed: %s", path)
        return false
    }
    sz, serr := os.file_size(f)
    _ = os.close(f)
    if serr == nil && sz > 0 do size64 = sz

    if size64 >= ASYNC_OPEN_MIN_BYTES {
        job := new(Open_Job)
        job.path = strings.clone(path, context.allocator)
        job.hwnd = cast(windows.HWND)cui.cui_app_native_window(g.app)
        job.margin_enabled = g.buf.margin_enabled
        job.auto_indent = g.buf.auto_indent
        job.trim_auto_whitespace = g.buf.trim_auto_whitespace
        job.thread = thread.create_and_start_with_data(rawptr(job), open_worker_proc)
        if job.thread != nil {
            g.open_job = job
            set_status_fmt(g, "Opening %s", path)
            return true
        }
        delete(job.path)
        free(job)
    }

    if !ec.text_buffer_read_file_path(&g.buf, path, "", false) {
        set_status_fmt(g, "Open failed: %s", path)
        return false
    }
    clear(&g.filename)
    append(&g.filename, ..transmute([]u8)path)
    g.has_file = true
    g.lang_auto = true
    g.lang_id = hl.language_id_for_path(path)
    g.top_line = 0
    g.h_scroll = 0
    g.editor_cols = -1
    hl.cache_clear(&g.hl_cache)
    hl.highlighter_reset(&g.hl_state)
    g.hl_lang_index = -2
    g.read_only = false
    if len(g.project_root) == 0 do quick_invalidate_index(g)
    add_recent_file(g, path)
    set_status_fmt(g, "Opened %s", path)
    return true
}

gui_save_path :: proc(g: ^GUI, path: string) -> bool {
    if !ec.text_buffer_write_file_path(&g.buf, path) {
        set_status_fmt(g, "Save failed: %s", path)
        return false
    }
    clear(&g.filename)
    append(&g.filename, ..transmute([]u8)path)
    g.has_file = true
    if g.lang_auto do g.lang_id = hl.language_id_for_path(path)
    if len(g.project_root) == 0 do quick_invalidate_index(g)
    add_recent_file(g, path)
    set_status_fmt(g, "Saved %s", path)
    return true
}

gui_save :: proc(g: ^GUI) {
    if g.has_file {
        gui_save_path(g, string(g.filename[:]))
    } else {
        gui_save_as(g)
    }
}

gui_new_file :: proc(g: ^GUI) {
    if g.open_job != nil do cancel_open_job_sync(g)
    if !ec.text_buffer_read_file_bytes(&g.buf, nil, "UTF-8", true) do return
    clear(&g.filename)
    g.has_file = false
    g.lang_auto = true
    g.lang_id = ""
    g.top_line = 0
    g.h_scroll = 0
    hl.cache_clear(&g.hl_cache)
    hl.highlighter_reset(&g.hl_state)
    g.hl_lang_index = -2
    g.editor_cols = -1
    g.find_open = false
    g.replace_open = false
    g.focus_field = 0
    g.read_only = false
    if len(g.project_root) == 0 do quick_invalidate_index(g)
    set_status(g, "New file")
}

gui_open_dialog :: proc(g: ^GUI) {
    opts := cui.CUI_File_Dialog_Opts{
        kind = cui.CUI_FILE_OPEN,
        title = "Open file",
        filter_name = "Text / source",
        filter = "txt;rs;odin;c;h;cpp;go;py;js;json;md;sql;sh;toml;yaml;yml;xml;ini;conf",
    }
    buf: [1024]u8
    if cui.cui_app_file_dialog(g.app, &opts, &buf[0], len(buf)) {
        path := string(buf[:len(cast(cstring)&buf[0])])
        _ = gui_open_path(g, path)
    }
}

gui_save_as :: proc(g: ^GUI) {
    opts := cui.CUI_File_Dialog_Opts{
        kind = cui.CUI_FILE_SAVE,
        title = "Save file as",
        filter_name = "Text / source",
        filter = "txt;rs;odin;c;h;cpp;go;py;js;json;md;sql;sh;toml;yaml;yml;xml;ini;conf",
    }
    buf: [1024]u8
    if cui.cui_app_file_dialog(g.app, &opts, &buf[0], len(buf)) {
        path := string(buf[:len(cast(cstring)&buf[0])])
        _ = gui_save_path(g, path)
    }
}

gui_find_next :: proc(g: ^GUI) {
    if len(g.pattern) == 0 do return
    if ec.text_buffer_find_and_select(&g.buf, string(g.pattern[:]), g.opts) {
        set_status(g, "Found")
        cur_y := int(g.buf.cursor.logical_pos.y)
        if cur_y < g.top_line do g.top_line = cur_y
    } else {
        set_status(g, "Search error")
    }
}

gui_replace_one :: proc(g: ^GUI) {
    if len(g.pattern) == 0 do return
    if g.read_only {
        set_status(g, "Read-only")
        return
    }
    if ec.text_buffer_find_and_replace(&g.buf, string(g.pattern[:]), g.opts, g.replacement[:]) {
        set_status(g, "Replaced")
    } else {
        set_status(g, "Search error")
    }
}

gui_replace_all :: proc(g: ^GUI) {
    if len(g.pattern) == 0 do return
    if g.read_only {
        set_status(g, "Read-only")
        return
    }
    if ec.text_buffer_find_and_replace_all(&g.buf, string(g.pattern[:]), g.opts, g.replacement[:]) {
        set_status(g, "Replaced all")
    } else {
        set_status(g, "Search error")
    }
}

gui_copy_cut :: proc(g: ^GUI, ui: ^cui.CUI_Ctx, do_delete: bool) {
    out, has := ec.text_buffer_extract_selection_public(&g.buf, do_delete)
    if !has {
        if len(out) > 0 do delete(out)
        return
    }
    text := strings.clone_to_cstring(string(out[:]), context.temp_allocator)
    cui.cui_set_clipboard_text(ui, text)
    if len(out) > 0 do delete(out)
    set_status(g, do_delete ? "Cut" : "Copied")
}

gui_paste :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) {
    cs := cui.cui_get_clipboard_text(ui)
    if cs == nil do return
    n := len(cs)
    if n == 0 do return
    ec.text_buffer_write_raw(&g.buf, (cast([^]u8)cs)[:n])
    set_status(g, "Pasted")
}

gui_undo_redo :: proc(g: ^GUI, redo: bool) {
    if redo {
        ec.text_buffer_redo(&g.buf)
    } else {
        ec.text_buffer_undo(&g.buf)
    }
}

gui_do_find_action :: proc(g: ^GUI, action: int) {
    switch action {
    case 0:
        gui_find_next(g)
    case 1:
        gui_replace_one(g)
    case 2:
        gui_replace_all(g)
    case 3:
        g.find_open = false
        g.focus_field = 0
        set_status(g, "Closed find")
    }
}

@(private)
main_gui: ^GUI

gui_request_quit :: proc(g: ^GUI) {
    if g.open_job != nil do cancel_open_job_sync(g)
    if ec.text_buffer_is_dirty(&g.buf) {
        g.menu_open = .None
        g.picker = .None
        g.quit_prompt_open = true
        return
    }
    cui.cui_app_quit(g.app)
}

gui_quit_save_and_exit :: proc(g: ^GUI) {
    gui_save(g)
    if ec.text_buffer_is_dirty(&g.buf) do return
    g.quit_prompt_open = false
    cui.cui_app_quit(g.app)
}

main_open_quit_prompt :: proc() -> bool {
    g := main_gui
    if g == nil do return false
    if g.open_job != nil do cancel_open_job_sync(g)
    if !g.quit_prompt_open && !ec.text_buffer_is_dirty(&g.buf) do return false
    g.menu_open = .None
    g.picker = .None
    g.quit_prompt_open = true
    cui.cui_request_redraw(cui.cui_app_ui(g.app))
    return true
}

toggle_wrap :: proc(g: ^GUI) {
    g.wrap_enabled = !g.wrap_enabled
    set_status(g, g.wrap_enabled ? "Wrap on" : "Wrap off")
}

picker_selected_language :: proc(g: ^GUI) -> int {
    if g.lang_auto do return 0
    if g.lang_id == "" do return 1
    for lang, i in hl.LANGUAGES {
        if lang.id == g.lang_id do return i + 2
    }
    return -1
}

picker_selected_index :: proc(g: ^GUI) -> int {
    switch g.picker {
    case .Language:
        return picker_selected_language(g)
    case .LineEnding:
        return ec.text_buffer_is_crlf(&g.buf) ? 1 : 0
    case .Encoding:
        enc := ec.text_buffer_encoding(&g.buf)
        for name, i in ENCODING_NAMES {
            if name == enc do return i
        }
        return -1
    case .Indent:
    case .None:
    }
    return -1
}

open_picker :: proc(g: ^GUI, kind: Picker_Kind) {
    g.menu_open = .None
    g.picker = kind
    g.picker_scroll = 0
}

apply_picker_item :: proc(g: ^GUI, index: int) {
    switch g.picker {
    case .Language:
        if index == 0 {
            g.lang_auto = true
            g.lang_id = g.has_file ? hl.language_id_for_path(string(g.filename[:])) : ""
        } else if index == 1 {
            g.lang_auto = false
            g.lang_id = ""
        } else if index - 2 < len(hl.LANGUAGES) {
            g.lang_auto = false
            g.lang_id = hl.LANGUAGES[index - 2].id
        }
    case .LineEnding:
        ec.text_buffer_normalize_newlines(&g.buf, index == 1)
    case .Encoding:
        if index >= 0 && index < len(ENCODING_NAMES) {
            enc := ENCODING_NAMES[index]
            switch g.encoding_action {
            case .Set:
                ec.text_buffer_set_encoding(&g.buf, enc)
            case .Reopen:
                _ = gui_reopen_with_encoding(g, enc)
            case .Save:
                ec.text_buffer_set_encoding(&g.buf, enc)
                gui_save(g)
            }
        }
    case .Indent:
    case .None:
    }
    g.picker = .None
}

handle_picker :: proc(g: ^GUI, ui: ^cui.CUI_Ctx, mx, my: f32, clicked: bool) -> bool {
    if g.picker == .None do return false
    g.pending_text_len = 0
    if cui.cui_key_pressed(ui, cui.CUI_KEY_ESCAPE) {
        g.picker = .None
        return true
    }
    if g.picker == .Language && (g.pending_scroll > 0.01 || g.pending_scroll < -0.01) {
        steps := int(g.pending_scroll * 3.0)
        if steps == 0 do steps = g.pending_scroll > 0 ? 1 : -1
        max_scroll := picker_max_scroll(ui, g)
        scroll := g.picker_scroll - steps
        if scroll < 0 do scroll = 0
        if scroll > max_scroll do scroll = max_scroll
        g.picker_scroll = scroll
        g.pending_scroll = 0
    }
    if !clicked do return true
    if g.picker == .Indent {
        p := picker_panel_rect(ui, g, .Indent, g.viewport)
        if !in_rect(p, mx, my) {
            g.picker = .None
            return true
        }
        for which in 0 ..< 2 {
            if in_rect(indent_choice_rect(ui, g, which), mx, my) {
                ec.text_buffer_set_indent_with_tabs(&g.buf, which == 0)
                g.picker = .None
                return true
            }
        }
        for n in 1 ..= 8 {
            if in_rect(indent_size_rect(ui, g, n), mx, my) {
                _ = ec.text_buffer_set_tab_size(&g.buf, ec.Coord(n))
                g.picker = .None
                return true
            }
        }
        return true
    }
    index := picker_item_at(ui, g, mx, my)
    if index >= 0 {
        apply_picker_item(g, index)
        return true
    }
    p := picker_panel_rect(ui, g, g.picker, g.viewport)
    if !in_rect(p, mx, my) {
        g.picker = .None
    }
    return true
}

handle_find_click :: proc(g: ^GUI, ui: ^cui.CUI_Ctx, x, y: f32) -> bool {
    if !g.find_open do return false
    vw := g.viewport.x
    fy := TITLE_H + menu_bar_height(g)
    // fields
    f0 := find_field_rect(ui, vw, 0)
    f0.y += fy
    if in_rect(f0, x, y) {
        g.focus_field = 1
        return true
    }
    if g.replace_open {
        f1 := find_field_rect(ui, vw, 1)
        f1.y += fy
        if in_rect(f1, x, y) {
            g.focus_field = 2
            return true
        }
    }
    // toggles / buttons
    if in_rect(shift_rect(find_btn_rect(ui, vw, 0), 0, fy), x, y) {
        g.opts.match_case = !g.opts.match_case
        return true
    }
    if in_rect(shift_rect(find_btn_rect(ui, vw, 1), 0, fy), x, y) {
        g.opts.whole_word = !g.opts.whole_word
        return true
    }
    if in_rect(shift_rect(find_btn_rect(ui, vw, 2), 0, fy), x, y) {
        g.opts.use_regex = !g.opts.use_regex
        return true
    }
    if in_rect(shift_rect(find_btn_rect(ui, vw, 3), 0, fy), x, y) {
        gui_do_find_action(g, 0)
        return true
    }
    if in_rect(shift_rect(find_btn_rect(ui, vw, 4), 0, fy), x, y) {
        gui_do_find_action(g, 3)
        return true
    }
    if g.replace_open {
        if in_rect(shift_rect(find_btn_rect(ui, vw, 5), 0, fy), x, y) {
            gui_do_find_action(g, 1)
            return true
        }
        if in_rect(shift_rect(find_btn_rect(ui, vw, 6), 0, fy), x, y) {
            gui_do_find_action(g, 2)
            return true
        }
    }
    return false
}

shift_rect :: proc(r: cui.CUI_Rect, dx, dy: f32) -> cui.CUI_Rect {
    return cui.CUI_Rect{r.x + dx, r.y + dy, r.w, r.h}
}

rune_approx_width :: proc(r: rune) -> int {
    if r == '\t' do return 0
    p := ec.ucd_grapheme_cluster_lookup(r)
    w := ec.ucd_grapheme_cluster_character_width(p, 1)
    if w < 0 do w = 0
    if w > 2 do w = 2
    return w
}

row_for_mouse :: proc(g: ^GUI, mx, my: f32) -> (row: ^Row_Render, col: int, ok: bool) {
    if len(g.rows) == 0 do return nil, 0, false
    if mx < g.editor_rect.x || mx >= g.editor_rect.x + g.editor_rect.w do return nil, 0, false
    if my < g.editor_rect.y || my >= g.editor_rect.y + g.editor_rect.h do return nil, 0, false
    ri := int((my - g.editor_rect.y) / ROW_H)
    if ri < 0 || ri >= g.rows_len do return nil, 0, false
    code_left := g.editor_rect.x + f32(g.margin_cols) * g.cell_w
    col = int((mx - code_left) / g.cell_w + 0.5) + g.h_scroll
    if col < 0 do col = 0
    return &g.rows[ri], col, true
}

offset_for_row_col :: proc(g: ^GUI, row: ^Row_Render, target_col: int) -> int {
    lc := ec.text_buffer_line_cursor_at(&g.buf, ec.Coord(row.logical_y))
    line, line_start, ok := ec.text_buffer_line_cursor_next(&g.buf, &lc, &g.read_scratch)
    if !ok do return 0
    if row.seg_start >= len(line) do return line_start + row.seg_start
    seg := line[row.seg_start:min(row.seg_end, len(line))]
    tab_size := int(ec.text_buffer_tab_size(&g.buf))
    if tab_size < 1 do tab_size = 1
    it := ec.Utf8_Chars{source = seg, offset = 0}
    gcol := ec.Coord(row.col_start)
    vcol := 0
    for {
        off := it.offset
        r, ok := ec.utf8_chars_next(&it)
        if !ok do break
        if r == '\t' {
            sp := tab_size - int(gcol % ec.Coord(tab_size))
            if sp < 1 do sp = tab_size
            if target_col < vcol + sp do return line_start + row.seg_start + off
            vcol += sp
            gcol += ec.Coord(sp)
        } else {
            w := rune_approx_width(r)
            if w < 1 && r >= 0x20 do w = 1
            if target_col < vcol + w do return line_start + row.seg_start + off
            vcol += w
            gcol += ec.Coord(w)
        }
    }
    return line_start + row.seg_start + len(seg)
}

set_selection_offsets :: proc(g: ^GUI, anchor_off, focus_off: int) {
    ec.text_buffer_cursor_move_to_offset(&g.buf, anchor_off)
    ec.text_buffer_selection_update_offset(&g.buf, focus_off)
}

handle_editor_click :: proc(g: ^GUI, mx, my: f32, extend: bool) {
    row, col, ok := row_for_mouse(g, mx, my)
    if !ok do return
    off := offset_for_row_col(g, row, col)
    if extend {
        if g.drag_word {
            wb, we := ec.word_select(ec.text_buffer_doc(&g.buf), off)
            if off < g.drag_word_beg {
                set_selection_offsets(g, g.drag_word_end, wb)
            } else if off > g.drag_word_end {
                set_selection_offsets(g, g.drag_word_beg, we)
            } else {
                set_selection_offsets(g, g.drag_word_beg, g.drag_word_end)
            }
        } else {
            ec.text_buffer_selection_update_offset(&g.buf, off)
        }
    } else {
        ec.text_buffer_cursor_move_to_offset(&g.buf, off)
    }
}

handle_editor_double_click :: proc(g: ^GUI, mx, my: f32) {
    row, col, ok := row_for_mouse(g, mx, my)
    if !ok do return
    off := offset_for_row_col(g, row, col)
    ec.text_buffer_cursor_move_to_offset(&g.buf, off)
    ec.text_buffer_select_word(&g.buf)
    beg, end, has := ec.text_buffer_selection_range(&g.buf)
    if has {
        g.drag_word_beg = beg.offset
        g.drag_word_end = end.offset
    } else {
        g.drag_word_beg = off
        g.drag_word_end = off
    }
}

process_pending_text :: proc(g: ^GUI) {
    if g.pending_text_len == 0 do return
    filtered := make([dynamic]u8, context.temp_allocator)
    for i in 0 ..< g.pending_text_len {
        c := g.pending_text[i]
        if c < 32 || c == 127 do continue
        append(&filtered, c)
    }
    g.pending_text_len = 0
    if len(filtered) == 0 do return
    if g.find_open && g.focus_field == 1 {
        append(&g.pattern, ..filtered[:])
        return
    }
    if g.find_open && g.focus_field == 2 {
        append(&g.replacement, ..filtered[:])
        return
    }
    if g.read_only || g.open_job != nil do return
    ec.text_buffer_write_canon(&g.buf, filtered[:])
}

remove_last_utf8_rune :: proc(field: ^[dynamic]u8) {
    n := len(field^)
    if n == 0 do return
    i := n - 1
    for i > 0 && (field[i] & 0xC0) == 0x80 do i -= 1
    resize(field, i)
}

gui_move_horizontal :: proc(g: ^GUI, delta: ec.Coord, ctrl, shift: bool) {
    movement := ec.Cursor_Movement.Grapheme
    if ctrl do movement = .Word
    if shift {
        ec.text_buffer_selection_update_delta(&g.buf, movement, delta)
    } else {
        ec.text_buffer_cursor_move_delta(&g.buf, movement, delta)
    }
}

handle_titlebar_click :: proc(g: ^GUI, mx, my: f32) -> bool {
    if in_rect(title_close_rect(g.viewport.x), mx, my) {
        gui_request_quit(g)
    } else if in_rect(title_max_rect(g.viewport.x), mx, my) {
        if g.maximized {
            cui.cui_app_restore(g.app)
        } else {
            cui.cui_app_maximize(g.app)
        }
    } else if in_rect(title_min_rect(g.viewport.x), mx, my) {
        cui.cui_app_minimize(g.app)
    } else {
        return false
    }
    g.menu_open = .None
    return true
}

handle_gui :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) {
    poll_open_job(g)
    if g.open_job != nil do cui.cui_request_redraw(ui)
    if quick_poll_index_job(g) {
        cui.cui_request_redraw(ui)
    }
    if g.index_job != nil do cui.cui_request_redraw(ui)

    // viewport and mouse wheel
    g.viewport = cui.cui_viewport_size(ui)
    mouse := cui.cui_mouse_pos(ui)
    g.mouse_x = mouse.x
    g.mouse_y = mouse.y
    mx := mouse.x
    my := mouse.y

    if g.quit_prompt_open {
        g.pending_text_len = 0
        g.pending_scroll = 0
        g.pending_scroll_x = 0
        if cui.cui_key_pressed(ui, cui.CUI_KEY_ESCAPE) {
            g.quit_prompt_open = false
            return
        }
        if cui.cui_key_pressed(ui, cui.CUI_KEY_ENTER) {
            gui_quit_save_and_exit(g)
            return
        }
        if cui.cui_mouse_clicked(ui, cui.CUI_MOUSE_LEFT) {
            if in_rect(quit_btn_rect(g.viewport, 0), mx, my) {
                gui_quit_save_and_exit(g)
            } else if in_rect(quit_btn_rect(g.viewport, 1), mx, my) {
                g.quit_prompt_open = false
                cui.cui_app_quit(g.app)
            } else if in_rect(quit_btn_rect(g.viewport, 2), mx, my) {
                g.quit_prompt_open = false
            }
        }
        return
    }

    if g.about_open {
        g.pending_text_len = 0
        g.pending_scroll = 0
        if cui.cui_key_pressed(ui, cui.CUI_KEY_ESCAPE) || cui.cui_key_pressed(ui, cui.CUI_KEY_ENTER) {
            g.about_open = false
            return
        }
        if cui.cui_mouse_clicked(ui, cui.CUI_MOUSE_LEFT) && in_rect(about_ok_rect(g.viewport), mx, my) {
            g.about_open = false
        }
        return
    }

    clicked := cui.cui_mouse_clicked(ui, cui.CUI_MOUSE_LEFT)
    g.maximized = cui.cui_app_window_state(g.app) == cui.CUI_WINDOW_MAXIMIZED
    if g.quick.mode != .None {
        _ = quick_handle_input(g, ui, mx, my, clicked)
        return
    }
    title_handled := false
    if clicked && my < TITLE_H {
        title_handled = handle_titlebar_click(g, mx, my)
        g.dragging = false
    }
    if !title_handled && handle_picker(g, ui, mx, my, clicked) do return

    scroll_x := g.pending_scroll_x
    scroll_y := g.pending_scroll
    if !g.wrap_enabled && scroll_x == 0 && scroll_y != 0 && (cui.cui_key_mods(ui) & cui.CUI_MOD_SHIFT) != 0 {
        scroll_x = scroll_y
        scroll_y = 0
    }
    if scroll_x > 0.01 || scroll_x < -0.01 {
        steps := int(scroll_x * 3.0)
        if steps == 0 do steps = scroll_x > 0 ? 1 : -1
        if !g.wrap_enabled {
            g.h_scroll -= steps
            if g.h_scroll < 0 do g.h_scroll = 0
        }
        g.pending_scroll_x = 0
    }
    if scroll_y > 0.01 || scroll_y < -0.01 {
        steps := int(scroll_y * 3.0)
        if steps == 0 do steps = scroll_y > 0 ? 1 : -1
        g.top_line -= steps
        ll := int(ec.text_buffer_logical_line_count(&g.buf))
        if g.top_line < 0 do g.top_line = 0
        if g.top_line >= ll do g.top_line = ll - 1
    }
    g.pending_scroll = 0

    if g.open_job == nil do process_pending_text(g)

    // mouse clicks
    mouse_down := cui.cui_mouse_down(ui, cui.CUI_MOUSE_LEFT)
    if clicked {
        handled_click := title_handled
        if !handled_click {
            title_idx := g.menu_visible ? menu_hit_title(ui, g.viewport.x, mx, my) : -1
            if title_idx >= 0 {
                mk := menu_kind_at(title_idx)
                if g.menu_open == mk {
                    g.menu_open = .None
                } else {
                    g.menu_open = mk
                }
                handled_click = true
                g.dragging = false
            } else if g.menu_open != .None {
                item_idx := menu_hit_item(ui, g.menu_open, g.viewport.x, mx, my)
                menu := g.menu_open
                g.menu_open = .None
                if item_idx >= 0 {
                    mg := Menu_Group(u8(menu))
                    if cmd := menu_command_at(mg, item_idx); cmd != nil {
                        _ = run_command(g, ui, cmd)
                    }
                }
                handled_click = true
                g.dragging = false
            }
        }
        if !handled_click && handle_find_click(g, ui, mx, my) {
            handled_click = true
            g.dragging = false
        }
        if !handled_click {
            for i in 0 ..< 4 {
                if in_rect(g.status_rects[i], mx, my) {
                    switch i {
                    case 0: open_picker(g, .Language)
                    case 1: open_picker(g, .LineEnding)
                    case 2: open_picker(g, .Encoding)
                    case 3: open_picker(g, .Indent)
                    }
                    handled_click = true
                    g.dragging = false
                    break
                }
            }
        }
        if !handled_click && g.open_job == nil {
            if mx >= g.editor_rect.x && mx < g.editor_rect.x + g.editor_rect.w &&
               my >= g.editor_rect.y && my < g.editor_rect.y + g.editor_rect.h {
                g.focus_field = 0
                if cui.cui_mouse_click_count(ui) >= 2 {
                    handle_editor_double_click(g, mx, my)
                    g.drag_word = true
                } else {
                    handle_editor_click(g, mx, my, false)
                    g.drag_word = false
                }
                g.dragging = true
            }
        }
    } else if g.dragging && mouse_down {
        handle_editor_click(g, mx, my, true)
    } else if !mouse_down {
        g.dragging = false
        g.drag_word = false
    }

    if g.menu_open != .None && cui.cui_key_pressed(ui, cui.CUI_KEY_ESCAPE) {
        g.menu_open = .None
        return
    }

    if g.open_job != nil {
        if cui.cui_key_pressed(ui, cui.CUI_KEY_ESCAPE) {
            sync.atomic_store_explicit(&g.open_job.cancel, 1, .Release)
        } else {
            for &cmd in ALL_COMMANDS {
                if cmd.id != .Quit do continue
                if shortcut_matches(ui, cmd.shortcut) {
                    cmd.run(g, ui)
                    break
                }
            }
        }
        g.pending_text_len = 0
        return
    }

    // keyboard shortcuts come from the single command registry
    if dispatch_shortcut_commands(g, ui) {
        g.pending_text_len = 0
        return
    }

    // find field keys
    if g.find_open && g.focus_field != 0 {
        if cui.cui_key_pressed(ui, cui.CUI_KEY_ESCAPE) {
            g.find_open = false
            g.focus_field = 0
            set_status(g, "Closed find")
            return
        }
        if cui.cui_key_pressed(ui, cui.CUI_KEY_TAB) {
            if g.replace_open {
                g.focus_field = g.focus_field == 1 ? 2 : 1
            }
            return
        }
        if cui.cui_key_pressed(ui, cui.CUI_KEY_BACKSPACE) {
            if g.focus_field == 1 {
                remove_last_utf8_rune(&g.pattern)
            } else {
                remove_last_utf8_rune(&g.replacement)
            }
            return
        }
        if cui.cui_key_pressed(ui, cui.CUI_KEY_ENTER) {
            if (cui.cui_key_mods(ui) & cui.CUI_MOD_CTRL) != 0 {
                gui_replace_all(g)
            } else if g.focus_field == 1 {
                gui_find_next(g)
            } else {
                gui_replace_one(g)
            }
            return
        }
        return
    }

    if cui.cui_key_pressed(ui, cui.CUI_KEY_ESCAPE) {
        ec.text_buffer_clear_selection(&g.buf)
        if g.find_open {
            g.find_open = false
            g.focus_field = 0
        }
    }

    mods := cui.cui_key_mods(ui)
    ctrl := (mods & cui.CUI_MOD_CTRL) != 0
    shift := (mods & cui.CUI_MOD_SHIFT) != 0

    if cui.cui_key_pressed(ui, cui.CUI_KEY_LEFT) {
        gui_move_horizontal(g, -1, ctrl, shift)
    }
    if cui.cui_key_pressed(ui, cui.CUI_KEY_RIGHT) {
        gui_move_horizontal(g, 1, ctrl, shift)
    }
    cur: ec.Point
    if cui.cui_key_pressed(ui, cui.CUI_KEY_UP) {
        cur = g.buf.cursor.logical_pos
        target := ec.Point{cur.x, max(cur.y - 1, 0)}
        if shift {
            ec.text_buffer_selection_update_logical(&g.buf, target)
        } else {
            ec.text_buffer_cursor_move_to_logical(&g.buf, target)
        }
    }
    if cui.cui_key_pressed(ui, cui.CUI_KEY_DOWN) {
        cur = g.buf.cursor.logical_pos
        ll := ec.text_buffer_logical_line_count(&g.buf)
        target := ec.Point{cur.x, min(cur.y + 1, ll - 1)}
        if shift {
            ec.text_buffer_selection_update_logical(&g.buf, target)
        } else {
            ec.text_buffer_cursor_move_to_logical(&g.buf, target)
        }
    }
    if cui.cui_key_pressed(ui, cui.CUI_KEY_HOME) {
        target: ec.Point
        if ctrl {
            target = ec.Point{0, 0}
        } else {
            cur = g.buf.cursor.logical_pos
            target = ec.Point{0, cur.y}
        }
        if shift {
            ec.text_buffer_selection_update_logical(&g.buf, target)
        } else {
            ec.text_buffer_cursor_move_to_logical(&g.buf, target)
        }
    }
    if cui.cui_key_pressed(ui, cui.CUI_KEY_END) {
        target: ec.Point
        if ctrl {
            target = ec.POINT_MAX
        } else {
            cur = g.buf.cursor.logical_pos
            target = ec.Point{9223372036854775807, cur.y}
        }
        if shift {
            ec.text_buffer_selection_update_logical(&g.buf, target)
        } else {
            ec.text_buffer_cursor_move_to_logical(&g.buf, target)
        }
    }
    if cui.cui_key_pressed(ui, cui.CUI_KEY_PAGE_UP) || cui.cui_key_pressed(ui, cui.CUI_KEY_PAGE_DOWN) {
        page := int(g.editor_rect.h / ROW_H)
        if page < 1 do page = 1
        dy := cui.cui_key_pressed(ui, cui.CUI_KEY_PAGE_UP) ? -ec.Coord(page - 1) : ec.Coord(page - 1)
        cur = g.buf.cursor.logical_pos
        ll := ec.text_buffer_logical_line_count(&g.buf)
        ny := max(min(cur.y + dy, ll - 1), 0)
        target := ec.Point{cur.x, ny}
        if shift {
            ec.text_buffer_selection_update_logical(&g.buf, target)
        } else {
            ec.text_buffer_cursor_move_to_logical(&g.buf, target)
        }
        g.top_line = max(int(ny) - page / 2, 0)
    }
    if !g.read_only {
        if cui.cui_key_pressed(ui, cui.CUI_KEY_BACKSPACE) {
            ec.text_buffer_backspace_with_auto_unindent(&g.buf, ctrl ? .Word : .Grapheme)
        }
        if cui.cui_key_pressed(ui, cui.CUI_KEY_DELETE) {
            ec.text_buffer_delete(&g.buf, ctrl ? .Word : .Grapheme, 1)
        }
        if cui.cui_key_pressed(ui, cui.CUI_KEY_ENTER) {
            ec.text_buffer_write_canon(&g.buf, transmute([]u8)string("\n"))
        }
    }
}

next_row_slot :: proc(g: ^GUI, idx: int) -> ^Row_Render {
    if idx >= len(g.rows) {
        r := Row_Render{display = make([dynamic]u8), tokens = make([dynamic]Token_Render), sel_start_col = -1, sel_end_col = -1, cursor_col = -1}
        append(&g.rows, r)
    }
    row := &g.rows[idx]
    clear(&row.display)
    clear(&row.tokens)
    row.logical_y = 0
    row.line_no = 0
    row.seg_start = 0
    row.seg_end = 0
    row.col_start = 0
    row.sel_start_col = -1
    row.sel_end_col = -1
    row.cursor_col = -1
    row.show_line_no = false
    row.cols = 0
    return row
}

fill_row :: proc(g: ^GUI, row: ^Row_Render, line: []u8, line_start_doc: int, y: int, r: int, rows_in_line: int, seg_start, seg_end, col_start: int, line_tokens: []Line_Token) {
    row.logical_y = y
    row.line_no = y + 1
    row.seg_start = seg_start
    row.seg_end = seg_end
    row.col_start = col_start
    row.show_line_no = (r == 0)

    s := min(max(seg_start, 0), len(line))
    e := min(max(seg_end, s), len(line))
    src := line[s:e]
    src_len := len(src)
    col_at := make([]int, src_len + 1, context.temp_allocator)
    disp_at := make([]int, src_len + 1, context.temp_allocator)
    tab_size := int(ec.text_buffer_tab_size(&g.buf))
    if tab_size < 1 do tab_size = 1

    vcol := 0
    gcol: ec.Coord = ec.Coord(col_start)
    it := ec.Utf8_Chars{source = src, offset = 0}
    for {
        b0 := it.offset
        rr, ok := ec.utf8_chars_next(&it)
        if !ok do break
        b1 := it.offset
        for k in b0 ..< b1 do col_at[k] = vcol
        for k in b0 ..< b1 do disp_at[k] = len(row.display)
        if rr == '\t' {
            sp := tab_size - int(gcol % ec.Coord(tab_size))
            if sp < 1 do sp = tab_size
            for j in 0 ..< sp do append(&row.display, ' ')
            vcol += sp
            gcol += ec.Coord(sp)
        } else {
            append(&row.display, ..src[b0:b1])
            w := rune_approx_width(rr)
            if w < 1 && rr >= 0x20 && !(rr >= 0x0300 && rr <= 0x036F) do w = 1
            vcol += w
            gcol += ec.Coord(w)
        }
    }
    col_at[src_len] = vcol
    disp_at[src_len] = len(row.display)
    row.cols = vcol

    for tok in line_tokens {
        a := max(tok.start, s)
        b := min(tok.end, e)
        if a >= b do continue
        di := disp_at[a - s]
        de := disp_at[b - s]
        if de > di {
            append(&row.tokens, Token_Render{start = di, end = de, kind = tok.kind})
        }
    }

    if g.sel_has {
        seg_doc_start := line_start_doc + s
        seg_doc_end := line_start_doc + e
        if g.sel_beg_off < seg_doc_end && g.sel_end_off > seg_doc_start {
            a := min(max(g.sel_beg_off - seg_doc_start, 0), src_len)
            b := min(max(g.sel_end_off - seg_doc_start, 0), src_len)
            if b > a {
                row.sel_start_col = col_at[a]
                row.sel_end_col = col_at[b]
            }
        }
    }

    cur_off := g.buf.cursor.offset
    cur_y := int(g.buf.cursor.logical_pos.y)
    if cur_y == y {
        seg_doc_start := line_start_doc + s
        seg_doc_end := line_start_doc + e
        if cur_off >= seg_doc_start && cur_off <= seg_doc_end {
            off := cur_off - seg_doc_start
            if off < src_len || (off == src_len && r == rows_in_line - 1) {
                row.cursor_col = col_at[off]
            }
        }
    }
}

gui_hl_parse_visible :: proc(g: ^GUI, y: int, out: ^[dynamic]hl.Highlight_Span) -> bool {
    for {
        if time.duration_milliseconds(time.tick_since(g.hl_frame_start)) >= HIGHLIGHT_FRAME_REPLAY_MS {
            g.hl_budget_left = 0
            return false
        }
        call_budget := min(g.hl_budget_left, 256)
        parsed, rem := hl.cache_parse_line_budget(&g.hl_cache, &g.hl_state, y, out, call_budget)
        g.hl_budget_left -= (call_budget - rem)
        if parsed do return true
        if g.hl_budget_left <= 0 do return false
    }
}

build_rows :: proc(g: ^GUI, logical_lines, visible_rows, wrap_col: int) -> bool {
    if y, has := ec.text_buffer_take_highlight_damage(&g.buf); has {
        hl.cache_invalidate_from(&g.hl_cache, int(y))
        if int(y) < g.hl_state.logical_pos_y {
            hl.highlighter_reset(&g.hl_state)
        }
    }

    lang_index := hl.language_index_for_id(g.lang_id)
    if lang_index != g.hl_lang_index {
        hl.cache_clear(&g.hl_cache)
        g.hl_lang_index = lang_index
        if lang_index >= 0 {
            hl.highlighter_set_entrypoint(&g.hl_state, hl.LANGUAGES[lang_index].entrypoint)
        } else {
            hl.highlighter_reset(&g.hl_state)
        }
    }

    spans := make([dynamic]hl.Highlight_Span, context.temp_allocator)
    tokens := make([dynamic]Line_Token, context.temp_allocator)

    hl_active := lang_index >= 0
    g.hl_needs_frame = false

    g.rows_len = 0
    cursor_seen := false
    g.cur_row_col = -1
    lc := ec.text_buffer_line_cursor_at(&g.buf, ec.Coord(g.top_line))
    for y := g.top_line; y < logical_lines && g.rows_len < visible_rows; y += 1 {
        line, line_start, ok := ec.text_buffer_line_cursor_next(&g.buf, &lc, &g.read_scratch)
        if !ok do break

        clear(&tokens)
        if hl_active {
            parsed := gui_hl_parse_visible(g, y, &spans)
            if parsed {
                for i := 0; i + 1 < len(spans); i += 1 {
                    if spans[i].kind == .Other do continue
                    start := spans[i].start - line_start
                    end := spans[i + 1].start - line_start
                    if start < 0 do start = 0
                    if end > len(line) do end = len(line)
                    if end > start {
                        append(&tokens, Line_Token{start = start, end = end, kind = spans[i].kind})
                    }
                }
            } else {
                g.hl_needs_frame = true
            }
        }

        rows_in_line := line_visual_rows_of(g, line, wrap_col)

        for r in 0 ..< rows_in_line {
            if g.rows_len >= visible_rows do break
            seg_start := 0
            seg_end := len(line)
            col_start := 0
            if wrap_col > 0 && rows_in_line > 1 {
                sd1 := ec.Slice_Doc{data = line}
                cfg1 := ec.measurement_config_new(ec.doc_from_slice(&sd1))
                cfg1 = ec.measurement_with_tab_size(cfg1, ec.text_buffer_tab_size(&g.buf))
                cfg1 = ec.measurement_with_word_wrap_column(cfg1, ec.Coord(wrap_col))
                beg := ec.measurement_goto_visual(&cfg1, ec.Point{0, ec.Coord(r)})
                sd2 := ec.Slice_Doc{data = line}
                cfg2 := ec.measurement_config_new(ec.doc_from_slice(&sd2))
                cfg2 = ec.measurement_with_tab_size(cfg2, ec.text_buffer_tab_size(&g.buf))
                cfg2 = ec.measurement_with_word_wrap_column(cfg2, ec.Coord(wrap_col))
                fin := ec.measurement_goto_visual(&cfg2, ec.Point{9223372036854775807, ec.Coord(r)})
                seg_start = beg.offset
                seg_end = fin.offset
                col_start = int(beg.column)
            }
            if seg_end < seg_start do seg_end = seg_start
            row := next_row_slot(g, g.rows_len)
            fill_row(g, row, line, line_start, y, r, rows_in_line, seg_start, seg_end, col_start, tokens[:])
            g.rows_len += 1
            if row.cursor_col >= 0 {
                cursor_seen = true
                g.cur_row_col = row.cursor_col
            }
        }
    }
    return cursor_seen
}

line_visual_rows :: proc(g: ^GUI, y: int, wrap_col: int) -> int {
    lc := ec.text_buffer_line_cursor_at(&g.buf, ec.Coord(y))
    line, _, ok := ec.text_buffer_line_cursor_next(&g.buf, &lc, &g.read_scratch)
    if !ok do return 1
    return line_visual_rows_of(g, line, wrap_col)
}

line_visual_rows_of :: proc(g: ^GUI, line: []u8, wrap_col: int) -> int {
    if wrap_col <= 0 || len(line) == 0 do return 1
    sd := ec.Slice_Doc{data = line}
    cfg := ec.measurement_config_new(ec.doc_from_slice(&sd))
    cfg = ec.measurement_with_tab_size(cfg, ec.text_buffer_tab_size(&g.buf))
    cfg = ec.measurement_with_word_wrap_column(cfg, ec.Coord(wrap_col))
    endc := ec.measurement_goto_offset(&cfg, len(line))
    rows := int(endc.visual_pos.y) + 1
    return max(rows, 1)
}

prepare_rows :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) {
    g.viewport = cui.cui_viewport_size(ui)
    if g.cell_w <= 0 {
        m := cui.cui_measure_text(ui, cui.CUI_FONT_MONO, FONT_SIZE, "M", 1)
        g.cell_w = m.width
        if g.cell_w < 1 do g.cell_w = 8
        g.cell_h = ROW_H
    }
    fh := find_panel_height(g)
    top := TITLE_H + menu_bar_height(g)
    g.editor_rect = cui.CUI_Rect{0, top + fh, g.viewport.x, g.viewport.y - top - fh - STATUS_H}
    if g.editor_rect.h < 40 do g.editor_rect.h = 40

    cols := int((g.editor_rect.w - 2 * PAD_X) / g.cell_w)
    if cols < 12 do cols = 12
    if g.editor_cols != cols {
        g.editor_cols = cols
        ec.text_buffer_set_width(&g.buf, ec.Coord(cols))
    }
    g.margin_cols = int(ec.text_buffer_margin_width(&g.buf))
    code_cols := cols - g.margin_cols
    if code_cols < 2 do code_cols = 2
    wrap_col := g.wrap_enabled ? code_cols : 0

    g.hl_budget_left = HIGHLIGHT_REPLAY_BUDGET_PER_FRAME
    g.hl_frame_start = time.tick_now()

    g.sel_has = ec.text_buffer_has_selection(&g.buf)
    if g.sel_has {
        b, e, has := ec.text_buffer_selection_range(&g.buf)
        if has {
            g.sel_beg_off = b.offset
            g.sel_end_off = e.offset
        } else {
            g.sel_has = false
        }
    }

    visible_rows := int(g.editor_rect.h / ROW_H)
    if visible_rows < 1 do visible_rows = 1
    logical_lines := int(ec.text_buffer_logical_line_count(&g.buf))
    if g.top_line < 0 do g.top_line = 0
    if g.top_line >= logical_lines do g.top_line = logical_lines - 1
    if g.top_line < 0 do g.top_line = 0

    cursor_seen := build_rows(g, logical_lines, visible_rows, wrap_col)
    cursor_changed := ec.text_buffer_take_cursor_visibility_request(&g.buf) ||
        g.buf.cursor.offset != g.last_cursor_offset ||
        ec.text_buffer_generation(&g.buf) != g.last_buffer_generation
    g.last_cursor_offset = g.buf.cursor.offset
    g.last_buffer_generation = ec.text_buffer_generation(&g.buf)
    if cursor_changed && !cursor_seen {
        cur_y := int(g.buf.cursor.logical_pos.y)
        if cur_y < g.top_line {
            g.top_line = cur_y
        } else {
            g.top_line = max(cur_y - visible_rows / 2, 0)
        }
        cursor_seen = build_rows(g, logical_lines, visible_rows, wrap_col)
        for !cursor_seen && g.top_line > 0 {
            g.top_line = max(g.top_line - max(visible_rows / 2, 1), 0)
            cursor_seen = build_rows(g, logical_lines, visible_rows, wrap_col)
        }
    }
    if !g.scroll_beyond_last_line && g.rows_len < visible_rows && g.top_line > 0 {
        deficit := visible_rows - g.rows_len
        y := g.top_line
        for deficit > 0 && y > 0 {
            y -= 1
            deficit -= line_visual_rows(g, y, wrap_col)
        }
        if y != g.top_line {
            g.top_line = y
            _ = build_rows(g, logical_lines, visible_rows, wrap_col)
        }
    }
    if g.wrap_enabled {
        g.h_scroll = 0
    } else {
        if cursor_changed && g.cur_row_col >= 0 {
            if g.cur_row_col < g.h_scroll {
                g.h_scroll = g.cur_row_col
            } else if g.cur_row_col >= g.h_scroll + code_cols {
                g.h_scroll = g.cur_row_col - code_cols + 1
            }
        }
        max_cols := 0
        for i in 0 ..< g.rows_len {
            if g.rows[i].cols > max_cols do max_cols = g.rows[i].cols
        }
        max_scroll := max(max_cols + 1 - code_cols, 0)
        if g.h_scroll > max_scroll do g.h_scroll = max_scroll
        if g.h_scroll < 0 do g.h_scroll = 0
    }
    if g.hl_needs_frame do cui.cui_request_redraw(ui)
    g.picker_selected = picker_selected_index(g)
    g.tabs_selected = ec.text_buffer_indent_with_tabs(&g.buf)
    g.tab_size = int(ec.text_buffer_tab_size(&g.buf))
    update_status(g, ui)
    update_title(g)
}

process_cpu_ms :: proc() -> f64 {
    c, e, k, u: windows.FILETIME
    if !windows.GetProcessTimes(windows.GetCurrentProcess(), &c, &e, &k, &u) do return 0
    kt := (u64(k.dwHighDateTime) << 32) | u64(k.dwLowDateTime)
    ut := (u64(u.dwHighDateTime) << 32) | u64(u.dwLowDateTime)
    return f64(kt + ut) / 10000.0
}

process_memory :: proc() -> (working: u64, peak: u64) {
    pmc := windows.PROCESS_MEMORY_COUNTERS{}
    pmc.cb = size_of(windows.PROCESS_MEMORY_COUNTERS)
    if windows.GetProcessMemoryInfo(windows.GetCurrentProcess(), &pmc, pmc.cb) {
        return u64(pmc.WorkingSetSize), u64(pmc.PeakWorkingSetSize)
    }
    return 0, 0
}

gui_destroy :: proc(g: ^GUI) {
    if g.open_job != nil do cancel_open_job_sync(g)
    for i in 0 ..< len(g.rows) {
        delete(g.rows[i].display)
        delete(g.rows[i].tokens)
    }
    delete(g.rows)
    delete(g.read_scratch)
    delete(g.filename)
    delete(g.pattern)
    delete(g.replacement)
    delete(g.project_root)
    for r in g.recent_files do delete(r)
    delete(g.recent_files)
    delete(g.quick.query)
    delete(g.quick.results)
    for q in g.quick_last_query {
        if len(q) > 0 do delete(q)
    }
    quick_invalidate_index(g)
    hl.cache_destroy(&g.hl_cache)
    hl.highlighter_destroy(&g.hl_state)
    ec.text_buffer_destroy(&g.buf)
    free(g)
}

main :: proc() {
    selftest := false
    selftest_quick := false
    selftest_quick_file := false
    bench := false
    bench_palette := false
    bench_palette_files := false
    hidden := false
    cli_project_root := ""
    bench_frames := 60
    file_path := ""
    args := os.args[1:]
    i := 0
    for i < len(args) {
        a := args[i]
        if a == "--selftest" {
            selftest = true
            hidden = true
            if i + 1 < len(args) {
                file_path = args[i + 1]
                i += 1
            }
        } else if a == "--selftest-quick" {
            selftest_quick = true
            hidden = true
            if i + 1 < len(args) {
                file_path = args[i + 1]
                i += 1
            }
        } else if a == "--selftest-quick-file" {
            selftest_quick_file = true
            hidden = true
            if i + 1 < len(args) {
                file_path = args[i + 1]
                i += 1
            }
        } else if a == "--bench" {
            bench = true
            hidden = true
            if i + 1 < len(args) {
                bench_frames, _ = strconv.parse_int(args[i + 1])
                i += 1
            }
            if i + 1 < len(args) {
                file_path = args[i + 1]
                i += 1
            }
        } else if a == "--bench-palette" || a == "--bench-palette-files" {
            bench_palette = true
            bench_palette_files = a == "--bench-palette-files"
            hidden = true
            if i + 1 < len(args) {
                bench_frames, _ = strconv.parse_int(args[i + 1])
                i += 1
            }
            if i + 1 < len(args) {
                file_path = args[i + 1]
                i += 1
            }
        } else if a == "--root" {
            if i + 1 < len(args) {
                cli_project_root = args[i + 1]
                i += 1
            }
        } else if a == "--hidden" {
            hidden = true
        } else {
            file_path = a
        }
        i += 1
    }

    g := new(GUI)
    bb, ok := ec.text_buffer_new(false)
    if !ok {
        fmt.eprintln("failed to allocate text buffer")
        os.exit(1)
    }
    g.buf = bb
    theme, theme_ok := theme_parse(data.THEME_LIGHT_MODERN)
    if !theme_ok {
        fmt.eprintln("failed to load theme: light_modern")
        os.exit(1)
    }
    g.colors = theme
    g.hl_cache = hl.cache_new()
    g.hl_doc = hl.Doc{ctx = rawptr(&g.buf), read_forward = hl_buf_read_forward}
    hl.highlighter_init(&g.hl_state, g.hl_doc, 0)
    g.hl_lang_index = -1
    g.last_cursor_offset = -1
    settings, settings_ok := ec.settings_load()
    ec.text_buffer_set_auto_indent(&g.buf, settings.auto_indent)
    ec.text_buffer_set_trim_auto_whitespace(&g.buf, settings.trim_auto_whitespace)
    g.scroll_beyond_last_line = settings.scroll_beyond_last_line
    g.settings_invalid = !settings_ok
    g.wrap_enabled = true
    g.editor_cols = -1
    g.rows = make([dynamic]Row_Render)
    g.read_scratch = make([dynamic]u8)
    g.filename = make([dynamic]u8)
    g.pattern = make([dynamic]u8)
    g.replacement = make([dynamic]u8)
    g.project_root = make([dynamic]u8)
    g.recent_files = make([dynamic]string)
    g.quick.query = make([dynamic]u8)
    g.quick.results = make([dynamic]Quick_Result)
    g.encoding_action = .Set
    g.menu_visible = false
    g.opts = ec.Search_Options{}
    g.lang_auto = true
    ec.text_buffer_set_indent_with_tabs(&g.buf, false)
    ec.text_buffer_set_word_wrap(&g.buf, false)
    ec.text_buffer_set_margin_enabled(&g.buf, true)
    ec.text_buffer_set_tab_size(&g.buf, 4)

    desc := cui.CUI_App_Desc{
        title = APP_TITLE,
        width = 1100,
        height = 720,
        min_width = 520,
        min_height = 320,
        theme = cui.CUI_THEME_DARK,
        accent = cui.CUI_ACCENT_BLUE,
        hidden = true,
        continuous = selftest || selftest_quick || selftest_quick_file || bench || bench_palette,
        no_vsync = selftest || selftest_quick || selftest_quick_file || bench || bench_palette,
        renderer = (selftest || selftest_quick || selftest_quick_file || bench || bench_palette) ? cui.CUI_RENDERER_SOFTWARE : cui.CUI_RENDERER_AUTO,
    }
    app := cui.cui_app_create(&desc)
    if app == nil {
        fmt.eprintln("cui_app_create failed")
        os.exit(1)
    }
    g.app = app
    main_gui = g
    titlebar_close_hook = main_open_quit_prompt
    titlebar_attach(app, desc.min_width, desc.min_height)
    ui := cui.cui_app_ui(app)
    cui.cui_set_input_hook(ui, input_hook, rawptr(g))
    configure_font(ui)

    if len(cli_project_root) > 0 {
        append(&g.project_root, ..transmute([]u8)cli_project_root)
    }
    if file_path != "" {
        _ = gui_open_path(g, file_path)
    }

    frame := 0
    warm := 0
    total_frames := 0
    cpu0: f64 = 0
    prev_cpu: f64 = 0
    max_frame_cpu: f64 = 0
    input_cpu: f64 = 0
    input_count: int = 0
    work_sum: f64 = 0
    work_max: f64 = 0
    input_work_sum: f64 = 0
    input_work_count: int = 0
    wall0 := time.tick_now()
    show_pending := !hidden

    for cui.cui_app_frame(app) {
        free_all(context.temp_allocator)
        ui = cui.cui_app_ui(app)

        if show_pending && frame >= 1 {
            show_pending = false
            if raw := cui.cui_app_native_window(app); raw != nil {
                windows.ShowWindow(windows.HWND(raw), windows.SW_SHOWDEFAULT)
            }
        }

        if selftest {
            switch frame {
            case 3:
                cui.cui_input_key(ui, cui.CUI_KEY_HOME, true, cui.CUI_MOD_CTRL)
            case 4:
                cui.cui_input_key(ui, cui.CUI_KEY_HOME, false, 0)
            case 6:
                cui.cui_input_text(ui, "XYZ")
            case 9:
                cui.cui_input_key(ui, cui.CUI_KEY_Z, true, cui.CUI_MOD_CTRL)
            case 10:
                cui.cui_input_key(ui, cui.CUI_KEY_Z, false, 0)
            case 12:
                cui.cui_input_key(ui, cui.CUI_KEY_Y, true, cui.CUI_MOD_CTRL)
            case 13:
                cui.cui_input_key(ui, cui.CUI_KEY_Y, false, 0)
            case 16:
                cui.cui_input_key(ui, cui.CUI_KEY_H, true, cui.CUI_MOD_CTRL)
            case 17:
                cui.cui_input_key(ui, cui.CUI_KEY_H, false, 0)
            case 19:
                cui.cui_input_text(ui, "alpha")
            case 21:
                cui.cui_input_key(ui, cui.CUI_KEY_TAB, true, 0)
            case 22:
                cui.cui_input_key(ui, cui.CUI_KEY_TAB, false, 0)
            case 24:
                cui.cui_input_text(ui, "OMEGA")
            case 26:
                cui.cui_input_key(ui, cui.CUI_KEY_ENTER, true, cui.CUI_MOD_CTRL)
            case 27:
                cui.cui_input_key(ui, cui.CUI_KEY_ENTER, false, 0)
            case 30:
                cui.cui_input_key(ui, cui.CUI_KEY_S, true, cui.CUI_MOD_CTRL)
            case 31:
                cui.cui_input_key(ui, cui.CUI_KEY_S, false, 0)
            case 40:
                cui.cui_app_quit(app)
            }
        }

        if selftest_quick {
            switch frame {
            case 3:
                cui.cui_input_key(ui, cui.CUI_KEY_P, true, cui.CUI_MOD_CTRL | cui.CUI_MOD_SHIFT)
            case 4:
                cui.cui_input_key(ui, cui.CUI_KEY_P, false, 0)
            case 6:
                cui.cui_input_text(ui, "升序")
            case 8:
                cui.cui_input_key(ui, cui.CUI_KEY_ENTER, true, 0)
            case 9:
                cui.cui_input_key(ui, cui.CUI_KEY_ENTER, false, 0)
            case 11:
                cui.cui_input_key(ui, cui.CUI_KEY_P, true, cui.CUI_MOD_CTRL | cui.CUI_MOD_SHIFT)
            case 12:
                cui.cui_input_key(ui, cui.CUI_KEY_P, false, 0)
            case 14:
                cui.cui_input_text(ui, "重复行")
            case 16:
                cui.cui_input_key(ui, cui.CUI_KEY_ENTER, true, 0)
            case 17:
                cui.cui_input_key(ui, cui.CUI_KEY_ENTER, false, 0)
            case 19:
                cui.cui_input_key(ui, cui.CUI_KEY_P, true, cui.CUI_MOD_CTRL | cui.CUI_MOD_SHIFT)
            case 20:
                cui.cui_input_key(ui, cui.CUI_KEY_P, false, 0)
            case 22:
                cui.cui_input_text(ui, "大写")
            case 24:
                cui.cui_input_key(ui, cui.CUI_KEY_ENTER, true, 0)
            case 25:
                cui.cui_input_key(ui, cui.CUI_KEY_ENTER, false, 0)
            case 27:
                cui.cui_input_key(ui, cui.CUI_KEY_G, true, cui.CUI_MOD_CTRL)
            case 28:
                cui.cui_input_key(ui, cui.CUI_KEY_G, false, 0)
            case 30:
                cui.cui_input_text(ui, "2")
            case 32:
                cui.cui_input_key(ui, cui.CUI_KEY_ENTER, true, 0)
            case 33:
                cui.cui_input_key(ui, cui.CUI_KEY_ENTER, false, 0)
            case 35:
                cui.cui_input_key(ui, cui.CUI_KEY_P, true, cui.CUI_MOD_CTRL | cui.CUI_MOD_SHIFT)
            case 36:
                cui.cui_input_key(ui, cui.CUI_KEY_P, false, 0)
            case 38:
                cui.cui_input_text(ui, "只读")
            case 40:
                cui.cui_input_key(ui, cui.CUI_KEY_ENTER, true, 0)
            case 41:
                cui.cui_input_key(ui, cui.CUI_KEY_ENTER, false, 0)
            case 43:
                cui.cui_input_text(ui, "X")
            case 45:
                cui.cui_input_key(ui, cui.CUI_KEY_P, true, cui.CUI_MOD_CTRL | cui.CUI_MOD_SHIFT)
            case 46:
                cui.cui_input_key(ui, cui.CUI_KEY_P, false, 0)
            case 48:
                cui.cui_input_text(ui, "只读")
            case 50:
                cui.cui_input_key(ui, cui.CUI_KEY_ENTER, true, 0)
            case 51:
                cui.cui_input_key(ui, cui.CUI_KEY_ENTER, false, 0)
            case 53:
                cui.cui_input_key(ui, cui.CUI_KEY_S, true, cui.CUI_MOD_CTRL)
            case 54:
                cui.cui_input_key(ui, cui.CUI_KEY_S, false, 0)
            case 56:
                cui.cui_input_key(ui, cui.CUI_KEY_HOME, true, cui.CUI_MOD_CTRL)
            case 57:
                cui.cui_input_key(ui, cui.CUI_KEY_HOME, false, 0)
            case 59:
                cui.cui_input_key(ui, cui.CUI_KEY_G, true, cui.CUI_MOD_CTRL)
            case 60:
                cui.cui_input_key(ui, cui.CUI_KEY_G, false, 0)
            case 62:
                cui.cui_input_key(ui, cui.CUI_KEY_ENTER, true, 0)
            case 63:
                cui.cui_input_key(ui, cui.CUI_KEY_ENTER, false, 0)
            case 65:
                cui.cui_input_key(ui, cui.CUI_KEY_P, true, cui.CUI_MOD_CTRL | cui.CUI_MOD_SHIFT)
            case 66:
                cui.cui_input_key(ui, cui.CUI_KEY_P, false, 0)
            case 68:
                cui.cui_input_text(ui, "菜单栏")
            case 70:
                cui.cui_input_key(ui, cui.CUI_KEY_ENTER, true, 0)
            case 71:
                cui.cui_input_key(ui, cui.CUI_KEY_ENTER, false, 0)
            case 73:
                cui.cui_input_key(ui, cui.CUI_KEY_P, true, cui.CUI_MOD_CTRL | cui.CUI_MOD_SHIFT)
            case 74:
                cui.cui_input_key(ui, cui.CUI_KEY_P, false, 0)
            case 76:
                cui.cui_input_text(ui, "菜单栏")
            case 78:
                cui.cui_input_key(ui, cui.CUI_KEY_ENTER, true, 0)
            case 79:
                cui.cui_input_key(ui, cui.CUI_KEY_ENTER, false, 0)
            case 84:
                cui.cui_app_quit(app)
            }
        }

        if selftest_quick_file {
            switch frame {
            case 3:
                cui.cui_input_key(ui, cui.CUI_KEY_P, true, cui.CUI_MOD_CTRL)
            case 4:
                cui.cui_input_key(ui, cui.CUI_KEY_P, false, 0)
            case 6:
                cui.cui_input_text(ui, "beta")
            case 8:
                cui.cui_input_key(ui, cui.CUI_KEY_ENTER, true, 0)
            case 9:
                cui.cui_input_key(ui, cui.CUI_KEY_ENTER, false, 0)
            case 14:
                cui.cui_app_quit(app)
            }
        }

        if bench_palette {
            if bench_palette_files {
                switch frame {
                case 8: cui.cui_input_key(ui, cui.CUI_KEY_P, true, cui.CUI_MOD_CTRL)
                case 9: cui.cui_input_key(ui, cui.CUI_KEY_P, false, 0)
                case 11: cui.cui_input_text(ui, "m")
                case 13: cui.cui_input_text(ui, "a")
                case 15: cui.cui_input_text(ui, "i")
                case 17: cui.cui_input_text(ui, "n")
                }
            } else {
                switch frame {
                case 8: cui.cui_input_key(ui, cui.CUI_KEY_P, true, cui.CUI_MOD_CTRL | cui.CUI_MOD_SHIFT)
                case 9: cui.cui_input_key(ui, cui.CUI_KEY_P, false, 0)
                case 11: cui.cui_input_text(ui, "a")
                case 13: cui.cui_input_text(ui, "b")
                case 15: cui.cui_input_text(ui, "c")
                }
            }
        }

        work_t0 := time.tick_now()
        handle_gui(g, ui)
        prepare_rows(g, ui)
        ime_update(g, ui)

        vp := g.viewport
        opts := cui.CUI_Canvas_Opts{}
        _ = cui.cui_canvas_ex(ui, "edit_ui", cui.CUI_Size{kind = .FIXED, value = vp.x}, cui.CUI_Size{kind = .FIXED, value = vp.y}, paint_ui, &g, size_of(rawptr), &opts)
        frame_work_ms := time.duration_milliseconds(time.tick_diff(work_t0, time.tick_now()))

        if bench || bench_palette {
            if g.open_job != nil {
                warm = 0
                cui.cui_request_redraw(ui)
            } else {
                warm += 1
                if warm == 4 {
                    cpu0 = process_cpu_ms()
                    prev_cpu = cpu0
                    wall0 = time.tick_now()
                } else if warm > 4 {
                    total_frames += 1
                    cnow := process_cpu_ms()
                    fdelta := cnow - prev_cpu
                    prev_cpu = cnow
                    if fdelta > max_frame_cpu do max_frame_cpu = fdelta
                    if frame >= 8 && frame <= 20 {
                        input_cpu += fdelta
                        input_count += 1
                    }
                    work_sum += frame_work_ms
                    if frame_work_ms > work_max do work_max = frame_work_ms
                    if frame >= 8 && frame <= 20 {
                        input_work_sum += frame_work_ms
                        input_work_count += 1
                    }
                    if total_frames >= bench_frames {
                        cpu1 := process_cpu_ms()
                        wall_ms := time.duration_milliseconds(time.tick_diff(wall0, time.tick_now()))
                        ws, peak := process_memory()
                        if bench_palette {
                            idx_files := g.file_index_loaded ? len(g.file_index.files) : 0
                            fmt.printfln("bench_palette mode=%s frames=%d cpu_ms_per_frame=%.4f work_ms_per_frame=%.3f input_work_ms=%.3f max_work_ms=%.3f wall_ms_per_frame=%.4f working_set_mb=%.2f peak_working_set_mb=%.2f index_ms=%.3f index_files=%d",
                                bench_palette_files ? "files" : "commands", total_frames, (cpu1 - cpu0) / f64(total_frames), work_sum / f64(total_frames),
                                input_work_count > 0 ? input_work_sum / f64(input_work_count) : 0, work_max, wall_ms / f64(total_frames),
                                f64(ws) / (1024.0 * 1024.0), f64(peak) / (1024.0 * 1024.0), g.quick_index_ms, idx_files)
                        } else {
                            fmt.printfln("bench frames=%d cpu_ms_per_frame=%.4f work_ms_per_frame=%.3f input_work_ms=%.3f max_work_ms=%.3f wall_ms_per_frame=%.4f working_set_mb=%.2f peak_working_set_mb=%.2f",
                                total_frames, (cpu1 - cpu0) / f64(total_frames), work_sum / f64(total_frames),
                                input_work_count > 0 ? input_work_sum / f64(input_work_count) : 0, work_max, wall_ms / f64(total_frames),
                                f64(ws) / (1024.0 * 1024.0), f64(peak) / (1024.0 * 1024.0))
                        }
                        cui.cui_app_quit(app)
                    }
                }
            }
        }
        frame += 1
        if selftest && frame > 40 {
            cui.cui_app_quit(app)
        }
        if selftest_quick && frame > 90 {
            cui.cui_app_quit(app)
        }
        if selftest_quick_file && frame > 20 {
            cui.cui_app_quit(app)
        }
    }
    if selftest || selftest_quick || selftest_quick_file {
        ws, peak := process_memory()
        text_len := ec.text_buffer_length(&g.buf)
        ftxt := selftest_quick_file ? ec.text_buffer_flatten(&g.buf, context.temp_allocator) : nil
        fmt.printfln("selftest frames=%d text_len=%d dirty=%v working_set_mb=%.2f peak_working_set_mb=%.2f cursor=%d,%d read_only=%v menu_visible=%v file=%s text=%q status=%.*s",
            frame, text_len, ec.text_buffer_is_dirty(&g.buf), f64(ws) / (1024.0 * 1024.0), f64(peak) / (1024.0 * 1024.0),
            ec.text_buffer_cursor_logical_pos(&g.buf).x, ec.text_buffer_cursor_logical_pos(&g.buf).y, g.read_only, g.menu_visible,
            string(g.filename[:]), string(ftxt), g.status_len, raw_data(g.status_buf[:]))
    }
    ime_shutdown()
    cui.cui_app_destroy(app)
    gui_destroy(g)
}
