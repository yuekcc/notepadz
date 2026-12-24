package main

import cui "../cui"
import ec "../edit_core"
import hl "../highlight"

TITLE_H :: f32(32)
TITLE_BTN_W :: f32(46)
TITLE_FONT_SIZE :: f32(13)
MENU_H :: f32(30)
STATUS_H :: f32(26)
FIND_ROW_H :: f32(36)
FIND_CTRL_H :: f32(26)
FIND_PAD_X :: f32(12)
FIND_GAP :: f32(6)
FIND_FONT_SIZE :: f32(13)
PAD_X :: f32(8)
FONT_SIZE :: f32(15)
STATUS_FONT_SIZE :: f32(13)
MENU_FONT_SIZE :: f32(13)
MENU_ITEM_H :: f32(28)
ROW_H :: f32(24)
PICKER_ROW_H :: f32(24)
PICKER_MENU_ROW_H :: f32(26)
PICKER_INDENT_ROW_H :: f32(28)

Menu_Kind :: enum u8 {
    None,
    File,
    Edit,
    View,
    Help,
}

Menu_Action :: enum u8 {
    None,
    New,
    Open,
    Save,
    SaveAs,
    Quit,
    Undo,
    Redo,
    Cut,
    Copy,
    Paste,
    Find,
    Replace,
    SelectAll,
    ToggleWrap,
    About,
}

Picker_Kind :: enum u8 {
    None,
    Language,
    LineEnding,
    Encoding,
    Indent,
}

@(private)
ENCODING_NAMES := [?]string{
    "UTF-8",
    "UTF-8 BOM",
    "UTF-16LE",
    "UTF-16BE",
    "UTF-32LE",
    "UTF-32BE",
    "GB18030",
}

MenuItem :: struct {
    label: string,
    shortcut: string,
    action: Menu_Action,
}

@(private)
MENU_FILE_ITEMS := [?]MenuItem{
    {"新建", "Ctrl+N", .New},
    {"打开(O)", "Ctrl+O", .Open},
    {"保存(S)", "Ctrl+S", .Save},
    {"另存为(A)", "Ctrl+Shift+S", .SaveAs},
    {"退出(X)", "Ctrl+Q", .Quit},
}

@(private)
MENU_EDIT_ITEMS := [?]MenuItem{
    {"撤销(U)", "Ctrl+Z", .Undo},
    {"重做(R)", "Ctrl+Y", .Redo},
    {"剪切(T)", "Ctrl+X", .Cut},
    {"复制(C)", "Ctrl+C", .Copy},
    {"粘贴(P)", "Ctrl+V", .Paste},
    {"查找(F)", "Ctrl+F", .Find},
    {"替换(L)", "Ctrl+R", .Replace},
    {"全选(A)", "Ctrl+A", .SelectAll},
}

@(private)
MENU_VIEW_ITEMS := [?]MenuItem{
    {"自动换行(W)", "Alt+Z", .ToggleWrap},
}

@(private)
MENU_HELP_ITEMS := [?]MenuItem{
    {"关于(A)", "", .About},
}

menu_items :: proc "contextless" (menu: Menu_Kind) -> []MenuItem {
    switch menu {
    case .File: return MENU_FILE_ITEMS[:]
    case .Edit: return MENU_EDIT_ITEMS[:]
    case .View: return MENU_VIEW_ITEMS[:]
    case .Help: return MENU_HELP_ITEMS[:]
    case .None:
    }
    return nil
}

menu_title :: proc "contextless" (menu: Menu_Kind) -> string {
    switch menu {
    case .File: return "文件(F)"
    case .Edit: return "编辑(E)"
    case .View: return "视图(V)"
    case .Help: return "帮助(H)"
    case .None:
    }
    return ""
}

menu_kind_at :: proc "contextless" (i: int) -> Menu_Kind {
    return Menu_Kind(u8(i + 1))
}

Token_Render :: struct {
    start, end: int,
    kind: hl.Highlight_Kind,
}

Line_Token :: struct {
    start, end: int,
    kind: hl.Highlight_Kind,
}

Row_Render :: struct {
    display: [dynamic]u8,
    tokens: [dynamic]Token_Render,
    logical_y: int,
    line_no: int,
    seg_start, seg_end: int,
    col_start: int,
    cols: int,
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
    h_scroll: int,
    cur_row_col: int,
    scroll_beyond_last_line: bool,
    settings_invalid: bool,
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
    pending_scroll_x: f32,
    status_buf: [256]u8,
    status_len: int,
    status_right_buf: [512]u8,
    status_right_len: int,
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
    drag_word: bool,
    drag_word_beg, drag_word_end: int,
    title_prev: [512]u8,
    title_prev_len: int,
    menu_open: Menu_Kind,
    about_open: bool,
    quit_prompt_open: bool,
    mouse_x, mouse_y: f32,
    picker: Picker_Kind,
    picker_scroll: int,
    picker_selected: int,
    tabs_selected: bool,
    tab_size: int,
    lang_auto: bool,
    status_rects: [4]cui.CUI_Rect,
    maximized: bool,
    hl_cache: hl.Highlighter_Cache,
    hl_doc: hl.Doc,
    hl_lang_index: int,
    last_cursor_offset: int,
    last_buffer_generation: u32,
}

Paint_Colors :: struct {
    bg, active_line, fg, secondary, muted: cui.CUI_Color,
    line_no, line_no_active, selection, cursor: cui.CUI_Color,
    menu_bg, menu_fg, menu_sel, menu_sel_fg: cui.CUI_Color,
    menu_drop, menu_border, status_bg, status_fg: cui.CUI_Color,
    find_bg, field_bg, field_border, border: cui.CUI_Color,
    panel_bg, panel_border: cui.CUI_Color,
    title_bg, title_fg, title_inactive, title_hover, title_close_hover, title_icon: cui.CUI_Color,
    btn_bg, btn_hover, accent_hover: cui.CUI_Color,
    syntax: [hl.HIGHLIGHT_KIND_COUNT]cui.CUI_Color,
}

