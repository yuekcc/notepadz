package main

import cui "../cui"
import ec "../edit_core"

TOOLBAR_H :: f32(36)
STATUS_H :: f32(24)
FIND_ROW_H :: f32(32)
PAD_X :: f32(8)
PAD_Y :: f32(6)
FONT_SIZE :: f32(13)
ROW_H :: f32(19)
BTN_W :: f32(50)
BTN_GAP :: f32(5)

Token_Render :: struct {
    start, end: int,
    kind: ec.Highlight_Kind,
}

Row_Render :: struct {
    display: [dynamic]u8,
    tokens: [dynamic]Token_Render,
    logical_y: int,
    line_no: int,
    seg_start, seg_end: int,
    col_start: int,
    sel_start_col, sel_end_col: int,
    cursor_col: int,
    show_line_no: bool,
}

GUI :: struct {
    app: ^cui.CUI_App,
    buf: ec.Text_Buffer,
    filename: [dynamic]u8,
    has_file: bool,
    lang_id: string,
    viewport: cui.CUI_Vec2,
    editor_rect: cui.CUI_Rect,
    cell_w, cell_h: f32,
    margin_cols: int,
    wrap_enabled: bool,
    top_line: int,
    editor_cols: int,
    find_open: bool,
    replace_open: bool,
    focus_field: int,
    pattern: [dynamic]u8,
    replacement: [dynamic]u8,
    opts: ec.Search_Options,
    pending_text: [4096]u8,
    pending_text_len: int,
    pending_scroll: f32,
    status_buf: [256]u8,
    status_len: int,
    title_buf: [512]u8,
    title_len: int,
    render_text: [dynamic]u8,
    line_starts: [dynamic]int,
    layout_dirty: bool,
    rows: [dynamic]Row_Render,
    rows_len: int,
    sel_has: bool,
    sel_beg_off, sel_end_off: int,
    dragging: bool,
    title_prev: [512]u8,
    title_prev_len: int,
}

Paint_Colors :: struct {
    bg, surface, raised, fg, secondary, muted, border, accent, accent_subtle: cui.CUI_Color,
    syntax: [13]cui.CUI_Color,
}

paint_colors :: proc "contextless" (ui: ^cui.CUI_Ctx) -> Paint_Colors {
    c: Paint_Colors
    c.bg = cui.cui_color_of(ui, cui.cui_color_token(cui.CUI_TOKEN_BACKGROUND))
    c.surface = cui.cui_color_of(ui, cui.cui_color_token(cui.CUI_TOKEN_SURFACE))
    c.raised = cui.cui_color_of(ui, cui.cui_color_token(cui.CUI_TOKEN_SURFACE_RAISED))
    c.fg = cui.cui_color_of(ui, cui.cui_color_token(cui.CUI_TOKEN_FOREGROUND))
    c.secondary = cui.cui_color_of(ui, cui.cui_color_token(cui.CUI_TOKEN_TEXT_SECONDARY))
    c.muted = cui.cui_color_of(ui, cui.cui_color_token(cui.CUI_TOKEN_TEXT_MUTED))
    c.border = cui.cui_color_of(ui, cui.cui_color_token(cui.CUI_TOKEN_BORDER))
    c.accent = cui.cui_color_of(ui, cui.cui_color_token(cui.CUI_TOKEN_ACCENT))
    c.accent_subtle = cui.cui_color_of(ui, cui.cui_color_token(cui.CUI_TOKEN_ACCENT_SUBTLE))
    c.syntax[ec.Highlight_Kind.Text] = c.fg
    c.syntax[ec.Highlight_Kind.Comment] = cui.CUI_Color{0x82, 0x8A, 0x96, 0xFF}
    c.syntax[ec.Highlight_Kind.String] = cui.CUI_Color{0x9E, 0xCE, 0x6A, 0xFF}
    c.syntax[ec.Highlight_Kind.Number] = cui.CUI_Color{0xE5, 0xC0, 0x7B, 0xFF}
    c.syntax[ec.Highlight_Kind.Keyword] = cui.CUI_Color{0xC6, 0x92, 0xEA, 0xFF}
    c.syntax[ec.Highlight_Kind.Type] = cui.CUI_Color{0x7A, 0xC7, 0xFF, 0xFF}
    c.syntax[ec.Highlight_Kind.Constant] = cui.CUI_Color{0xE0, 0x8A, 0x7A, 0xFF}
    c.syntax[ec.Highlight_Kind.Preproc] = cui.CUI_Color{0xE0, 0x8A, 0x7A, 0xFF}
    c.syntax[ec.Highlight_Kind.Function] = cui.CUI_Color{0x82, 0xAA, 0xFF, 0xFF}
    c.syntax[ec.Highlight_Kind.Heading] = cui.CUI_Color{0x7A, 0xC7, 0xFF, 0xFF}
    c.syntax[ec.Highlight_Kind.Inserted] = cui.CUI_Color{0x8B, 0xD4, 0x9A, 0xFF}
    c.syntax[ec.Highlight_Kind.Deleted] = cui.CUI_Color{0xE0, 0x7A, 0x7A, 0xFF}
    c.syntax[ec.Highlight_Kind.Meta] = c.secondary
    return c
}

