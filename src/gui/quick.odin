package main

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:sync"
import "core:sys/windows"
import "core:thread"
import "core:time"
import cui "../cui"
import ec "../edit_core"
import hl "../highlight"
import qk "../quick"

Quick_Mode :: enum u8 {
    None,
    Commands,
    Files,
    Lines,
}

Quick_Result :: struct {
    index: int,
    score: i32,
    recent: bool,
}

Quick_State :: struct {
    mode: Quick_Mode,
    query: [dynamic]u8,
    results: [dynamic]Quick_Result,
    selected: int,
    scroll: int,
    dirty: bool,
    replace_on_input: bool,
}

QUICK_ROW_H :: f32(30)
QUICK_INPUT_H :: f32(38)
QUICK_PAD :: f32(10)
QUICK_PANEL_W :: f32(680)

quick_effective_root :: proc(g: ^GUI, allocator := context.temp_allocator) -> string {
    if len(g.project_root) > 0 {
        return strings.clone(string(g.project_root[:]), allocator)
    }
    if g.has_file && len(g.filename) > 0 {
        return strings.clone(path_dirname(string(g.filename[:])), allocator)
    }
    wd, err := os.get_working_directory(allocator)
    if err == nil && len(wd) > 0 do return wd
    return strings.clone(".", allocator)
}

Index_Job :: struct {
    root: string,
    thread: ^thread.Thread,
    hwnd: windows.HWND,
    done: u32,
    ok: bool,
    ms: f64,
    result: qk.File_Index,
}

index_worker_proc :: proc(data: rawptr) {
    job := cast(^Index_Job)data
    start := time.tick_now()
    job.result = qk.file_index_build(job.root)
    job.ms = time.duration_milliseconds(time.tick_diff(start, time.tick_now()))
    job.ok = true
    sync.atomic_store_explicit(&job.done, 1, .Release)
    if job.hwnd != nil do windows.PostMessageW(job.hwnd, 0, 0, 0)
}

quick_cancel_index_job :: proc(g: ^GUI) {
    job := g.index_job
    if job == nil do return
    if job.thread != nil do thread.destroy(job.thread)
    if job.ok do qk.file_index_destroy(&job.result)
    delete(job.root)
    free(job)
    g.index_job = nil
}

quick_invalidate_index :: proc(g: ^GUI) {
    if g.index_job != nil do quick_cancel_index_job(g)
    if g.file_index_loaded {
        qk.file_index_destroy(&g.file_index)
        g.file_index_loaded = false
    }
}

quick_start_index :: proc(g: ^GUI) {
    root := quick_effective_root(g)
    if g.file_index_loaded && g.file_index.root == root do return
    if job := g.index_job; job != nil {
        if job.root == root do return
        quick_cancel_index_job(g)
    }
    if g.file_index_loaded {
        qk.file_index_destroy(&g.file_index)
        g.file_index_loaded = false
    }
    job := new(Index_Job)
    job.root = strings.clone(root)
    job.hwnd = cast(windows.HWND)cui.cui_app_native_window(g.app)
    job.thread = thread.create_and_start_with_data(rawptr(job), index_worker_proc)
    if job.thread == nil {
        delete(job.root)
        free(job)
        // 线程创建失败时退回同步索引
        start := time.tick_now()
        g.file_index = qk.file_index_build(root)
        g.quick_index_ms = time.duration_milliseconds(time.tick_diff(start, time.tick_now()))
        g.file_index_loaded = true
        return
    }
    g.index_job = job
}

quick_poll_index_job :: proc(g: ^GUI) -> bool {
    job := g.index_job
    if job == nil do return false
    if sync.atomic_load_explicit(&job.done, .Acquire) == 0 do return true
    thread.destroy(job.thread)
    job.thread = nil
    current_root := quick_effective_root(g, context.temp_allocator)
    if job.ok && job.root == current_root {
        if g.file_index_loaded do qk.file_index_destroy(&g.file_index)
        g.file_index = job.result
        g.file_index_loaded = true
        g.quick_index_ms = job.ms
        if g.quick.mode == .Files do quick_rebuild(g)
    } else if job.ok {
        qk.file_index_destroy(&job.result)
    }
    delete(job.root)
    free(job)
    g.index_job = nil
    return false
}

