package edit_core

import "core:bytes"
import "core:math/bits"
import x86 "core:simd/x86"

Newline_Format :: enum u8 {
    Lf,
    CrLf,
}

newline_format_str :: proc(f: Newline_Format) -> []u8 {
    if f == .CrLf do return transmute([]u8)string("\r\n")
    return transmute([]u8)string("\n")
}

History_Type :: enum u8 {
    Other,
    Write,
    Delete,
}

Text_Buffer_Statistics :: struct {
    logical_lines: Coord,
    visual_lines: Coord,
}

Text_Selection :: struct {
    beg: Point,
    end: Point,
}

History_Entry_Kind :: enum u8 {
    Text,
    Newline_Format,
}

History_Entry :: struct {
    kind: History_Entry_Kind,
    generation_before: u32,
    // text entry
    offset: int,
    logical_y: Coord,
    deleted: [dynamic]u8,
    added: [dynamic]u8,
    cursor_before: Point,
    selection_before_has: bool,
    selection_before: Text_Selection,
    logical_lines_before: Coord,
    // newline format entry
    newline_format_before: Newline_Format,
    newline_norm_before_has: bool,
    newline_norm_before: Newline_Format,
}

Active_Edit_Group_Info :: struct {
    cursor_before: Point,
    selection_before_has: bool,
    selection_before: Text_Selection,
    logical_lines_before: Coord,
    generation_before: u32,
}

Active_Edit_Line_Info :: struct {
    safe_start: Cursor,
    height_before: Coord,
    end_offset: int,
}

Search_Active :: struct {
    valid: bool,
    pattern: []u8,
    options: Search_Options,
    regex: ^Compiled_Regex,
    buffer_generation: u32,
    selection_generation: u32,
    next_search_offset: int,
    no_matches: bool,
    last_start: int,
    last_end: int,
    last_caps: [dynamic]int,
    cache_text: []u8,
    cache_gen: u32,
    win_buf: []u8,
}

Text_Buffer :: struct {
    buffer: Gap_Buffer,
    line_index: Line_Index,
    undo_stack: [dynamic]History_Entry,
    redo_stack: [dynamic]History_Entry,
    last_history_type: History_Type,
    last_save_generation: u32,

    active_edit_group_has: bool,
    active_edit_group: Active_Edit_Group_Info,
    active_edit_line_info_has: bool,
    active_edit_line_info: Active_Edit_Line_Info,
    active_edit_depth: int,
    active_edit_off: int,

    stats: Text_Buffer_Statistics,
    cursor: Cursor,
    selection_has: bool,
    selection: Text_Selection,
    selection_generation: u32,
    search: Search_Active,

    width: Coord,
    margin_width: Coord,
    margin_enabled: bool,
    word_wrap_column: Coord,
    word_wrap_enabled: bool,
    tab_size: Coord,
    indent_with_tabs: bool,
    auto_indent: bool,
    trim_auto_whitespace: bool,
    auto_whitespace_start: int,
    auto_whitespace_end: int,
    auto_whitespace_generation: u32,
    line_highlight_enabled: bool,
    ruler: Coord,
    highlight_damage_y: Coord,
    highlight_damage_has: bool,
    encoding: string,
    newline_format: Newline_Format,
    newline_norm_has: bool,
    newline_normalization: Newline_Format,
    insert_final_newline: bool,
    overtype: bool,
    wants_cursor_visibility: bool,
}

text_buffer_new :: proc(small: bool) -> (Text_Buffer, bool) {
    gb, ok := gap_buffer_new(small)
    if !ok do return Text_Buffer{}, false
    b := Text_Buffer{
        buffer = gb,
        stats = Text_Buffer_Statistics{logical_lines = 1, visual_lines = 1},
        tab_size = 4,
        encoding = "UTF-8",
    }
    line_index_reset_empty(&b.line_index)
    when ODIN_OS == .Windows {
        b.newline_format = .CrLf
    } else {
        b.newline_format = .Lf
    }
    return b, true
}

free_history_entry :: proc(e: ^History_Entry) {
    if e.kind == .Text {
        if e.deleted != nil do delete(e.deleted)
        if e.added != nil do delete(e.added)
    }
}

clear_history_stack :: proc(stack: ^[dynamic]History_Entry) {
    for i in 0 ..< len(stack^) {
        free_history_entry(&stack^[i])
    }
    clear(stack)
}

destroy_search_active :: proc(s: ^Search_Active) {
    if !s.valid do return
    if s.pattern != nil do delete(s.pattern)
    if s.regex != nil {
        regex_destroy(s.regex)
        free(s.regex)
    }
    if s.last_caps != nil do delete(s.last_caps)
    if s.cache_text != nil do delete(s.cache_text)
    if s.win_buf != nil do delete(s.win_buf)
    s.cache_text = nil
    s.win_buf = nil
    s.valid = false
}

text_buffer_destroy :: proc(b: ^Text_Buffer) {
    clear_history_stack(&b.undo_stack)
    delete(b.undo_stack)
    clear_history_stack(&b.redo_stack)
    delete(b.redo_stack)
    destroy_search_active(&b.search)
    delete(b.line_index.blocks)
    b.line_index.blocks = nil
    gap_buffer_destroy(&b.buffer)
}

ilog10_coord :: proc(v: Coord) -> Coord {
    x := v
    if x < 1 do x = 1
    n: Coord = 0
    for x >= 10 {
        x /= 10
        n += 1
    }
    return n
}

text_buffer_length :: proc(b: ^Text_Buffer) -> int {
    return b.buffer.text_length
}

text_buffer_read_forward :: proc(b: ^Text_Buffer, off: int) -> []u8 {
    return gap_buffer_read_forward(&b.buffer, off)
}

text_buffer_read_backward :: proc(b: ^Text_Buffer, off: int) -> []u8 {
    return gap_buffer_read_backward(&b.buffer, off)
}

text_buffer_doc :: proc(b: ^Text_Buffer) -> Doc {
    return doc_from_gap_buffer(&b.buffer)
}

text_buffer_measurement_config :: proc(b: ^Text_Buffer) -> Measurement_Config {
    cfg := measurement_config_new(text_buffer_doc(b))
    cfg = measurement_with_tab_size(cfg, b.tab_size)
    cfg = measurement_with_word_wrap_column(cfg, b.word_wrap_column)
    return cfg
}

text_buffer_encoding :: proc(b: ^Text_Buffer) -> string {
    return b.encoding
}

text_buffer_set_encoding :: proc(b: ^Text_Buffer, enc: string) {
    if b.encoding != enc {
        b.encoding = enc
        text_buffer_mark_as_dirty(b)
    }
}

text_buffer_is_crlf :: proc(b: ^Text_Buffer) -> bool {
    return b.newline_format == .CrLf
}

text_buffer_set_crlf :: proc(b: ^Text_Buffer, crlf: bool) {
    b.newline_format = crlf ? .CrLf : .Lf
}

