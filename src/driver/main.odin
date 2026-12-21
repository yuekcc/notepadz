package main

import "core:bytes"
import "core:encoding/hex"
import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import ec "../edit_core"

hex_encode :: proc(data: []u8) -> string {
    out, _ := hex.encode(data)
    return string(out)
}

hex_decode :: proc(s: string) -> []u8 {
    even := len(s) - len(s) % 2
    out, _ := hex.decode(transmute([]u8)s[:even])
    return out
}

decode_arg :: proc(s: string) -> []u8 {
    if strings.has_prefix(s, "hex:") {
        return hex_decode(s[4:])
    }
    return bytes.clone(transmute([]u8)s)
}

parse_flags :: proc(s: string) -> ec.Search_Options {
    return ec.Search_Options{
        match_case = strings.contains_rune(s, 'm'),
        whole_word = strings.contains_rune(s, 'w'),
        use_regex = strings.contains_rune(s, 'r'),
    }
}

parse_movement :: proc(s: string) -> ec.Cursor_Movement {
    if s == "word" do return .Word
    return .Grapheme
}

parse_dir :: proc(s: string) -> ec.Move_Line_Direction {
    if s == "up" do return .Up
    return .Down
}

is_known_encoding :: proc(s: string) -> bool {
    return s == "UTF-8" || s == "UTF-8 BOM" || s == "UTF-16LE" || s == "UTF-16BE" ||
        s == "UTF-32LE" || s == "UTF-32BE" || s == "GB18030"
}

print_state :: proc(b: ^ec.Text_Buffer) {
    text := ec.text_buffer_flatten(b, context.temp_allocator)
    hex := hex_encode(text)
    sel_str: string
    beg, fin, has := ec.text_buffer_selection_range(b)
    if has {
        sel_str = fmt.tprintf("%d:%d:%d,%d:%d:%d", beg.offset, beg.logical_pos.x, beg.logical_pos.y, fin.offset, fin.logical_pos.x, fin.logical_pos.y)
    } else {
        sel_str = "none"
    }
    dirty := ec.text_buffer_is_dirty(b) ? 1 : 0
    crlf := ec.text_buffer_is_crlf(b) ? 1 : 0
    wrap := ec.text_buffer_is_word_wrap_enabled(b) ? 1 : 0
    indent_tabs := ec.text_buffer_indent_with_tabs(b) ? 1 : 0
    overtype := ec.text_buffer_is_overtype(b) ? 1 : 0
    width := ec.text_buffer_text_width(b) + ec.text_buffer_margin_width(b)
    fmt.printfln(
        "state text_hex=%s len=%d cursor_offset=%d cursor_logical=%d,%d cursor_visual=%d,%d logical_lines=%d visual_lines=%d dirty=%d crlf=%d encoding=%s wrap=%d width=%d tab_size=%d indent_tabs=%d overtype=%d margin_width=%d text_width=%d selection=%s",
        hex, len(text),
        ec.text_buffer_cursor_offset(b),
        ec.text_buffer_cursor_logical_pos(b).x, ec.text_buffer_cursor_logical_pos(b).y,
        ec.text_buffer_cursor_visual_pos(b).x, ec.text_buffer_cursor_visual_pos(b).y,
        ec.text_buffer_logical_line_count(b), ec.text_buffer_visual_line_count(b),
        dirty, crlf, ec.text_buffer_encoding(b), wrap, width, ec.text_buffer_tab_size(b),
        indent_tabs, overtype, ec.text_buffer_margin_width(b), ec.text_buffer_text_width(b), sel_str,
    )
}