paint_colors :: proc "contextless" (ui: ^cui.CUI_Ctx) -> Paint_Colors {
    _ = ui
    c: Paint_Colors
    c.bg = cui.CUI_Color{0x16, 0x16, 0x17, 0xFF}
    c.active_line = cui.CUI_Color{0x43, 0x44, 0x45, 0xFF}
    c.fg = cui.CUI_Color{0xE6, 0xE6, 0xE6, 0xFF}
    c.secondary = cui.CUI_Color{0xC8, 0xC8, 0xC8, 0xFF}
    c.muted = cui.CUI_Color{0x8A, 0x8A, 0x8A, 0xFF}
    c.line_no = cui.CUI_Color{0xA8, 0xA8, 0xA8, 0xFF}
    c.line_no_active = cui.CUI_Color{0xE0, 0xE0, 0xE0, 0xFF}
    c.selection = cui.CUI_Color{0x26, 0x4F, 0x78, 0xFF}
    c.cursor = cui.CUI_Color{0xD4, 0xD4, 0xD4, 0xFF}
    c.menu_bg = cui.CUI_Color{0x2D, 0x55, 0x6B, 0xFF}
    c.menu_fg = cui.CUI_Color{0xF2, 0xF5, 0xF7, 0xFF}
    c.menu_sel = cui.CUI_Color{0x8E, 0xC4, 0x3D, 0xFF}
    c.menu_sel_fg = cui.CUI_Color{0x16, 0x16, 0x17, 0xFF}
    c.menu_drop = cui.CUI_Color{0x46, 0x48, 0x48, 0xFF}
    c.menu_border = cui.CUI_Color{0xB8, 0xB8, 0xB8, 0xFF}
    c.status_bg = cui.CUI_Color{0x2D, 0x55, 0x6B, 0xFF}
    c.status_fg = cui.CUI_Color{0xFF, 0xFF, 0xFF, 0xFF}
    c.find_bg = cui.CUI_Color{0x24, 0x25, 0x26, 0xFF}
    c.field_bg = cui.CUI_Color{0x16, 0x16, 0x17, 0xFF}
    c.field_border = cui.CUI_Color{0x6A, 0x6A, 0x6A, 0xFF}
    c.border = cui.CUI_Color{0x4A, 0x4A, 0x4A, 0xFF}
    c.panel_bg = cui.CUI_Color{0x46, 0x48, 0x48, 0xFF}
    c.panel_border = cui.CUI_Color{0xC8, 0xC8, 0xC8, 0xFF}
    c.title_bg = cui.CUI_Color{0x22, 0x42, 0x53, 0xFF}
    c.title_fg = cui.CUI_Color{0xE8, 0xEE, 0xF2, 0xFF}
    c.title_inactive = cui.CUI_Color{0x93, 0xA6, 0xB0, 0xFF}
    c.title_hover = cui.CUI_Color{0x38, 0x62, 0x79, 0xFF}
    c.title_close_hover = cui.CUI_Color{0xC4, 0x2B, 0x1C, 0xFF}
    c.title_icon = cui.CUI_Color{0xFF, 0xFF, 0xFF, 0xFF}
    c.btn_bg = c.menu_drop
    c.btn_hover = cui.CUI_Color{0x59, 0x5C, 0x5C, 0xFF}
    c.accent_hover = cui.CUI_Color{0xA2, 0xD2, 0x58, 0xFF}
    c.syntax[hl.Highlight_Kind.Other] = c.fg
    c.syntax[hl.Highlight_Kind.Comment] = cui.CUI_Color{0x82, 0x8A, 0x96, 0xFF}
    c.syntax[hl.Highlight_Kind.Method] = cui.CUI_Color{0x82, 0xAA, 0xFF, 0xFF}
    c.syntax[hl.Highlight_Kind.String] = cui.CUI_Color{0x9E, 0xCE, 0x6A, 0xFF}
    c.syntax[hl.Highlight_Kind.Variable] = cui.CUI_Color{0x7A, 0xC7, 0xFF, 0xFF}
    c.syntax[hl.Highlight_Kind.ConstantLanguage] = cui.CUI_Color{0xE0, 0x8A, 0x7A, 0xFF}
    c.syntax[hl.Highlight_Kind.ConstantNumeric] = cui.CUI_Color{0xE5, 0xC0, 0x7B, 0xFF}
    c.syntax[hl.Highlight_Kind.KeywordControl] = cui.CUI_Color{0xC6, 0x92, 0xEA, 0xFF}
    c.syntax[hl.Highlight_Kind.KeywordOther] = cui.CUI_Color{0x7A, 0xC7, 0xFF, 0xFF}
    c.syntax[hl.Highlight_Kind.KeywordPreprocessor] = cui.CUI_Color{0xE0, 0x8A, 0x7A, 0xFF}
    c.syntax[hl.Highlight_Kind.MarkupBold] = c.fg
    c.syntax[hl.Highlight_Kind.MarkupChanged] = cui.CUI_Color{0x7A, 0xC7, 0xFF, 0xFF}
    c.syntax[hl.Highlight_Kind.MarkupDeleted] = cui.CUI_Color{0xE0, 0x7A, 0x7A, 0xFF}
    c.syntax[hl.Highlight_Kind.MarkupHeading] = cui.CUI_Color{0x7A, 0xC7, 0xFF, 0xFF}
    c.syntax[hl.Highlight_Kind.MarkupInserted] = cui.CUI_Color{0x8B, 0xD4, 0x9A, 0xFF}
    c.syntax[hl.Highlight_Kind.MarkupItalic] = c.fg
    c.syntax[hl.Highlight_Kind.MarkupLink] = cui.CUI_Color{0x7A, 0xC7, 0xFF, 0xFF}
    c.syntax[hl.Highlight_Kind.MarkupList] = cui.CUI_Color{0x7A, 0xC7, 0xFF, 0xFF}
    c.syntax[hl.Highlight_Kind.MarkupStrikethrough] = cui.CUI_Color{0x82, 0x8A, 0x96, 0xFF}
    c.syntax[hl.Highlight_Kind.MetaHeader] = c.secondary
    c.syntax[hl.Highlight_Kind.StorageAnnotation] = cui.CUI_Color{0x7A, 0xC7, 0xFF, 0xFF}
    c.syntax[hl.Highlight_Kind.StorageType] = cui.CUI_Color{0x7A, 0xC7, 0xFF, 0xFF}
    return c
}

draw_text_bytes :: proc "contextless" (ui: ^cui.CUI_Ctx, font: i32, size: f32, x, y: f32, color: cui.CUI_Color, bytes: []u8) {
    if len(bytes) == 0 do return
    cui.cui_draw_text(ui, font, size, cui.CUI_Vec2{x, y}, color, cast(cstring)raw_data(bytes), i32(len(bytes)))
}

draw_text_lit :: proc "contextless" (ui: ^cui.CUI_Ctx, font: i32, size: f32, x, y: f32, color: cui.CUI_Color, s: string) {
    draw_text_bytes(ui, font, size, x, y, color, transmute([]u8)s)
}