text_buffer_normalize_newlines :: proc(b: ^Text_Buffer, crlf: bool) {
    format: Newline_Format = .Lf
    if crlf do format = .CrLf
    if b.newline_norm_has && b.newline_normalization == format && b.newline_format == format {
        return
    }
    text_buffer_undo_barrier(b)
    clear_history_stack(&b.redo_stack)
    gen_before := b.active_edit_group_has ? b.active_edit_group.generation_before : b.buffer.generation
    entry := History_Entry{
        kind = .Newline_Format,
        generation_before = gen_before,
        newline_format_before = b.newline_format,
        newline_norm_before_has = b.newline_norm_has,
        newline_norm_before = b.newline_normalization,
    }
    append(&b.undo_stack, entry)
    b.newline_format = format
    b.newline_norm_has = true
    b.newline_normalization = format
    gap_buffer_bump_generation(&b.buffer)
}

text_buffer_set_insert_final_newline :: proc(b: ^Text_Buffer, enabled: bool) {
    b.insert_final_newline = enabled
}

text_buffer_is_overtype :: proc(b: ^Text_Buffer) -> bool {
    return b.overtype
}

text_buffer_set_overtype :: proc(b: ^Text_Buffer, overtype: bool) {
    b.overtype = overtype
}

text_buffer_cursor_offset :: proc(b: ^Text_Buffer) -> int {
    return b.cursor.offset
}

text_buffer_cursor_logical_pos :: proc(b: ^Text_Buffer) -> Point {
    return b.cursor.logical_pos
}

text_buffer_cursor_visual_pos :: proc(b: ^Text_Buffer) -> Point {
    return b.cursor.visual_pos
}

text_buffer_logical_line_count :: proc(b: ^Text_Buffer) -> Coord {
    return b.stats.logical_lines
}

text_buffer_visual_line_count :: proc(b: ^Text_Buffer) -> Coord {
    return b.stats.visual_lines
}

text_buffer_is_dirty :: proc(b: ^Text_Buffer) -> bool {
    return b.last_save_generation != b.buffer.generation
}

text_buffer_mark_as_dirty :: proc(b: ^Text_Buffer) {
    b.last_save_generation = 0xFFFFFFFF
}

text_buffer_mark_as_clean :: proc(b: ^Text_Buffer) {
    text_buffer_undo_barrier(b)
    b.last_save_generation = b.buffer.generation
}

text_buffer_generation :: proc(b: ^Text_Buffer) -> u32 {
    return b.buffer.generation
}

text_buffer_margin_width :: proc(b: ^Text_Buffer) -> Coord {
    return b.margin_width
}

text_buffer_set_margin_enabled :: proc(b: ^Text_Buffer, enabled: bool) -> bool {
    if b.margin_enabled == enabled do return false
    b.margin_enabled = enabled
    text_buffer_reflow(b)
    return true
}

text_buffer_text_width :: proc(b: ^Text_Buffer) -> Coord {
    return b.width - b.margin_width
}

text_buffer_make_cursor_visible :: proc(b: ^Text_Buffer) {
    b.wants_cursor_visibility = true
}

text_buffer_take_cursor_visibility_request :: proc(b: ^Text_Buffer) -> bool {
    v := b.wants_cursor_visibility
    b.wants_cursor_visibility = false
    return v
}

text_buffer_is_word_wrap_enabled :: proc(b: ^Text_Buffer) -> bool {
    return b.word_wrap_enabled
}

text_buffer_set_word_wrap :: proc(b: ^Text_Buffer, enabled: bool) {
    if b.word_wrap_enabled != enabled {
        b.word_wrap_enabled = enabled
        b.width = 0
        text_buffer_make_cursor_visible(b)
    }
}

text_buffer_set_width :: proc(b: ^Text_Buffer, width: Coord) -> bool {
    if width <= 0 || width == b.width do return false
    b.width = width
    text_buffer_reflow(b)
    return true
}

text_buffer_tab_size :: proc(b: ^Text_Buffer) -> Coord {
    return b.tab_size
}

text_buffer_set_tab_size :: proc(b: ^Text_Buffer, width: Coord) -> bool {
    w := clamp(width, 1, 8)
    if w == b.tab_size do return false
    b.tab_size = w
    text_buffer_reflow(b)
    return true
}

tab_size_eval :: proc(b: ^Text_Buffer, column: Coord) -> Coord {
    return b.tab_size - (column % b.tab_size)
}

tab_size_prev_column :: proc(b: ^Text_Buffer, column: Coord) -> Coord {
    c := column - 1
    if c < 0 do c = 0
    return c / b.tab_size * b.tab_size
}

text_buffer_indent_with_tabs :: proc(b: ^Text_Buffer) -> bool {
    return b.indent_with_tabs
}

text_buffer_set_indent_with_tabs :: proc(b: ^Text_Buffer, v: bool) {
    b.indent_with_tabs = v
}

text_buffer_set_auto_indent :: proc(b: ^Text_Buffer, v: bool) {
    b.auto_indent = v
}

text_buffer_set_trim_auto_whitespace :: proc(b: ^Text_Buffer, v: bool) {
    b.trim_auto_whitespace = v
}

text_buffer_set_line_highlight_enabled :: proc(b: ^Text_Buffer, v: bool) {
    b.line_highlight_enabled = v
}

text_buffer_set_ruler :: proc(b: ^Text_Buffer, column: Coord) {
    b.ruler = column
}

@(enable_target_feature="sse2")
lines_fwd_simple :: proc(haystack: []u8, offset: int, line, line_stop: Coord) -> (int, Coord) {
    it := offset
    if it > len(haystack) do it = len(haystack)
    l := line
    if l >= line_stop do return it, l
    needed := int(line_stop - l)
    splat := x86._mm_set1_epi8('\n')
    for it + 16 <= len(haystack) {
        v := x86._mm_loadu_si128(cast(^x86.__m128i)raw_data(haystack[it:]))
        eq := x86._mm_cmpeq_epi8(v, splat)
        mask := u32(x86._mm_movemask_epi8(eq))
        if mask != 0 {
            cnt := int(bits.count_ones(mask))
            if cnt < needed {
                needed -= cnt
                l += Coord(cnt)
                it += 16
                continue
            }
            for mask != 0 {
                bit := int(bits.count_trailing_zeros(mask))
                mask &= mask - 1
                needed -= 1
                l += 1
                if needed == 0 {
                    return it + bit + 1, l
                }
            }
        }
        it += 16
    }
    for it < len(haystack) {
        c := haystack[it]
        it += 1
        if c == '\n' {
            l += 1
            needed -= 1
            if needed == 0 do break
        }
    }
    return it, l
}

lines_bwd_simple :: proc(haystack: []u8, offset: int, line, line_stop: Coord) -> (int, Coord) {
    end := offset
    if end > len(haystack) do end = len(haystack)
    l := line
    for end > 0 {
        n := end - 1
        if haystack[n] == '\n' {
            if l <= line_stop do break
            l -= 1
        }
        end = n
    }
    return end, l
}

text_buffer_reflow :: proc(b: ^Text_Buffer) {
    text_buffer_reflow_internal(b, true)
}

text_buffer_recalc_after_content_changed :: proc(b: ^Text_Buffer) {
    text_buffer_reflow_internal(b, false)
}