print_wrapmap :: proc(b: ^ec.Text_Buffer) {
    doc := ec.text_buffer_doc(b)
    wrap_col: ec.Coord = 0
    if ec.text_buffer_is_word_wrap_enabled(b) && ec.text_buffer_text_width(b) >= 2 {
        wrap_col = ec.text_buffer_text_width(b)
    }
    cfg := ec.measurement_config_new(doc)
    cfg = ec.measurement_with_tab_size(cfg, ec.text_buffer_tab_size(b))
    cfg = ec.measurement_with_word_wrap_column(cfg, wrap_col)
    end := ec.measurement_goto_logical(&cfg, ec.POINT_MAX)
    visual_lines := end.visual_pos.y + 1
    fmt.printfln("wrapmap visual_lines=%d logical_lines=%d", visual_lines, ec.text_buffer_logical_line_count(b))
    y: ec.Coord = 0
    for y < visual_lines {
        c0 := ec.measurement_config_new(doc)
        c0 = ec.measurement_with_tab_size(c0, ec.text_buffer_tab_size(b))
        c0 = ec.measurement_with_word_wrap_column(c0, wrap_col)
        beg := ec.measurement_goto_visual(&c0, ec.Point{0, y})
        c1 := ec.measurement_config_new(doc)
        c1 = ec.measurement_with_tab_size(c1, ec.text_buffer_tab_size(b))
        c1 = ec.measurement_with_word_wrap_column(c1, wrap_col)
        fin := ec.measurement_goto_visual(&c1, ec.Point{9223372036854775807, y})
        fmt.printfln(
            "vline %d start_offset=%d start_logical=%d,%d end_offset=%d end_logical=%d,%d end_visual_x=%d",
            y, beg.offset, beg.logical_pos.x, beg.logical_pos.y,
            fin.offset, fin.logical_pos.x, fin.logical_pos.y, fin.visual_pos.x,
        )
        y += 1
    }
}

