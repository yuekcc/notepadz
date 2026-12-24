package highlight

import "core:strings"

is_separator :: proc(c: u8) -> bool {
    when ODIN_OS == .Windows {
        return c == '/' || c == '\\'
    } else {
        return c == '/'
    }
}

eq_path_byte :: proc(pattern: u8, name_in: u8) -> bool {
    name := name_in
    when ODIN_OS == .Windows {
        if name == '\\' do name = '/'
    }
    return ascii_lower(pattern) == ascii_lower(name)
}

ascii_lower_byte :: proc(c: u8) -> u8 {
    if c >= 'A' && c <= 'Z' do return c + 32
    return c
}

ascii_lower :: proc(c: u8) -> u8 {
    return ascii_lower_byte(c)
}

glob_match :: proc(pattern, name: string) -> bool {
    p := transmute([]u8)pattern
    n := transmute([]u8)name
    if fast, ok := glob_fast_path(p, n); ok do return fast
    return glob_slow_path(p, n)
}

glob_fast_path :: proc(pattern, name: []u8) -> (bool, bool) {
    if !strings.has_prefix(string(pattern), "**/") do return false, false
    suffix := pattern[3:]
    needs_dir_anchor := true
    if len(suffix) > 0 && suffix[0] == '*' {
        suffix = suffix[1:]
        needs_dir_anchor = false
    }
    if len(suffix) == 0 do return false, false
    for c in suffix {
        if c == '*' do return false, false
    }
    if !match_path_suffix(name, suffix) do return false, true
    if !needs_dir_anchor do return true, true
    if len(name) == len(suffix) do return true, true
    return is_separator(name[len(name) - len(suffix) - 1]), true
}

match_path_suffix :: proc(path, suffix: []u8) -> bool {
    if len(path) < len(suffix) do return false
    p := path[len(path) - len(suffix):]
    for i in 0 ..< len(suffix) {
        if !eq_path_byte(suffix[i], p[i]) do return false
    }
    return true
}

glob_slow_path :: proc(pattern, name: []u8) -> bool {
    px, nx := 0, 0
    star_px, star_nx := -1, -1
    double_px, double_nx := -1, -1

    for px < len(pattern) || nx < len(name) {
        if px < len(pattern) {
            c := pattern[px]
            if c == '*' {
                star_px, star_nx = px, nx + 1
                px += 1
                if px < len(pattern) && pattern[px] == '*' {
                    px += 1
                    double_px, double_nx = star_px, star_nx
                    star_px, star_nx = -1, -1
                    if px >= 3 && px < len(pattern) && pattern[px] == '/' && pattern[px - 3] == '/' && nx > 0 && is_separator(name[nx - 1]) {
                        px += 1
                    }
                } else if nx == len(name) || is_separator(name[nx]) {
                    star_px, star_nx = -1, -1
                }
                continue
            }
            if nx < len(name) && eq_path_byte(c, name[nx]) {
                px += 1
                nx += 1
                continue
            }
        }

        if star_px >= 0 {
            if star_nx <= len(name) {
                px, nx = star_px, star_nx
                continue
            }
        } else if double_px >= 0 {
            if double_nx <= len(name) {
                px, nx = double_px, double_nx
                continue
            }
        }
        return false
    }
    return true
}
