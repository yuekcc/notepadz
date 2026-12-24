package main

import "base:runtime"
import "core:sys/windows"
import cui "../cui"

@(private)
title_hwnd: windows.HWND

@(private)
title_old_proc: windows.WNDPROC

@(private)
title_min_w, title_min_h: i32

titlebar_close_hook: proc() -> bool

titlebar_scale :: proc "contextless" (hwnd: windows.HWND) -> f32 {
    dpi := windows.GetDpiForWindow(hwnd)
    if dpi == 0 do return 1.0
    return f32(dpi) / 96.0
}

titlebar_active :: proc "contextless" () -> bool {
    return title_hwnd != nil && windows.GetForegroundWindow() == title_hwnd
}

titlebar_frame_inset :: proc "contextless" (hwnd: windows.HWND) -> (fx, fy: i32) {
    dpi := windows.GetDpiForWindow(hwnd)
    if dpi != 0 {
        fx = i32(windows.GetSystemMetricsForDpi(windows.SM_CXFRAME, dpi) + windows.GetSystemMetricsForDpi(windows.SM_CXPADDEDBORDER, dpi))
        fy = i32(windows.GetSystemMetricsForDpi(windows.SM_CYFRAME, dpi) + windows.GetSystemMetricsForDpi(windows.SM_CXPADDEDBORDER, dpi))
        return
    }
    fx = i32(windows.GetSystemMetrics(windows.SM_CXFRAME) + windows.GetSystemMetrics(windows.SM_CXPADDEDBORDER))
    fy = i32(windows.GetSystemMetrics(windows.SM_CYFRAME) + windows.GetSystemMetrics(windows.SM_CXPADDEDBORDER))
    return
}

titlebar_cursor_pos :: proc "contextless" () -> (x, y: f32, ok: bool) {
    if title_hwnd == nil do return 0, 0, false
    pt: windows.POINT
    if !windows.GetCursorPos(&pt) do return 0, 0, false
    windows.ScreenToClient(title_hwnd, &pt)
    s := titlebar_scale(title_hwnd)
    return f32(pt.x) / s, f32(pt.y) / s, true
}

