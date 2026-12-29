package main

import "core:encoding/json"
import "core:fmt"
import "core:mem"
import "core:os"
import "core:strings"
import "core:time"
import ec "../edit_core"

Op_Kind :: enum {
    Sort_Asc,
    Sort_Desc,
    Dedupe,
    Delete_Blank,
    Upper,
    Lower,
    Title,
    Indent_To_Tabs,
    Indent_To_Spaces,
    Json_Pretty,
    Json_Minify,
    Trim_Trailing,
}

gen_text :: proc(use_tabs: bool) -> []u8 {
    sb := strings.builder_make()
    prefix := use_tabs ? "\t" : "    "
    for i in 0 ..< 100_000 {
        if i % 500 == 17 {
            strings.write_byte(&sb, '\n')
        } else {
            strings.write_string(&sb, prefix)
            fmt.sbprintf(&sb, "item_%05d Mixed_Case_Value  \n", i % 2500)
        }
    }
    return transmute([]u8)strings.to_string(sb)
}

gen_json :: proc() -> []u8 {
    sb := strings.builder_make()
    strings.write_string(&sb, "[\n")
    for i in 0 ..< 99_998 {
        strings.write_byte(&sb, '{')
        fmt.sbprintf(&sb, "\"i\":%d,\"s\":\"abc\",\"ok\":true", i % 10000)
        strings.write_byte(&sb, '}')
        if i + 1 < 99_998 do strings.write_byte(&sb, ',')
        strings.write_byte(&sb, '\n')
    }
    strings.write_string(&sb, "]\n")
    return transmute([]u8)strings.to_string(sb)
}

run_op :: proc(tb: ^ec.Text_Buffer, op: Op_Kind) -> bool {
    switch op {
    case .Sort_Asc: return ec.text_buffer_sort_lines(tb, .Ascending)
    case .Sort_Desc: return ec.text_buffer_sort_lines(tb, .Descending)
    case .Dedupe: return ec.text_buffer_delete_duplicate_lines(tb)
    case .Delete_Blank: return ec.text_buffer_delete_blank_lines(tb)
    case .Upper: return ec.text_buffer_transform_case(tb, .Upper)
    case .Lower: return ec.text_buffer_transform_case(tb, .Lower)
    case .Title: return ec.text_buffer_transform_case(tb, .Title)
    case .Indent_To_Tabs: return ec.text_buffer_convert_indent(tb, true)
    case .Indent_To_Spaces: return ec.text_buffer_convert_indent(tb, false)
    case .Json_Pretty: return ec.text_buffer_json_format(tb, false)
    case .Json_Minify: return ec.text_buffer_json_format(tb, true)
    case .Trim_Trailing: return ec.text_buffer_format_whitespace(tb)
    }
    return false
}

Op_Result :: struct {
    ms: f64,
    peak_mb: f64,
    commit_mb: f64,
    changed: bool,
    out_bytes: int,
    out_lines: int,
}

measure_op :: proc(data: []u8, op: Op_Kind) -> Op_Result {
    track := mem.Tracking_Allocator{}
    mem.tracking_allocator_init(&track, context.allocator)
    saved_alloc := context.allocator
    saved_temp := context.temp_allocator
    context.allocator = mem.tracking_allocator(&track)
    context.temp_allocator = context.allocator

    tb, ok := ec.text_buffer_new(false)
    if !ok {
        context.allocator = saved_alloc
        context.temp_allocator = saved_temp
        mem.tracking_allocator_destroy(&track)
        return {}
    }
    _ = ec.text_buffer_read_file_bytes(&tb, data, "UTF-8", true)
    ec.text_buffer_set_crlf(&tb, false)
    ec.text_buffer_set_tab_size(&tb, 4)
    ec.text_buffer_set_insert_final_newline(&tb, false)
    t0 := time.tick_now()
    changed := run_op(&tb, op)
    dt := time.duration_milliseconds(time.tick_diff(t0, time.tick_now()))
    res := Op_Result{
        ms = dt,
        peak_mb = f64(track.peak_memory_allocated) / (1024.0 * 1024.0),
        commit_mb = f64(tb.buffer.commit) / (1024.0 * 1024.0),
        changed = changed,
        out_bytes = ec.text_buffer_length(&tb),
        out_lines = int(ec.text_buffer_logical_line_count(&tb)),
    }
    ec.text_buffer_destroy(&tb)
    context.allocator = saved_alloc
    context.temp_allocator = saved_temp
    mem.tracking_allocator_destroy(&track)
    return res
}