text_buffer_reflow_internal :: proc(b: ^Text_Buffer, force: bool) {
    word_wrap_column_before := b.word_wrap_column
    b.margin_width = b.margin_enabled ? ilog10_coord(b.stats.logical_lines) + 4 : 0
    text_width := b.width - b.margin_width
    if b.word_wrap_enabled && text_width >= 2 {
        b.word_wrap_column = text_width
    } else {
        b.word_wrap_column = 0
    }

    if force || b.word_wrap_column != word_wrap_column_before {
        start: Cursor
        if b.word_wrap_column > 0 {
            start = Cursor{}
        } else {
            start = goto_line_start(b, b.cursor, b.cursor.logical_pos.y)
        }
        b.cursor = cursor_move_to_logical_internal(b, start, b.cursor.logical_pos)
        if b.word_wrap_column > 0 {
            end := cursor_move_to_logical_internal(b, b.cursor, POINT_MAX)
            b.stats.visual_lines = end.visual_pos.y + 1
        } else {
            b.stats.visual_lines = b.stats.logical_lines
        }
    }
}

goto_line_start :: proc(b: ^Text_Buffer, cursor: Cursor, y: Coord) -> Cursor {
    result := cursor
    total := b.line_index.total_lines
    if total < 1 do total = 1
    target_y := clamp(y, Coord(0), total - 1)

    off: int
    dy := target_y - cursor.logical_pos.y
    if dy >= -16 && dy <= 16 && cursor.logical_pos.y >= 0 && cursor.logical_pos.y < total {
        off = line_start_offset_near(b, cursor.offset)
        if dy > 0 {
            steps := dy
            for steps > 0 {
                next_off := next_line_offset_after(b, off)
                if next_off == off do break
                off = next_off
                steps -= 1
            }
            if steps != 0 do off = text_buffer_line_start_offset(b, target_y)
        } else if dy < 0 {
            steps := -dy
            for steps > 0 {
                prev_off := 0
                if off > 0 do prev_off = line_start_offset_near(b, off - 1)
                if prev_off == off do break
                off = prev_off
                steps -= 1
            }
            if steps != 0 do off = text_buffer_line_start_offset(b, target_y)
        }
    } else {
        off = text_buffer_line_start_offset(b, target_y)
    }

    result.offset = off
    result.logical_pos.y = target_y
    if result.offset == cursor.offset do return result

    result.logical_pos.x = 0
    result.visual_pos.x = 0
    result.visual_pos.y = result.logical_pos.y
    result.column = 0
    result.wrap_opp = false

    if b.word_wrap_column > 0 {
        upward := result.offset < cursor.offset
        top, bottom: Cursor
        if upward {
            top, bottom = result, cursor
        } else {
            top, bottom = cursor, result
        }
        cfg := text_buffer_measurement_config(b)
        cfg = measurement_with_cursor(cfg, top)
        bottom_remeasured := measurement_goto_logical(&cfg, bottom.logical_pos)

        if upward {
            a := bottom_remeasured.visual_pos.x
            bb := bottom.visual_pos.x
            bottom_remeasured.visual_pos.y = bottom_remeasured.visual_pos.y +
                Coord(a != 0 && bb == 0 ? 1 : 0) -
                Coord(a == 0 && bb != 0 ? 1 : 0)
        }

        delta := bottom_remeasured.visual_pos.y - top.visual_pos.y
        if upward do delta = -delta
        result.visual_pos.y = cursor.visual_pos.y + delta
    }

    return result
}

cursor_move_to_offset_internal :: proc(b: ^Text_Buffer, cursor_in: Cursor, offset: int) -> Cursor {
    cursor := cursor_in
    if offset == cursor.offset do return cursor

    if b.word_wrap_column <= 0 && !(offset > cursor.offset && offset - cursor.offset <= 1024) {
        target_off := clamp(offset, 0, text_buffer_length(b))
        line_y := line_index_line_at_offset(b, target_off)
        cursor = goto_line_start(b, cursor, line_y)
    } else if b.word_wrap_column > 0 {
        if offset > cursor.offset && offset - cursor.offset > 1024 {
            for {
                next := goto_line_start(b, cursor, cursor.logical_pos.y + 1)
                if next.offset > offset || next.offset <= cursor.offset do break
                cursor = next
            }
        }
        for offset < cursor.offset {
            cursor = goto_line_start(b, cursor, cursor.logical_pos.y - 1)
        }
    }

    cfg := text_buffer_measurement_config(b)
    cfg = measurement_with_cursor(cfg, cursor)
    return measurement_goto_offset(&cfg, offset)
}

cursor_move_to_logical_internal :: proc(b: ^Text_Buffer, cursor_in: Cursor, pos_in: Point) -> Cursor {
    cursor := cursor_in
    pos := Point{max(pos_in.x, 0), max(pos_in.y, 0)}
    if pos == cursor.logical_pos do return cursor

    if pos.y != cursor.logical_pos.y || pos.x < cursor.logical_pos.x {
        cursor = goto_line_start(b, cursor, pos.y)
    }

    cfg := text_buffer_measurement_config(b)
    cfg = measurement_with_cursor(cfg, cursor)
    return measurement_goto_logical(&cfg, pos)
}

cursor_move_to_visual_internal :: proc(b: ^Text_Buffer, cursor_in: Cursor, pos_in: Point) -> Cursor {
    cursor := cursor_in
    pos := Point{max(pos_in.x, 0), max(pos_in.y, 0)}
    if pos == cursor.visual_pos do return cursor

    if b.word_wrap_column <= 0 {
        if pos.y != cursor.visual_pos.y || pos.x < cursor.visual_pos.x {
            cursor = goto_line_start(b, cursor, pos.y)
        }
    } else {
        for pos.y < cursor.visual_pos.y {
            cursor = goto_line_start(b, cursor, cursor.logical_pos.y - 1)
        }
        if pos.y == cursor.visual_pos.y && pos.x < cursor.visual_pos.x {
            cursor = goto_line_start(b, cursor, cursor.logical_pos.y)
        }
    }

    cfg := text_buffer_measurement_config(b)
    cfg = measurement_with_cursor(cfg, cursor)
    return measurement_goto_visual(&cfg, pos)
}

signum_coord :: proc(v: Coord) -> Coord {
    if v > 0 do return 1
    if v < 0 do return -1
    return 0
}

cursor_move_delta_internal :: proc(b: ^Text_Buffer, cursor_in: Cursor, granularity: Cursor_Movement, delta_in: Coord) -> Cursor {
    cursor := cursor_in
    delta := delta_in
    if delta == 0 do return cursor
    sign := delta > 0 ? Coord(1) : Coord(-1)

    switch granularity {
    case .Grapheme:
        start_x: Coord = delta > 0 ? 0 : 9223372036854775807
        for {
            target_x := cursor.logical_pos.x + delta
            cursor = cursor_move_to_logical_internal(b, cursor, Point{target_x, cursor.logical_pos.y})
            delta = target_x - cursor.logical_pos.x
            if signum_coord(delta) != sign ||
               (delta < 0 && cursor.offset == 0) ||
               (delta > 0 && cursor.offset >= text_buffer_length(b)) {
                break
            }
            cursor = cursor_move_to_logical_internal(b, cursor, Point{start_x, cursor.logical_pos.y + sign})
            delta -= sign
            if signum_coord(delta) != sign || cursor.offset == 0 || cursor.offset >= text_buffer_length(b) {
                break
            }
        }
    case .Word:
        doc := text_buffer_doc(b)
        offset := b.cursor.offset
        for delta != 0 {
            if delta < 0 {
                offset = word_backward(doc, offset)
            } else {
                offset = word_forward(doc, offset)
            }
            delta -= sign
        }
        cursor = cursor_move_to_offset_internal(b, cursor, offset)
    }
    return cursor
}

