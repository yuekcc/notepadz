package main

import "core:encoding/json"
import cui "../cui"
import hl "../highlight"

Paint_Colors :: struct {
    bg, active_line, fg, secondary, muted: cui.CUI_Color,
    line_no, line_no_active, selection, cursor: cui.CUI_Color,
    menu_bg, menu_fg, menu_sel, menu_sel_fg: cui.CUI_Color,
    menu_drop, menu_border, status_bg, status_fg: cui.CUI_Color,
    find_bg, field_bg, field_border, border: cui.CUI_Color,
    panel_bg, panel_border: cui.CUI_Color,
    title_bg, title_fg, title_inactive, title_hover, title_close_hover, title_icon: cui.CUI_Color,
    btn_bg, btn_hover, accent_hover: cui.CUI_Color,
    scroll_track, scroll_thumb: cui.CUI_Color,
    syntax: [hl.HIGHLIGHT_KIND_COUNT]cui.CUI_Color,
}

@(private)
SYNTAX_SCOPES := [hl.HIGHLIGHT_KIND_COUNT]string{
    hl.Highlight_Kind.Other = "other",
    hl.Highlight_Kind.Comment = "comment",
    hl.Highlight_Kind.Method = "method",
    hl.Highlight_Kind.String = "string",
    hl.Highlight_Kind.Variable = "variable",
    hl.Highlight_Kind.ConstantLanguage = "constant.language",
    hl.Highlight_Kind.ConstantNumeric = "constant.numeric",
    hl.Highlight_Kind.KeywordControl = "keyword.control",
    hl.Highlight_Kind.KeywordOther = "keyword.other",
    hl.Highlight_Kind.KeywordPreprocessor = "keyword.preprocessor",
    hl.Highlight_Kind.MarkupBold = "markup.bold",
    hl.Highlight_Kind.MarkupChanged = "markup.changed",
    hl.Highlight_Kind.MarkupDeleted = "markup.deleted",
    hl.Highlight_Kind.MarkupHeading = "markup.heading",
    hl.Highlight_Kind.MarkupInserted = "markup.inserted",
    hl.Highlight_Kind.MarkupItalic = "markup.italic",
    hl.Highlight_Kind.MarkupLink = "markup.link",
    hl.Highlight_Kind.MarkupList = "markup.list",
    hl.Highlight_Kind.MarkupStrikethrough = "markup.strikethrough",
    hl.Highlight_Kind.MetaHeader = "meta.header",
    hl.Highlight_Kind.StorageAnnotation = "storage.annotation",
    hl.Highlight_Kind.StorageType = "storage.type",
}

@(private)
hex_nibble :: proc(ch: u8) -> (u8, bool) {
    switch ch {
    case '0' ..= '9':
        return ch - '0', true
    case 'a' ..= 'f':
        return ch - 'a' + 10, true
    case 'A' ..= 'F':
        return ch - 'A' + 10, true
    }
    return 0, false
}

@(private)
parse_hex_color :: proc(s: string) -> (cui.CUI_Color, bool) {
    if len(s) < 4 || s[0] != '#' do return {}, false
    hex := s[1:]
    rgba := [4]u8{0, 0, 0, 0xFF}
    switch len(hex) {
    case 3, 4:
        for i in 0 ..< len(hex) {
            n, ok := hex_nibble(hex[i])
            if !ok do return {}, false
            rgba[i] = n * 17
        }
    case 6, 8:
        for i in 0 ..< len(hex) / 2 {
            hi, ok1 := hex_nibble(hex[i * 2])
            lo, ok2 := hex_nibble(hex[i * 2 + 1])
            if !ok1 || !ok2 do return {}, false
            rgba[i] = hi << 4 | lo
        }
    case:
        return {}, false
    }
    return cui.CUI_Color{rgba[0], rgba[1], rgba[2], rgba[3]}, true
}

@(private)
theme_color :: proc(obj: json.Object, key: string, dst: ^cui.CUI_Color) -> bool {
    v, found := obj[key]
    if !found do return false
    s, is_str := v.(json.String)
    if !is_str do return false
    c, ok := parse_hex_color(string(s))
    if !ok do return false
    dst^ = c
    return true
}

