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

LITERAL_WIN_STEP :: 1024 * 1024
LITERAL_WIN_CTX :: 64

search_literal_gap_buffer :: proc(b: ^Text_Buffer, search: ^Search_Active, regex: ^Compiled_Regex, start_offset: int) -> (Regex_Match, bool) {
    text_len := b.buffer.text_length
    pat_len := len(regex.literal_text)
    if pat_len == 0 || text_len == 0 do return Regex_Match{}, false

    overlap := max(pat_len + 64, 128)
    win_cap := LITERAL_WIN_STEP + overlap + LITERAL_WIN_CTX + 16
    if search.win_buf == nil || len(search.win_buf) < win_cap {
        if search.win_buf != nil do delete(search.win_buf)
        search.win_buf = make([]u8, win_cap, context.allocator)
    }

    s := max(start_offset, 0)
    for s <= text_len - pat_len {
        win_base := max(0, s - LITERAL_WIN_CTX)
        target_hi := min(text_len, s + LITERAL_WIN_STEP)
        win_end := min(text_len, target_hi + overlap)
        win_len := win_end - win_base

        w: []u8
        c0 := text_buffer_read_forward(b, win_base)
        if len(c0) >= win_len {
            w = c0[:win_len]
        } else {
            w = search.win_buf[:win_len]
            dst := 0
            cur := win_base
            for cur < win_end {
                cc := text_buffer_read_forward(b, cur)
                if len(cc) == 0 do break
                nn := min(len(cc), win_end - cur)
                copy(w[dst:dst + nn], cc[:nn])
                dst += nn
                cur += nn
            }
            if dst < win_len do return Regex_Match{}, false
        }

        rel_start := max(s - win_base, 0)
        w_str := string(w)
        for rel_start + pat_len <= len(w) {
            m, ok := regex_search_literal(regex, w_str, rel_start)
            if !ok do break
            m_start_abs := win_base + m.start
            m_end_abs := win_base + m.end
            if m_start_abs >= s && m_start_abs < target_hi {
                m.start = m_start_abs
                m.end = m_end_abs
                if m.caps != nil && len(m.caps) >= 2 {
                    m.caps[0] = m_start_abs
                    m.caps[1] = m_end_abs
                }
                return m, true
            }
            next_rel := m.start + 1
            regex_match_destroy(&m)
            if m_start_abs >= target_hi do break
            rel_start = next_rel
        }

        if target_hi >= text_len do break
        s = target_hi
    }
    return Regex_Match{}, false
}