draw_text_bytes :: proc "contextless" (ui: ^cui.CUI_Ctx, font: i32, size: f32, x, y: f32, color: cui.CUI_Color, bytes: []u8) {
    if len(bytes) == 0 do return
    cui.cui_draw_text(ui, font, size, cui.CUI_Vec2{x, y}, color, cast(cstring)raw_data(bytes), i32(len(bytes)))
}

draw_text_lit :: proc "contextless" (ui: ^cui.CUI_Ctx, font: i32, size: f32, x, y: f32, color: cui.CUI_Color, s: string) {
    draw_text_bytes(ui, font, size, x, y, color, transmute([]u8)s)
}

int_bytes :: proc "contextless" (buf: []u8, pos: int, v: int) -> int {
    tmp: [24]u8
    n := 0
    x := v
    p := pos
    if x < 0 {
        if p < len(buf) {
            buf[p] = '-'
            p += 1
        }
        x = -x
    }
    if x == 0 {
        tmp[0] = '0'
        n = 1
    } else {
        for x > 0 {
            tmp[n] = u8('0' + (x % 10))
            n += 1
            x /= 10
        }
    }
    for i := n - 1; i >= 0; i -= 1 {
        if p < len(buf) {
            buf[p] = tmp[i]
            p += 1
        }
    }
    return p
}

append_bytes :: proc "contextless" (buf: []u8, pos: int, src: []u8) -> int {
    if pos >= len(buf) do return pos
    return pos + copy(buf[pos:], src)
}

append_lit :: proc "contextless" (buf: []u8, pos: int, s: string) -> int {
    return append_bytes(buf, pos, transmute([]u8)s)
}

toolbar_btn_rect :: proc "contextless" (i: int, vw: f32) -> cui.CUI_Rect {
    x := vw - 12 - f32(6 - i) * (BTN_W + BTN_GAP)
    return cui.CUI_Rect{x, 6, BTN_W, 24}
}

find_panel_height :: proc "contextless" (g: ^GUI) -> f32 {
    if !g.find_open do return 0
    return g.replace_open ? FIND_ROW_H * 2 : FIND_ROW_H
}

find_field_rect :: proc "contextless" (g: ^GUI, vw: f32, index: int) -> cui.CUI_Rect {
    y := f32(4) + (index == 1 ? FIND_ROW_H : 0)
    x := f32(62)
    w := vw - 62 - 170
    if w < 80 do w = 80
    return cui.CUI_Rect{x, y, w, 24}
}

find_btn_rect :: proc "contextless" (g: ^GUI, vw: f32, which: int) -> cui.CUI_Rect {
    y0 := f32(4)
    switch which {
    case 0: return cui.CUI_Rect{vw - 230, y0, 34, 24} // Aa
    case 1: return cui.CUI_Rect{vw - 190, y0, 30, 24} // W
    case 2: return cui.CUI_Rect{vw - 154, y0, 34, 24} // .*
    case 3: return cui.CUI_Rect{vw - 112, y0, 48, 24} // Next
    case 4: return cui.CUI_Rect{vw - 58, y0, 50, 24}  // Close
    case 5: return cui.CUI_Rect{vw - 178, y0 + FIND_ROW_H, 74, 24} // Replace
    case 6: return cui.CUI_Rect{vw - 98, y0 + FIND_ROW_H, 90, 24}  // All
    }
    return cui.CUI_Rect{}
}

in_rect :: proc "contextless" (r: cui.CUI_Rect, x, y: f32) -> bool {
    return x >= r.x && x < r.x + r.w && y >= r.y && y < r.y + r.h
}