text_buffer_cursor_move_to_offset :: proc(b: ^Text_Buffer, offset: int) {
    b.cursor = cursor_move_to_offset_internal(b, b.cursor, offset)
    text_buffer_undo_barrier(b)
    text_buffer_set_selection_none(b)
}

text_buffer_cursor_move_to_logical :: proc(b: ^Text_Buffer, pos: Point) {
    b.cursor = cursor_move_to_logical_internal(b, b.cursor, pos)
    text_buffer_undo_barrier(b)
    text_buffer_set_selection_none(b)
}

text_buffer_cursor_move_to_visual :: proc(b: ^Text_Buffer, pos: Point) {
    b.cursor = cursor_move_to_visual_internal(b, b.cursor, pos)
    text_buffer_undo_barrier(b)
    text_buffer_set_selection_none(b)
}

text_buffer_cursor_move_delta :: proc(b: ^Text_Buffer, granularity: Cursor_Movement, delta: Coord) {
    b.cursor = cursor_move_delta_internal(b, b.cursor, granularity, delta)
    text_buffer_undo_barrier(b)
    text_buffer_set_selection_none(b)
}

text_buffer_set_selection_none :: proc(b: ^Text_Buffer) -> u32 {
    b.selection_has = false
    b.selection_generation = b.selection_generation + 1
    return b.selection_generation
}

text_buffer_set_selection :: proc(b: ^Text_Buffer, sel: Text_Selection) -> u32 {
    if sel.beg == sel.end {
        return text_buffer_set_selection_none(b)
    }
    b.selection_has = true
    b.selection = sel
    b.selection_generation = b.selection_generation + 1
    return b.selection_generation
}

set_cursor_for_selection :: proc(b: ^Text_Buffer, cursor: Cursor) {
    beg: Point
    if b.selection_has {
        beg = b.selection.beg
    } else {
        beg = b.cursor.logical_pos
    }
    b.cursor = cursor
    text_buffer_undo_barrier(b)
    end := b.cursor.logical_pos
    if beg == end {
        text_buffer_set_selection_none(b)
    } else {
        text_buffer_set_selection(b, Text_Selection{beg = beg, end = end})
    }
}

text_buffer_selection_update_offset :: proc(b: ^Text_Buffer, offset: int) {
    c := cursor_move_to_offset_internal(b, b.cursor, offset)
    set_cursor_for_selection(b, c)
}

text_buffer_selection_update_visual :: proc(b: ^Text_Buffer, pos: Point) {
    c := cursor_move_to_visual_internal(b, b.cursor, pos)
    set_cursor_for_selection(b, c)
}

text_buffer_selection_update_logical :: proc(b: ^Text_Buffer, pos: Point) {
    c := cursor_move_to_logical_internal(b, b.cursor, pos)
    set_cursor_for_selection(b, c)
}

text_buffer_selection_update_delta :: proc(b: ^Text_Buffer, granularity: Cursor_Movement, delta: Coord) {
    c := cursor_move_delta_internal(b, b.cursor, granularity, delta)
    set_cursor_for_selection(b, c)
}

text_buffer_has_selection :: proc(b: ^Text_Buffer) -> bool {
    return b.selection_has
}

text_buffer_clear_selection :: proc(b: ^Text_Buffer) -> bool {
    had := b.selection_has
    text_buffer_set_selection_none(b)
    return had
}

text_buffer_select_word :: proc(b: ^Text_Buffer) {
    doc := text_buffer_doc(b)
    start, end := word_select(doc, b.cursor.offset)
    beg := cursor_move_to_offset_internal(b, b.cursor, start)
    fin := cursor_move_to_offset_internal(b, beg, end)
    b.cursor = fin
    text_buffer_undo_barrier(b)
    text_buffer_set_selection(b, Text_Selection{beg = beg.logical_pos, end = fin.logical_pos})
}

text_buffer_select_line :: proc(b: ^Text_Buffer) {
    beg := cursor_move_to_logical_internal(b, b.cursor, Point{0, b.cursor.logical_pos.y})
    fin := cursor_move_to_logical_internal(b, beg, Point{0, b.cursor.logical_pos.y + 1})
    b.cursor = fin
    text_buffer_undo_barrier(b)
    text_buffer_set_selection(b, Text_Selection{beg = beg.logical_pos, end = fin.logical_pos})
}

text_buffer_select_all :: proc(b: ^Text_Buffer) {
    beg := Cursor{}
    fin := cursor_move_to_logical_internal(b, beg, POINT_MAX)
    b.cursor = fin
    text_buffer_undo_barrier(b)
    text_buffer_set_selection(b, Text_Selection{beg = beg.logical_pos, end = fin.logical_pos})
}

text_buffer_start_selection :: proc(b: ^Text_Buffer) {
    if !b.selection_has {
        text_buffer_set_selection(b, Text_Selection{beg = b.cursor.logical_pos, end = b.cursor.logical_pos})
    }
}

text_buffer_selection_range :: proc(b: ^Text_Buffer) -> (Cursor, Cursor, bool) {
    return selection_range_internal(b, false)
}

selection_range_internal :: proc(b: ^Text_Buffer, line_fallback: bool) -> (Cursor, Cursor, bool) {
    beg_p, end_p: Point
    if !b.selection_has {
        if !line_fallback do return Cursor{}, Cursor{}, false
        beg_p = Point{0, b.cursor.logical_pos.y}
        end_p = Point{0, b.cursor.logical_pos.y + 1}
    } else {
        beg_p, end_p = point_minmax(b.selection.beg, b.selection.end)
    }
    beg := cursor_move_to_logical_internal(b, b.cursor, beg_p)
    fin := cursor_move_to_logical_internal(b, beg, end_p)
    if beg.offset < fin.offset {
        return beg, fin, true
    }
    return Cursor{}, Cursor{}, false
}

text_buffer_undo_barrier :: proc(b: ^Text_Buffer) {
    b.last_history_type = .Other
}

edit_logical_y :: proc(b: ^Text_Buffer) -> Coord {
    crossed_lf := false
    if b.active_edit_off < b.cursor.offset {
        back := text_buffer_read_backward(b, b.cursor.offset)
        if len(back) > 0 && back[len(back) - 1] == '\n' do crossed_lf = true
    }
    return b.cursor.logical_pos.y - (crossed_lf ? 1 : 0)
}

edit_may_join :: proc(b: ^Text_Buffer, beg, end: int, text: []u8) -> bool {
    left := text_buffer_read_backward(b, beg)
    right := text_buffer_read_forward(b, end)
    if len(text) == 0 {
        return beg != end && graphemes_may_join(left, right)
    }
    return graphemes_may_join(left, text) || graphemes_may_join(text, right)
}

edit_line_start_for_offset :: proc(b: ^Text_Buffer, offset: int) -> Cursor {
    line_start := b.cursor
    for {
        line_start = goto_line_start(b, line_start, line_start.logical_pos.y - 1)
        if !(line_start.offset > offset) do break
    }
    return line_start
}

