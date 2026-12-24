package edit_core

import "core:bytes"

text_buffer_flatten :: proc(b: ^Text_Buffer, allocator := context.allocator) -> []u8 {
    out := make([]u8, b.buffer.text_length, allocator)
    dst := 0
    off := 0
    for {
        chunk := text_buffer_read_forward(b, off)
        if len(chunk) == 0 do break
        n := min(len(chunk), len(out) - dst)
        if n > 0 do copy(out[dst:dst + n], chunk[:n])
        dst += n
        off += len(chunk)
    }
    return out
}

find_construct_search :: proc(b: ^Text_Buffer, pattern: string, options: Search_Options) -> (Search_Active, bool) {
    s := Search_Active{}
    if len(pattern) == 0 do return s, false
    compiled, ok := regex_compile_pattern(pattern, options)
    if !ok do return s, false
    s.valid = true
    s.pattern = bytes.clone(transmute([]u8)pattern)
    s.options = options
    s.regex = new(Compiled_Regex)
    s.regex^ = compiled
    s.buffer_generation = b.buffer.generation
    s.selection_generation = 0
    s.next_search_offset = 0
    s.no_matches = false
    s.last_start = -1
    s.last_end = -1
    s.last_caps = make([dynamic]int)
    return s, true
}

search_next_match :: proc(b: ^Text_Buffer, regex: ^Compiled_Regex, start_offset: int) -> (Regex_Match, bool) {
    text := text_buffer_flatten(b, context.allocator)
    defer delete(text)
    return regex_search_bytes(regex, text, start_offset)
}

search_store_match :: proc(s: ^Search_Active, m: ^Regex_Match) {
    if s.last_caps != nil do delete(s.last_caps)
    s.last_caps = m.caps
    s.last_start = m.start
    s.last_end = m.end
    m.caps = nil
}

find_advance_past_zero_width :: proc(b: ^Text_Buffer, offset: int) -> (int, bool) {
    cursor := cursor_move_to_offset_internal(b, b.cursor, offset)
    next := cursor_move_delta_internal(b, cursor, .Grapheme, 1)
    if next.offset > offset do return next.offset, true
    return 0, false
}

find_select_next :: proc(b: ^Text_Buffer, search: ^Search_Active, offset: int, wrap: bool) -> (int, int, bool, bool) {
    if search.buffer_generation != b.buffer.generation {
        search.buffer_generation = b.buffer.generation
        search.no_matches = false
        search.next_search_offset = offset
    } else if search.next_search_offset != offset {
        search.next_search_offset = offset
    }

    hit, has := search_next_match(b, search.regex, offset)

    if wrap && !has && search.next_search_offset != 0 {
        search.next_search_offset = 0
        hit, has = search_next_match(b, search.regex, 0)
    }

    if has {
        search.next_search_offset = hit.end
        start := hit.start
        end := hit.end
        search_store_match(search, &hit)

        beg := cursor_move_to_offset_internal(b, b.cursor, start)
        fin := cursor_move_to_offset_internal(b, beg, end)
        b.cursor = fin
        text_buffer_undo_barrier(b)
        text_buffer_set_selection_none(b)
        text_buffer_make_cursor_visible(b)
        new_gen := text_buffer_set_selection(b, Text_Selection{beg = beg.logical_pos, end = fin.logical_pos})
        search.selection_generation = new_gen
        return start, end, true, true
    }

    search.no_matches = true
    gen := text_buffer_set_selection_none(b)
    search.selection_generation = gen
    return 0, 0, false, true
}

text_buffer_find_and_select :: proc(b: ^Text_Buffer, pattern: string, options: Search_Options) -> bool {
    if b.search.valid {
        if !bytes.equal(b.search.pattern, transmute([]u8)pattern) || b.search.options != options {
            destroy_search_active(&b.search)
        }
        if len(pattern) == 0 && b.selection_has {
            text_buffer_cursor_move_to_logical(b, b.selection.beg)
        }
    }
    if len(pattern) == 0 do return true

    if !b.search.valid {
        s, ok := find_construct_search(b, pattern, options)
        if !ok do return false
        b.search = s
    }

    if b.search.no_matches && b.search.buffer_generation == b.buffer.generation do return true

    next_offset: int
    if b.selection_generation == b.search.selection_generation {
        next_offset = b.search.next_search_offset
    } else if b.selection_has {
        minp, _ := point_minmax(b.selection.beg, b.selection.end)
        c := cursor_move_to_logical_internal(b, b.cursor, minp)
        next_offset = c.offset
    } else {
        next_offset = b.cursor.offset
    }

    _, _, _, ok := find_select_next(b, &b.search, next_offset, true)
    return ok
}

fill_replacement :: proc(b: ^Text_Buffer, search: ^Search_Active, replacement: []u8, parts: []Replacement_Part) -> [dynamic]u8 {
    out := make([dynamic]u8)
    if !search.options.use_regex {
        append(&out, ..replacement)
        return out
    }
    for p in parts {
        if p.kind == .Text {
            append(&out, ..p.text[:])
        } else {
            g := p.group
            si := g * 2
            ei := si + 1
            if si >= 0 && ei < len(search.last_caps) {
                s := search.last_caps[si]
                e := search.last_caps[ei]
                if s >= 0 && e >= 0 && e >= s {
                    gap_buffer_extract_raw(&b.buffer, s, e, &out, 9223372036854775807)
                }
            }
        }
    }
    return out
}

text_buffer_find_and_replace :: proc(b: ^Text_Buffer, pattern: string, options: Search_Options, replacement: []u8) -> bool {
    if b.search.valid && !b.search.no_matches && b.search.selection_generation == b.selection_generation {
        zero_width := !b.selection_has
        parts: [dynamic]Replacement_Part
        if b.search.options.use_regex {
            parts = parse_replacement(replacement, b.search.regex.group_count)
        } else {
            parts = make([dynamic]Replacement_Part)
        }
        repl := fill_replacement(b, &b.search, replacement, parts[:])
        text_buffer_undo_barrier(b)
        text_buffer_write_raw(b, repl[:])
        text_buffer_undo_barrier(b)
        delete(repl)
        replacement_parts_destroy(&parts)

        if zero_width {
            adv, ok := find_advance_past_zero_width(b, b.active_edit_off)
            b.search.next_search_offset = ok ? adv : 0
        }
    }
    return text_buffer_find_and_select(b, pattern, options)
}

text_buffer_find_and_replace_all :: proc(b: ^Text_Buffer, pattern: string, options: Search_Options, replacement: []u8) -> bool {
    search, ok := find_construct_search(b, pattern, options)
    if !ok do return false
    defer destroy_search_active(&search)

    parts: [dynamic]Replacement_Part
    if options.use_regex {
        parts = parse_replacement(replacement, search.regex.group_count)
    } else {
        parts = make([dynamic]Replacement_Part)
    }
    defer replacement_parts_destroy(&parts)

    offset := 0
    edit_begin_grouping(b)
    result_ok := true
    for {
        start, end, has, ok2 := find_select_next(b, &search, offset, false)
        if !ok2 {
            result_ok = false
            break
        }
        if !has do break
        repl := fill_replacement(b, &search, replacement, parts[:])
        text_buffer_undo_barrier(b)
        text_buffer_write_raw(b, repl[:])
        text_buffer_undo_barrier(b)
        delete(repl)
        offset = b.active_edit_off
        if start == end {
            adv, ok3 := find_advance_past_zero_width(b, offset)
            if !ok3 do break
            offset = adv
        }
    }
    edit_end_grouping(b)
    return result_ok
}
