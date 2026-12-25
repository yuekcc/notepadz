package cui

foreign import cui_lib "../../build/cui_clang/libcui.a"

CUI_App :: struct {}
CUI_Ctx :: struct {}

CUI_Vec2 :: struct {
    x, y: f32,
}

CUI_Rect :: struct {
    x, y, w, h: f32,
}

CUI_Color :: struct {
    r, g, b, a: u8,
}

CUI_Corners :: struct {
    tl, tr, br, bl: f32,
}

CUI_Size_Kind :: enum i32 {
    FIT = 0,
    GROW = 1,
    FIXED = 2,
    PERCENT = 3,
}

CUI_Size :: struct {
    kind: CUI_Size_Kind,
    value: f32,
}

CUI_Text_Metrics :: struct {
    width, height, ascent, descent, line_height: f32,
}

CUI_Canvas_Result :: struct {
    rect: CUI_Rect,
    hovered: bool,
    pressed: bool,
    clicked: bool,
    mouse: CUI_Vec2,
}

CUI_Canvas_Opts :: struct {
    focusable: bool,
    component_input: bool,
}

CUI_Window_Placement :: struct {
    x, y, width, height: i32,
    state: i32,
    has_position: bool,
}

CUI_File_Dialog_Opts :: struct {
    kind: i32,
    title: cstring,
    filter_name: cstring,
    filter: cstring,
    default_name: cstring,
}

CUI_Input_Event :: struct {
    kind: i32,
    position: CUI_Vec2,
    delta: CUI_Vec2,
    button: i32,
    key: i32,
    mods: i32,
    finger: i32,
    down: bool,
    focused: bool,
    text: cstring,
}

CUI_App_Desc :: struct {
    title: cstring,
    width, height: i32,
    min_width, min_height: i32,
    fixed_size: bool,
    continuous: bool,
    no_vsync: bool,
    hidden: bool,
    renderer: i32,
    theme: i32,
    accent: i32,
    follow_system_theme: bool,
    app_id: cstring,
    placement: ^CUI_Window_Placement,
    custom_title_bar: bool,
    load_system_cjk: bool,
    fullscreen: bool,
}

CUI_Paint_Fn :: #type proc "c" (ui: ^CUI_Ctx, rect: CUI_Rect, user: rawptr)

CUI_Input_Hook_Fn :: #type proc "c" (ui: ^CUI_Ctx, event: ^CUI_Input_Event, user: rawptr) -> bool

CUI_FILL :: CUI_Size{kind = .GROW, value = 1}

CUI_FONT_BODY :: 0
CUI_FONT_MEDIUM :: 1
CUI_FONT_DISPLAY :: 2
CUI_FONT_MONO :: 3
CUI_FONT_ICONS :: 4

CUI_THEME_LIGHT :: 0
CUI_THEME_DARK :: 1

CUI_RENDERER_AUTO :: 0
CUI_RENDERER_OPENGL :: 1
CUI_RENDERER_SOFTWARE :: 2

CUI_WINDOW_NORMAL :: 0
CUI_WINDOW_MAXIMIZED :: 1
CUI_WINDOW_MINIMIZED :: 2

CUI_ACCENT_NEUTRAL :: 0
CUI_ACCENT_VIOLET :: 1
CUI_ACCENT_BLUE :: 2
CUI_ACCENT_GREEN :: 3

CUI_FILE_OPEN :: 0
CUI_FILE_SAVE :: 1

CUI_MOD_SHIFT :: 1
CUI_MOD_CTRL :: 2
CUI_MOD_ALT :: 4
CUI_MOD_SUPER :: 8
CUI_MOD_PRIMARY :: CUI_MOD_CTRL

CUI_MOUSE_LEFT :: 0
CUI_MOUSE_RIGHT :: 1
CUI_MOUSE_MIDDLE :: 2