op_name :: proc(op: Op_Kind) -> string {
    switch op {
    case .Sort_Asc: return "sort_asc"
    case .Sort_Desc: return "sort_desc"
    case .Dedupe: return "dedupe"
    case .Delete_Blank: return "delete_blank"
    case .Upper: return "upper"
    case .Lower: return "lower"
    case .Title: return "title"
    case .Indent_To_Tabs: return "indent_to_tabs"
    case .Indent_To_Spaces: return "indent_to_spaces"
    case .Json_Pretty: return "json_pretty"
    case .Json_Minify: return "json_minify"
    case .Trim_Trailing: return "trim_trailing"
    }
    return ""
}

// ---------- JSON 保真度 ----------

json_equal :: proc(a, b: json.Value) -> bool {
    switch av in a {
    case json.Null:
        _, ok := b.(json.Null)
        return ok
    case json.Boolean:
        bv, ok := b.(json.Boolean)
        return ok && bool(av) == bool(bv)
    case json.Integer:
        #partial switch bv in b {
        case json.Integer: return i64(av) == i64(bv)
        case json.Float: return f64(av) == f64(bv)
        }
        return false
    case json.Float:
        #partial switch bv in b {
        case json.Integer: return f64(av) == f64(bv)
        case json.Float: return f64(av) == f64(bv)
        }
        return false
    case json.String:
        bv, ok := b.(json.String)
        return ok && string(av) == string(bv)
    case json.Array:
        bv, ok := b.(json.Array)
        if !ok || len(av) != len(bv) do return false
        for i in 0 ..< len(av) {
            if !json_equal(av[i], bv[i]) do return false
        }
        return true
    case json.Object:
        bv, ok := b.(json.Object)
        if !ok || len(av) != len(bv) do return false
        for k, v in av {
            other, found := bv[k]
            if !found || !json_equal(v, other) do return false
        }
        return true
    }
    return false
}

count_comment_markers :: proc(s: string) -> int {
    n := 0
    for i := 0; i + 1 < len(s); i += 1 {
        if s[i] == '/' && (s[i + 1] == '/' || s[i + 1] == '*') do n += 1
    }
    return n
}

strip_json_ws :: proc(data: []u8) -> []u8 {
    out := make([dynamic]u8, 0, len(data), context.temp_allocator)
    in_str := false
    i := 0
    for i < len(data) {
        c := data[i]
        if in_str {
            append(&out, c)
            if c == '\\' && i + 1 < len(data) {
                append(&out, data[i + 1])
                i += 2
                continue
            }
            if c == '"' do in_str = false
            i += 1
            continue
        }
        if c == '"' {
            in_str = true
            append(&out, c)
            i += 1
            continue
        }
        if c == ' ' || c == '\t' || c == '\r' || c == '\n' {
            i += 1
            continue
        }
        append(&out, c)
        i += 1
    }
    return out[:]
}

marshaled_full_json :: proc(data: []u8) -> (out: []u8, ok: bool) {
    val, err := json.parse(data, .JSON5, false, context.temp_allocator)
    if err != nil do return nil, false
    opts := json.Marshal_Options{spec = .JSON5, pretty = true, use_spaces = true, spaces = 2}
    s, merr := json.marshal(val, opts, context.temp_allocator)
    if merr != nil do return nil, false
    return s, true
}

reflow_json :: proc(data: []u8) -> (out: []u8, ok: bool) {
    tb, tb_ok := ec.text_buffer_new(false)
    if !tb_ok do return nil, false
    defer ec.text_buffer_destroy(&tb)
    if !ec.text_buffer_read_file_bytes(&tb, data, "UTF-8", true) do return nil, false
    ec.text_buffer_set_crlf(&tb, false)
    ec.text_buffer_set_insert_final_newline(&tb, false)
    if !ec.text_buffer_json_format(&tb, false) do return nil, false
    return ec.text_buffer_flatten(&tb, context.temp_allocator), true
}

