package main

import "core:math"
import "core:sys/windows"
import cui "../cui"

@(private)
COMPOSITIONFORM :: struct {
    dwStyle: windows.DWORD,
    ptCurrentPos: windows.POINT,
    rcArea: windows.RECT,
}

@(private)
CANDIDATEFORM :: struct {
    dwIndex: windows.DWORD,
    dwStyle: windows.DWORD,
    ptCurrentPos: windows.POINT,
    rcArea: windows.RECT,
}

@(private)
CFS_POINT :: windows.DWORD(0x0002)
@(private)
CFS_CANDIDATEPOS :: windows.DWORD(0x0040)
@(private)
CFS_EXCLUDE :: windows.DWORD(0x0080)

foreign import imm32 "system:Imm32.lib"
foreign import ime_user32 "system:User32.lib"

@(default_calling_convention = "system")
foreign imm32 {
    ImmGetContext :: proc(hwnd: windows.HWND) -> rawptr ---
    ImmReleaseContext :: proc(hwnd: windows.HWND, himc: rawptr) -> windows.BOOL ---
    ImmSetCompositionWindow :: proc(himc: rawptr, form: ^COMPOSITIONFORM) -> windows.BOOL ---
    ImmSetCandidateWindow :: proc(himc: rawptr, form: ^CANDIDATEFORM) -> windows.BOOL ---
}

@(default_calling_convention = "system")
foreign ime_user32 {
    CreateCaret :: proc(hwnd: windows.HWND, hbitmap: windows.HBITMAP, w, h: i32) -> windows.BOOL ---
    DestroyCaret :: proc() -> windows.BOOL ---
    SetCaretPos :: proc(x, y: i32) -> windows.BOOL ---
}

@(private)
Ime_State :: struct {
    hwnd: windows.HWND,
    rect: windows.RECT,
    has_rect: bool,
    sys_caret_h: i32,
}

@(private)
ime_state: Ime_State

@(private)
ime_place :: proc "contextless" () {
    st := &ime_state
    if st.hwnd == nil || !st.has_rect do return
    c := st.rect
    if windows.GetFocus() == st.hwnd {
        h := i32(c.bottom - c.top)
        if st.sys_caret_h != h {
            if st.sys_caret_h != 0 do DestroyCaret()
            if CreateCaret(st.hwnd, nil, 1, h) {
                st.sys_caret_h = h
            } else {
                st.sys_caret_h = 0
            }
        }
        if st.sys_caret_h != 0 do SetCaretPos(c.left, c.top)
    }
    imc := ImmGetContext(st.hwnd)
    if imc == nil do return
    comp := COMPOSITIONFORM{
        dwStyle = CFS_POINT,
        ptCurrentPos = windows.POINT{c.left, c.top},
    }
    ImmSetCompositionWindow(imc, &comp)
    cand := CANDIDATEFORM{
        dwIndex = 0,
        dwStyle = CFS_CANDIDATEPOS,
        ptCurrentPos = windows.POINT{c.left, c.bottom},
    }
    ImmSetCandidateWindow(imc, &cand)
    cand.dwStyle = CFS_EXCLUDE
    cand.ptCurrentPos.y = c.top
    cand.rcArea = c
    ImmSetCandidateWindow(imc, &cand)
    ImmReleaseContext(st.hwnd, imc)
}

@(private)
ime_caret_rect :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) -> (x, y, w, h: f32, ok: bool) {
    if g.quick.mode != .None {
        qx, qy, qw, qh, qok := quick_caret_rect(g, ui)
        return qx, qy, qw, qh, qok
    }
    if g.focus_field == 0 {
        for ri in 0 ..< g.rows_len {
            row := &g.rows[ri]
            if row.cursor_col < 0 do continue
            x = g.editor_rect.x + f32(g.margin_cols) * g.cell_w + f32(row.cursor_col) * g.cell_w
            y = g.editor_rect.y + f32(ri) * ROW_H
            w = 2
            h = ROW_H
            return x, y, w, h, true
        }
        return 0, 0, 0, 0, false
    }
    if !g.find_open do return 0, 0, 0, 0, false
    field_index := g.focus_field == 2 ? 1 : 0
    f := find_field_rect(ui, g.viewport.x, field_index)
    inner_x := f.x + 8
    inner_w := f.w - 16
    caret_x := inner_x
    bytes := field_index == 1 ? g.replacement[:] : g.pattern[:]
    if len(bytes) > 0 {
        m := measure_text_bytes(ui, cui.CUI_FONT_MONO, FIND_FONT_SIZE, bytes)
        tx := inner_x
        if m.width > inner_w - 4 do tx = inner_x + inner_w - 4 - m.width
        caret_x = tx + m.width + 2
    }
    return caret_x, TITLE_H + menu_bar_height(g) + f.y, 2, f.h, true
}

ime_update :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) {
    if title_hwnd == nil do return
    x, y, w, h, ok := ime_caret_rect(g, ui)
    if !ok do return
    s := titlebar_scale(title_hwnd)
    r := windows.RECT{
        left = i32(math.floor(x * s)),
        top = i32(math.floor(y * s)),
    }
    r.right = r.left + max(1, i32(math.ceil(w * s)))
    r.bottom = r.top + max(1, i32(math.ceil(h * s)))
    st := &ime_state
    if st.hwnd == title_hwnd && st.has_rect &&
        st.rect.left == r.left && st.rect.top == r.top &&
        st.rect.right == r.right && st.rect.bottom == r.bottom {
        return
    }
    st.hwnd = title_hwnd
    st.rect = r
    st.has_rect = true
    ime_place()
}

@(private)
ime_focus_lost :: proc "contextless" () {
    if ime_state.sys_caret_h != 0 {
        DestroyCaret()
        ime_state.sys_caret_h = 0
    }
}

ime_shutdown :: proc() {
    ime_focus_lost()
    ime_state.hwnd = nil
    ime_state.has_rect = false
}