edit_word_wrap_layout_prepare :: proc(b: ^Text_Buffer, cursor: Cursor, range_start, range_end, inserted: int) {
    if b.word_wrap_column <= 0 do return
    if !b.active_edit_line_info_has {
        safe_start := goto_line_start(b, cursor, cursor.logical_pos.y)
        end := goto_line_start(b, cursor, cursor.logical_pos.y + 1)
        b.active_edit_line_info = Active_Edit_Line_Info{
            safe_start = safe_start,
            height_before = end.visual_pos.y - safe_start.visual_pos.y,
            end_offset = end.offset,
        }
        b.active_edit_line_info_has = true
    }
    info := &b.active_edit_line_info
    if range_end >= info.end_offset && info.end_offset < text_buffer_length(b) {
        old_end := cursor_move_to_offset_internal(b, info.safe_start, info.end_offset)
        removed_end := cursor_move_to_offset_internal(b, old_end, range_end)
        new_end := cursor_move_to_logical_internal(b, removed_end, Point{0, removed_end.logical_pos.y + 1})
        info.height_before += new_end.visual_pos.y - old_end.visual_pos.y
        info.end_offset = new_end.offset
    }
    info.end_offset = info.end_offset - (range_end - range_start) + inserted
}

edit_prepare :: proc(b: ^Text_Buffer, end: int, text: []u8) -> (Cursor, bool) {
    remeasure := b.active_edit_off != b.cursor.offset || edit_may_join(b, b.active_edit_off, end, text)
    anchor: Cursor
    if remeasure {
        anchor = edit_line_start_for_offset(b, b.active_edit_off)
    } else {
        anchor = b.cursor
    }
    edit_word_wrap_layout_prepare(b, anchor, b.active_edit_off, end, len(text))
    return anchor, remeasure
}

edit_layout_finish :: proc(b: ^Text_Buffer) {
    if b.word_wrap_column > 0 {
        if !b.active_edit_line_info_has do return
        info := b.active_edit_line_info
        b.active_edit_line_info_has = false
        b.cursor = cursor_move_to_logical_internal(b, info.safe_start, b.cursor.logical_pos)
        anchor := b.cursor.offset <= info.end_offset ? b.cursor : info.safe_start
        end := cursor_move_to_offset_internal(b, anchor, info.end_offset)
        height_after := end.visual_pos.y - info.safe_start.visual_pos.y
        b.stats.visual_lines += height_after - info.height_before
    } else {
        b.stats.visual_lines = b.stats.logical_lines
    }
}

edit_begin_grouping :: proc(b: ^Text_Buffer) {
    text_buffer_undo_barrier(b)
    b.active_edit_group_has = true
    b.active_edit_group = Active_Edit_Group_Info{
        cursor_before = b.cursor.logical_pos,
        selection_before_has = b.selection_has,
        selection_before = b.selection,
        logical_lines_before = b.stats.logical_lines,
        generation_before = b.buffer.generation,
    }
}

edit_end_grouping :: proc(b: ^Text_Buffer) {
    b.active_edit_group_has = false
    text_buffer_undo_barrier(b)
}

edit_begin :: proc(b: ^Text_Buffer, history_type: History_Type, cursor: Cursor) {
    b.active_edit_depth += 1
    if b.active_edit_depth > 1 do return

    cursor_before := b.cursor
    b.cursor = cursor
    clear_history_stack(&b.redo_stack)

    coalesces := false
    has_prev_group := false
    prev_group: Active_Edit_Group_Info
    if history_type != .Other && history_type == b.last_history_type && len(b.undo_stack) > 0 {
        entry := &b.undo_stack[len(b.undo_stack) - 1]
        if entry.kind == .Text {
            switch history_type {
            case .Other:
            case .Write:
                coalesces = cursor.offset == entry.offset + len(entry.added)
            case .Delete:
                coalesces = len(entry.added) == 0 && cursor.offset == entry.offset
            }
            if !coalesces {
                has_prev_group = true
                prev_group = Active_Edit_Group_Info{
                    cursor_before = entry.cursor_before,
                    selection_before_has = entry.selection_before_has,
                    selection_before = entry.selection_before,
                    logical_lines_before = entry.logical_lines_before,
                    generation_before = entry.generation_before,
                }
            }
        }
    }

    if !coalesces {
        b.last_history_type = history_type
        entry := History_Entry{
            kind = .Text,
            cursor_before = cursor_before.logical_pos,
            selection_before_has = b.selection_has,
            selection_before = b.selection,
            logical_lines_before = b.stats.logical_lines,
            generation_before = b.buffer.generation,
            offset = cursor.offset,
            logical_y = cursor.logical_pos.y,
            deleted = make([dynamic]u8),
            added = make([dynamic]u8),
        }
        if b.active_edit_group_has {
            info := b.active_edit_group
            entry.cursor_before = info.cursor_before
            entry.selection_before_has = info.selection_before_has
            entry.selection_before = info.selection_before
            entry.logical_lines_before = info.logical_lines_before
            entry.generation_before = info.generation_before
        } else if has_prev_group {
            entry.cursor_before = prev_group.cursor_before
            entry.selection_before_has = prev_group.selection_before_has
            entry.selection_before = prev_group.selection_before
            entry.logical_lines_before = prev_group.logical_lines_before
            entry.generation_before = prev_group.generation_before
        }
        append(&b.undo_stack, entry)
    }

    b.active_edit_off = cursor.offset
}

text_buffer_apply_replace :: proc(b: ^Text_Buffer, start, end: int, src: []u8) -> bool {
    text_len := b.buffer.text_length
    s := clamp(start, 0, text_len)
    e := clamp(end, s, text_len)
    fast_bi, delta_bytes, line_delta, fast_ok := line_index_fast_single_block_plan(b, s, e, src)
    if !gap_buffer_replace(&b.buffer, s, e, src) do return false
    if fast_ok {
        line_index_apply_single_block_fast(b, fast_bi, delta_bytes, line_delta, b.buffer.text_length)
    } else {
        line_index_apply_edit(b, s, e, len(src))
    }
    return true
}

text_buffer_edit_fits :: proc(b: ^Text_Buffer, start, end, insert_len: int) -> bool {
    text_len := b.buffer.text_length
    s := clamp(start, 0, text_len)
    e := clamp(end, s, text_len)
    return gap_buffer_ensure_edit(&b.buffer, s, insert_len, e - s)
}

edit_write :: proc(b: ^Text_Buffer, text: []u8) {
    if len(text) == 0 do return
    if !text_buffer_edit_fits(b, b.active_edit_off, b.active_edit_off, len(text)) do return
    anchor, _ := edit_prepare(b, b.active_edit_off, text)

    undo := &b.undo_stack[len(b.undo_stack) - 1]
    old_added_len := len(undo.added)
    append(&undo.added, ..text)

    if !text_buffer_apply_replace(b, b.active_edit_off, b.active_edit_off, text) {
        resize(&undo.added, old_added_len)
        return
    }
    b.active_edit_off += len(text)
    b.cursor = cursor_move_to_offset_internal(b, anchor, b.active_edit_off)
}