run_script :: proc(path: string) -> bool {
    data, err := os.read_entire_file(path, context.allocator)
    if err != nil do return false
    defer delete(data)

    b, ok := ec.text_buffer_new(false)
    if !ok do return false
    ec.text_buffer_set_crlf(&b, false)

    text := string(data)
    for line in strings.split_lines_iterator(&text) {
        l := strings.trim_right_space(line)
        if len(strings.trim_space(l)) == 0 || l[0] == '#' do continue
        parts := strings.fields(l, context.temp_allocator)
        if len(parts) == 0 do continue
        cmd := parts[0]
        err_flag := false
        switch cmd {
        case "new":
            ec.text_buffer_destroy(&b)
            nb, ok2 := ec.text_buffer_new(false)
            if !ok2 do return false
            b = nb
            ec.text_buffer_set_crlf(&b, false)
        case "load_file":
            if len(parts) < 2 {
                err_flag = true
            } else {
                enc := len(parts) > 2 ? parts[2] : ""
                has_enc := len(parts) > 2
                if has_enc && !is_known_encoding(enc) {
                    err_flag = true
                } else if !ec.text_buffer_read_file_path(&b, parts[1], enc, has_enc) {
                    err_flag = true
                }
            }
        case "write_file":
            if len(parts) < 2 || !ec.text_buffer_write_file_path(&b, parts[1]) do err_flag = true
        case "set":
            if len(parts) < 3 {
                err_flag = true
            } else {
                k := parts[1]
                v := parts[2]
                switch k {
                case "crlf": ec.text_buffer_set_crlf(&b, v == "1")
                case "final_newline": ec.text_buffer_set_insert_final_newline(&b, v == "1")
                case "indent_tabs": ec.text_buffer_set_indent_with_tabs(&b, v == "1")
                case "tab_size": ec.text_buffer_set_tab_size(&b, parse_int(v))
                case "wrap": ec.text_buffer_set_word_wrap(&b, v == "1")
                case "width": ec.text_buffer_set_width(&b, parse_int(v))
                case "margin": ec.text_buffer_set_margin_enabled(&b, v == "1")
                case "overtype": ec.text_buffer_set_overtype(&b, v == "1")
                case "encoding":
                    if is_known_encoding(v) {
                        ec.text_buffer_set_encoding(&b, v)
                    } else {
                        err_flag = true
                    }
                case:
                    err_flag = true
                }
            }
        case "normalize_newlines":
            ec.text_buffer_normalize_newlines(&b, parts[1] == "1")
        case "move":
            if len(parts) < 3 {
                err_flag = true
            } else {
                switch parts[1] {
                case "offset": ec.text_buffer_cursor_move_to_offset(&b, int(parse_int(parts[2])))
                case "logical":
                    ec.text_buffer_cursor_move_to_logical(&b, ec.Point{parse_int(parts[2]), parse_int(parts[3])})
                case "visual":
                    ec.text_buffer_cursor_move_to_visual(&b, ec.Point{parse_int(parts[2]), parse_int(parts[3])})
                case "delta":
                    ec.text_buffer_cursor_move_delta(&b, parse_movement(parts[2]), parse_int(parts[3]))
                case:
                    err_flag = true
                }
            }
        case "select":
            if len(parts) < 2 {
                err_flag = true
            } else {
                switch parts[1] {
                case "offset": ec.text_buffer_selection_update_offset(&b, int(parse_int(parts[2])))
                case "logical":
                    ec.text_buffer_selection_update_logical(&b, ec.Point{parse_int(parts[2]), parse_int(parts[3])})
                case "visual":
                    ec.text_buffer_selection_update_visual(&b, ec.Point{parse_int(parts[2]), parse_int(parts[3])})
                case "delta":
                    ec.text_buffer_selection_update_delta(&b, parse_movement(parts[2]), parse_int(parts[3]))
                case "all": ec.text_buffer_select_all(&b)
                case "word": ec.text_buffer_select_word(&b)
                case "line": ec.text_buffer_select_line(&b)
                case "clear": ec.text_buffer_clear_selection(&b)
                case:
                    err_flag = true
                }
            }
        case "insert":
            arg := decode_arg(parts[1])
            ec.text_buffer_write_raw(&b, arg)
            delete(arg)
        case "insert_canon":
            arg := decode_arg(parts[1])
            ec.text_buffer_write_canon(&b, arg)
            delete(arg)
        case "delete":
            ec.text_buffer_delete(&b, parse_movement(parts[1]), parse_int(parts[2]))
        case "backspace":
            m := len(parts) > 1 ? parse_movement(parts[1]) : ec.Cursor_Movement.Grapheme
            ec.text_buffer_backspace_with_auto_unindent(&b, m)
        case "indent":
            ec.text_buffer_indent_change(&b, parse_int(parts[1]))
        case "move_lines":
            ec.text_buffer_move_selected_lines(&b, parse_dir(parts[1]))
        case "search_select":
            pat := decode_arg(parts[1])
            opts := parse_flags(len(parts) > 2 ? parts[2] : "")
            if !ec.text_buffer_find_and_select(&b, string(pat), opts) do err_flag = true
            delete(pat)
        case "search_replace":
            pat := decode_arg(parts[1])
            repl := decode_arg(parts[2])
            opts := parse_flags(len(parts) > 3 ? parts[3] : "")
            if !ec.text_buffer_find_and_replace(&b, string(pat), opts, repl) do err_flag = true
            delete(pat)
            delete(repl)
        case "search_replace_all":
            pat := decode_arg(parts[1])
            repl := decode_arg(parts[2])
            opts := parse_flags(len(parts) > 3 ? parts[3] : "")
            if !ec.text_buffer_find_and_replace_all(&b, string(pat), opts, repl) do err_flag = true
            delete(pat)
            delete(repl)
        case "undo": ec.text_buffer_undo(&b)
        case "redo": ec.text_buffer_redo(&b)
        case "mark_clean": ec.text_buffer_mark_as_clean(&b)
        case "mark_dirty": ec.text_buffer_mark_as_dirty(&b)
        case "state": print_state(&b)
        case "wrapmap": print_wrapmap(&b)
        case "dump":
            text2 := ec.text_buffer_flatten(&b, context.temp_allocator)
            fmt.printfln("text %s", hex_encode(text2))
        case:
            err_flag = true
        }
        if err_flag do fmt.printfln("error %s", cmd)
    }
    ec.text_buffer_destroy(&b)
    return true
}

parse_int :: proc(s: string) -> i64 {
    v, _ := strconv.parse_i64(s, 10)
    return v
}

main :: proc() {
    if len(os.args) < 2 {
        fmt.eprintln("usage: odin_driver script.txt")
        os.exit(2)
    }
    if !run_script(os.args[1]) {
        fmt.eprintln("error")
        os.exit(1)
    }
}