CUI_KEY_NONE :: 0
CUI_KEY_TAB :: 1
CUI_KEY_ENTER :: 2
CUI_KEY_ESCAPE :: 3
CUI_KEY_BACKSPACE :: 4
CUI_KEY_DELETE :: 5
CUI_KEY_SPACE :: 6
CUI_KEY_LEFT :: 7
CUI_KEY_RIGHT :: 8
CUI_KEY_UP :: 9
CUI_KEY_DOWN :: 10
CUI_KEY_HOME :: 11
CUI_KEY_END :: 12
CUI_KEY_PAGE_UP :: 13
CUI_KEY_PAGE_DOWN :: 14
CUI_KEY_A :: 15
CUI_KEY_B :: 16
CUI_KEY_C :: 17
CUI_KEY_D :: 18
CUI_KEY_E :: 19
CUI_KEY_F :: 20
CUI_KEY_G :: 21
CUI_KEY_H :: 22
CUI_KEY_I :: 23
CUI_KEY_J :: 24
CUI_KEY_K :: 25
CUI_KEY_L :: 26
CUI_KEY_M :: 27
CUI_KEY_N :: 28
CUI_KEY_O :: 29
CUI_KEY_P :: 30
CUI_KEY_Q :: 31
CUI_KEY_R :: 32
CUI_KEY_S :: 33
CUI_KEY_T :: 34
CUI_KEY_U :: 35
CUI_KEY_V :: 36
CUI_KEY_W :: 37
CUI_KEY_X :: 38
CUI_KEY_Y :: 39
CUI_KEY_Z :: 40
CUI_KEY_0 :: 41
CUI_KEY_1 :: 42
CUI_KEY_2 :: 43
CUI_KEY_3 :: 44
CUI_KEY_4 :: 45
CUI_KEY_5 :: 46
CUI_KEY_6 :: 47
CUI_KEY_7 :: 48
CUI_KEY_8 :: 49
CUI_KEY_9 :: 50
CUI_KEY_MINUS :: 51
CUI_KEY_EQUAL :: 52
CUI_KEY_COMMA :: 53
CUI_KEY_PERIOD :: 54
CUI_KEY_SLASH :: 55

CUI_INPUT_MOUSE_MOVE :: 0
CUI_INPUT_MOUSE_BUTTON :: 1
CUI_INPUT_MOUSE_LEAVE :: 2
CUI_INPUT_SCROLL :: 3
CUI_INPUT_KEY :: 4
CUI_INPUT_TEXT :: 5
CUI_INPUT_FOCUS :: 6
CUI_INPUT_TOUCH :: 7
CUI_INPUT_TOUCH_MOVE :: 8

CUI_TOKEN_NONE :: 0
CUI_TOKEN_BACKGROUND :: 1
CUI_TOKEN_SURFACE :: 2
CUI_TOKEN_SURFACE_RAISED :: 3
CUI_TOKEN_SURFACE_MUTED :: 4
CUI_TOKEN_FOREGROUND :: 5
CUI_TOKEN_TEXT_SECONDARY :: 6
CUI_TOKEN_TEXT_MUTED :: 7
CUI_TOKEN_BORDER :: 8
CUI_TOKEN_BORDER_SUBTLE :: 9
CUI_TOKEN_BORDER_STRONG :: 10
CUI_TOKEN_ACCENT :: 11
CUI_TOKEN_ACCENT_STRONG :: 12
CUI_TOKEN_ACCENT_SUBTLE :: 13
CUI_TOKEN_ACCENT_FOREGROUND :: 14
CUI_TOKEN_SUCCESS :: 15
CUI_TOKEN_WARNING :: 16
CUI_TOKEN_DANGER :: 17
CUI_TOKEN_INFO :: 18
CUI_TOKEN_HOVER :: 25
CUI_TOKEN_ACTIVE :: 26

cui_color_token :: proc "contextless" (token: u8) -> CUI_Color {
    return CUI_Color{r = token, g = 0xC5, b = 0x1D, a = 0}
}

cui_corners_all :: proc "contextless" (radius: f32) -> CUI_Corners {
    return CUI_Corners{radius, radius, radius, radius}
}