paint_ui :: proc "c" (ui: ^cui.CUI_Ctx, rect: cui.CUI_Rect, user: rawptr) {
    g_ptr := (cast(^rawptr)user)^
    g := cast(^GUI)g_ptr
    col := paint_colors(ui)
    cui.cui_draw_rect(ui, rect, cui.cui_corners_all(0), col.bg)

    // toolbar
    tb := cui.CUI_Rect{rect.x, rect.y, rect.w, TOOLBAR_H}
    cui.cui_draw_rect(ui, tb, cui.cui_corners_all(0), col.surface)
    cui.cui_draw_rect(ui, cui.CUI_Rect{rect.x, rect.y + TOOLBAR_H - 1, rect.w, 1}, cui.cui_corners_all(0), col.border)
    draw_text_bytes(ui, cui.CUI_FONT_MEDIUM, 13, rect.x + 12, rect.y + 10, col.fg, g.title_buf[:g.title_len])
    labels := []string{"Open", "Save", "Undo", "Redo", "Find", "Wrap"}
    for i in 0 ..< 6 {
        r := toolbar_btn_rect(i, rect.w)
        r.x += rect.x
        r.y += rect.y
        bg := col.raised
        if i == 5 && g.wrap_enabled do bg = col.accent_subtle
        cui.cui_draw_rect(ui, r, cui.cui_corners_all(6), bg)
        draw_text_lit(ui, cui.CUI_FONT_BODY, 12, r.x + 8, r.y + 5, col.fg, labels[i])
    }

    // find bar
    if g.find_open {
        fy := rect.y + TOOLBAR_H
        fh := find_panel_height(g)
        fr := cui.CUI_Rect{rect.x, fy, rect.w, fh}
        cui.cui_draw_rect(ui, fr, cui.cui_corners_all(0), col.raised)
        cui.cui_draw_rect(ui, cui.CUI_Rect{rect.x, fy + fh - 1, rect.w, 1}, cui.cui_corners_all(0), col.border)
        draw_text_lit(ui, cui.CUI_FONT_BODY, 12, rect.x + 10, fy + 8, col.secondary, "Find:")
        f0 := find_field_rect(g, rect.w, 0)
        f0.x += rect.x
        f0.y += fy
        cui.cui_draw_rect(ui, f0, cui.cui_corners_all(6), col.bg)
        if g.focus_field == 1 {
            cui.cui_draw_rect_border(ui, f0, cui.cui_corners_all(6), col.bg, col.accent, 1)
        }
        draw_text_bytes(ui, cui.CUI_FONT_MONO, 12, f0.x + 6, f0.y + 5, col.fg, g.pattern[:])
        if g.replace_open {
            draw_text_lit(ui, cui.CUI_FONT_BODY, 12, rect.x + 10, fy + FIND_ROW_H + 8, col.secondary, "Replace:")
            f1 := find_field_rect(g, rect.w, 1)
            f1.x += rect.x
            f1.y += fy
            cui.cui_draw_rect(ui, f1, cui.cui_corners_all(6), col.bg)
            if g.focus_field == 2 {
                cui.cui_draw_rect_border(ui, f1, cui.cui_corners_all(6), col.bg, col.accent, 1)
            }
            draw_text_bytes(ui, cui.CUI_FONT_MONO, 12, f1.x + 6, f1.y + 5, col.fg, g.replacement[:])
        }
        toggles := []string{"Aa", "W", ".*"}
        for i in 0 ..< 3 {
            r := find_btn_rect(g, rect.w, i)
            r.x += rect.x
            r.y += fy
            active := (i == 0 && g.opts.match_case) || (i == 1 && g.opts.whole_word) || (i == 2 && g.opts.use_regex)
            bg := active ? col.accent_subtle : col.surface
            cui.cui_draw_rect(ui, r, cui.cui_corners_all(5), bg)
            draw_text_lit(ui, cui.CUI_FONT_BODY, 11, r.x + 7, r.y + 5, col.fg, toggles[i])
        }
        bnext := find_btn_rect(g, rect.w, 3)
        bnext.x += rect.x
        bnext.y += fy
        cui.cui_draw_rect(ui, bnext, cui.cui_corners_all(5), col.accent)
        draw_text_lit(ui, cui.CUI_FONT_BODY, 11, bnext.x + 8, bnext.y + 5, cui.CUI_Color{255, 255, 255, 255}, "Next")
        bclose := find_btn_rect(g, rect.w, 4)
        bclose.x += rect.x
        bclose.y += fy
        cui.cui_draw_rect(ui, bclose, cui.cui_corners_all(5), col.surface)
        draw_text_lit(ui, cui.CUI_FONT_BODY, 11, bclose.x + 7, bclose.y + 5, col.fg, "Close")
        if g.replace_open {
            br := find_btn_rect(g, rect.w, 5)
            br.x += rect.x
            br.y += fy
            cui.cui_draw_rect(ui, br, cui.cui_corners_all(5), col.raised)
            draw_text_lit(ui, cui.CUI_FONT_BODY, 11, br.x + 7, br.y + 5, col.fg, "Replace")
            ba := find_btn_rect(g, rect.w, 6)
            ba.x += rect.x
            ba.y += fy
            cui.cui_draw_rect(ui, ba, cui.cui_corners_all(5), col.raised)
            draw_text_lit(ui, cui.CUI_FONT_BODY, 11, ba.x + 18, ba.y + 5, col.fg, "All")
        }
    }

    // editor
    er := g.editor_rect
    er.x += rect.x
    er.y += rect.y
    cui.cui_draw_rect(ui, er, cui.cui_corners_all(0), col.bg)
    cui.cui_push_clip(ui, er)
    code_left := er.x + f32(g.margin_cols) * g.cell_w
    gutter_x := er.x + f32(g.margin_cols - 2) * g.cell_w
    cui.cui_draw_rect(ui, cui.CUI_Rect{gutter_x, er.y, 1, er.h}, cui.cui_corners_all(0), col.border)

    for ri in 0 ..< g.rows_len {
        row := &g.rows[ri]
        ry := er.y + PAD_Y + f32(ri) * ROW_H
        if ry + ROW_H > er.y + er.h do break
        if row.show_line_no {
            num: [24]u8
            digits := int_bytes(num[:], 0, row.line_no)
            nx := er.x + PAD_X + f32(g.margin_cols - 3 - digits) * g.cell_w
            if nx < er.x + PAD_X do nx = er.x + PAD_X
            draw_text_bytes(ui, cui.CUI_FONT_MONO, FONT_SIZE, nx, ry + 2, col.muted, num[:digits])
        }
        if row.sel_end_col > row.sel_start_col {
            sx1 := code_left + f32(row.sel_start_col) * g.cell_w
            sx2 := code_left + f32(row.sel_end_col) * g.cell_w
            cui.cui_draw_rect(ui, cui.CUI_Rect{sx1, ry, sx2 - sx1, ROW_H}, cui.cui_corners_all(0), col.accent_subtle)
        }
        x := code_left
        pos := 0
        disp := row.display[:]
        for tok in row.tokens {
            if tok.start > pos {
                seg := disp[pos:tok.start]
                draw_text_bytes(ui, cui.CUI_FONT_MONO, FONT_SIZE, x, ry + 2, col.syntax[ec.Highlight_Kind.Text], seg)
                x += cui.cui_measure_text(ui, cui.CUI_FONT_MONO, FONT_SIZE, cast(cstring)raw_data(seg), i32(len(seg))).width
            }
            if tok.end > tok.start {
                seg := disp[tok.start:tok.end]
                color := col.syntax[tok.kind]
                draw_text_bytes(ui, cui.CUI_FONT_MONO, FONT_SIZE, x, ry + 2, color, seg)
                x += cui.cui_measure_text(ui, cui.CUI_FONT_MONO, FONT_SIZE, cast(cstring)raw_data(seg), i32(len(seg))).width
            }
            pos = tok.end
        }
        if pos < len(disp) {
            seg := disp[pos:]
            draw_text_bytes(ui, cui.CUI_FONT_MONO, FONT_SIZE, x, ry + 2, col.syntax[ec.Highlight_Kind.Text], seg)
        }
        if row.cursor_col >= 0 {
            cx := code_left + f32(row.cursor_col) * g.cell_w
            cui.cui_draw_rect(ui, cui.CUI_Rect{cx, ry + 1, 2, ROW_H - 2}, cui.cui_corners_all(0), col.accent)
        }
    }
    cui.cui_pop_clip(ui)

    // status bar
    sy := rect.y + rect.h - STATUS_H
    cui.cui_draw_rect(ui, cui.CUI_Rect{rect.x, sy, rect.w, STATUS_H}, cui.cui_corners_all(0), col.surface)
    cui.cui_draw_rect(ui, cui.CUI_Rect{rect.x, sy, rect.w, 1}, cui.cui_corners_all(0), col.border)
    draw_text_bytes(ui, cui.CUI_FONT_BODY, 12, rect.x + 10, sy + 4, col.secondary, g.status_buf[:g.status_len])
}
