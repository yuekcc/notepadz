package edit_core

import "core:encoding/json"
import "core:os"
import "core:strings"

Settings :: struct {
    auto_indent: bool,
    trim_auto_whitespace: bool,
    scroll_beyond_last_line: bool,
}

settings_default :: proc() -> Settings {
    return Settings{
        auto_indent = true,
        trim_auto_whitespace = true,
        scroll_beyond_last_line = true,
    }
}

settings_parse :: proc(data: []u8) -> (Settings, bool) {
    s := settings_default()
    val, err := json.parse(data, .JSON5, false, context.temp_allocator)
    if err != nil do return s, false
    obj, is_obj := val.(json.Object)
    if !is_obj do return s, false

    if v, found := obj["editor.autoIndent"]; found {
        str, is_str := v.(json.String)
        if !is_str do return s, false
        switch str {
        case "keep":
            s.auto_indent = true
        case "none":
            s.auto_indent = false
        case:
            return s, false
        }
    }
    if v, found := obj["editor.trimAutoWhitespace"]; found {
        b, is_bool := v.(json.Boolean)
        if !is_bool do return s, false
        s.trim_auto_whitespace = b
    }
    if v, found := obj["editor.scrollBeyondLastLine"]; found {
        b, is_bool := v.(json.Boolean)
        if !is_bool do return s, false
        s.scroll_beyond_last_line = b
    }
    return s, true
}

settings_path :: proc() -> (string, bool) {
    appdata := os.get_env("APPDATA", context.temp_allocator)
    if len(appdata) == 0 do return "", false
    return strings.concatenate({appdata, `\notepadz\settings.json`}, context.temp_allocator), true
}

settings_load :: proc() -> (Settings, bool) {
    path, path_ok := settings_path()
    if !path_ok do return settings_default(), true
    data, err := os.read_entire_file(path, context.temp_allocator)
    if err != nil do return settings_default(), true
    return settings_parse(data)
}