add_recent_file :: proc(g: ^GUI, path: string) {
    if len(path) == 0 do return
    n := len(g.recent_files)
    for i in 0 ..< n {
        if g.recent_files[i] == path {
            delete(g.recent_files[i])
            ordered_remove(&g.recent_files, i)
            n -= 1
            break
        }
    }
    if n >= 20 {
        delete(g.recent_files[n - 1])
        resize(&g.recent_files, n - 1)
        n -= 1
    }
    append(&g.recent_files, strings.clone(path))
    for i := n; i > 0; i -= 1 {
        g.recent_files[i], g.recent_files[i - 1] = g.recent_files[i - 1], g.recent_files[i]
    }
}

quick_store_last_query :: proc(g: ^GUI) {
    idx := int(g.quick.mode)
    if idx <= 0 || idx >= len(g.quick_last_query) do return
    if len(g.quick_last_query[idx]) > 0 do delete(g.quick_last_query[idx])
    g.quick_last_query[idx] = strings.clone(string(g.quick.query[:]))
}

open_quick :: proc(g: ^GUI, mode: Quick_Mode) {
    g.menu_open = .None
    g.picker = .None
    g.quick.mode = mode
    clear(&g.quick.query)
    idx := int(mode)
    if idx > 0 && idx < len(g.quick_last_query) && len(g.quick_last_query[idx]) > 0 {
        append(&g.quick.query, ..transmute([]u8)g.quick_last_query[idx])
        g.quick.replace_on_input = true
    } else {
        g.quick.replace_on_input = false
    }
    clear(&g.quick.results)
    g.quick.selected = 0
    g.quick.scroll = 0
    g.quick.dirty = true
    g.pending_text_len = 0
    if mode == .Files do quick_start_index(g)
    quick_rebuild(g)
}

close_quick :: proc(g: ^GUI) {
    quick_store_last_query(g)
    g.quick.mode = .None
    clear(&g.quick.query)
    clear(&g.quick.results)
    g.quick.selected = 0
    g.quick.scroll = 0
    g.quick.dirty = false
    g.quick.replace_on_input = false
    g.pending_text_len = 0
}

quick_rebuild :: proc(g: ^GUI) {
    g.quick.dirty = false
    clear(&g.quick.results)
    g.quick.selected = 0
    g.quick.scroll = 0
    query := string(g.quick.query[:])
    ranks := make([dynamic]qk.Fuzzy_Rank, context.temp_allocator)

    switch g.quick.mode {
    case .Commands:
        cands := make([dynamic]string, context.temp_allocator)
        idxs := make([dynamic]int, context.temp_allocator)
        for &cmd in ALL_COMMANDS {
            if !command_available(g, &cmd) do continue
            buf: [768]u8
            pos := copy(buf[:], transmute([]u8)cmd.title)
            if len(cmd.english) > 0 && pos < len(buf) - 1 {
                buf[pos] = ' '
                pos += 1
                sn := min(len(cmd.english), len(buf) - pos)
                pos += copy(buf[pos:], transmute([]u8)cmd.english[:sn])
            }
            if len(cmd.keywords) > 0 && pos < len(buf) - 1 {
                buf[pos] = ' '
                pos += 1
                sn := min(len(cmd.keywords), len(buf) - pos)
                pos += copy(buf[pos:], transmute([]u8)cmd.keywords[:sn])
            }
            append(&cands, strings.clone(string(buf[:pos]), context.temp_allocator))
            append(&idxs, int(cmd.id))
        }
        qk.rank_fuzzy(query, cands[:], nil, false, &ranks)
        for r in ranks {
            if r.index < 0 || r.index >= len(idxs) do continue
            cmd_id := idxs[r.index]
            // 用表内顺序作为结果索引
            for &cmd, ci in ALL_COMMANDS {
                if int(cmd.id) == cmd_id {
                    append(&g.quick.results, Quick_Result{index = ci, score = r.score})
                    break
                }
            }
        }
    case .Files:
        recent_rels := make([dynamic]string, context.temp_allocator)
        root := g.file_index.root
        for r in g.recent_files {
            if !path_starts_with(r, root) do continue
            rel := path_relative_to(root, r, context.temp_allocator)
            if len(rel) > 0 && rel != r {
                buf := transmute([]u8)rel
                for i in 0 ..< len(buf) {
                    if buf[i] == '\\' do buf[i] = '/'
                }
                append(&recent_rels, rel)
            }
        }
        qk.rank_fuzzy(query, g.file_index.files[:], recent_rels[:], false, &ranks)
        for r in ranks {
            append(&g.quick.results, Quick_Result{index = r.index, score = r.score, recent = r.recent})
        }
    case .Lines:
        if len(query) > 0 {
            v, ok := strconv.parse_int(query)
            ll := int(ec.text_buffer_logical_line_count(&g.buf))
            if ok && v >= 1 && v <= ll {
                append(&g.quick.results, Quick_Result{index = v - 1})
            }
        }
    case .None:
    }
}