edit_delete :: proc(b: ^Text_Buffer, to: Cursor) {
    if b.active_edit_off == to.offset do return

    start := min(b.active_edit_off, to.offset)
    stop := max(b.active_edit_off, to.offset)
    if !text_buffer_edit_fits(b, start, stop, 0) do return

    saved_cursor := b.cursor
    saved_active := b.active_edit_off

    backward := to.offset < b.active_edit_off
    end: int
    if backward {
        end = b.active_edit_off
        b.cursor = to
        b.active_edit_off = to.offset
    } else {
        end = to.offset
    }

    logical_y_before := edit_logical_y(b)
    anchor, remeasure := edit_prepare(b, end, nil)

    undo := &b.undo_stack[len(b.undo_stack) - 1]
    saved_undo_offset := undo.offset
    saved_undo_y := undo.logical_y
    saved_deleted_len := len(undo.deleted)
    if backward {
        undo.offset = b.active_edit_off
        undo.logical_y = logical_y_before
    }
    gap_buffer_extract_raw(&b.buffer, b.active_edit_off, end, &undo.deleted, backward ? 0 : 9223372036854775807)

    count := end - b.active_edit_off
    if !text_buffer_apply_replace(b, b.active_edit_off, b.active_edit_off + count, nil) {
        resize(&undo.deleted, saved_deleted_len)
        undo.offset = saved_undo_offset
        undo.logical_y = saved_undo_y
        b.cursor = saved_cursor
        b.active_edit_off = saved_active
        return
    }
    if remeasure {
        b.cursor = cursor_move_to_offset_internal(b, anchor, b.active_edit_off)
    }
}

edit_end :: proc(b: ^Text_Buffer) {
    b.active_edit_depth -= 1
    if b.active_edit_depth > 0 do return
    if len(b.undo_stack) > 0 {
        entry := b.undo_stack[len(b.undo_stack) - 1]
        if entry.kind == .Text do note_highlight_damage(b, entry.logical_y)
    }
    edit_layout_finish(b)
    text_buffer_recalc_after_content_changed(b)
}

note_highlight_damage :: proc(b: ^Text_Buffer, y: Coord) {
    if !b.highlight_damage_has || y < b.highlight_damage_y {
        b.highlight_damage_y = y
        b.highlight_damage_has = true
    }
}

text_buffer_take_highlight_damage :: proc(b: ^Text_Buffer) -> (Coord, bool) {
    y := b.highlight_damage_y
    has := b.highlight_damage_has
    b.highlight_damage_has = false
    return y, has
}

find_newline_byte :: proc(text: []u8, start: int) -> int {
    if start >= len(text) do return len(text)
    i := bytes.index_any(text[start:], transmute([]u8)string("\r\n"))
    return i < 0 ? len(text) : start + i
}

find_tab_byte :: proc(text: []u8, start: int) -> int {
    if start >= len(text) do return len(text)
    i := bytes.index_byte(text[start:], '\t')
    return i < 0 ? len(text) : start + i
}

text_buffer_write_canon :: proc(b: ^Text_Buffer, text: []u8) {
    text_buffer_write(b, text, b.cursor, false)
}

text_buffer_write_raw :: proc(b: ^Text_Buffer, text: []u8) {
    text_buffer_write(b, text, b.cursor, true)
}

text_buffer_write :: proc(b: ^Text_Buffer, text: []u8, at: Cursor, raw: bool) {
    beg, end, has_sel := selection_range_internal(b, false)
    if !has_sel {
        beg = at
        end = at
    }
    if len(text) == 0 && beg.offset == end.offset do return

    indentation: Coord = 0
    if len(text) > 0 && (text[0] == '\r' || text[0] == '\n') {
        if !raw && b.auto_indent {
            indentation = measure_indent_before(b, beg)
        }
        if !raw {
            ws_start, ws_end, ws_ok := auto_whitespace_range(b)
            if ws_ok && beg.offset >= ws_start && end.offset <= ws_end {
                beg = cursor_move_to_offset_internal(b, beg, ws_start)
                end = cursor_move_to_offset_internal(b, beg, ws_end)
            }
        }
    }

    beg, end = trim_auto_whitespace(b, .Write, beg, end)

    edit_begin(b, .Write, beg)
    edit_delete(b, end)
    if b.selection_has {
        text_buffer_set_selection_none(b)
    }

    if len(text) == 0 {
        edit_end(b)
        return
    }

    offset := 0
    auto_ws_has := false
    auto_ws_start := 0
    auto_ws_end := 0
    newline_buffer := make([dynamic]u8, context.temp_allocator)
    defer delete(newline_buffer)

    for {
        next := find_newline_byte(text, offset)
        line := text[offset:next]
        column_before := b.cursor.logical_pos.x
        line_off := 0
        for line_off < len(line) {
            plain: []u8
            if !raw && !b.indent_with_tabs {
                end_tab := find_tab_byte(line, line_off)
                plain = line[line_off:end_tab]
            } else {
                plain = line[line_off:]
            }
            edit_write(b, plain)
            line_off += len(plain)
            for line_off < len(line) && line[line_off] == '\t' {
                spaces := tab_size_eval(b, b.cursor.column)
                tab_spaces := "                                "
                edit_write(b, transmute([]u8)tab_spaces[:spaces])
                line_off += 1
            }
        }

        if !raw && b.overtype {
            delete_count := b.cursor.logical_pos.x - column_before
            target := cursor_move_to_logical_internal(b, b.cursor, Point{b.cursor.logical_pos.x + delete_count, b.cursor.logical_pos.y})
            edit_delete(b, target)
        }

        offset += len(line)
        if offset >= len(text) do break

        newlines := 0
        for offset < len(text) && (text[offset] == '\r' || text[offset] == '\n') {
            b0 := text[offset]
            newlines += 1
            offset += 1
            if b0 == '\r' && offset < len(text) && text[offset] == '\n' {
                offset += 1
            }
        }

        tabs := 0
        spaces := 0
        trim := false
        if !raw && b.auto_indent {
            if len(line) > 0 {
                indentation = measure_indent_before(b, b.cursor)
            }
            spaces = int(indentation)
            if b.indent_with_tabs {
                tabs = spaces / int(b.tab_size)
                spaces -= tabs * int(b.tab_size)
            }
            forward := text_buffer_read_forward(b, b.active_edit_off)
            trim = b.trim_auto_whitespace &&
                indentation != 0 &&
                (len(forward) == 0 || forward[0] == '\r' || forward[0] == '\n')
        }

        clear(&newline_buffer)
        for i in 1 ..= newlines {
            append(&newline_buffer, ..newline_format_str(b.newline_format))
            if i == newlines || !trim {
                for _ in 0 ..< tabs do append(&newline_buffer, '\t')
                for _ in 0 ..< spaces do append(&newline_buffer, ' ')
            }
        }

        edit_write(b, newline_buffer[:])
        auto_ws_has = trim
        auto_ws_start = b.active_edit_off - tabs - spaces
        auto_ws_end = b.active_edit_off
    }

    if b.insert_final_newline && b.cursor.offset > 0 && b.cursor.offset == text_buffer_length(b) && b.cursor.logical_pos.x > 0 {
        saved := b.cursor
        nf := newline_format_str(b.newline_format)
        edit_write(b, nf)
        b.cursor = saved
    }

    edit_end(b)

    if auto_ws_has && auto_ws_end == b.cursor.offset {
        b.auto_whitespace_start = auto_ws_start
        b.auto_whitespace_end = auto_ws_end
        b.auto_whitespace_generation = b.buffer.generation
    }
}

measure_indent_before :: proc(b: ^Text_Buffer, cursor: Cursor) -> Coord {
    line_beg := goto_line_start(b, cursor, cursor.logical_pos.y)
    _, columns := measure_indent_internal(b, line_beg.offset, cursor.column)
    return columns
}

