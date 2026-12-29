package edit_core

import "core:slice"
import "core:strings"
import "core:unicode"
import "core:unicode/utf8"

Case_Kind :: enum u8 {
    Upper,
    Lower,
    Title,
}

Transform_Scope :: enum u8 {
    Selection_Or_Document,
    Document_Only,
    Selection_Only,
}

// 批量替换 [start, end) 并记录一条撤销项；返回是否真的改变了内容。
batch_replace_range :: proc(b: ^Text_Buffer, old_full: []u8, start, end: int, repl: []u8, select_result: bool, landing_offset: int) -> bool {
    s := clamp(start, 0, len(old_full))
    e := clamp(end, s, len(old_full))
    repl_len := len(repl)
    if e - s == repl_len {
        same := true
        for i in 0 ..< repl_len {
            if old_full[s + i] != repl[i] {
                same = false
                break
            }
        }
        if same do return false
    }

    logical_y := line_index_line_at_offset(b, s)
    entry := History_Entry{
        kind = .Text,
        generation_before = b.buffer.generation,
        offset = s,
        logical_y = logical_y,
        deleted = make([dynamic]u8),
        added = make([dynamic]u8, repl_len),
        cursor_before = b.cursor.logical_pos,
        selection_before_has = b.selection_has,
        selection_before = b.selection,
        logical_lines_before = b.stats.logical_lines,
    }
    if e > s {
        gap_buffer_extract_raw(&b.buffer, s, e, &entry.deleted, 9223372036854775807)
    }
    if repl_len > 0 do copy(entry.added[:], repl)

    if !text_buffer_apply_replace(b, s, e, repl) {
        free_history_entry(&entry)
        return false
    }

    clear_history_stack(&b.redo_stack)
    append(&b.undo_stack, entry)
    note_highlight_damage(b, logical_y)
    text_buffer_recalc_after_content_changed(b)

    landing := clamp(landing_offset, 0, b.buffer.text_length)
    cur := cursor_move_to_offset_internal(b, Cursor{}, landing)
    if select_result {
        beg := cursor_move_to_offset_internal(b, Cursor{}, s)
        fin := cursor_move_to_offset_internal(b, beg, s + repl_len)
        b.cursor = fin
        b.active_edit_off = fin.offset
        text_buffer_set_selection(b, Text_Selection{beg = beg.logical_pos, end = fin.logical_pos})
    } else {
        b.cursor = cur
        b.active_edit_off = cur.offset
        text_buffer_set_selection_none(b)
    }
    text_buffer_make_cursor_visible(b)
    text_buffer_undo_barrier(b)
    return true
}

@(private)
line_start_of_offset :: proc(data: []u8, off: int) -> int {
    i := clamp(off, 0, len(data))
    for i > 0 && data[i - 1] != '\n' do i -= 1
    return i
}

@(private)
line_end_of_offset :: proc(data: []u8, off: int) -> int {
    i := clamp(off, 0, len(data))
    for i < len(data) {
        if data[i] == '\n' do return i + 1
        i += 1
    }
    return len(data)
}

@(private)
line_scope_range :: proc(b: ^Text_Buffer, flat: []u8, use_selection: bool) -> (start, end: int) {
    if use_selection && b.selection_has {
        beg, fin, has := text_buffer_selection_range(b)
        if has {
            s := line_start_of_offset(flat, beg.offset)
            e := clamp(fin.offset, s, len(flat))
            if e < len(flat) && (e == s || flat[e - 1] != '\n') {
                e = line_end_of_offset(flat, e)
            }
            return s, e
        }
    }
    return 0, len(flat)
}

@(private)
split_logical_lines :: proc(data: []u8) -> (lines: [dynamic][]u8, final_newline: bool) {
    lines = make([dynamic][]u8, context.temp_allocator)
    if len(data) == 0 do return lines, false
    final_newline = data[len(data) - 1] == '\n'
    start := 0
    for i in 0 ..< len(data) {
        if data[i] == '\n' {
            line := data[start:i]
            if len(line) > 0 && line[len(line) - 1] == '\r' do line = line[:len(line) - 1]
            append(&lines, line)
            start = i + 1
        }
    }
    if start < len(data) {
        line := data[start:]
        if len(line) > 0 && line[len(line) - 1] == '\r' do line = line[:len(line) - 1]
        append(&lines, line)
    }
    return lines, final_newline
}