quick_effective_visible_rows :: proc "contextless" (g: ^GUI) -> int {
    lr := quick_list_rect(g)
    n := int(lr.h / QUICK_ROW_H)
    if n < 1 do n = 1
    return n
}

quick_panel_rect :: proc "contextless" (g: ^GUI) -> cui.CUI_Rect {
    w := QUICK_PANEL_W
    if w > g.viewport.x - 80 do w = g.viewport.x - 40
    if w < 260 do w = g.viewport.x - 20
    x := (g.viewport.x - w) * 0.5
    y := TITLE_H + menu_bar_height(g) + 46
    max_h := g.viewport.y - y - 80
    if max_h < 200 do max_h = g.viewport.y - y - 20
    if max_h < 120 do max_h = 120
    h := min(max_h, 420)
    return cui.CUI_Rect{x, y, w, h}
}

quick_input_rect :: proc "contextless" (g: ^GUI) -> cui.CUI_Rect {
    p := quick_panel_rect(g)
    return cui.CUI_Rect{p.x + QUICK_PAD, p.y + QUICK_PAD, p.w - QUICK_PAD * 2, QUICK_INPUT_H}
}

quick_list_rect :: proc "contextless" (g: ^GUI) -> cui.CUI_Rect {
    p := quick_panel_rect(g)
    list_y := p.y + QUICK_PAD + QUICK_INPUT_H + 6
    list_h := p.y + p.h - 28 - list_y
    if list_h < QUICK_ROW_H do list_h = QUICK_ROW_H
    return cui.CUI_Rect{p.x + 6, list_y, p.w - 12, list_h}
}

quick_item_at :: proc(g: ^GUI, mx, my: f32) -> int {
    lr := quick_list_rect(g)
    if !in_rect(lr, mx, my) do return -1
    row := int((my - lr.y) / QUICK_ROW_H)
    vis := quick_effective_visible_rows(g)
    if row < 0 || row >= vis do return -1
    idx := g.quick.scroll + row
    if idx < 0 || idx >= len(g.quick.results) do return -1
    return idx
}

quick_ensure_selected_visible :: proc(g: ^GUI) {
    vis := quick_effective_visible_rows(g)
    n := len(g.quick.results)
    if n == 0 {
        g.quick.selected = 0
        g.quick.scroll = 0
        return
    }
    if g.quick.selected < 0 do g.quick.selected = 0
    if g.quick.selected >= n do g.quick.selected = n - 1
    if g.quick.selected < g.quick.scroll do g.quick.scroll = g.quick.selected
    if g.quick.selected >= g.quick.scroll + vis do g.quick.scroll = g.quick.selected - vis + 1
    if g.quick.scroll < 0 do g.quick.scroll = 0
}

quick_move_selection :: proc(g: ^GUI, delta: int) {
    n := len(g.quick.results)
    if n == 0 do return
    g.quick.selected = clamp(g.quick.selected + delta, 0, n - 1)
    quick_ensure_selected_visible(g)
}

quick_execute_selected :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) {
    if len(g.quick.results) == 0 do return
    selected := g.quick.selected
    if selected < 0 || selected >= len(g.quick.results) do return
    res := g.quick.results[selected]
    mode := g.quick.mode
    switch mode {
    case .Commands:
        if res.index < 0 || res.index >= len(ALL_COMMANDS) do return
        cmd := &ALL_COMMANDS[res.index]
        close_quick(g)
        _ = run_command(g, ui, cmd)
    case .Files:
        if !g.file_index_loaded || res.index < 0 || res.index >= len(g.file_index.files) do return
        full := qk.file_index_full_path(&g.file_index, g.file_index.files[res.index], context.temp_allocator)
        close_quick(g)
        _ = gui_open_path(g, full)
    case .Lines:
        close_quick(g)
        ll := int(ec.text_buffer_logical_line_count(&g.buf))
        y := clamp(res.index, 0, max(ll - 1, 0))
        ec.text_buffer_cursor_move_to_logical(&g.buf, ec.Point{0, ec.Coord(y)})
        vis := int(g.editor_rect.h / ROW_H)
        if vis < 1 do vis = 1
        g.top_line = max(y - vis / 2, 0)
        set_status_fmt(g, "Line %d", y + 1)
    case .None:
    }
    if g.quick.mode != .None do quick_ensure_selected_visible(g)
}