@(default_calling_convention = "c")
foreign cui_lib {
    cui_app_create :: proc(desc: ^CUI_App_Desc) -> ^CUI_App ---
    cui_app_destroy :: proc(app: ^CUI_App) ---
    cui_app_frame :: proc(app: ^CUI_App) -> bool ---
    cui_app_ui :: proc(app: ^CUI_App) -> ^CUI_Ctx ---
    cui_app_quit :: proc(app: ^CUI_App) ---
    cui_app_set_title :: proc(app: ^CUI_App, title: cstring) ---
    cui_app_set_size :: proc(app: ^CUI_App, width, height: i32) ---
    cui_app_size :: proc(app: ^CUI_App) -> CUI_Vec2 ---
    cui_app_maximize :: proc(app: ^CUI_App) ---
    cui_app_minimize :: proc(app: ^CUI_App) ---
    cui_app_restore :: proc(app: ^CUI_App) ---
    cui_app_window_state :: proc(app: ^CUI_App) -> i32 ---
    cui_app_native_window :: proc(app: ^CUI_App) -> rawptr ---
    cui_app_file_dialog :: proc(app: ^CUI_App, opts: ^CUI_File_Dialog_Opts, out: [^]u8, cap: uint) -> bool ---
    cui_app_screenshot :: proc(app: ^CUI_App, rgba: rawptr, width, height: i32) -> bool ---
    cui_app_is_software :: proc(app: ^CUI_App) -> bool ---
    cui_app_backend :: proc(app: ^CUI_App) -> cstring ---
    cui_app_open_url :: proc(url: cstring) -> bool ---

    cui_viewport_size :: proc(ui: ^CUI_Ctx) -> CUI_Vec2 ---
    cui_dpi_scale :: proc(ui: ^CUI_Ctx) -> f32 ---
    cui_set_theme :: proc(ui: ^CUI_Ctx, mode: i32) ---
    cui_get_theme_mode :: proc(ui: ^CUI_Ctx) -> i32 ---
    cui_set_accent :: proc(ui: ^CUI_Ctx, accent: i32) ---
    cui_color_of :: proc(ui: ^CUI_Ctx, color: CUI_Color) -> CUI_Color ---
    cui_measure_text :: proc(ui: ^CUI_Ctx, font: i32, size: f32, text: cstring, len: i32) -> CUI_Text_Metrics ---
    cui_font_load_file :: proc(ui: ^CUI_Ctx, path: cstring) -> i32 ---
    cui_font_set_role :: proc(ui: ^CUI_Ctx, role: i32, font: i32) ---
    cui_font_add_fallback :: proc(ui: ^CUI_Ctx, font: i32, fallback: i32) ---
    cui_request_redraw :: proc(ui: ^CUI_Ctx) ---
    cui_set_clipboard_text :: proc(ui: ^CUI_Ctx, text: cstring) ---
    cui_get_clipboard_text :: proc(ui: ^CUI_Ctx) -> cstring ---

    cui_set_input_hook :: proc(ui: ^CUI_Ctx, hook: CUI_Input_Hook_Fn, user: rawptr) ---
    cui_input_mouse_move :: proc(ui: ^CUI_Ctx, x, y: f32) ---
    cui_input_mouse_button :: proc(ui: ^CUI_Ctx, button: i32, down: bool) ---
    cui_input_key :: proc(ui: ^CUI_Ctx, key: i32, down: bool, mods: i32) ---
    cui_input_text :: proc(ui: ^CUI_Ctx, text: cstring) ---
    cui_input_scroll :: proc(ui: ^CUI_Ctx, dx, dy: f32) ---
    cui_key_pressed :: proc(ui: ^CUI_Ctx, key: i32) -> bool ---
    cui_key_down :: proc(ui: ^CUI_Ctx, key: i32) -> bool ---
    cui_shortcut :: proc(ui: ^CUI_Ctx, mods: i32, key: i32) -> bool ---
    cui_key_mods :: proc(ui: ^CUI_Ctx) -> i32 ---
    cui_mouse_pos :: proc(ui: ^CUI_Ctx) -> CUI_Vec2 ---
    cui_mouse_down :: proc(ui: ^CUI_Ctx, button: i32) -> bool ---
    cui_mouse_clicked :: proc(ui: ^CUI_Ctx, button: i32) -> bool ---
    cui_mouse_click_count :: proc(ui: ^CUI_Ctx) -> i32 ---

    cui_draw_rect :: proc(ui: ^CUI_Ctx, r: CUI_Rect, radius: CUI_Corners, fill: CUI_Color) ---
    cui_draw_rect_border :: proc(ui: ^CUI_Ctx, r: CUI_Rect, radius: CUI_Corners, fill, border: CUI_Color, border_width: f32) ---
    cui_draw_text :: proc(ui: ^CUI_Ctx, font: i32, size: f32, pos: CUI_Vec2, color: CUI_Color, text: cstring, len: i32) ---
    cui_draw_line :: proc(ui: ^CUI_Ctx, a, b: CUI_Vec2, thickness: f32, color: CUI_Color) ---
    cui_draw_icon :: proc(ui: ^CUI_Ctx, icon: cstring, r: CUI_Rect, size: f32, color: CUI_Color) ---
    cui_push_clip :: proc(ui: ^CUI_Ctx, r: CUI_Rect) ---
    cui_pop_clip :: proc(ui: ^CUI_Ctx) ---
    cui_canvas_ex :: proc(ui: ^CUI_Ctx, id: cstring, width, height: CUI_Size, paint: CUI_Paint_Fn, user: rawptr, user_size: uint, opts: ^CUI_Canvas_Opts) -> CUI_Canvas_Result ---
}

@(default_calling_convention = "c")
foreign cui_lib {
    cui_write_png :: proc(path: cstring, rgba: rawptr, width, height, stride: i32) -> bool ---
}