auto_whitespace_range :: proc(b: ^Text_Buffer) -> (start, end: int, ok: bool) {
    if b.auto_whitespace_generation != b.buffer.generation do return 0, 0, false
    if b.auto_whitespace_start >= b.auto_whitespace_end do return 0, 0, false
    return b.auto_whitespace_start, b.auto_whitespace_end, true
}

// 自动缩进空白不在本次编辑范围内时先裁掉，并把后续编辑的位置调整到删除之后
trim_auto_whitespace :: proc(b: ^Text_Buffer, history_type: History_Type, beg_in, end_in: Cursor) -> (Cursor, Cursor) {
    beg := beg_in
    end := end_in
    ws_start, ws_end, ok := auto_whitespace_range(b)
    if ok && (max(beg.offset, end.offset) < ws_start || min(beg.offset, end.offset) > ws_end) {
        start := cursor_move_to_offset_internal(b, beg, ws_start)
        stop := cursor_move_to_offset_internal(b, start, ws_end)

        // 把裁剪作为普通编辑并入后续编辑，撤销时能恢复空白
        edit_begin(b, history_type, start)
        edit_delete(b, stop)
        edit_end(b)

        beg = cursor_move_to_logical_internal(b, b.cursor, beg.logical_pos)
        end = cursor_move_to_logical_internal(b, beg, end.logical_pos)
    }
    return beg, end
}

delete_range :: proc(b: ^Text_Buffer, beg_in, end_in: Cursor) {
    beg, end := trim_auto_whitespace(b, .Delete, beg_in, end_in)
    edit_begin(b, .Delete, beg)
    edit_delete(b, end)
    edit_end(b)
    text_buffer_set_selection_none(b)
}

text_buffer_delete :: proc(b: ^Text_Buffer, granularity: Cursor_Movement, delta: Coord) {
    if delta == 0 do return
    beg, end: Cursor
    has := false
    beg, end, has = selection_range_internal(b, false)
    if !has {
        if (delta < 0 && b.cursor.offset == 0) || (delta > 0 && b.cursor.offset >= text_buffer_length(b)) do return
        beg = b.cursor
        end = cursor_move_delta_internal(b, beg, granularity, delta)
        if beg.offset == end.offset do return
    }
    delete_range(b, beg, end)
}

measure_indent_internal :: proc(b: ^Text_Buffer, offset_in: int, max_columns: Coord) -> (Coord, Coord) {
    chars: Coord = 0
    columns: Coord = 0
    offset := offset_in
    stop := false
    for columns < max_columns && !stop {
        chunk := text_buffer_read_forward(b, offset)
        if len(chunk) == 0 do break
        for c in chunk {
            next: Coord
            if c == ' ' {
                next = columns + 1
            } else if c == '\t' {
                next = columns + tab_size_eval(b, columns)
            } else {
                stop = true
                break
            }
            if next > max_columns {
                stop = true
                break
            }
            chars += 1
            columns = next
        }
        offset += len(chunk)
    }
    return chars, columns
}

text_buffer_indent_end_logical_pos :: proc(b: ^Text_Buffer) -> Point {
    cursor := goto_line_start(b, b.cursor, b.cursor.logical_pos.y)
    chars, _ := measure_indent_internal(b, cursor.offset, 9223372036854775807)
    return Point{chars, cursor.logical_pos.y}
}

text_buffer_backspace_with_auto_unindent :: proc(b: ^Text_Buffer, granularity: Cursor_Movement) {
    do_unindent := false
    line_start: Cursor
    from_pos: Coord
    from_col: Coord
    if !b.selection_has && b.cursor.logical_pos.x > 0 {
        line_start = goto_line_start(b, b.cursor, b.cursor.logical_pos.y)
        prev_column: Coord = 0
        if granularity == .Grapheme {
            prev_column = tab_size_prev_column(b, b.cursor.column)
        }
        from_pos, from_col = measure_indent_internal(b, line_start.offset, prev_column)
        delta, _ := measure_indent_internal(b, line_start.offset + int(from_pos), b.cursor.column - from_col)
        if delta + from_pos >= b.cursor.logical_pos.x {
            do_unindent = true
        }
    }
    if do_unindent {
        to := b.cursor
        from: Cursor
        if granularity == .Grapheme {
            from = cursor_move_to_logical_internal(b, line_start, Point{from_pos, line_start.logical_pos.y})
        } else {
            from = line_start
        }
        delete_range(b, from, to)
        return
    }
    text_buffer_delete(b, granularity, -1)
}

text_buffer_indent_change :: proc(b: ^Text_Buffer, direction: Coord) {
    selection_has := b.selection_has
    selection := b.selection
    selection_beg := b.cursor.logical_pos
    selection_end := selection_beg

    if selection_has {
        selection_beg = selection.beg
        selection_end = selection.end
    }

    if direction >= 0 && (!selection_has || selection.beg.y == selection.end.y) {
        text_buffer_write_canon(b, transmute([]u8)string("\t"))
        return
    }

    edit_begin_grouping(b)
    first, last := point_minmax(selection_beg, selection_end)
    last_y := last.y
    if last.x == 0 && last.y > first.y {
        last_y = last.y - 1
    }

    y := first.y
    for y <= last_y {
        text_buffer_cursor_move_to_logical(b, Point{0, y})
        line_start_offset := b.cursor.offset
        curr_chars, curr_columns := measure_indent_internal(b, line_start_offset, 9223372036854775807)
        text_buffer_cursor_move_to_logical(b, Point{curr_chars, b.cursor.logical_pos.y})

        delta: Coord = 0
        if direction < 0 {
            if curr_columns > 0 {
                prev_chars, _ := measure_indent_internal(b, line_start_offset, tab_size_prev_column(b, curr_columns))
                delta = prev_chars - curr_chars
                text_buffer_delete(b, .Grapheme, delta)
            }
        } else {
            delta = tab_size_eval(b, curr_columns)
            text_buffer_write_canon(b, transmute([]u8)string("\t"))
        }

        if y == selection_beg.y do selection_beg.x += delta
        if y == selection_end.y do selection_end.x += delta
        y += 1
    }
    edit_end_grouping(b)

    b.cursor = cursor_move_to_logical_internal(b, b.cursor, selection_end)
    if selection_has {
        text_buffer_set_selection(b, Text_Selection{beg = selection_beg, end = selection_end})
    } else {
        text_buffer_set_selection_none(b)
    }
}

extract_selection :: proc(b: ^Text_Buffer, do_delete: bool) -> [dynamic]u8 {
    line_copy := !b.selection_has
    out := make([dynamic]u8)
    beg, end, has := selection_range_internal(b, true)
    if !has do return out

    gap_buffer_extract_raw(&b.buffer, beg.offset, end.offset, &out, 0)

    if do_delete && len(out) > 0 {
        delete_range(b, beg, end)
    }

    if line_copy && !(len(out) > 0 && out[len(out) - 1] == '\n') {
        append(&out, ..newline_format_str(b.newline_format))
    }
    return out
}

text_buffer_extract_user_selection :: proc(b: ^Text_Buffer, do_delete: bool) -> ([dynamic]u8, bool) {
    if !b.selection_has do return nil, false
    if b.search.valid && b.search.selection_generation == b.selection_generation {
        return nil, false
    }
    return extract_selection(b, do_delete), true
}