check_fidelity :: proc(name, path: string) {
    data, err := os.read_entire_file(path, context.temp_allocator)
    if err != nil {
        fmt.printfln("fidelity file=%s error=read", name)
        return
    }
    orig_val, orig_err := json.parse(data, .JSON5, false, context.temp_allocator)
    orig_parse := orig_err == nil
    orig_json_val, orig_json_err := json.parse(data, .JSON, false, context.temp_allocator)
    orig_strict := orig_json_err == nil

    full_out, full_ok := marshaled_full_json(data)
    full_semantic := false
    full_comments := 0
    full_nonws_equal := false
    if full_ok {
        if ov, e2 := json.parse(full_out, .JSON5, false, context.temp_allocator); e2 == nil && orig_parse {
            full_semantic = json_equal(orig_val, ov)
        }
        full_comments = count_comment_markers(string(full_out))
        full_nonws_equal = string(strip_json_ws(data)) == string(strip_json_ws(full_out))
    }

    reflow_out, reflow_ok := reflow_json(data)
    reflow_semantic := false
    reflow_comments := 0
    reflow_nonws_equal := false
    if reflow_ok {
        if ov, e2 := json.parse(reflow_out, .JSON5, false, context.temp_allocator); e2 == nil && orig_parse {
            reflow_semantic = json_equal(orig_val, ov)
        }
        reflow_comments = count_comment_markers(string(reflow_out))
        reflow_nonws_equal = string(strip_json_ws(data)) == string(strip_json_ws(reflow_out))
    }

    fmt.printfln("fidelity file=%s bytes=%d strict_json=%v jsonc_parse=%v comments=%d", name, len(data), orig_strict, orig_parse, count_comment_markers(string(data)))
    fmt.printfln("  full_parse_write ok=%v semantic_equal=%v nonws_equal=%v comments_after=%d", full_ok, full_semantic, full_nonws_equal, full_comments)
    fmt.printfln("  whitespace_reflow ok=%v semantic_equal=%v nonws_equal=%v comments_after=%d", reflow_ok, reflow_semantic, reflow_nonws_equal, reflow_comments)
    _ = orig_json_val
}

main :: proc() {
    text := gen_text(false)
    text_tabs := gen_text(true)
    json_bytes := gen_json()
    fmt.printfln("corpus text bytes=%d lines=100000 | text_tabs bytes=%d | json bytes=%d lines=100000", len(text), len(text_tabs), len(json_bytes))

    text_ops := []Op_Kind{.Sort_Asc, .Sort_Desc, .Dedupe, .Delete_Blank, .Upper, .Lower, .Title, .Indent_To_Tabs, .Trim_Trailing}
    for op in text_ops {
        r := measure_op(text, op)
        fmt.printfln("transform file=text op=%s ms=%.2f peak_mb=%.2f commit_mb=%.2f changed=%v out_bytes=%d out_lines=%d",
            op_name(op), r.ms, r.peak_mb, r.commit_mb, r.changed, r.out_bytes, r.out_lines)
    }
    {
        r := measure_op(text_tabs, .Indent_To_Spaces)
        fmt.printfln("transform file=text_tabs op=%s ms=%.2f peak_mb=%.2f commit_mb=%.2f changed=%v out_bytes=%d out_lines=%d",
            op_name(.Indent_To_Spaces), r.ms, r.peak_mb, r.commit_mb, r.changed, r.out_bytes, r.out_lines)
    }
    for op in ([2]Op_Kind{.Json_Pretty, .Json_Minify}) {
        r := measure_op(json_bytes, op)
        fmt.printfln("transform file=json op=%s ms=%.2f peak_mb=%.2f commit_mb=%.2f changed=%v out_bytes=%d out_lines=%d",
            op_name(op), r.ms, r.peak_mb, r.commit_mb, r.changed, r.out_bytes, r.out_lines)
    }

    check_fidelity("theme_light_modern", "src/data/themes/light_modern.json")
    check_fidelity("highlight_jsonc", "testdata/highlighting-tests/json.json")
}