quick_handle_input :: proc(g: ^GUI, ui: ^cui.CUI_Ctx, mx, my: f32, clicked: bool) -> bool {
    if g.quick.mode == .None do return false

    if g.pending_text_len > 0 {
        if g.quick.replace_on_input {
            clear(&g.quick.query)
            g.quick.replace_on_input = false
        }
        for i in 0 ..< g.pending_text_len {
            c := g.pending_text[i]
            if c < 32 || c == 127 do continue
            append(&g.quick.query, c)
        }
        g.pending_text_len = 0
        g.quick.dirty = true
    }

    if cui.cui_key_pressed(ui, cui.CUI_KEY_ESCAPE) {
        if len(g.quick.query) > 0 {
            close_quick(g)
        } else {
            close_quick(g)
        }
        return true
    }
    if cui.cui_key_pressed(ui, cui.CUI_KEY_BACKSPACE) {
        g.quick.replace_on_input = false
        remove_last_utf8_rune(&g.quick.query)
        g.quick.dirty = true
        return true
    }
    if cui.cui_key_pressed(ui, cui.CUI_KEY_UP) {
        if g.quick.dirty do quick_rebuild(g)
        quick_move_selection(g, -1)
        return true
    }
    if cui.cui_key_pressed(ui, cui.CUI_KEY_DOWN) {
        if g.quick.dirty do quick_rebuild(g)
        quick_move_selection(g, 1)
        return true
    }
    if cui.cui_key_pressed(ui, cui.CUI_KEY_PAGE_UP) {
        if g.quick.dirty do quick_rebuild(g)
        quick_move_selection(g, -quick_effective_visible_rows(g))
        return true
    }
    if cui.cui_key_pressed(ui, cui.CUI_KEY_PAGE_DOWN) {
        if g.quick.dirty do quick_rebuild(g)
        quick_move_selection(g, quick_effective_visible_rows(g))
        return true
    }
    if g.quick.dirty do quick_rebuild(g)
    if cui.cui_key_pressed(ui, cui.CUI_KEY_ENTER) {
        quick_execute_selected(g, ui)
        return true
    }

    if g.pending_scroll > 0.01 || g.pending_scroll < -0.01 {
        steps := int(g.pending_scroll * 3.0)
        if steps == 0 do steps = g.pending_scroll > 0 ? 1 : -1
        quick_move_selection(g, -steps)
        g.pending_scroll = 0
    }
    g.pending_scroll_x = 0

    if clicked {
        idx := quick_item_at(g, mx, my)
        if idx >= 0 {
            g.quick.selected = idx
            quick_execute_selected(g, ui)
        } else {
            p := quick_panel_rect(g)
            if !in_rect(p, mx, my) do close_quick(g)
        }
    }
    return true
}

quick_caret_rect :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) -> (x, y, w, h: f32, ok: bool) {
    if g.quick.mode == .None do return 0, 0, 0, 0, false
    f := quick_input_rect(g)
    inner_x := f.x + 10
    inner_w := f.w - 20
    caret_x := inner_x
    if len(g.quick.query) > 0 {
        mw := bytes_width(ui, cui.CUI_FONT_MONO, 14, g.quick.query[:])
        tx := inner_x
        if mw > inner_w - 4 do tx = inner_x + inner_w - 4 - mw
        caret_x = tx + mw + 2
    }
    return caret_x, f.y + 8, 2, f.h - 16, true
}

quick_mix_u8 :: proc "contextless" (x, y: u8, t: f32) -> u8 {
    v := f32(x) * t + f32(y) * (1 - t)
    if v < 0 do v = 0
    if v > 255 do v = 255
    return u8(v)
}