text_buffer_move_selected_lines :: proc(b: ^Text_Buffer, direction: Move_Line_Direction) {
    selection_has := b.selection_has
    selection := b.selection
    cursor := b.cursor

    beg_y, end_y: Coord
    if selection_has {
        beg_y, end_y = coord_minmax(selection.beg.y, selection.end.y)
    } else {
        beg_y, end_y = cursor.logical_pos.y, cursor.logical_pos.y
    }

    if (direction == .Up && beg_y <= 0) || (direction == .Down && end_y >= b.stats.logical_lines - 1) {
        return
    }

    delta: Coord = direction == .Up ? -1 : 1
    cut, paste: Coord
    if direction == .Up {
        cut = beg_y - 1
        paste = end_y
    } else {
        cut = end_y + 1
        paste = beg_y
    }

    edit_begin_grouping(b)
    {
        // 下面剪切的是相邻行，而不是正在移动的行：移动这些行时保留自动缩进，否则先裁掉
        ws_start, ws_end, ws_ok := auto_whitespace_range(b)
        if ws_ok {
            start := cursor_move_to_offset_internal(b, cursor, ws_start)
            if start.logical_pos.y >= beg_y && start.logical_pos.y <= end_y {
                b.auto_whitespace_start = 0
                b.auto_whitespace_end = 0
            } else {
                stop := cursor_move_to_offset_internal(b, start, ws_end)
                delete_range(b, start, stop)
            }
        }

        text_buffer_cursor_move_to_logical(b, Point{0, cut})
        line := extract_selection(b, true)

        text_buffer_cursor_move_to_logical(b, Point{0, paste})
        edit_begin(b, .Write, b.cursor)
        if len(line) == 0 || b.cursor.logical_pos.y != paste {
            text_buffer_write_raw(b, transmute([]u8)string("\n"))
        }
        if len(line) > 0 {
            text_buffer_write_raw(b, line[:])
        }
        edit_end(b)
        delete(line)
    }
    edit_end_grouping(b)

    text_buffer_cursor_move_to_logical(b, Point{cursor.logical_pos.x, cursor.logical_pos.y + delta})
    if selection_has {
        sel := selection
        sel.beg.y += delta
        sel.end.y += delta
        text_buffer_set_selection(b, sel)
    } else {
        text_buffer_set_selection_none(b)
    }
}

text_buffer_undo :: proc(b: ^Text_Buffer) {
    text_buffer_undo_redo(b, true)
}

text_buffer_redo :: proc(b: ^Text_Buffer) {
    text_buffer_undo_redo(b, false)
}

text_buffer_undo_redo :: proc(b: ^Text_Buffer, undo: bool) {
    text_buffer_undo_barrier(b)
    buffer_generation := b.buffer.generation
    entry_gen_has := false
    entry_buffer_generation: u32 = 0
    damage_start: Coord = 9223372036854775807

    for {
        from := undo ? &b.undo_stack : &b.redo_stack
        to := undo ? &b.redo_stack : &b.undo_stack
        if len(from^) == 0 do break
        top := &from^[len(from^) - 1]
        if entry_gen_has && top.generation_before != entry_buffer_generation do break
        if top.kind == .Text && !text_buffer_edit_fits(b, top.offset, top.offset + len(top.added), len(top.deleted)) do break
        entry := pop(from)
        append(to, entry)
        change := &to^[len(to^) - 1]

        text_changed := false
        if change.kind == .Text {
            entry_buffer_generation = change.generation_before
            entry_gen_has = true

            safe_cursor: Cursor
            if b.word_wrap_column <= 0 &&
               b.cursor.offset <= change.offset &&
               b.cursor.logical_pos.y == change.logical_y &&
               !edit_may_join(b, change.offset, change.offset + len(change.added), change.deleted[:]) {
                safe_cursor = b.cursor
            } else {
                safe_cursor = goto_line_start(b, b.cursor, change.logical_y)
            }

            if change.logical_y < damage_start do damage_start = change.logical_y

            tmp := change.deleted
            change.deleted = change.added
            change.added = tmp

            edit_word_wrap_layout_prepare(b, safe_cursor, change.offset, change.offset + len(change.deleted), len(change.added))

            if !text_buffer_apply_replace(b, change.offset, change.offset + len(change.deleted), change.added[:]) {
                tmp := change.deleted
                change.deleted = change.added
                change.added = tmp
                back := pop(to)
                append(from, back)
                b.active_edit_line_info_has = false
                break
            }

            tmp_lines := b.stats.logical_lines
            change.logical_lines_before = tmp_lines
            b.stats.logical_lines = b.line_index.total_lines

            tmp_sel_has := b.selection_has
            b.selection_has = change.selection_before_has
            change.selection_before_has = tmp_sel_has
            tmp_sel := b.selection
            b.selection = change.selection_before
            change.selection_before = tmp_sel

            gap_buffer_set_generation(&b.buffer, change.generation_before)
            change.generation_before = buffer_generation

            cursor_before := cursor_move_to_logical_internal(b, safe_cursor, change.cursor_before)
            change.cursor_before = b.cursor.logical_pos
            b.cursor = cursor_before
            text_changed = true
        } else {
            entry_buffer_generation = change.generation_before
            entry_gen_has = true
            gap_buffer_set_generation(&b.buffer, change.generation_before)
            change.generation_before = buffer_generation
            tmp_nf := b.newline_format
            b.newline_format = change.newline_format_before
            change.newline_format_before = tmp_nf
            tmp_has := b.newline_norm_has
            b.newline_norm_has = change.newline_norm_before_has
            change.newline_norm_before_has = tmp_has
            tmp_norm := b.newline_normalization
            b.newline_normalization = change.newline_norm_before
            change.newline_norm_before = tmp_norm
        }

        if text_changed {
            edit_layout_finish(b)
        }
    }

    if damage_start == 9223372036854775807 do return
    note_highlight_damage(b, damage_start)
    text_buffer_recalc_after_content_changed(b)
}

Clipboard :: struct {
    data: [dynamic]u8,
    line_copy: bool,
}

clipboard_write :: proc(c: ^Clipboard, data: []u8) {
    clear(&c.data)
    append(&c.data, ..data)
}

clipboard_write_was_line_copy :: proc(c: ^Clipboard, v: bool) {
    c.line_copy = v
}

clipboard_read :: proc(c: ^Clipboard) -> []u8 {
    return c.data[:]
}

clipboard_is_line_copy :: proc(c: ^Clipboard) -> bool {
    return c.line_copy
}

clipboard_destroy :: proc(c: ^Clipboard) {
    delete(c.data)
}

text_buffer_paste :: proc(b: ^Text_Buffer, c: ^Clipboard, single_line: bool) {
    data := clipboard_read(c)
    payload := data
    if single_line {
        end := find_newline_byte(data, 0)
        payload = strip_newline(data[:end])
    }
    if len(payload) == 0 do return

    pos := b.cursor.logical_pos
    at := b.cursor
    if clipboard_is_line_copy(c) {
        at = goto_line_start(b, b.cursor, pos.y)
    }
    text_buffer_write(b, payload, at, true)
    if clipboard_is_line_copy(c) {
        text_buffer_cursor_move_to_logical(b, Point{pos.x, pos.y + 1})
    }
}

text_buffer_extract_selection_public :: proc(b: ^Text_Buffer, do_delete: bool) -> ([dynamic]u8, bool) {
    if !b.selection_has do return nil, false
    out := extract_selection(b, do_delete)
    return out, true
}