@(private)
join_lines :: proc(out: ^[dynamic]u8, lines: [][]u8, final_newline: bool, nf: []u8) {
    for line, i in lines {
        if i > 0 do append(out, ..nf)
        append(out, ..line)
    }
    if final_newline && len(lines) > 0 do append(out, ..nf)
}

@(private)
lines_transform_join :: proc(b: ^Text_Buffer, flat: []u8, start, end: int, lines: [][]u8, final_newline: bool) -> [dynamic]u8 {
    out := make([dynamic]u8, context.temp_allocator)
    join_lines(&out, lines, final_newline, newline_format_str(b.newline_format))
    return out
}

// ---------- 行排序、去重、删空行 ----------

Line_Sort_Order :: enum u8 { Ascending, Descending }

@(private)
lines_less_asc :: proc(a, b: []u8) -> bool {
    return strings.compare(string(a), string(b)) < 0
}

@(private)
lines_less_desc :: proc(a, b: []u8) -> bool {
    return strings.compare(string(a), string(b)) > 0
}

text_buffer_sort_lines :: proc(b: ^Text_Buffer, order: Line_Sort_Order, use_selection := true) -> bool {
    flat := text_buffer_flatten(b, context.temp_allocator)
    start, end := line_scope_range(b, flat, use_selection)
    data := flat[start:end]
    lines, final_nl := split_logical_lines(data)
    if len(lines) < 2 do return false
    if order == .Ascending {
        slice.sort_by(lines[:], lines_less_asc)
    } else {
        slice.sort_by(lines[:], lines_less_desc)
    }
    out := lines_transform_join(b, flat, start, end, lines[:], final_nl)
    landing := line_start_of_offset(flat, start)
    return batch_replace_range(b, flat, start, end, out[:], false, landing)
}

text_buffer_delete_duplicate_lines :: proc(b: ^Text_Buffer, use_selection := true) -> bool {
    flat := text_buffer_flatten(b, context.temp_allocator)
    start, end := line_scope_range(b, flat, use_selection)
    lines, final_nl := split_logical_lines(flat[start:end])
    if len(lines) < 2 do return false
    kept := make([dynamic][]u8, 0, len(lines), context.temp_allocator)
    seen := make(map[string]bool, len(lines))
    defer delete(seen)
    for line in lines {
        key := string(line)
        if seen[key] do continue
        seen[key] = true
        append(&kept, line)
    }
    if len(kept) == len(lines) do return false
    out := lines_transform_join(b, flat, start, end, kept[:], final_nl)
    landing := line_start_of_offset(flat, start)
    return batch_replace_range(b, flat, start, end, out[:], false, landing)
}

text_buffer_delete_blank_lines :: proc(b: ^Text_Buffer, use_selection := true) -> bool {
    flat := text_buffer_flatten(b, context.temp_allocator)
    start, end := line_scope_range(b, flat, use_selection)
    lines, final_nl := split_logical_lines(flat[start:end])
    kept := make([dynamic][]u8, 0, len(lines), context.temp_allocator)
    changed := false
    for line in lines {
        blank := true
        for c in line {
            if c != ' ' && c != '\t' && c != '\r' {
                blank = false
                break
            }
        }
        if blank {
            changed = true
        } else {
            append(&kept, line)
        }
    }
    if !changed do return false
    out := lines_transform_join(b, flat, start, end, kept[:], final_nl && len(kept) > 0)
    landing := line_start_of_offset(flat, start)
    return batch_replace_range(b, flat, start, end, out[:], false, landing)
}

// ---------- 大小写 ----------

@(private)
ascii_is_letter :: proc(r: rune) -> bool {
    return (r >= 'a' && r <= 'z') || (r >= 'A' && r <= 'Z')
}

@(private)
ascii_is_upper :: proc(r: rune) -> bool {
    return r >= 'A' && r <= 'Z'
}

@(private)
ascii_is_lower :: proc(r: rune) -> bool {
    return r >= 'a' && r <= 'z'
}

@(private)
ascii_is_digit :: proc(r: rune) -> bool {
    return r >= '0' && r <= '9'
}