search_next_match :: proc(b: ^Text_Buffer, search: ^Search_Active, start_offset: int) -> (Regex_Match, bool) {
    regex := search.regex
    if regex.literal {
        return search_literal_gap_buffer(b, search, regex, start_offset)
    }
    if search.cache_text == nil || search.cache_gen != b.buffer.generation {
        if search.cache_text != nil do delete(search.cache_text)
        search.cache_text = text_buffer_flatten(b, context.allocator)
        search.cache_gen = b.buffer.generation
    }
    return regex_search_bytes(regex, search.cache_text, start_offset)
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

    hit, has := search_next_match(b, search, offset)

    if wrap && !has && search.next_search_offset != 0 {
        search.next_search_offset = 0
        hit, has = search_next_match(b, search, 0)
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

fill_replacement :: proc(b: ^Text_Buffer, caps: []int, replacement: []u8, parts: []Replacement_Part, use_regex: bool) -> [dynamic]u8 {
    out := make([dynamic]u8)
    if !use_regex {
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
            if si >= 0 && ei < len(caps) {
                s := caps[si]
                e := caps[ei]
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
        repl := fill_replacement(b, b.search.last_caps[:], replacement, parts[:], b.search.options.use_regex)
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

REPLACE_ALL_BATCH_SPAN :: 32 * 1024
REPLACE_ALL_BATCH_ITEMS :: 512

Replace_All_Item :: struct {
    start: int,
    end: int,
    repl_off: int,
    repl_len: int,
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

    items := make([dynamic]Replace_All_Item, context.allocator)
    defer delete(items)
    repl_arena := make([dynamic]u8, context.allocator)
    defer delete(repl_arena)

    offset := 0
    for {
        m, has := search_next_match(b, &search, offset)
        if !has do break
        start := m.start
        end := m.end
        repl := fill_replacement(b, m.caps[:], replacement, parts[:], options.use_regex)
        repl_off := len(repl_arena)
        append(&repl_arena, ..repl[:])
        delete(repl)
        regex_match_destroy(&m)
        append(&items, Replace_All_Item{start = start, end = end, repl_off = repl_off, repl_len = len(repl_arena) - repl_off})

        next_offset := end
        if start == end {
            adv, ok3 := find_advance_past_zero_width(b, end)
            if !ok3 do break
            next_offset = adv
        }
        if next_offset <= offset do break
        offset = next_offset
    }

    if len(items) == 0 {
        text_buffer_set_selection_none(b)
        return true
    }

    Replace_All_Plan :: struct {
        orig_start, orig_end: int,
        out_start, out_end: int,
        logical_y: Coord,
    }

    plans := make([dynamic]Replace_All_Plan, context.allocator)
    defer delete(plans)

    out_cap := b.buffer.text_length
    for it in items {
        out_cap += it.repl_len - (it.end - it.start)
    }
    if out_cap < 0 do out_cap = 0
    out := make([dynamic]u8, 0, out_cap, context.allocator)
    defer delete(out)

    prev_orig := 0
    i := 0
    for i < len(items) {
        b_first := i
        o_start := items[i].start
        o_end := items[i].end
        j := i + 1
        for j < len(items) {
            next_end := items[j].end
            if next_end - o_start > REPLACE_ALL_BATCH_SPAN do break
            if j - b_first >= REPLACE_ALL_BATCH_ITEMS do break
            o_end = next_end
            j += 1
        }

        if o_start > prev_orig {
            gap_buffer_extract_raw(&b.buffer, prev_orig, o_start, &out, 9223372036854775807)
        }
        out_start := len(out)
        prev_it_end := o_start
        for k in b_first ..< j {
            it := items[k]
            if it.start > prev_it_end {
                gap_buffer_extract_raw(&b.buffer, prev_it_end, it.start, &out, 9223372036854775807)
            }
            append(&out, ..repl_arena[it.repl_off:it.repl_off + it.repl_len])
            prev_it_end = it.end
        }
        append(&plans, Replace_All_Plan{
            orig_start = o_start,
            orig_end = o_end,
            out_start = out_start,
            out_end = len(out),
            logical_y = line_index_line_at_offset(b, o_start),
        })

        prev_orig = o_end
        i = j
    }
    old_len := b.buffer.text_length
    if prev_orig < old_len {
        gap_buffer_extract_raw(&b.buffer, prev_orig, old_len, &out, 9223372036854775807)
    }

    final_cursor_off := plans[len(plans) - 1].out_end
    if b.insert_final_newline && final_cursor_off > 0 && final_cursor_off == len(out) {
        line_s := 0
        if idx := bytes.last_index_byte(out[:final_cursor_off], '\n'); idx >= 0 do line_s = idx + 1
        sd := Slice_Doc{data = out[:]}
        cfg := measurement_config_new(doc_from_slice(&sd))
        cfg = measurement_with_tab_size(cfg, b.tab_size)
        cfg = measurement_with_cursor(cfg, Cursor{offset = line_s})
        endc := measurement_goto_offset(&cfg, final_cursor_off)
        if endc.logical_pos.x > 0 {
            nf_bytes := newline_format_str(b.newline_format)
            append(&out, ..nf_bytes)
            plans[len(plans) - 1].out_end += len(nf_bytes)
        }
    }

    G0 := b.buffer.generation
    before_cur_pos := b.cursor.logical_pos
    before_sel_has := b.selection_has
    before_sel := b.selection

    entries := make([dynamic]History_Entry, 0, len(plans), context.allocator)
    defer {
        for &e in entries do free_history_entry(&e)
        delete(entries)
    }
    for plan in plans {
        e := History_Entry{
            kind = .Text,
            generation_before = G0,
            offset = plan.out_start,
            logical_y = plan.logical_y,
            deleted = make([dynamic]u8),
            added = make([dynamic]u8, plan.out_end - plan.out_start),
            cursor_before = before_cur_pos,
            selection_before_has = before_sel_has,
            selection_before = before_sel,
            logical_lines_before = b.stats.logical_lines,
        }
        copy(e.added[:], out[plan.out_start:plan.out_end])
        gap_buffer_extract_raw(&b.buffer, plan.orig_start, plan.orig_end, &e.deleted, 9223372036854775807)
        append(&entries, e)
    }

    if !text_buffer_apply_replace(b, 0, old_len, out[:]) do return false
    clear_history_stack(&b.redo_stack)

    cur_positions := make([]Point, len(plans), context.temp_allocator)
    for plan, idx in plans {
        cur_positions[idx] = cursor_move_to_offset_internal(b, Cursor{}, plan.out_end).logical_pos
    }
    b.cursor = cursor_move_to_offset_internal(b, Cursor{}, final_cursor_off)
    b.active_edit_off = b.cursor.offset
    text_buffer_reflow(b)
    b.cursor = cursor_move_to_offset_internal(b, b.cursor, final_cursor_off)
    b.active_edit_off = b.cursor.offset
    cur_positions[len(cur_positions) - 1] = b.cursor.logical_pos

    for k in 0 ..< len(entries) {
        if k >= 1 {
            entries[k].cursor_before = cur_positions[k - 1]
            entries[k].selection_before_has = false
            entries[k].selection_before = Text_Selection{}
        }
    }

    append(&b.undo_stack, ..entries[:])
    for &e in entries {
        e.deleted = nil
        e.added = nil
    }

    text_buffer_set_selection_none(b)
    text_buffer_make_cursor_visible(b)
    text_buffer_undo_barrier(b)
    return true
}