blend_color :: proc "contextless" (a, b: cui.CUI_Color, t: f32) -> cui.CUI_Color {
    return cui.CUI_Color{quick_mix_u8(a.r, b.r, t), quick_mix_u8(a.g, b.g, t), quick_mix_u8(a.b, b.b, t), 255}
}

file_ext_upper :: proc "contextless" (rel: string) -> string {
    base := path_basename(rel)
    dot := -1
    for i in 0 ..< len(base) {
        if base[i] == '.' do dot = i
    }
    if dot < 0 || dot + 1 >= len(base) do return "·"
    ext := base[dot + 1:]
    n := min(len(ext), 2)
    return ext[:n]
}

quick_icon_color :: proc "contextless" (col: Paint_Colors, mode: Quick_Mode, rel: string) -> cui.CUI_Color {
    switch mode {
    case .Commands:
        return col.menu_sel
    case .Lines:
        return col.secondary
    case .Files:
        ext := file_ext_upper(rel)
        if ext == "od" || ext == "OD" do return col.syntax[hl.Highlight_Kind.KeywordControl]
        if ext == "js" || ext == "JS" || ext == "ts" || ext == "TS" do return col.syntax[hl.Highlight_Kind.ConstantNumeric]
        if ext == "md" || ext == "MD" || ext == "txt" || ext == "TXT" do return col.syntax[hl.Highlight_Kind.String]
        if ext == "js" do return col.syntax[hl.Highlight_Kind.ConstantNumeric]
        if ext == "rs" || ext == "RS" do return col.syntax[hl.Highlight_Kind.Method]
        if ext == "json" || ext == "JSON" do return col.syntax[hl.Highlight_Kind.ConstantNumeric]
        return col.syntax[hl.Highlight_Kind.Variable]
    case .None:
    }
    return col.muted
}

quick_append_bytes :: proc "contextless" (buf: []u8, pos: ^int, src: []u8) {
    n := min(len(src), len(buf) - pos^)
    if n <= 0 do return
    pos^ += copy(buf[pos^:], src[:n])
}

quick_row_primary :: proc "contextless" (g: ^GUI, res: Quick_Result, mode: Quick_Mode, buf: []u8) -> int {
    pos := 0
    switch mode {
    case .Commands:
        if res.index >= 0 && res.index < len(ALL_COMMANDS) {
            cmd := &ALL_COMMANDS[res.index]
            quick_append_bytes(buf, &pos, transmute([]u8)cmd.title)
            quick_append_bytes(buf, &pos, transmute([]u8)string("  "))
            quick_append_bytes(buf, &pos, transmute([]u8)cmd.english)
        }
    case .Files:
        if g.file_index_loaded && res.index >= 0 && res.index < len(g.file_index.files) {
            rel := g.file_index.files[res.index]
            quick_append_bytes(buf, &pos, transmute([]u8)path_basename(rel))
        }
    case .Lines:
        quick_append_bytes(buf, &pos, transmute([]u8)string("第 "))
        pos = int_bytes(buf, pos, res.index + 1)
        quick_append_bytes(buf, &pos, transmute([]u8)string(" 行"))
    case .None:
    }
    return pos
}

quick_row_secondary :: proc "contextless" (g: ^GUI, res: Quick_Result, mode: Quick_Mode, buf: []u8) -> int {
    pos := 0
    switch mode {
    case .Commands:
        if res.index >= 0 && res.index < len(ALL_COMMANDS) {
            cmd := &ALL_COMMANDS[res.index]
            quick_append_bytes(buf, &pos, transmute([]u8)command_shortcut_label(cmd))
        }
    case .Files:
        if g.file_index_loaded && res.index >= 0 && res.index < len(g.file_index.files) {
            rel := g.file_index.files[res.index]
            dir_off := strings.last_index_byte(rel, '/') + 1
            if dir_off > 0 {
                quick_append_bytes(buf, &pos, transmute([]u8)rel[:dir_off - 1])
            }
        }
    case .Lines:
        quick_append_bytes(buf, &pos, transmute([]u8)string("跳转到该行"))
    case .None:
    }
    return pos
}