bytes_width :: proc "contextless" (ui: ^cui.CUI_Ctx, font: i32, size: f32, bytes: []u8) -> f32 {
    if len(bytes) == 0 do return 0
    return cui.cui_measure_text(ui, font, size, cast(cstring)raw_data(bytes), i32(len(bytes))).width
}

text_width :: proc "contextless" (ui: ^cui.CUI_Ctx, font: i32, size: f32, s: string) -> f32 {
    return bytes_width(ui, font, size, transmute([]u8)s)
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

menu_title_rect :: proc "contextless" (ui: ^cui.CUI_Ctx, menu: Menu_Kind, vw: f32) -> cui.CUI_Rect {
    x: f32 = 8
    for i in 0 ..< 4 {
        m := menu_kind_at(i)
        label := menu_title(m)
        w := text_width(ui, cui.CUI_FONT_MEDIUM, MENU_FONT_SIZE, label) + 24
        if m == menu {
            return cui.CUI_Rect{x, TITLE_H, w, MENU_H}
        }
        x += w
    }
    return cui.CUI_Rect{}
}

menu_dropdown_rect :: proc "contextless" (ui: ^cui.CUI_Ctx, menu: Menu_Kind, vw: f32) -> cui.CUI_Rect {
    tr := menu_title_rect(ui, menu, vw)
    items := menu_items(menu)
    w: f32 = 190
    for item in items {
        need := text_width(ui, cui.CUI_FONT_BODY, MENU_FONT_SIZE, item.label) + 24 + 12
        if len(item.shortcut) > 0 {
            need += text_width(ui, cui.CUI_FONT_BODY, MENU_FONT_SIZE, item.shortcut) + 24
        }
        if need > w do w = need
    }
    h := f32(8) + f32(len(items)) * MENU_ITEM_H + f32(6)
    return cui.CUI_Rect{tr.x, TITLE_H + MENU_H, w, h}
}

menu_item_rect :: proc "contextless" (ui: ^cui.CUI_Ctx, menu: Menu_Kind, index: int, vw: f32) -> cui.CUI_Rect {
    dr := menu_dropdown_rect(ui, menu, vw)
    return cui.CUI_Rect{dr.x + 1, dr.y + 4 + f32(index) * MENU_ITEM_H, dr.w - 2, MENU_ITEM_H}
}

menu_hit_title :: proc "contextless" (ui: ^cui.CUI_Ctx, vw: f32, x, y: f32) -> int {
    if y < TITLE_H || y >= TITLE_H + MENU_H do return -1
    for i in 0 ..< 4 {
        if in_rect(menu_title_rect(ui, menu_kind_at(i), vw), x, y) do return i
    }
    return -1
}

title_min_rect :: proc "contextless" (vw: f32) -> cui.CUI_Rect {
    return cui.CUI_Rect{vw - TITLE_BTN_W * 3, 0, TITLE_BTN_W, TITLE_H}
}

title_max_rect :: proc "contextless" (vw: f32) -> cui.CUI_Rect {
    return cui.CUI_Rect{vw - TITLE_BTN_W * 2, 0, TITLE_BTN_W, TITLE_H}
}

title_close_rect :: proc "contextless" (vw: f32) -> cui.CUI_Rect {
    return cui.CUI_Rect{vw - TITLE_BTN_W, 0, TITLE_BTN_W, TITLE_H}
}

menu_hit_item :: proc "contextless" (ui: ^cui.CUI_Ctx, menu: Menu_Kind, vw: f32, x, y: f32) -> int {
    items := menu_items(menu)
    for _, i in items {
        if in_rect(menu_item_rect(ui, menu, i, vw), x, y) do return i
    }
    return -1
}

find_panel_height :: proc "contextless" (g: ^GUI) -> f32 {
    if !g.find_open do return 0
    return g.replace_open ? FIND_ROW_H * 2 : FIND_ROW_H
}

find_btn_label :: proc "contextless" (which: int) -> string {
    switch which {
    case 0: return "Aa"
    case 1: return "W"
    case 2: return ".*"
    case 3: return "下一个"
    case 4: return "关闭"
    case 5: return "替换"
    case 6: return "全部"
    }
    return ""
}

find_btn_width :: proc "contextless" (ui: ^cui.CUI_Ctx, which: int) -> f32 {
    w := text_width(ui, cui.CUI_FONT_BODY, FIND_FONT_SIZE, find_btn_label(which)) + 24
    if w < 40 do w = 40
    return w
}

find_btn_top :: proc "contextless" (row: int) -> f32 {
    return f32(row) * FIND_ROW_H + (FIND_ROW_H - FIND_CTRL_H) * 0.5
}

find_btn_rect :: proc "contextless" (ui: ^cui.CUI_Ctx, vw: f32, which: int) -> cui.CUI_Rect {
    if which <= 4 {
        x := vw - FIND_PAD_X
        for w_idx := 4; w_idx >= 0; w_idx -= 1 {
            ww := find_btn_width(ui, w_idx)
            x -= ww
            if w_idx == which do return cui.CUI_Rect{x, find_btn_top(0), ww, FIND_CTRL_H}
            x -= FIND_GAP
        }
    } else if which <= 6 {
        x := vw - FIND_PAD_X
        w6 := find_btn_width(ui, 6)
        x -= w6
        if which == 6 do return cui.CUI_Rect{x, find_btn_top(1), w6, FIND_CTRL_H}
        x -= FIND_GAP
        w5 := find_btn_width(ui, 5)
        x -= w5
        if which == 5 do return cui.CUI_Rect{x, find_btn_top(1), w5, FIND_CTRL_H}
    }
    return cui.CUI_Rect{}
}

find_field_rect :: proc "contextless" (ui: ^cui.CUI_Ctx, vw: f32, index: int) -> cui.CUI_Rect {
    label := index == 1 ? "替换:" : "查找:"
    lw := text_width(ui, cui.CUI_FONT_BODY, FIND_FONT_SIZE, label)
    x := FIND_PAD_X + lw + 10
    first := find_btn_rect(ui, vw, index == 1 ? 5 : 0)
    w := first.x - FIND_GAP - x
    if w < 80 do w = 80
    return cui.CUI_Rect{x, find_btn_top(index), w, FIND_CTRL_H}
}

@(private)
APP_VERSION_BYTES :: #load("../../VERSION")

app_version :: proc "contextless" () -> string {
    v := string(APP_VERSION_BYTES)
    for len(v) > 0 {
        c := v[len(v) - 1]
        if c != '\n' && c != '\r' && c != ' ' && c != '\t' do break
        v = v[:len(v) - 1]
    }
    return v
}

in_rect :: proc "contextless" (r: cui.CUI_Rect, x, y: f32) -> bool {
    return x >= r.x && x < r.x + r.w && y >= r.y && y < r.y + r.h
}

about_rect :: proc "contextless" (vp: cui.CUI_Vec2) -> cui.CUI_Rect {
    w := f32(480)
    h := f32(230)
    return cui.CUI_Rect{(vp.x - w) * 0.5, (vp.y - h) * 0.5, w, h}
}

about_ok_rect :: proc "contextless" (vp: cui.CUI_Vec2) -> cui.CUI_Rect {
    ar := about_rect(vp)
    return cui.CUI_Rect{ar.x + ar.w * 0.5 - 42, ar.y + ar.h - 58, 84, 28}
}

quit_dialog_rect :: proc "contextless" (vp: cui.CUI_Vec2) -> cui.CUI_Rect {
    w := f32(420)
    h := f32(168)
    return cui.CUI_Rect{(vp.x - w) * 0.5, (vp.y - h) * 0.5, w, h}
}

@(private)
QUIT_BTN_W :: f32(88)
@(private)
QUIT_BTN_H :: f32(28)
@(private)
QUIT_BTN_GAP :: f32(10)

quit_btn_rect :: proc "contextless" (vp: cui.CUI_Vec2, which: int) -> cui.CUI_Rect {
    qr := quit_dialog_rect(vp)
    total := QUIT_BTN_W * 3 + QUIT_BTN_GAP * 2
    x := qr.x + (qr.w - total) * 0.5 + f32(which) * (QUIT_BTN_W + QUIT_BTN_GAP)
    return cui.CUI_Rect{x, qr.y + qr.h - QUIT_BTN_H - 16, QUIT_BTN_W, QUIT_BTN_H}
}

draw_centered_text :: proc "contextless" (ui: ^cui.CUI_Ctx, font: i32, size: f32, cx, y: f32, color: cui.CUI_Color, s: string) {
    w := text_width(ui, font, size, s)
    draw_text_lit(ui, font, size, cx - w * 0.5, y, color, s)
}

picker_item_count :: proc "contextless" (kind: Picker_Kind) -> int {
    switch kind {
    case .Language: return len(hl.LANGUAGES) + 2
    case .LineEnding: return 2
    case .Encoding: return len(ENCODING_NAMES)
    case .Indent: return 8
    case .None:
    }
    return 0
}

picker_item_label :: proc "contextless" (kind: Picker_Kind, index: int) -> string {
    switch kind {
    case .Language:
        if index == 0 do return "自动检测"
        if index == 1 do return "Plain Text"
        return hl.LANGUAGES[index - 2].name
    case .LineEnding:
        return index == 0 ? "LF" : "CRLF"
    case .Encoding:
        if index >= 0 && index < len(ENCODING_NAMES) do return ENCODING_NAMES[index]
        return ""
    case .Indent:
        return ""
    case .None:
        return ""
    }
    return ""
}

picker_row_h :: proc "contextless" (kind: Picker_Kind) -> f32 {
    return kind == .Language ? PICKER_ROW_H : PICKER_MENU_ROW_H
}

picker_panel_rect :: proc "contextless" (ui: ^cui.CUI_Ctx, g: ^GUI, kind: Picker_Kind, vp: cui.CUI_Vec2) -> cui.CUI_Rect {
    _ = ui
    switch kind {
    case .Language:
        w := vp.x - 80
        if w > 980 do w = 980
        if w < 280 do w = vp.x - 20
        h := vp.y - TITLE_H - MENU_H - STATUS_H - 40
        if h > 760 do h = 760
        if h < 160 do h = 160
        return cui.CUI_Rect{(vp.x - w) * 0.5, TITLE_H + MENU_H + 10, w, h}
    case .Encoding:
        w := f32(200)
        h := f32(10) + f32(len(ENCODING_NAMES)) * PICKER_MENU_ROW_H + f32(8)
        x := min(max(g.status_rects[2].x - 16, 8), vp.x - w - 8)
        return cui.CUI_Rect{x, vp.y - STATUS_H - h - 4, w, h}
    case .LineEnding:
        w := f32(150)
        h := f32(10) + f32(2) * PICKER_MENU_ROW_H + f32(8)
        x := min(max(g.status_rects[1].x - 16, 8), vp.x - w - 8)
        return cui.CUI_Rect{x, vp.y - STATUS_H - h - 4, w, h}
    case .Indent:
        w := f32(250)
        h := f32(10) + f32(8) * PICKER_INDENT_ROW_H + f32(8)
        x := min(max(g.status_rects[3].x - 30, 8), vp.x - w - 8)
        return cui.CUI_Rect{x, vp.y - STATUS_H - h - 4, w, h}
    case .None:
        return cui.CUI_Rect{}
    }
    return cui.CUI_Rect{}
}

picker_list_rect :: proc "contextless" (ui: ^cui.CUI_Ctx, g: ^GUI) -> cui.CUI_Rect {
    p := picker_panel_rect(ui, g, g.picker, g.viewport)
    if g.picker == .Language {
        return cui.CUI_Rect{p.x + 16, p.y + 46, p.w - 32, p.h - 58}
    }
    return cui.CUI_Rect{p.x + 4, p.y + 4, p.w - 8, p.h - 8}
}

picker_visible_rows :: proc "contextless" (ui: ^cui.CUI_Ctx, g: ^GUI) -> int {
    if g.picker == .Indent do return 8
    lr := picker_list_rect(ui, g)
    row_h := picker_row_h(g.picker)
    n := int(lr.h / row_h)
    if n < 1 do n = 1
    return n
}

picker_max_scroll :: proc "contextless" (ui: ^cui.CUI_Ctx, g: ^GUI) -> int {
    if g.picker != .Language do return 0
    return max(picker_item_count(.Language) - picker_visible_rows(ui, g), 0)
}

picker_item_rect :: proc "contextless" (ui: ^cui.CUI_Ctx, g: ^GUI, index: int) -> cui.CUI_Rect {
    lr := picker_list_rect(ui, g)
    row := index - (g.picker == .Language ? g.picker_scroll : 0)
    row_h := picker_row_h(g.picker)
    return cui.CUI_Rect{lr.x, lr.y + f32(row) * row_h, lr.w, row_h - 2}
}

picker_item_at :: proc "contextless" (ui: ^cui.CUI_Ctx, g: ^GUI, mx, my: f32) -> int {
    lr := picker_list_rect(ui, g)
    if !in_rect(lr, mx, my) do return -1
    row_h := picker_row_h(g.picker)
    row := int((my - lr.y) / row_h)
    if row < 0 || row >= picker_visible_rows(ui, g) do return -1
    index := row + (g.picker == .Language ? g.picker_scroll : 0)
    if index < 0 || index >= picker_item_count(g.picker) do return -1
    return index
}

indent_choice_rect :: proc "contextless" (ui: ^cui.CUI_Ctx, g: ^GUI, which: int) -> cui.CUI_Rect {
    p := picker_panel_rect(ui, g, .Indent, g.viewport)
    return cui.CUI_Rect{p.x + 8, p.y + 8 + f32(which) * PICKER_INDENT_ROW_H, p.w * 0.48, PICKER_INDENT_ROW_H}
}

indent_size_rect :: proc "contextless" (ui: ^cui.CUI_Ctx, g: ^GUI, value: int) -> cui.CUI_Rect {
    p := picker_panel_rect(ui, g, .Indent, g.viewport)
    x := p.x + p.w * 0.52
    return cui.CUI_Rect{x, p.y + 8 + f32(value - 1) * PICKER_INDENT_ROW_H, p.w - (x - p.x) - 8, PICKER_INDENT_ROW_H}
}

measure_text_bytes :: proc "contextless" (ui: ^cui.CUI_Ctx, font: i32, size: f32, bytes: []u8) -> cui.CUI_Text_Metrics {
    if len(bytes) == 0 do return cui.CUI_Text_Metrics{}
    return cui.cui_measure_text(ui, font, size, cast(cstring)raw_data(bytes), i32(len(bytes)))
}

draw_text_in_rect :: proc "contextless" (ui: ^cui.CUI_Ctx, font: i32, size: f32, r: cui.CUI_Rect, color: cui.CUI_Color, s: string) {
    if len(s) == 0 do return
    m := cui.cui_measure_text(ui, font, size, cast(cstring)raw_data(transmute([]u8)s), i32(len(s)))
    draw_text_lit(ui, font, size, r.x + (r.w - m.width) * 0.5, r.y + (r.h - m.height) * 0.5, color, s)
}

draw_text_left_vcenter :: proc "contextless" (ui: ^cui.CUI_Ctx, font: i32, size: f32, x, cy: f32, color: cui.CUI_Color, s: string) {
    if len(s) == 0 do return
    m := cui.cui_measure_text(ui, font, size, cast(cstring)raw_data(transmute([]u8)s), i32(len(s)))
    draw_text_lit(ui, font, size, x, cy - m.height * 0.5, color, s)
}

draw_find_field :: proc "contextless" (ui: ^cui.CUI_Ctx, r: cui.CUI_Rect, col: Paint_Colors, focused: bool, bytes: []u8, placeholder: string) {
    border := focused ? col.menu_sel : col.field_border
    cui.cui_draw_rect_border(ui, r, cui.cui_corners_all(4), col.field_bg, border, focused ? 1.5 : 1.0)
    inner := cui.CUI_Rect{r.x + 8, r.y + 1, r.w - 16, r.h - 2}
    if inner.w <= 0 do return
    cui.cui_push_clip(ui, inner)
    caret_x := inner.x
    if len(bytes) > 0 {
        m := measure_text_bytes(ui, cui.CUI_FONT_MONO, FIND_FONT_SIZE, bytes)
        x := inner.x
        if m.width > inner.w - 4 do x = inner.x + inner.w - 4 - m.width
        y := inner.y + (inner.h - m.height) * 0.5
        draw_text_bytes(ui, cui.CUI_FONT_MONO, FIND_FONT_SIZE, x, y, col.fg, bytes)
        caret_x = x + m.width + 2
    } else if !focused {
        m := cui.cui_measure_text(ui, cui.CUI_FONT_BODY, FIND_FONT_SIZE, cast(cstring)raw_data(transmute([]u8)placeholder), i32(len(placeholder)))
        y := inner.y + (inner.h - m.height) * 0.5
        draw_text_lit(ui, cui.CUI_FONT_BODY, FIND_FONT_SIZE, inner.x, y, col.muted, placeholder)
    }
    if focused {
        cui.cui_draw_rect(ui, cui.CUI_Rect{caret_x, inner.y + 4, 2, inner.h - 8}, cui.cui_corners_all(0), col.fg)
    }
    cui.cui_pop_clip(ui)
}

title_v2 :: proc "contextless" (x, y: f32) -> cui.CUI_Vec2 { return cui.CUI_Vec2{x, y} }

draw_title_icon :: proc "contextless" (ui: ^cui.CUI_Ctx, which: int, cx, cy: f32, color: cui.CUI_Color, maximized: bool) {
    scale := cui.cui_dpi_scale(ui)
    if scale <= 0 do scale = 1
    px := f32(i32(cx * scale + 0.5)) / scale
    py := f32(i32(cy * scale + 0.5)) / scale
    stroke :: f32(0.8)
    r :: f32(4.4)
    switch which {
    case 0:
        y := py + 0.5 / scale
        cui.cui_draw_line(ui, title_v2(px - 4.8, y), title_v2(px + 4.8, y), stroke, color)
    case 1:
        if maximized {
            cui.cui_draw_line(ui, title_v2(px - 0.5, py - r), title_v2(px + r, py - r), stroke, color)
            cui.cui_draw_line(ui, title_v2(px + r, py - r), title_v2(px + r, py + 0.5), stroke, color)
            cui.cui_draw_line(ui, title_v2(px - r, py - 2.5), title_v2(px + 2.5, py - 2.5), stroke, color)
            cui.cui_draw_line(ui, title_v2(px - r, py - 2.5), title_v2(px - r, py + r), stroke, color)
            cui.cui_draw_line(ui, title_v2(px - r, py + r), title_v2(px + 2.5, py + r), stroke, color)
            cui.cui_draw_line(ui, title_v2(px + 2.5, py + r), title_v2(px + 2.5, py - 0.5), stroke, color)
        } else {
            cui.cui_draw_line(ui, title_v2(px - r, py - r), title_v2(px + r, py - r), stroke, color)
            cui.cui_draw_line(ui, title_v2(px + r, py - r), title_v2(px + r, py + r), stroke, color)
            cui.cui_draw_line(ui, title_v2(px - r, py + r), title_v2(px + r, py + r), stroke, color)
            cui.cui_draw_line(ui, title_v2(px - r, py - r), title_v2(px - r, py + r), stroke, color)
        }
    case 2:
        cui.cui_draw_line(ui, title_v2(px - r, py - r), title_v2(px + r, py + r), stroke, color)
        cui.cui_draw_line(ui, title_v2(px - r, py + r), title_v2(px + r, py - r), stroke, color)
    }
}

paint_ui :: proc "c" (ui: ^cui.CUI_Ctx, rect: cui.CUI_Rect, user: rawptr) {
    g_ptr := (cast(^rawptr)user)^
    g := cast(^GUI)g_ptr
    col := paint_colors(ui)
    cui.cui_draw_rect(ui, rect, cui.cui_corners_all(0), col.bg)

    // title bar
    tb := cui.CUI_Rect{rect.x, rect.y, rect.w, TITLE_H}
    cui.cui_draw_rect(ui, tb, cui.cui_corners_all(0), col.title_bg)
    active := titlebar_active()
    title_fg := active ? col.title_fg : col.title_inactive
    if g.title_len > 0 {
        clip := cui.CUI_Rect{rect.x + PAD_X, rect.y, rect.w - TITLE_BTN_W * 3 - PAD_X * 2, TITLE_H}
        if clip.w > 0 {
            cui.cui_push_clip(ui, clip)
            tw := bytes_width(ui, cui.CUI_FONT_MEDIUM, TITLE_FONT_SIZE, g.title_buf[:g.title_len])
            draw_text_bytes(ui, cui.CUI_FONT_MEDIUM, TITLE_FONT_SIZE, rect.x + (rect.w - tw) * 0.5, rect.y + 8, title_fg, g.title_buf[:g.title_len])
            cui.cui_pop_clip(ui)
        }
    }
    btns := [3]cui.CUI_Rect{title_min_rect(rect.w), title_max_rect(rect.w), title_close_rect(rect.w)}
    mouse_x, mouse_y, has_mouse := titlebar_cursor_pos()
    for b, i in btns {
        hovered := has_mouse && in_rect(cui.CUI_Rect{b.x + rect.x, b.y + rect.y, b.w, b.h}, mouse_x, mouse_y)
        bg := col.title_bg
        fg := active ? col.title_icon : col.title_inactive
        if hovered {
            if i == 2 {
                bg = col.title_close_hover
            } else {
                bg = col.title_hover
            }
        }
        r := b
        r.x += rect.x
        r.y += rect.y
        if hovered {
            cui.cui_draw_rect(ui, r, cui.cui_corners_all(0), bg)
        }
        draw_title_icon(ui, i, r.x + r.w * 0.5, r.y + r.h * 0.5, fg, g.maximized)
    }

    // menu bar
    mb := cui.CUI_Rect{rect.x, rect.y + TITLE_H, rect.w, MENU_H}
    cui.cui_draw_rect(ui, mb, cui.cui_corners_all(0), col.menu_bg)
    for i in 0 ..< 4 {
        mk := menu_kind_at(i)
        tr := menu_title_rect(ui, mk, rect.w)
        tr.x += rect.x
        tr.y += rect.y
        fg := col.menu_fg
        if g.menu_open == mk {
            cui.cui_draw_rect(ui, tr, cui.cui_corners_all(0), col.menu_sel)
            fg = col.menu_sel_fg
        }
        draw_text_lit(ui, cui.CUI_FONT_MEDIUM, MENU_FONT_SIZE, tr.x + 10, tr.y + 6, fg, menu_title(mk))
    }

    // find bar
    if g.find_open {
        fy := rect.y + TITLE_H + MENU_H
        fh := find_panel_height(g)
        fr := cui.CUI_Rect{rect.x, fy, rect.w, fh}
        cui.cui_draw_rect(ui, fr, cui.cui_corners_all(0), col.find_bg)
        cui.cui_draw_rect(ui, cui.CUI_Rect{rect.x, fy + fh - 1, rect.w, 1}, cui.cui_corners_all(0), col.border)
        if g.replace_open {
            cui.cui_draw_rect(ui, cui.CUI_Rect{rect.x, fy + FIND_ROW_H - 1, rect.w, 1}, cui.cui_corners_all(0), col.border)
        }
        draw_text_left_vcenter(ui, cui.CUI_FONT_BODY, FIND_FONT_SIZE, rect.x + FIND_PAD_X, fy + FIND_ROW_H * 0.5, col.secondary, "查找:")
        f0 := find_field_rect(ui, rect.w, 0)
        f0.x += rect.x
        f0.y += fy
        draw_find_field(ui, f0, col, g.focus_field == 1, g.pattern[:], "输入搜索内容")
        if g.replace_open {
            draw_text_left_vcenter(ui, cui.CUI_FONT_BODY, FIND_FONT_SIZE, rect.x + FIND_PAD_X, fy + FIND_ROW_H * 1.5, col.secondary, "替换:")
            f1 := find_field_rect(ui, rect.w, 1)
            f1.x += rect.x
            f1.y += fy
            draw_find_field(ui, f1, col, g.focus_field == 2, g.replacement[:], "输入替换内容")
        }
        for i in 0 ..< 5 {
            r := find_btn_rect(ui, rect.w, i)
            r.x += rect.x
            r.y += fy
            active := (i == 0 && g.opts.match_case) || (i == 1 && g.opts.whole_word) || (i == 2 && g.opts.use_regex)
            primary := i == 3
            hovered := in_rect(r, g.mouse_x, g.mouse_y)
            bg := col.btn_bg
            fg := col.menu_fg
            if active || primary {
                bg = hovered ? col.accent_hover : col.menu_sel
                fg = col.menu_sel_fg
            } else if hovered {
                bg = col.btn_hover
            }
            cui.cui_draw_rect(ui, r, cui.cui_corners_all(4), bg)
            draw_text_in_rect(ui, cui.CUI_FONT_BODY, FIND_FONT_SIZE, r, fg, find_btn_label(i))
        }
        if g.replace_open {
            for i in 5 ..< 7 {
                r := find_btn_rect(ui, rect.w, i)
                r.x += rect.x
                r.y += fy
                primary := i == 6
                hovered := in_rect(r, g.mouse_x, g.mouse_y)
                bg := col.btn_bg
                fg := col.menu_fg
                if primary {
                    bg = hovered ? col.accent_hover : col.menu_sel
                    fg = col.menu_sel_fg
                } else if hovered {
                    bg = col.btn_hover
                }
                cui.cui_draw_rect(ui, r, cui.cui_corners_all(4), bg)
                draw_text_in_rect(ui, cui.CUI_FONT_BODY, FIND_FONT_SIZE, r, fg, find_btn_label(i))
            }
        }
    }

    // editor
    er := g.editor_rect
    er.x += rect.x
    er.y += rect.y
    cui.cui_draw_rect(ui, er, cui.cui_corners_all(0), col.bg)
    cui.cui_push_clip(ui, er)
    code_origin := er.x + f32(g.margin_cols) * g.cell_w
    code_left := code_origin - f32(g.h_scroll) * g.cell_w
    gutter_right := er.x + f32(g.margin_cols - 2) * g.cell_w
    active_y := int(g.buf.cursor.logical_pos.y)

    for ri in 0 ..< g.rows_len {
        row := &g.rows[ri]
        ry := er.y + f32(ri) * ROW_H
        if ry + ROW_H > er.y + er.h do break
        is_active := row.logical_y == active_y
        if is_active {
            cui.cui_draw_rect(ui, cui.CUI_Rect{er.x, ry, er.w, ROW_H}, cui.cui_corners_all(0), col.active_line)
        }
        if row.show_line_no {
            num: [24]u8
            digits := int_bytes(num[:], 0, row.line_no)
            nx := gutter_right - f32(digits) * g.cell_w
            line_color := is_active ? col.line_no_active : col.line_no
            draw_text_bytes(ui, cui.CUI_FONT_MONO, FONT_SIZE, nx, ry + 2, line_color, num[:digits])
        }
    }

    code_clip := cui.CUI_Rect{code_origin, er.y, max(er.x + er.w - code_origin, 0), er.h}
    cui.cui_push_clip(ui, code_clip)
    for ri in 0 ..< g.rows_len {
        row := &g.rows[ri]
        ry := er.y + f32(ri) * ROW_H
        if ry + ROW_H > er.y + er.h do break
        if row.sel_end_col > row.sel_start_col {
            sx1 := code_left + f32(row.sel_start_col) * g.cell_w
            sx2 := code_left + f32(row.sel_end_col) * g.cell_w
            cui.cui_draw_rect(ui, cui.CUI_Rect{sx1, ry, sx2 - sx1, ROW_H}, cui.cui_corners_all(0), col.selection)
        }
        x := code_left
        pos := 0
        disp := row.display[:]
        for tok in row.tokens {
            if tok.start > pos {
                seg := disp[pos:tok.start]
                draw_text_bytes(ui, cui.CUI_FONT_MONO, FONT_SIZE, x, ry + 2, col.syntax[hl.Highlight_Kind.Other], seg)
                x += bytes_width(ui, cui.CUI_FONT_MONO, FONT_SIZE, seg)
            }
            if tok.end > tok.start {
                seg := disp[tok.start:tok.end]
                draw_text_bytes(ui, cui.CUI_FONT_MONO, FONT_SIZE, x, ry + 2, col.syntax[tok.kind], seg)
                x += bytes_width(ui, cui.CUI_FONT_MONO, FONT_SIZE, seg)
            }
            pos = tok.end
        }
        if pos < len(disp) {
            seg := disp[pos:]
            draw_text_bytes(ui, cui.CUI_FONT_MONO, FONT_SIZE, x, ry + 2, col.syntax[hl.Highlight_Kind.Other], seg)
        }
        if row.cursor_col >= 0 {
            cx := code_left + f32(row.cursor_col) * g.cell_w
            cui.cui_draw_rect(ui, cui.CUI_Rect{cx, ry + 2, 2, ROW_H - 4}, cui.cui_corners_all(0), col.cursor)
        }
    }
    cui.cui_pop_clip(ui)
    cui.cui_pop_clip(ui)

    // status bar
    sy := rect.y + rect.h - STATUS_H
    cui.cui_draw_rect(ui, cui.CUI_Rect{rect.x, sy, rect.w, STATUS_H}, cui.cui_corners_all(0), col.status_bg)
    draw_text_bytes(ui, cui.CUI_FONT_BODY, STATUS_FONT_SIZE, rect.x + 10, sy + 4, col.status_fg, g.status_buf[:g.status_len])
    if g.status_right_len > 0 {
        rw := bytes_width(ui, cui.CUI_FONT_BODY, STATUS_FONT_SIZE, g.status_right_buf[:g.status_right_len])
        draw_text_bytes(ui, cui.CUI_FONT_BODY, STATUS_FONT_SIZE, rect.x + rect.w - 10 - rw, sy + 4, col.status_fg, g.status_right_buf[:g.status_right_len])
    }

    // open menu dropdown
    if g.menu_open != .None {
        dr := menu_dropdown_rect(ui, g.menu_open, rect.w)
        dr.x += rect.x
        dr.y += rect.y
        cui.cui_draw_rect_border(ui, dr, cui.cui_corners_all(0), col.menu_drop, col.menu_border, 1)
        items := menu_items(g.menu_open)
        hover := menu_hit_item(ui, g.menu_open, rect.w, g.mouse_x, g.mouse_y)
        for item, i in items {
            ir := menu_item_rect(ui, g.menu_open, i, rect.w)
            ir.x += rect.x
            ir.y += rect.y
            fg := col.menu_fg
            if i == hover {
                cui.cui_draw_rect(ui, ir, cui.cui_corners_all(0), col.menu_sel)
                fg = col.menu_sel_fg
            }
            draw_text_lit(ui, cui.CUI_FONT_BODY, MENU_FONT_SIZE, ir.x + 12, ir.y + 5, fg, item.label)
            if len(item.shortcut) > 0 {
                sw := text_width(ui, cui.CUI_FONT_BODY, MENU_FONT_SIZE, item.shortcut)
                draw_text_lit(ui, cui.CUI_FONT_BODY, MENU_FONT_SIZE, ir.x + ir.w - 12 - sw, ir.y + 5, fg, item.shortcut)
            }
        }
    }

    // picker popups
    if g.picker != .None {
        p := picker_panel_rect(ui, g, g.picker, g.viewport)
        p.x += rect.x
        p.y += rect.y
        if g.picker == .Indent {
            cui.cui_draw_rect_border(ui, p, cui.cui_corners_all(0), col.menu_drop, col.panel_border, 1)
            tabs_selected := g.tabs_selected
            for which in 0 ..< 2 {
                r := indent_choice_rect(ui, g, which)
                r.x += rect.x
                r.y += rect.y
                selected := (which == 0) == tabs_selected
                hovered := in_rect(r, g.mouse_x, g.mouse_y)
                bg := col.menu_drop
                fg := col.menu_fg
                if selected || hovered {
                    bg = col.menu_sel
                    fg = col.menu_sel_fg
                }
                cui.cui_draw_rect(ui, r, cui.cui_corners_all(0), bg)
                label := which == 0 ? "制表符" : "空格"
                draw_text_lit(ui, cui.CUI_FONT_BODY, 13, r.x + 10, r.y + 5, fg, label)
            }
            tab_size := g.tab_size
            for n in 1 ..= 8 {
                r := indent_size_rect(ui, g, n)
                r.x += rect.x
                r.y += rect.y
                selected := n == tab_size
                hovered := in_rect(r, g.mouse_x, g.mouse_y)
                bg := col.menu_drop
                fg := col.menu_fg
                if selected || hovered {
                    bg = col.menu_sel
                    fg = col.menu_sel_fg
                }
                cui.cui_draw_rect(ui, r, cui.cui_corners_all(0), bg)
                buf: [8]u8
                digits := int_bytes(buf[:], 0, n)
                draw_text_bytes(ui, cui.CUI_FONT_BODY, 13, r.x + 14, r.y + 5, fg, buf[:digits])
            }
        } else {
            cui.cui_draw_rect_border(ui, p, cui.cui_corners_all(0), col.menu_drop, col.panel_border, 1)
            if g.picker == .Language {
                draw_text_lit(ui, cui.CUI_FONT_BODY, 13, p.x + 16, p.y + 12, col.menu_fg, "选择语言模式")
            }
            lr := picker_list_rect(ui, g)
            clip := cui.CUI_Rect{lr.x + rect.x, lr.y + rect.y, lr.w, lr.h}
            cui.cui_push_clip(ui, clip)
            selected := g.picker_selected
            visible := picker_visible_rows(ui, g)
            scroll := g.picker == .Language ? g.picker_scroll : 0
            for row in 0 ..< visible {
                index := scroll + row
                if index >= picker_item_count(g.picker) do break
                raw := picker_item_rect(ui, g, index)
                hovered := in_rect(raw, g.mouse_x, g.mouse_y)
                r := raw
                r.x += rect.x
                r.y += rect.y
                hover := hovered
                bg := col.menu_drop
                fg := col.menu_fg
                if index == selected || hover {
                    bg = col.menu_sel
                    fg = col.menu_sel_fg
                }
                cui.cui_draw_rect(ui, r, cui.cui_corners_all(0), bg)
                draw_text_lit(ui, cui.CUI_FONT_BODY, 13, r.x + 12, r.y + 4, fg, picker_item_label(g.picker, index))
            }
            cui.cui_pop_clip(ui)
            if g.picker == .Language {
                max_scroll := picker_max_scroll(ui, g)
                if max_scroll > 0 {
                    total := picker_item_count(.Language)
                    vis := picker_visible_rows(ui, g)
                    lr := picker_list_rect(ui, g)
                    track := cui.CUI_Rect{p.x + p.w - 16, lr.y + rect.y, 8, lr.h}
                    cui.cui_draw_rect(ui, track, cui.cui_corners_all(0), cui.CUI_Color{0x2A, 0x2C, 0x2C, 0xFF})
                    thumb_h := lr.h * f32(vis) / f32(total)
                    if thumb_h < 24 do thumb_h = 24
                    frac := f32(g.picker_scroll) / f32(max_scroll)
                    thumb_y := track.y + (track.h - thumb_h) * frac
                    thumb := cui.CUI_Rect{track.x, thumb_y, track.w, thumb_h}
                    cui.cui_draw_rect(ui, thumb, cui.cui_corners_all(0), cui.CUI_Color{0xD0, 0xD0, 0xD0, 0xFF})
                }
            }
        }
    }

    // about dialog
    if g.about_open {
        ar := about_rect(g.viewport)
        ar.x += rect.x
        ar.y += rect.y
        cui.cui_draw_rect_border(ui, ar, cui.cui_corners_all(0), col.panel_bg, col.panel_border, 1)
        draw_text_lit(ui, cui.CUI_FONT_BODY, 13, ar.x + 16, ar.y + 8, col.menu_fg, "关于")
        cx := ar.x + ar.w * 0.5
        draw_centered_text(ui, cui.CUI_FONT_MEDIUM, 15, cx, ar.y + 68, col.menu_fg, "Notepadz")
        vb: [64]u8
        vp := append_lit(vb[:], 0, "版本: ")
        vp = append_lit(vb[:], vp, app_version())
        draw_centered_text(ui, cui.CUI_FONT_BODY, 13, cx, ar.y + 100, col.menu_fg, string(vb[:vp]))
        draw_centered_text(ui, cui.CUI_FONT_BODY, 13, cx, ar.y + 128, col.secondary, "Odin + CUI 文本编辑器")
        ok := about_ok_rect(g.viewport)
        ok.x += rect.x
        ok.y += rect.y
        hover := in_rect(ok, g.mouse_x, g.mouse_y)
        bg := hover ? col.menu_sel : col.menu_drop
        fg := hover ? col.menu_sel_fg : col.menu_fg
        cui.cui_draw_rect_border(ui, ok, cui.cui_corners_all(0), bg, col.panel_border, 1)
        draw_centered_text(ui, cui.CUI_FONT_BODY, 13, ok.x + ok.w * 0.5, ok.y + 5, fg, "确定")
    }

    // quit confirm dialog
    if g.quit_prompt_open {
        qr := quit_dialog_rect(g.viewport)
        qr.x += rect.x
        qr.y += rect.y
        cui.cui_draw_rect_border(ui, qr, cui.cui_corners_all(0), col.panel_bg, col.panel_border, 1)
        draw_text_lit(ui, cui.CUI_FONT_BODY, 13, qr.x + 16, qr.y + 8, col.menu_fg, "退出")
        draw_centered_text(ui, cui.CUI_FONT_MEDIUM, 14, qr.x + qr.w * 0.5, qr.y + 52, col.menu_fg, "当前文件有未保存的更改。")
        draw_centered_text(ui, cui.CUI_FONT_BODY, 13, qr.x + qr.w * 0.5, qr.y + 78, col.secondary, "是否在退出前保存？")
        for i in 0 ..< 3 {
            r := quit_btn_rect(g.viewport, i)
            r.x += rect.x
            r.y += rect.y
            hover := in_rect(r, g.mouse_x, g.mouse_y)
            bg := col.menu_drop
            fg := col.menu_fg
            if i == 0 {
                bg = hover ? col.accent_hover : col.menu_sel
                fg = col.menu_sel_fg
            } else if hover {
                bg = col.btn_hover
            }
            cui.cui_draw_rect_border(ui, r, cui.cui_corners_all(0), bg, col.panel_border, 1)
            label := i == 0 ? "保存" : i == 1 ? "不保存" : "取消"
            draw_centered_text(ui, cui.CUI_FONT_BODY, 13, r.x + r.w * 0.5, r.y + 5, fg, label)
        }
    }
}