titlebar_wndproc :: proc "system" (hwnd: windows.HWND, msg: windows.UINT, wp: windows.WPARAM, lp: windows.LPARAM) -> windows.LRESULT {
    if msg == windows.WM_NCCALCSIZE {
        if wp != 0 {
            p := cast(^windows.NCCALCSIZE_PARAMS)uintptr(lp)
            if windows.IsZoomed(hwnd) {
                fx, fy := titlebar_frame_inset(hwnd)
                p.rgrc[0].left += fx
                p.rgrc[0].right -= fx
                p.rgrc[0].top += fy
                p.rgrc[0].bottom -= fy
            }
            return 0
        }
    } else if msg == windows.WM_GETMINMAXINFO {
        info := cast(^windows.MINMAXINFO)uintptr(lp)
        mon := windows.MonitorFromWindow(hwnd, .MONITOR_DEFAULTTONEAREST)
        mi: windows.MONITORINFO
        mi.cbSize = size_of(mi)
        if windows.GetMonitorInfoW(mon, &mi) {
            fx, fy := titlebar_frame_inset(hwnd)
            info.ptMaxPosition.x = mi.rcWork.left - fx
            info.ptMaxPosition.y = mi.rcWork.top - fy
            info.ptMaxSize.x = (mi.rcWork.right - mi.rcWork.left) + fx * 2
            info.ptMaxSize.y = (mi.rcWork.bottom - mi.rcWork.top) + fy * 2
        }
        scale := titlebar_scale(hwnd)
        info.ptMinTrackSize.x = i32(f32(title_min_w) * scale)
        info.ptMinTrackSize.y = i32(f32(title_min_h) * scale)
        return 0
    } else if msg == windows.WM_NCHITTEST {
        pt := windows.POINT{windows.GET_X_LPARAM(lp), windows.GET_Y_LPARAM(lp)}
        windows.ScreenToClient(hwnd, &pt)
        rc: windows.RECT
        windows.GetClientRect(hwnd, &rc)
        scale := titlebar_scale(hwnd)
        if !windows.IsZoomed(hwnd) {
            b := i32(6.0 * scale)
            if b < 4 do b = 4
            left := pt.x < b
            right := pt.x >= rc.right - b
            top := pt.y < b
            bottom := pt.y >= rc.bottom - b
            if top && left do return windows.HTTOPLEFT
            if top && right do return windows.HTTOPRIGHT
            if bottom && left do return windows.HTBOTTOMLEFT
            if bottom && right do return windows.HTBOTTOMRIGHT
            if left do return windows.HTLEFT
            if right do return windows.HTRIGHT
            if top do return windows.HTTOP
            if bottom do return windows.HTBOTTOM
        }
        mx := f32(pt.x) / scale
        my := f32(pt.y) / scale
        vw := f32(rc.right) / scale
        if my < TITLE_H && mx < vw - TITLE_BTN_W * 3 do return windows.HTCAPTION
        return windows.HTCLIENT
    } else if msg == windows.WM_NCMOUSEMOVE || msg == windows.WM_MOUSELEAVE {
        windows.InvalidateRect(hwnd, nil, false)
    } else if msg == windows.WM_NCPAINT || msg == 0x00AE || msg == 0x00AF {
        return 0
    } else if msg == windows.WM_NCACTIVATE {
        return 1
    } else if msg == windows.WM_CLOSE {
        if titlebar_close_hook != nil {
            context = runtime.default_context()
            if titlebar_close_hook() do return 0
        }
        return windows.CallWindowProcW(title_old_proc, hwnd, msg, wp, lp)
    } else if msg == windows.WM_IME_STARTCOMPOSITION {
        res := windows.CallWindowProcW(title_old_proc, hwnd, msg, wp, lp)
        ime_place()
        return res
    } else if msg == windows.WM_KILLFOCUS {
        res := windows.CallWindowProcW(title_old_proc, hwnd, msg, wp, lp)
        ime_focus_lost()
        return res
    }
    return windows.CallWindowProcW(title_old_proc, hwnd, msg, wp, lp)
}

titlebar_attach :: proc(app: ^cui.CUI_App, min_width, min_height: i32) {
    title_min_w = min_width
    title_min_h = min_height
    raw := cui.cui_app_native_window(app)
    if raw == nil do return
    hwnd := windows.HWND(raw)
    title_hwnd = hwnd

    origin := windows.POINT{0, 0}
    windows.ClientToScreen(hwnd, &origin)
    cr: windows.RECT
    windows.GetClientRect(hwnd, &cr)

    style := windows.GetWindowLongPtrW(hwnd, windows.GWL_STYLE)
    style &= ~windows.LONG_PTR(windows.WS_CAPTION | windows.WS_BORDER | windows.WS_DLGFRAME)
    style |= windows.LONG_PTR(windows.WS_THICKFRAME | windows.WS_MINIMIZEBOX | windows.WS_MAXIMIZEBOX | windows.WS_SYSMENU)
    windows.SetWindowLongPtrW(hwnd, windows.GWL_STYLE, style)

    old := windows.SetWindowLongPtrW(hwnd, windows.GWLP_WNDPROC, windows.LONG_PTR(transmute(uintptr)titlebar_wndproc))
    title_old_proc = transmute(windows.WNDPROC)old

    windows.SetWindowPos(hwnd, nil, origin.x, origin.y, cr.right - cr.left, cr.bottom - cr.top,
        windows.SWP_FRAMECHANGED | windows.SWP_NOZORDER | windows.SWP_NOACTIVATE)

    corner := windows.DWM_WINDOW_CORNER_PREFERENCE.ROUND
    windows.DwmSetWindowAttribute(hwnd, u32(windows.DWMWINDOWATTRIBUTE.DWMWA_WINDOW_CORNER_PREFERENCE), &corner, size_of(corner))
}