@(private)
transform_case_bytes :: proc(src: []u8, kind: Case_Kind, out: ^[dynamic]u8) {
    boundary := true
    prev_lower := false
    it := Utf8_Chars{source = src, offset = 0}
    for {
        r, ok := utf8_chars_next(&it)
        if !ok do break
        mapped := r
        switch kind {
        case .Upper:
            mapped = unicode.to_upper(r)
        case .Lower:
            mapped = unicode.to_lower(r)
        case .Title:
            if ascii_is_letter(r) {
                if boundary || (prev_lower && ascii_is_upper(r)) {
                    mapped = ascii_is_lower(r) ? r - 32 : r
                } else {
                    mapped = ascii_is_upper(r) ? r + 32 : r
                }
            } else {
                mapped = r
            }
        }
        buf, n := utf8.encode_rune(mapped)
        append(out, ..buf[:n])
        if kind == .Title {
            if ascii_is_letter(r) || ascii_is_digit(r) {
                prev_lower = ascii_is_lower(r) || ascii_is_digit(r)
                boundary = false
            } else {
                prev_lower = false
                boundary = true
            }
        }
    }
}

text_buffer_transform_case :: proc(b: ^Text_Buffer, kind: Case_Kind) -> bool {
    flat := text_buffer_flatten(b, context.temp_allocator)
    start, end := 0, len(flat)
    had_selection := false
    if b.selection_has {
        beg, fin, has := text_buffer_selection_range(b)
        if has {
            start, end = beg.offset, fin.offset
            had_selection = true
        }
    }
    out := make([dynamic]u8, 0, end - start, context.temp_allocator)
    transform_case_bytes(flat[start:end], kind, &out)
    if had_selection {
        return batch_replace_range(b, flat, start, end, out[:], true, start + len(out))
    }
    return batch_replace_range(b, flat, start, end, out[:], false, line_start_of_offset(flat, 0))
}

// ---------- 缩进转换 ----------

@(private)
line_indent_columns :: proc(line: []u8, tab_size: int) -> (prefix_bytes, columns: int) {
    col := 0
    i := 0
    for i < len(line) {
        if line[i] == ' ' {
            col += 1
        } else if line[i] == '\t' {
            step := tab_size - (col % tab_size)
            if step <= 0 do step = tab_size
            col += step
        } else {
            break
        }
        i += 1
    }
    return i, col
}

text_buffer_convert_indent :: proc(b: ^Text_Buffer, to_tabs: bool, use_selection := true) -> bool {
    flat := text_buffer_flatten(b, context.temp_allocator)
    start, end := line_scope_range(b, flat, use_selection)
    lines, final_nl := split_logical_lines(flat[start:end])
    if len(lines) == 0 do return false
    tab_size := int(b.tab_size)
    if tab_size < 1 do tab_size = 1

    out := make([dynamic]u8, 0, end - start, context.temp_allocator)
    for line, idx in lines {
        if idx > 0 do append(&out, ..newline_format_str(b.newline_format))
        prefix, cols := line_indent_columns(line, tab_size)
        if to_tabs {
            tabs := cols / tab_size
            spaces := cols % tab_size
            for _ in 0 ..< tabs do append(&out, '\t')
            for _ in 0 ..< spaces do append(&out, ' ')
        } else {
            for _ in 0 ..< cols do append(&out, ' ')
        }
        append(&out, ..line[prefix:])
    }
    if final_nl && len(lines) > 0 do append(&out, ..newline_format_str(b.newline_format))
    landing := line_start_of_offset(flat, start)
    return batch_replace_range(b, flat, start, end, out[:], false, landing)
}

// ---------- 尾随空白与格式化 ----------

text_buffer_trim_trailing_whitespace :: proc(b: ^Text_Buffer, selection_only := false, use_selection := true) -> bool {
    flat := text_buffer_flatten(b, context.temp_allocator)
    if selection_only && !b.selection_has do return false
    start, end := line_scope_range(b, flat, use_selection || selection_only)
    lines, final_nl := split_logical_lines(flat[start:end])
    out := make([dynamic]u8, 0, end - start, context.temp_allocator)
    changed := false
    for line, idx in lines {
        if idx > 0 do append(&out, ..newline_format_str(b.newline_format))
        cut := len(line)
        for cut > 0 && (line[cut - 1] == ' ' || line[cut - 1] == '\t') do cut -= 1
        if cut != len(line) do changed = true
        append(&out, ..line[:cut])
    }
    if final_nl && len(lines) > 0 do append(&out, ..newline_format_str(b.newline_format))
    if !changed do return false
    landing := line_start_of_offset(flat, start)
    return batch_replace_range(b, flat, start, end, out[:], false, landing)
}