@(private)
apply_scope_color :: proc(c: ^Paint_Colors, scope: string, color: cui.CUI_Color) {
    for i in 0 ..< hl.HIGHLIGHT_KIND_COUNT {
        if SYNTAX_SCOPES[i] == scope {
            c.syntax[hl.Highlight_Kind(i)] = color
        }
    }
}

theme_parse :: proc(src: []u8) -> (Paint_Colors, bool) {
    c: Paint_Colors
    val, err := json.parse(src, .JSON5, false, context.temp_allocator)
    if err != nil do return c, false
    root, is_obj := val.(json.Object)
    if !is_obj do return c, false

    colors_val, has_colors := root["colors"]
    if !has_colors do return c, false
    colors, colors_ok := colors_val.(json.Object)
    if !colors_ok do return c, false

    fields := [?]struct {
        key: string,
        dst: ^cui.CUI_Color,
    }{
        {"editor.background", &c.bg},
        {"editor.foreground", &c.fg},
        {"editor.lineHighlightBackground", &c.active_line},
        {"editor.selectionBackground", &c.selection},
        {"editorCursor.foreground", &c.cursor},
        {"editorLineNumber.foreground", &c.line_no},
        {"editorLineNumber.activeForeground", &c.line_no_active},
        {"tab.inactiveForeground", &c.secondary},
        {"input.placeholderForeground", &c.muted},
        {"menubar.background", &c.menu_bg},
        {"menu.foreground", &c.menu_fg},
        {"menu.selectionBackground", &c.menu_sel},
        {"menu.selectionForeground", &c.menu_sel_fg},
        {"menu.background", &c.menu_drop},
        {"menu.border", &c.menu_border},
        {"statusBar.background", &c.status_bg},
        {"statusBar.foreground", &c.status_fg},
        {"editorWidget.background", &c.find_bg},
        {"editorWidget.background", &c.panel_bg},
        {"input.background", &c.field_bg},
        {"input.border", &c.field_border},
        {"editorGroup.border", &c.border},
        {"widget.border", &c.panel_border},
        {"titleBar.activeBackground", &c.title_bg},
        {"titleBar.activeForeground", &c.title_fg},
        {"titleBar.inactiveForeground", &c.title_inactive},
        {"titleBar.buttonHoverBackground", &c.title_hover},
        {"notepadz.titleCloseHoverBackground", &c.title_close_hover},
        {"titleBar.buttonForeground", &c.title_icon},
        {"button.secondaryBackground", &c.btn_bg},
        {"button.secondaryHoverBackground", &c.btn_hover},
        {"button.hoverBackground", &c.accent_hover},
        {"notepadz.scrollbarTrackBackground", &c.scroll_track},
        {"scrollbarSlider.background", &c.scroll_thumb},
    }
    for f in fields {
        if !theme_color(colors, f.key, f.dst) do return c, false
    }

    for i in 0 ..< hl.HIGHLIGHT_KIND_COUNT {
        c.syntax[i] = c.fg
    }
    if tokens_val, has_tokens := root["tokenColors"]; has_tokens {
        if rules, is_arr := tokens_val.(json.Array); is_arr {
            for rule in rules {
                rule_obj, rule_ok := rule.(json.Object)
                if !rule_ok do continue
                settings_val, has_settings := rule_obj["settings"]
                if !has_settings do continue
                settings, settings_ok := settings_val.(json.Object)
                if !settings_ok do continue
                fg_val, has_fg := settings["foreground"]
                if !has_fg do continue
                fg_str, fg_ok := fg_val.(json.String)
                if !fg_ok do continue
                color, color_ok := parse_hex_color(string(fg_str))
                if !color_ok do continue
                scope_val, has_scope := rule_obj["scope"]
                if !has_scope do continue
                if single, single_ok := scope_val.(json.String); single_ok {
                    apply_scope_color(&c, string(single), color)
                } else if list, list_ok := scope_val.(json.Array); list_ok {
                    for item in list {
                        if scope_str, scope_ok := item.(json.String); scope_ok {
                            apply_scope_color(&c, string(scope_str), color)
                        }
                    }
                }
            }
        }
    }
    return c, true
}
