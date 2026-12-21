package main

import "core:fmt"
import "core:os"
import "core:time"
import "core:sys/windows"
import cui "../cui"

paint :: proc "c" (ui: ^cui.CUI_Ctx, rect: cui.CUI_Rect, user: rawptr) {
    bg := cui.cui_color_of(ui, cui.cui_color_token(cui.CUI_TOKEN_BACKGROUND))
    fg := cui.cui_color_of(ui, cui.cui_color_token(cui.CUI_TOKEN_FOREGROUND))
    accent := cui.cui_color_of(ui, cui.cui_color_token(cui.CUI_TOKEN_ACCENT))
    muted := cui.cui_color_of(ui, cui.cui_color_token(cui.CUI_TOKEN_SURFACE_MUTED))
    cui.cui_draw_rect(ui, rect, cui.cui_corners_all(0), bg)
    cui.cui_draw_rect(ui, cui.CUI_Rect{rect.x + 24, rect.y + 24, rect.w - 48, 64}, cui.cui_corners_all(12), muted)
    cui.cui_draw_rect(ui, cui.CUI_Rect{rect.x + 36, rect.y + 72, 120, 4}, cui.cui_corners_all(2), accent)
    title := cstring("Microsoft Edit core + CUI 1.5 (Odin bindings)")
    cui.cui_draw_text(ui, cui.CUI_FONT_MONO, 16, cui.CUI_Vec2{rect.x + 40, rect.y + 40}, fg, title, i32(len("Microsoft Edit core + CUI 1.5 (Odin bindings)")))
    sub := cstring("minimal window / C ABI smoke test")
    cui.cui_draw_text(ui, cui.CUI_FONT_MONO, 13, cui.CUI_Vec2{rect.x + 40, rect.y + 110}, fg, sub, i32(len("minimal window / C ABI smoke test")))
}

main :: proc() {
    desc := cui.CUI_App_Desc{
        title = "Edit CUI minimal window",
        width = 640,
        height = 360,
        theme = cui.CUI_THEME_DARK,
        accent = cui.CUI_ACCENT_BLUE,
        renderer = cui.CUI_RENDERER_SOFTWARE,
    }
    app := cui.cui_app_create(&desc)
    if app == nil {
        fmt.eprintln("cui_app_create failed")
        os.exit(1)
    }
    defer cui.cui_app_destroy(app)
    frame := 0
    t0 := time.tick_now()
    for cui.cui_app_frame(app) {
        ui := cui.cui_app_ui(app)
        vp := cui.cui_viewport_size(ui)
        opts := cui.CUI_Canvas_Opts{}
        _ = cui.cui_canvas_ex(ui, "root", cui.CUI_Size{kind = .FIXED, value = vp.x}, cui.CUI_Size{kind = .FIXED, value = vp.y}, paint, nil, 0, &opts)
        frame += 1
        if frame == 10 {
            ms := time.duration_milliseconds(time.tick_diff(t0, time.tick_now()))
            fmt.printfln("minimal window: frames=%d viewport=%.0fx%.0f backend=%s software=%v frame_ms=%.2f", frame, vp.x, vp.y, string(cui.cui_app_backend(app)), cui.cui_app_is_software(app), ms / f64(frame))
            W, H :: 1920, 1080
            px := make([]u8, W * H * 4)
            if cui.cui_app_screenshot(app, raw_data(px), W, H) {
                ok := cui.cui_write_png("reports/min_window.png", raw_data(px), W, H, W * 4)
                fmt.printfln("screenshot saved=%v reports/min_window.png", ok)
            } else {
                fmt.println("screenshot failed")
            }
            delete(px)
        }
        if frame >= 20 {
            cui.cui_app_quit(app)
        }
    }
    fmt.printfln("minimal window exited cleanly after %d frames", frame)
    _ = windows.GetCurrentProcess()
}