text_buffer_format_whitespace :: proc(b: ^Text_Buffer, selection_only := false) -> bool {
    if selection_only {
        if !b.selection_has do return false
        return text_buffer_trim_trailing_whitespace(b, true, true)
    }
    return text_buffer_trim_trailing_whitespace(b, false, false)
}

// ---------- JSON / JSONC 空白重排 ----------

Json_Token_Kind :: enum u8 {
    LBrace,
    RBrace,
    LBracket,
    RBracket,
    Colon,
    Comma,
    String,
    Literal,
    Line_Comment,
    Block_Comment,
}

@(private)
Json_Token :: struct {
    kind: Json_Token_Kind,
    text: []u8,
}

@(private)
json_tokenize :: proc(src: []u8) -> (tokens: [dynamic]Json_Token, ok: bool) {
    tokens = make([dynamic]Json_Token, context.temp_allocator)
    i := 0
    for i < len(src) {
        c := src[i]
        if c == ' ' || c == '\t' || c == '\r' || c == '\n' {
            i += 1
            continue
        }
        switch c {
        case '{':
            append(&tokens, Json_Token{kind = .LBrace, text = src[i:i + 1]})
            i += 1
        case '}':
            append(&tokens, Json_Token{kind = .RBrace, text = src[i:i + 1]})
            i += 1
        case '[':
            append(&tokens, Json_Token{kind = .LBracket, text = src[i:i + 1]})
            i += 1
        case ']':
            append(&tokens, Json_Token{kind = .RBracket, text = src[i:i + 1]})
            i += 1
        case ':':
            append(&tokens, Json_Token{kind = .Colon, text = src[i:i + 1]})
            i += 1
        case ',':
            append(&tokens, Json_Token{kind = .Comma, text = src[i:i + 1]})
            i += 1
        case '"':
            start := i
            i += 1
            closed := false
            for i < len(src) {
                if src[i] == '\\' {
                    i += 2
                    continue
                }
                if src[i] == '"' {
                    i += 1
                    closed = true
                    break
                }
                i += 1
            }
            if !closed do return tokens, false
            append(&tokens, Json_Token{kind = .String, text = src[start:min(i, len(src))]})
        case '/':
            if i + 1 < len(src) && src[i + 1] == '/' {
                start := i
                i += 2
                for i < len(src) && src[i] != '\n' do i += 1
                append(&tokens, Json_Token{kind = .Line_Comment, text = src[start:i]})
            } else if i + 1 < len(src) && src[i + 1] == '*' {
                start := i
                i += 2
                closed := false
                for i + 1 < len(src) {
                    if src[i] == '*' && src[i + 1] == '/' {
                        i += 2
                        closed = true
                        break
                    }
                    i += 1
                }
                if !closed do return tokens, false
                append(&tokens, Json_Token{kind = .Block_Comment, text = src[start:i]})
            } else {
                return tokens, false
            }
        case:
            start := i
            for i < len(src) {
                cc := src[i]
                if cc == ' ' || cc == '\t' || cc == '\r' || cc == '\n' do break
                if cc == '{' || cc == '}' || cc == '[' || cc == ']' || cc == ':' || cc == ',' || cc == '"' do break
                if cc == '/' && i + 1 < len(src) && (src[i + 1] == '/' || src[i + 1] == '*') do break
                i += 1
            }
            if i == start do return tokens, false
            append(&tokens, Json_Token{kind = .Literal, text = src[start:i]})
        }
    }
    return tokens, true
}

@(private)
json_validate_tokens :: proc(tokens: []Json_Token) -> bool {
    if len(tokens) == 0 do return false
    stack := make([dynamic]u8, context.temp_allocator)
    value_count := 0
    for tok in tokens {
        switch tok.kind {
        case .LBrace:
            append(&stack, '}')
            value_count += 1
        case .LBracket:
            append(&stack, ']')
            value_count += 1
        case .RBrace:
            if len(stack) == 0 || stack[len(stack) - 1] != '}' do return false
            _ = pop(&stack)
        case .RBracket:
            if len(stack) == 0 || stack[len(stack) - 1] != ']' do return false
            _ = pop(&stack)
        case .String, .Literal:
            value_count += 1
        case .Colon, .Comma, .Line_Comment, .Block_Comment:
        }
    }
    return len(stack) == 0 && value_count > 0
}

@(private)
json_indent :: proc(out: ^[dynamic]u8, depth, tab_size: int) {
    for _ in 0 ..< depth * tab_size do append(out, ' ')
}

