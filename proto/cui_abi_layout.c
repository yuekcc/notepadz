#include <stdio.h>
#include <stddef.h>
#include <cui/cui.h>
#include <cui/cui_app.h>

#define S(T) printf("sizeof %s %zu\n", #T, sizeof(T))
#define O(T, f) printf("offset %s.%s %zu\n", #T, #f, offsetof(T, f))

int main(void) {
    S(cui_vec2); O(cui_vec2, x); O(cui_vec2, y);
    S(cui_rect); O(cui_rect, x); O(cui_rect, y); O(cui_rect, w); O(cui_rect, h);
    S(cui_color); O(cui_color, r); O(cui_color, g); O(cui_color, b); O(cui_color, a);
    S(cui_size); O(cui_size, kind); O(cui_size, value);
    S(cui_size_kind); S(cui_dir); S(cui_theme_mode); S(cui_accent); S(cui_renderer_kind); S(cui_window_state); S(cui_file_dialog_kind); S(cui_key); S(cui_mouse_button);
    S(cui_canvas_result); O(cui_canvas_result, rect); O(cui_canvas_result, hovered); O(cui_canvas_result, pressed); O(cui_canvas_result, clicked); O(cui_canvas_result, mouse);
    S(cui_canvas_opts); O(cui_canvas_opts, focusable); O(cui_canvas_opts, component_input);
    S(cui_window_placement); O(cui_window_placement, x); O(cui_window_placement, y); O(cui_window_placement, width); O(cui_window_placement, height); O(cui_window_placement, state); O(cui_window_placement, has_position);
    S(cui_file_dialog_opts); O(cui_file_dialog_opts, kind); O(cui_file_dialog_opts, title); O(cui_file_dialog_opts, filter_name); O(cui_file_dialog_opts, filter); O(cui_file_dialog_opts, default_name);
    S(cui_input_event); O(cui_input_event, kind); O(cui_input_event, position); O(cui_input_event, delta); O(cui_input_event, button); O(cui_input_event, key); O(cui_input_event, mods); O(cui_input_event, finger); O(cui_input_event, down); O(cui_input_event, focused); O(cui_input_event, text);
    S(cui_app_desc); O(cui_app_desc, title); O(cui_app_desc, width); O(cui_app_desc, height); O(cui_app_desc, min_width); O(cui_app_desc, min_height); O(cui_app_desc, fixed_size); O(cui_app_desc, continuous); O(cui_app_desc, no_vsync); O(cui_app_desc, hidden); O(cui_app_desc, renderer); O(cui_app_desc, theme); O(cui_app_desc, accent); O(cui_app_desc, follow_system_theme); O(cui_app_desc, app_id); O(cui_app_desc, placement);
    S(cui_box); O(cui_box, dir); O(cui_box, width); O(cui_box, height); O(cui_box, pad); O(cui_box, gap);
    S(cui_button_opts); O(cui_button_opts, variant); O(cui_button_opts, size); O(cui_button_opts, icon); O(cui_button_opts, disabled); O(cui_button_opts, width);
    S(cui_text_metrics); O(cui_text_metrics, width); O(cui_text_metrics, height); O(cui_text_metrics, line_height);
    S(cui_box);
    printf("macros CUI_FILL.kind %d CUI_FILL.value %.1f\n", CUI_FILL.kind, CUI_FILL.value);
    printf("const CUI_FONT_MONO %d CUI_MOD_SHIFT %d CUI_MOD_CTRL %d CUI_KEY_A %d CUI_KEY_ESCAPE %d CUI_THEME_DARK %d CUI_RENDERER_SOFTWARE %d CUI_FILE_OPEN %d CUI_FILE_SAVE %d\n",
           CUI_FONT_MONO, CUI_MOD_SHIFT, CUI_MOD_CTRL, CUI_KEY_A, CUI_KEY_ESCAPE, CUI_THEME_DARK, CUI_RENDERER_SOFTWARE, CUI_FILE_OPEN, CUI_FILE_SAVE);
    return 0;
}