draw_quick_icon :: proc "contextless" (ui: ^cui.CUI_Ctx, x, y: f32, label: string, color, bg: cui.CUI_Color) {
    r := cui.CUI_Rect{x, y, 18, 18}
    fill := blend_color(color, bg, 0.18)
    cui.cui_draw_rect(ui, r, cui.cui_corners_all(4), fill)
    m := cui.cui_measure_text(ui, cui.CUI_FONT_BODY, 10, cast(cstring)raw_data(transmute([]u8)label), i32(len(label)))
    tw := text_width(ui, cui.CUI_FONT_BODY, 10, label)
    draw_text_lit(ui, cui.CUI_FONT_BODY, 10, x + (18 - tw) * 0.5, y + (18 - m.height) * 0.5, color, label)
}

draw_quick :: proc "contextless" (g: ^GUI, ui: ^cui.CUI_Ctx, rect: cui.CUI_Rect) {
    if g.quick.mode == .None do return
    col := g.colors
    p := quick_panel_rect(g)
    p.x += rect.x
    p.y += rect.y

    // 背景遮罩（暗化编辑器）
    // 面板
    cui.cui_draw_rect_border(ui, p, cui.cui_corners_all(8), col.menu_drop, col.panel_border, 1)

    f := quick_input_rect(g)
    f.x += rect.x
    f.y += rect.y
    cui.cui_draw_rect_border(ui, f, cui.cui_corners_all(6), col.field_bg, col.menu_sel, 1.5)

    placeholder := g.quick.mode == .Commands ? "输入命令名称" : g.quick.mode == .Files ? "输入文件名或路径" : "输入行号"
    inner_x := f.x + 10
    inner_y := f.y + (f.h - 16) * 0.5
    cui.cui_push_clip(ui, cui.CUI_Rect{f.x + 4, f.y + 2, f.w - 62, f.h - 4})
    if len(g.quick.query) > 0 {
        mw := bytes_width(ui, cui.CUI_FONT_MONO, 14, g.quick.query[:])
        tx := inner_x
        if mw > f.w - 72 do tx = inner_x + (f.w - 72) - mw
        draw_text_bytes(ui, cui.CUI_FONT_MONO, 14, tx, inner_y, col.fg, g.quick.query[:])
        caret_x := tx + mw + 2
        cui.cui_draw_rect(ui, cui.CUI_Rect{caret_x, f.y + 8, 2, f.h - 16}, cui.cui_corners_all(0), col.fg)
    } else {
        draw_text_lit(ui, cui.CUI_FONT_BODY, 14, inner_x, inner_y, col.muted, placeholder)
        cui.cui_draw_rect(ui, cui.CUI_Rect{inner_x, f.y + 8, 2, f.h - 16}, cui.cui_corners_all(0), col.fg)
    }
    cui.cui_pop_clip(ui)

    count_buf: [32]u8
    cp := 0
    if g.quick.mode == .Files && !g.file_index_loaded {
        cp = append_lit(count_buf[:], cp, "索引中")
    } else {
        cp = int_bytes(count_buf[:], cp, len(g.quick.results))
        cp = append_lit(count_buf[:], cp, " 项")
    }
    cw := bytes_width(ui, cui.CUI_FONT_BODY, 12, count_buf[:cp])
    draw_text_bytes(ui, cui.CUI_FONT_BODY, 12, f.x + f.w - 12 - cw, f.y + (f.h - 14) * 0.5, col.muted, count_buf[:cp])

    lr := quick_list_rect(g)
    lr.x += rect.x
    lr.y += rect.y
    clip := cui.CUI_Rect{lr.x, lr.y, lr.w, lr.h}
    cui.cui_push_clip(ui, clip)

    vis := quick_effective_visible_rows(g)
    primary_buf: [256]u8
    secondary_buf: [512]u8
    for row in 0 ..< vis {
        ridx := g.quick.scroll + row
        if ridx >= len(g.quick.results) do break
        res := g.quick.results[ridx]
        r := cui.CUI_Rect{lr.x + 2, lr.y + f32(row) * QUICK_ROW_H, lr.w - 4, QUICK_ROW_H - 2}
        selected := ridx == g.quick.selected
        hovered := in_rect(r, g.mouse_x, g.mouse_y)
        fg := col.menu_fg
        muted := col.muted
        if selected {
            cui.cui_draw_rect(ui, r, cui.cui_corners_all(4), col.menu_sel)
            fg = col.menu_sel_fg
            muted = col.menu_sel_fg
        } else if hovered {
            cui.cui_draw_rect(ui, r, cui.cui_corners_all(4), col.btn_hover)
        }

        icon_x := r.x + 8
        icon_y := r.y + (QUICK_ROW_H - 2 - 18) * 0.5
        icon_label := ">"
        icon_color := quick_icon_color(col, g.quick.mode, "")
        switch g.quick.mode {
        case .Commands:
            icon_label = ">"
            icon_color = col.menu_sel
        case .Files:
            if g.file_index_loaded && res.index >= 0 && res.index < len(g.file_index.files) {
                rel := g.file_index.files[res.index]
                icon_label = file_ext_upper(rel)
                if len(icon_label) > 2 do icon_label = icon_label[:2]
                icon_color = quick_icon_color(col, .Files, rel)
            }
        case .Lines:
            icon_label = "#"
            icon_color = col.secondary
        case .None:
        }
        draw_quick_icon(ui, icon_x, icon_y, icon_label, icon_color, selected ? col.menu_sel : col.menu_drop)

        primary_len := quick_row_primary(g, res, g.quick.mode, primary_buf[:])
        secondary_len := quick_row_secondary(g, res, g.quick.mode, secondary_buf[:])
        primary := primary_buf[:primary_len]
        secondary := secondary_buf[:secondary_len]

        text_x := icon_x + 18 + 8
        primary_w := bytes_width(ui, cui.CUI_FONT_BODY, 13, primary)
        badge_text := ""
        if g.quick.mode == .Files && res.recent do badge_text = "最近打开"
        badge_w: f32 = 0
        if len(badge_text) > 0 {
            badge_w = text_width(ui, cui.CUI_FONT_BODY, 11, badge_text) + 12
        }
        right_limit := r.x + r.w - 10 - badge_w
        if g.quick.mode == .Commands && len(secondary) > 0 {
            sw := bytes_width(ui, cui.CUI_FONT_BODY, 12, secondary)
            draw_text_bytes(ui, cui.CUI_FONT_BODY, 12, right_limit - sw, r.y + (QUICK_ROW_H - 2 - 14) * 0.5, muted, secondary)
            right_limit -= sw + 12
        }
        clip_w := max(right_limit - text_x, 0)
        if clip_w > 0 {
            row_clip := cui.CUI_Rect{text_x, r.y, clip_w, QUICK_ROW_H - 2}
            cui.cui_push_clip(ui, row_clip)
            draw_text_bytes(ui, cui.CUI_FONT_BODY, 13, text_x, r.y + (QUICK_ROW_H - 2 - 16) * 0.5, fg, primary)
            if g.quick.mode == .Files && len(secondary) > 0 {
                sx := text_x + primary_w + 10
                draw_text_bytes(ui, cui.CUI_FONT_BODY, 12, sx, r.y + (QUICK_ROW_H - 2 - 14) * 0.5, muted, secondary)
            } else if g.quick.mode == .Lines && len(secondary) > 0 {
                sx := text_x + primary_w + 12
                draw_text_bytes(ui, cui.CUI_FONT_MONO, 12, sx, r.y + (QUICK_ROW_H - 2 - 14) * 0.5, muted, secondary)
            }
            cui.cui_pop_clip(ui)
        }
        if len(badge_text) > 0 {
            bw := text_width(ui, cui.CUI_FONT_BODY, 11, badge_text)
            bx := r.x + r.w - 10 - bw
            by := r.y + (QUICK_ROW_H - 2 - 14) * 0.5
            draw_text_lit(ui, cui.CUI_FONT_BODY, 11, bx, by, selected ? col.menu_sel_fg : col.menu_sel, badge_text)
        }
    }
    cui.cui_pop_clip(ui)

    if len(g.quick.results) == 0 {
        msg := g.quick.mode == .Lines ? "输入有效行号" : "无匹配结果"
        if g.quick.mode == .Files && !g.file_index_loaded do msg = "正在索引文件..."
        draw_text_lit(ui, cui.CUI_FONT_BODY, 13, lr.x + 14, lr.y + 8, col.muted, msg)
    }

    hint := "↑↓ 选择   Enter 确认   Esc 取消"
    draw_text_lit(ui, cui.CUI_FONT_BODY, 11, p.x + 14, p.y + p.h - 20, col.muted, hint)
}