@(private)
json_format_pretty :: proc(tokens: []Json_Token, tab_size: int, nf: []u8) -> [dynamic]u8 {
    out := make([dynamic]u8, 0, len(tokens) * 8, context.temp_allocator)
    depth := 0
    at_line_start := false

    for tok, idx in tokens {
        next_kind: Json_Token_Kind
        has_next := idx + 1 < len(tokens)
        if has_next do next_kind = tokens[idx + 1].kind

        switch tok.kind {
        case .LBrace, .LBracket:
            if at_line_start {
                json_indent(&out, depth, tab_size)
                at_line_start = false
            }
            append(&out, ..tok.text)
            depth += 1
            close_kind: Json_Token_Kind = tok.kind == .LBrace ? .RBrace : .RBracket
            if has_next && next_kind != close_kind {
                append(&out, ..nf)
                at_line_start = true
            }
        case .RBrace, .RBracket:
            prev_kind: Json_Token_Kind
            has_prev := idx > 0
            if has_prev do prev_kind = tokens[idx - 1].kind
            open_kind: Json_Token_Kind = tok.kind == .RBrace ? .LBrace : .LBracket
            depth -= 1
            if depth < 0 do depth = 0
            empty_container := has_prev && prev_kind == open_kind
            if !empty_container && !at_line_start {
                append(&out, ..nf)
                at_line_start = true
            }
            if at_line_start {
                json_indent(&out, depth, tab_size)
                at_line_start = false
            }
            append(&out, ..tok.text)
        case .Comma:
            if at_line_start {
                json_indent(&out, depth, tab_size)
                at_line_start = false
            }
            append(&out, ',')
            if has_next {
                append(&out, ..nf)
                at_line_start = true
            }
        case .Colon:
            append(&out, ':')
            append(&out, ' ')
        case .Line_Comment:
            if !at_line_start {
                append(&out, ' ')
            } else {
                json_indent(&out, depth, tab_size)
                at_line_start = false
            }
            append(&out, ..tok.text)
            append(&out, ..nf)
            at_line_start = true
        case .Block_Comment:
            if !at_line_start {
                append(&out, ' ')
            } else {
                json_indent(&out, depth, tab_size)
                at_line_start = false
            }
            append(&out, ..tok.text)
        case .String, .Literal:
            if at_line_start {
                json_indent(&out, depth, tab_size)
                at_line_start = false
            }
            if idx > 0 && tokens[idx - 1].kind == .Block_Comment {
                append(&out, ' ')
            }
            append(&out, ..tok.text)
        }
    }
    return out
}

@(private)
json_format_minify :: proc(tokens: []Json_Token, nf: []u8) -> [dynamic]u8 {
    out := make([dynamic]u8, 0, len(tokens) * 4, context.temp_allocator)
    for tok, idx in tokens {
        switch tok.kind {
        case .Line_Comment:
            append(&out, ..tok.text)
            append(&out, ..nf)
        case .Block_Comment:
            append(&out, ..tok.text)
            if idx + 1 < len(tokens) {
                nk := tokens[idx + 1].kind
                if nk == .String || nk == .Literal do append(&out, ' ')
            }
        case .Colon, .Comma, .LBrace, .RBrace, .LBracket, .RBracket, .String, .Literal:
            append(&out, ..tok.text)
        }
    }
    return out
}

text_buffer_json_format :: proc(b: ^Text_Buffer, minify: bool) -> bool {
    flat := text_buffer_flatten(b, context.temp_allocator)
    start, end := 0, len(flat)
    if b.selection_has {
        beg, fin, has := text_buffer_selection_range(b)
        if has {
            start, end = beg.offset, fin.offset
        }
    }
    src := flat[start:end]
    tokens, tok_ok := json_tokenize(src)
    if !tok_ok || !json_validate_tokens(tokens[:]) do return false
    tab_size := int(b.tab_size)
    if tab_size < 1 do tab_size = 1
    out: [dynamic]u8
    if minify {
        out = json_format_minify(tokens[:], newline_format_str(b.newline_format))
    } else {
        out = json_format_pretty(tokens[:], tab_size, newline_format_str(b.newline_format))
        if len(src) > 0 && src[len(src) - 1] == '\n' && (len(out) == 0 || out[len(out) - 1] != '\n') {
            append(&out, ..newline_format_str(b.newline_format))
        }
    }
    landing := line_start_of_offset(flat, start)
    return batch_replace_range(b, flat, start, end, out[:], false, landing)
}
