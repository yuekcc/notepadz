package edit_core

import "core:bytes"
import "core:strings"
import "core:testing"

Buf_State :: struct {
    text: []u8,
    cursor_offset: int,
    cursor_pos: Point,
    sel_has: bool,
    sel: Text_Selection,
}

state_free :: proc(s: ^Buf_State) {
    if s.text != nil do delete(s.text)
}

buffer_state :: proc(b: ^Text_Buffer) -> Buf_State {
    return Buf_State{
        text = text_buffer_flatten(b),
        cursor_offset = b.cursor.offset,
        cursor_pos = b.cursor.logical_pos,
        sel_has = b.selection_has,
        sel = b.selection,
    }
}

state_eq :: proc(a, b: ^Buf_State) -> bool {
    if len(a.text) != len(b.text) do return false
    for i in 0 ..< len(a.text) {
        if a.text[i] != b.text[i] do return false
    }
    return a.cursor_offset == b.cursor_offset &&
        a.cursor_pos == b.cursor_pos &&
        a.sel_has == b.sel_has &&
        (!a.sel_has || a.sel == b.sel)
}

release_buffer :: proc(b: ^Text_Buffer) {
    text_buffer_destroy(b)
    free(b)
}

prep_buffer_bytes :: proc(data: []u8) -> ^Text_Buffer {
    b := new(Text_Buffer)
    bb, _ := text_buffer_new(false)
    b^ = bb
    if len(data) > 0 {
        text_buffer_read_file_bytes(b, data, "UTF-8", true)
    }
    text_buffer_set_crlf(b, false)
    text_buffer_set_insert_final_newline(b, false)
    text_buffer_set_indent_with_tabs(b, false)
    text_buffer_set_tab_size(b, 4)
    return b
}

prep_buffer :: proc(s: string) -> ^Text_Buffer {
    return prep_buffer_bytes(transmute([]u8)s)
}

prep_auto_indent :: proc(s: string) -> ^Text_Buffer {
    b := prep_buffer(s)
    text_buffer_set_auto_indent(b, true)
    text_buffer_set_trim_auto_whitespace(b, true)
    text_buffer_cursor_move_to_logical(b, POINT_MAX)
    return b
}

buf_stored_bytes :: proc(b: ^Text_Buffer) -> []u8 {
    return text_buffer_flatten(b)
}

buf_write_file_bytes :: proc(b: ^Text_Buffer) -> []u8 {
    data, _ := text_buffer_write_file_bytes(b)
    return data
}


assert_layout :: proc(t: ^testing.T, b: ^Text_Buffer) {
    text := text_buffer_flatten(b)
    defer delete(text)
    doc := Slice_Doc{data = text}
    cfg := measurement_config_new(doc_from_slice(&doc))
    cfg = measurement_with_tab_size(cfg, b.tab_size)
    wrap_col: Coord = 0
    if b.word_wrap_enabled && b.width - b.margin_width >= 2 {
        wrap_col = b.width - b.margin_width
    }
    cfg = measurement_with_word_wrap_column(cfg, wrap_col)

    cfg_end := cfg
    end := measurement_goto_logical(&cfg_end, POINT_MAX)
    testing.expectf(t, b.stats.logical_lines == end.logical_pos.y + 1, "logical line count got %d want %d", b.stats.logical_lines, end.logical_pos.y + 1)
    testing.expectf(t, b.stats.visual_lines == end.visual_pos.y + 1, "visual line count got %d want %d", b.stats.visual_lines, end.visual_pos.y + 1)

    cfg_cur := cfg
    cur := measurement_goto_offset(&cfg_cur, b.cursor.offset)
    testing.expectf(t, b.cursor.offset == cur.offset, "cursor boundary got %d want %d", b.cursor.offset, cur.offset)
    testing.expectf(t, b.cursor.logical_pos == cur.logical_pos, "logical cursor got %d,%d want %d,%d", b.cursor.logical_pos.x, b.cursor.logical_pos.y, cur.logical_pos.x, cur.logical_pos.y)
    testing.expectf(t, b.cursor.visual_pos == cur.visual_pos, "visual cursor got %d,%d want %d,%d", b.cursor.visual_pos.x, b.cursor.visual_pos.y, cur.visual_pos.x, cur.visual_pos.y)
    testing.expectf(t, b.cursor.column == cur.column, "cursor column got %d want %d", b.cursor.column, cur.column)
}

assert_round_trip :: proc(t: ^testing.T, b: ^Text_Buffer, before: ^Buf_State, expected: []u8) {
    after := buffer_state(b)
    defer state_free(&after)

    if !testing.expectf(t, bytes.equal(after.text, expected), "text got %q want %q", string(after.text), string(expected)) {
        return
    }
    assert_layout(t, b)

    for cycle in 0 ..< 2 {
        text_buffer_undo(b)
        ustate := buffer_state(b)
        defer state_free(&ustate)
        testing.expectf(t, state_eq(&ustate, before), "undo cycle %d", cycle)
        assert_layout(t, b)

        text_buffer_redo(b)
        rstate := buffer_state(b)
        defer state_free(&rstate)
        testing.expectf(t, state_eq(&rstate, &after), "redo cycle %d", cycle)
        assert_layout(t, b)
    }
}

@(test)
test_auto_indent :: proc(t: ^testing.T) {
    Case :: struct {
        initial: string,
        input: string,
        auto_indent: bool,
        trim: bool,
        expected: string,
    }
    cases := []Case{
        {"  x", "\n\n", true, true, "  x\n\n  "},
        {"  xy", "\n\n", true, true, "  x\n  \n  y"},
        {"  x", "\n\n", true, false, "  x\n  \n  "},
        {"  x", "\n\n", false, true, "  x\n\n"},
        {"  x", "\n\n\t x\n", true, true, "  x\n\n     x\n     "},
    }
    chunk_sizes := []int{1, 0}
    for c in cases {
        chunk_sizes[1] = len(c.input)
        for chunk_size in chunk_sizes {
            b := prep_buffer(c.initial)
            defer release_buffer(b)
            text_buffer_set_auto_indent(b, c.auto_indent)
            text_buffer_set_trim_auto_whitespace(b, c.trim)
            text_buffer_cursor_move_to_offset(b, 3)
            input := transmute([]u8)c.input
            for off := 0; off < len(input); off += chunk_size {
                end := min(off + chunk_size, len(input))
                text_buffer_write_canon(b, input[off:end])
            }
            got := text_buffer_flatten(b, context.temp_allocator)
            testing.expectf(t, bytes.equal(got, transmute([]u8)c.expected), "input=%q chunk=%d got=%q want=%q", c.input, chunk_size, string(got), c.expected)
        }
    }
}

@(test)
test_trim_auto_whitespace :: proc(t: ^testing.T) {
    Case :: struct{ offset: int, text, expected: string }
    cases := []Case{
        {0, "X", "X    a\r\n"},
        {9, "\n", "    a\r\n\r\n  "},
        {9, "X", "    a\r\n  X  "},
    }
    for c in cases {
        b := prep_auto_indent("    a")
        defer release_buffer(b)
        text_buffer_set_crlf(b, true)
        text_buffer_set_word_wrap(b, true)
        text_buffer_set_width(b, 3)
        text_buffer_write_canon(b, transmute([]u8)string("\n"))
        text_buffer_cursor_move_to_offset(b, c.offset)
        before := buffer_state(b)
        defer state_free(&before)
        text_buffer_write_canon(b, transmute([]u8)c.text)
        assert_round_trip(t, b, &before, transmute([]u8)c.expected)
    }

    b := prep_auto_indent("  a\n    b\n")
    defer release_buffer(b)
    text_buffer_cursor_move_to_offset(b, 3)
    text_buffer_write_canon(b, transmute([]u8)string("\n"))
    text_buffer_cursor_move_to_offset(b, 11)
    before := buffer_state(b)
    defer state_free(&before)
    text_buffer_backspace_with_auto_unindent(b, .Grapheme)
    assert_round_trip(t, b, &before, transmute([]u8)string("  a\n\nb\n"))

    text_buffer_undo(b)
    cut := extract_selection(b, true)
    defer delete(cut)
    testing.expect(t, bytes.equal(cut[:], transmute([]u8)string("    b\n")))
    assert_round_trip(t, b, &before, transmute([]u8)string("  a\n\n"))
}

@(test)
test_trim_auto_whitespace_after_undo :: proc(t: ^testing.T) {
    b := prep_auto_indent("  a\nbbb")
    defer release_buffer(b)
    text_buffer_cursor_move_to_offset(b, 3)
    text_buffer_write_canon(b, transmute([]u8)string("\n"))
    text_buffer_undo(b)
    text_buffer_cursor_move_to_logical(b, POINT_MAX)
    text_buffer_write_canon(b, transmute([]u8)string("!"))
    got := text_buffer_flatten(b, context.temp_allocator)
    testing.expect(t, bytes.equal(got, transmute([]u8)string("  a\nbbb!")))
}

@(test)
test_undo_redo_typing_run :: proc(t: ^testing.T) {
    Case :: struct {
        initial: string,
        offset: int,
        writes: []string,
        expected: string,
    }
    cases := []Case{
        {"abcdef", 0, []string{"a", "b", "c"}, "abcabcdef"},
        {"", 0, []string{"a", "\u0301"}, "a\u0301"},
        {"a", 1, []string{"\u0301", "b"}, "a\u0301b"},
        {"\U0001F469", 4, []string{"\u200D", "\U0001F4BB"}, "\U0001F469\u200D\U0001F4BB"},
        {"", 0, []string{"\U0001F1FA", "\U0001F1F8"}, "\U0001F1FA\U0001F1F8"},
    }
    for c in cases {
        b := prep_buffer(c.initial)
        defer release_buffer(b)
        text_buffer_cursor_move_to_offset(b, c.offset)
        before := buffer_state(b)
        defer state_free(&before)
        for w in c.writes {
            text_buffer_write_canon(b, transmute([]u8)w)
        }
        assert_round_trip(t, b, &before, transmute([]u8)c.expected)
    }
}

@(test)
test_joining_edits_preserve_word_navigation :: proc(t: ^testing.T) {
    Case :: struct {
        initial: string,
        offset: int,
        delete: Coord,
        insert: string,
        word_end: int,
    }
    cases := []Case{
        {"a\rX\nb\n", 2, 1, "", 4},
        {"a\n\u0301z next", 1, 1, "", 4},
        {"\u0301z next", 0, 0, "ab", 5},
        {"\U0001F469\U0001F4BB next", 4, 0, "\u200D", 16},
        {"\U0001F1FA\U0001F1F8\U0001F1EC\U0001F1E7", 8, 0, "\U0001F1E9", 20},
    }
    for c in cases {
        b := prep_buffer(c.initial)
        defer release_buffer(b)
        text_buffer_cursor_move_to_offset(b, c.offset)
        if c.delete != 0 {
            text_buffer_delete(b, .Grapheme, c.delete)
        } else {
            text_buffer_write_raw(b, transmute([]u8)c.insert)
        }
        cursor := b.cursor.offset
        for _ in 0 ..< 2 {
            text_buffer_cursor_move_to_offset(b, cursor)
            text_buffer_cursor_move_delta(b, .Word, 1)
            testing.expectf(t, b.cursor.offset == c.word_end, "%q forward got %d want %d", c.initial, b.cursor.offset, c.word_end)
            text_buffer_cursor_move_to_offset(b, cursor)
            text_buffer_cursor_move_delta(b, .Word, -1)
            testing.expectf(t, b.cursor.offset == 0, "%q backward got %d", c.initial, b.cursor.offset)
            text_buffer_undo(b)
            text_buffer_redo(b)
        }
    }
}

@(test)
test_undo_redo_after_cursor_movement :: proc(t: ^testing.T) {
    b := prep_buffer("first\nabcdefghij\nlast")
    defer release_buffer(b)
    text_buffer_cursor_move_to_offset(b, 11)
    before := buffer_state(b)
    defer state_free(&before)
    text_buffer_write_raw(b, transmute([]u8)string("\u0301"))
    offsets := []int{0, 9, 10, 11, 13, text_buffer_length(b)}
    for offset in offsets {
        text_buffer_cursor_move_to_offset(b, offset)
        after := buffer_state(b)
        defer state_free(&after)
        text_buffer_undo(b)
        us := buffer_state(b)
        defer state_free(&us)
        testing.expect(t, state_eq(&us, &before))
        assert_layout(t, b)
        text_buffer_redo(b)
        rs := buffer_state(b)
        defer state_free(&rs)
        testing.expect(t, state_eq(&rs, &after))
        assert_layout(t, b)
    }
}

@(test)
test_undo_redo_joining_deletions :: proc(t: ^testing.T) {
    Case :: struct{ prefix, removed, suffix: string }
    cases := []Case{
        {"a", "\n", "\u0301z"},
        {"a", "\r\n", "\u0301z"},
        {"a\u0308", "\n", "\u0301z"},
        {"\u1100", "\n", "\u1161z"},
        {"\U0001F469\u200D", "\n", "\U0001F4BBz"},
        {"\U0001F1FA", "\n", "\U0001F1F8z"},
        {"\u0600", "\n", "a"},
        {"\r", "X", "\nz"},
    }
    for c in cases {
        backward_cases := []bool{false, true}
    for backward in backward_cases {
            initial := strings_concat3(c.prefix, c.removed, c.suffix)
            defer delete(initial)
            b := prep_buffer(string(initial))
            defer release_buffer(b)
            offset := len(c.prefix) + (backward ? len(c.removed) : 0)
            text_buffer_cursor_move_to_offset(b, offset)
            before := buffer_state(b)
            defer state_free(&before)
            text_buffer_delete(b, .Grapheme, backward ? -1 : 1)
            expected := strings_concat2(c.prefix, c.suffix)
            defer delete(expected)
            assert_round_trip(t, b, &before, expected)
        }
    }
}

@(test)
test_undo_redo_joining_replacements_with_wrapping :: proc(t: ^testing.T) {
    Case :: struct{ prefix, removed, suffix: string }
    cases := []Case{{"abcde", "\n", "\u0301z"}, {"abcde\r", "X", "\nz"}}
    replacements := []string{"", "X", "\n", "X\nY"}
    for c in cases {
        for repl in replacements {
            initial := strings_concat3(c.prefix, c.removed, c.suffix)
            defer delete(initial)
            b := prep_buffer(string(initial))
            defer release_buffer(b)
            text_buffer_set_word_wrap(b, true)
            text_buffer_set_width(b, 4)
            text_buffer_cursor_move_to_offset(b, len(c.prefix))
            text_buffer_selection_update_offset(b, len(c.prefix) + len(c.removed))
            before := buffer_state(b)
            defer state_free(&before)
            text_buffer_write_raw(b, transmute([]u8)repl)
            expected := strings_concat3(c.prefix, repl, c.suffix)
            defer delete(expected)
            assert_round_trip(t, b, &before, expected)
        }
    }
}

@(test)
test_undo_redo_joining_insertions_at_both_edges :: proc(t: ^testing.T) {
    Case :: struct{ initial: string, offset: int, text, expected: string }
    cases := []Case{
        {"\u0301z", 0, "a\nb", "a\nb\u0301z"},
        {"a\rb", 2, "\n", "a\r\nb"},
        {"a\u0308z", 3, "\u0301", "a\u0308\u0301z"},
        {"\u0301z", 0, "ab", "ab\u0301z"},
        {"\U0001F469\U0001F4BBz", 4, "\u200D", "\U0001F469\u200D\U0001F4BBz"},
        {"\U0001F1FA\U0001F1F8\U0001F1EC\U0001F1E7", 8, "\U0001F1E9", "\U0001F1FA\U0001F1F8\U0001F1E9\U0001F1EC\U0001F1E7"},
        {"az", 1, "\u0301\n\u0600", "a\u0301\n\u0600z"},
    }
    for c in cases {
        b := prep_buffer(c.initial)
        defer release_buffer(b)
        text_buffer_cursor_move_to_offset(b, c.offset)
        before := buffer_state(b)
        defer state_free(&before)
        text_buffer_write_raw(b, transmute([]u8)c.text)
        assert_round_trip(t, b, &before, transmute([]u8)c.expected)
    }
}

@(test)
test_joining_edits_preserve_invalid_utf8 :: proc(t: ^testing.T) {
    data := []u8{'a', 0xE1, 0x80, 'z'}
    b := prep_buffer_bytes(data)
    defer release_buffer(b)
    text_buffer_cursor_move_to_offset(b, 3)
    before := buffer_state(b)
    defer state_free(&before)
    text_buffer_write_raw(b, transmute([]u8)string("\u0301"))
    expected := []u8{'a', 0xE1, 0x80, 0xCC, 0x81, 'z'}
    assert_round_trip(t, b, &before, expected)
}

@(test)
test_undo_redo_automatic_final_newline :: proc(t: ^testing.T) {
    crlf_cases := []bool{false, true}
    for crlf in crlf_cases {
        b := prep_buffer("")
        defer release_buffer(b)
        text_buffer_set_crlf(b, crlf)
        text_buffer_set_insert_final_newline(b, true)
        initial := buffer_state(b)
        defer state_free(&initial)
        texts := []string{"a", "b", "c"}
        for text in texts {
            text_buffer_write_canon(b, transmute([]u8)text)
        }
        expected := crlf ? "abc\r\n" : "abc\n"
        assert_round_trip(t, b, &initial, transmute([]u8)expected)
    }
}

@(test)
test_undo_redo_line_paste_after_typing :: proc(t: ^testing.T) {
    b := prep_buffer("tail")
    defer release_buffer(b)
    text_buffer_cursor_move_to_offset(b, 2)
    initial := buffer_state(b)
    defer state_free(&initial)
    text_buffer_write_canon(b, transmute([]u8)string("x"))
    clip := Clipboard{}
    clipboard_write(&clip, transmute([]u8)string("line\n"))
    clipboard_write_was_line_copy(&clip, true)
    text_buffer_paste(b, &clip, false)
    clipboard_destroy(&clip)
    assert_round_trip(t, b, &initial, transmute([]u8)string("line\ntaxil"))
}

@(test)
test_undo_redo_group_changes_wrap_width :: proc(t: ^testing.T) {
    initial := make([dynamic]u8, context.temp_allocator)
    for i in 0 ..< 8 do append(&initial, '\n')
    append(&initial, ..transmute([]u8)string("abcdef"))
    b := prep_buffer_bytes(initial[:])
    defer release_buffer(b)
    text_buffer_set_margin_enabled(b, true)
    text_buffer_set_word_wrap(b, true)
    text_buffer_set_width(b, 8)
    before := buffer_state(b)
    defer state_free(&before)
    ok := text_buffer_find_and_replace_all(b, "a", Search_Options{}, transmute([]u8)string("a\n"))
    testing.expect(t, ok)
    expected := make([dynamic]u8, context.temp_allocator)
    for i in 0 ..< 8 do append(&expected, '\n')
    append(&expected, ..transmute([]u8)string("a\nbcdef"))
    assert_round_trip(t, b, &before, expected[:])
}

@(test)
test_empty_edits_preserve_redo :: proc(t: ^testing.T) {
    b := prep_buffer("a")
    defer release_buffer(b)
    text_buffer_cursor_move_to_offset(b, 1)
    text_buffer_write_raw(b, transmute([]u8)string("b"))
    text_buffer_undo(b)
    text_buffer_write_raw(b, nil)
    text_buffer_delete(b, .Grapheme, 0)
    text_buffer_redo(b)
    got := text_buffer_flatten(b, context.temp_allocator)
    testing.expect(t, bytes.equal(got, transmute([]u8)string("ab")))
}

@(test)
test_undo_redo_deletion_run :: proc(t: ^testing.T) {
    Case :: struct{ initial: string, offset: int, deletes: []Coord, expected: string }
    cases := []Case{
        {"abcdef", 3, []Coord{-1, -1, -1}, "def"},
        {"abcdef", 3, []Coord{1, 1, 1}, "abc"},
        {"abcdef", 3, []Coord{-1, 1, -1}, "aef"},
        {"abcdef", 3, []Coord{1, -1, 1}, "abf"},
        {"a\nb\nc", 4, []Coord{-1, -1, -1}, "ac"},
        {"first\nab\ncd", 11, []Coord{-1, -1, -1, -1}, "first\na"},
        {"a\r\nb\r\nc", 1, []Coord{1, 1, 1}, "ac"},
        {"a\u0301\U0001F600\u754Cz", 0, []Coord{1, 1, 1}, "z"},
        {"a\u0301\U0001F600\u754Cz", 10, []Coord{-1, -1, -1}, "z"},
        {"abc", 0, []Coord{1, 1, 1, 1}, ""},
        {"a\n\u0301z", 1, []Coord{1, 1}, "a\u0301"},
        {"a\n\u0301z", 1, []Coord{1, -1}, "z"},
        {"a\n\u0301z", 2, []Coord{-1, 1}, "a\u0301"},
        {"a\n\u0301z", 2, []Coord{-1, -1}, "z"},
        {"a\r\n\u0301z\nq", 3, []Coord{-1, 1, 1, -1}, "q"},
    }
    for c in cases {
        b := prep_buffer(c.initial)
        defer release_buffer(b)
        text_buffer_set_crlf(b, strings_contains_byte(c.initial, '\r'))
        text_buffer_cursor_move_to_offset(b, c.offset)
        before := buffer_state(b)
        defer state_free(&before)
        for d in c.deletes {
            text_buffer_delete(b, .Grapheme, d)
            assert_layout(t, b)
        }
        assert_round_trip(t, b, &before, transmute([]u8)c.expected)
    }
}

@(test)
test_backspace_unindents_across_lines_in_one_undo :: proc(t: ^testing.T) {
    b := prep_buffer("first\n    ")
    defer release_buffer(b)
    text_buffer_set_word_wrap(b, true)
    text_buffer_set_width(b, 4)
    text_buffer_cursor_move_to_logical(b, POINT_MAX)
    before := buffer_state(b)
    defer state_free(&before)
    text_buffer_backspace_with_auto_unindent(b, .Grapheme)
    got := text_buffer_flatten(b, context.temp_allocator)
    testing.expect(t, bytes.equal(got, transmute([]u8)string("first\n")))
    text_buffer_backspace_with_auto_unindent(b, .Grapheme)
    assert_round_trip(t, b, &before, transmute([]u8)string("first"))
}

@(test)
test_undo_redo_selection_replacement :: proc(t: ^testing.T) {
    Case :: struct{ crlf: bool, beg, end: Coord, replacement, expected: string }
    cases := []Case{
        {false, 0, 1, "", "\tata\nlast"},
        {false, 1, 0, "X", "\taXta\nlast"},
        {true, 0, 1, "longer\nreplacement\n", "\talonger\r\nreplacement\r\nta\r\nlast"},
        {false, 0, 1, "\u754C\U0001F600", "\ta\u754C\U0001F600ta\nlast"},
    }
    for c in cases {
        initial := c.crlf ? "\talpha\r\nbeta\r\nlast" : "\talpha\nbeta\nlast"
        b := prep_buffer(string(initial))
        defer release_buffer(b)
        text_buffer_set_crlf(b, c.crlf)
        text_buffer_cursor_move_to_logical(b, Point{2, c.beg})
        text_buffer_selection_update_logical(b, Point{2, c.end})
        before := buffer_state(b)
        defer state_free(&before)
        text_buffer_write_raw(b, transmute([]u8)c.replacement)
        testing.expect(t, !text_buffer_has_selection(b))
        assert_round_trip(t, b, &before, transmute([]u8)c.expected)
    }
}

@(test)
test_undo_redo_overtype :: proc(t: ^testing.T) {
    Case :: struct{ initial: string, writes: []string, expected: string }
    cases := []Case{
        {"abcdef", []string{"XY", "Z"}, "aXYZef"},
        {"ab", []string{"XYZ", "!"}, "aXYZ!"},
        {"abcdef", []string{"X\nY", "Z"}, "aX\nYZef"},
        {"a\u754C\U0001F600z", []string{"x", "y"}, "axyz"},
    }
    for c in cases {
        b := prep_buffer(c.initial)
        defer release_buffer(b)
        text_buffer_set_overtype(b, true)
        text_buffer_cursor_move_to_offset(b, 1)
        before := buffer_state(b)
        defer state_free(&before)
        for w in c.writes {
            text_buffer_write_canon(b, transmute([]u8)w)
        }
        assert_round_trip(t, b, &before, transmute([]u8)c.expected)
    }
}

@(test)
test_undo_redo_multiple_steps :: proc(t: ^testing.T) {
    b := prep_buffer("a\nb\nc")
    defer release_buffer(b)
    first := buffer_state(b)
    defer state_free(&first)
    text_buffer_write_raw(b, transmute([]u8)string("prefix\n"))
    text_buffer_cursor_move_to_offset(b, 10)
    second := buffer_state(b)
    defer state_free(&second)
    text_buffer_write_raw(b, transmute([]u8)string("\nsuffix"))
    text_buffer_cursor_move_to_offset(b, 3)
    third := buffer_state(b)
    defer state_free(&third)
    text_buffer_write_raw(b, transmute([]u8)string("!"))
    last := buffer_state(b)
    defer state_free(&last)
    got := text_buffer_flatten(b, context.temp_allocator)
    testing.expect(t, bytes.equal(got, transmute([]u8)string("pre!fix\na\nb\nsuffix\nc")))

    undo_states := []^Buf_State{&third, &second, &first, &first}
    for st in undo_states {
        text_buffer_undo(b)
        cur := buffer_state(b)
        defer state_free(&cur)
        testing.expect(t, state_eq(&cur, st))
        assert_layout(t, b)
    }
    redo_states := []^Buf_State{&second, &third, &last, &last}
    for st in redo_states {
        text_buffer_redo(b)
        cur := buffer_state(b)
        defer state_free(&cur)
        testing.expect(t, state_eq(&cur, st))
        assert_layout(t, b)
    }
}

@(test)
test_undo_redo_branching :: proc(t: ^testing.T) {
    b := prep_buffer("tail")
    defer release_buffer(b)
    text_buffer_write_raw(b, transmute([]u8)string("a"))
    text_buffer_cursor_move_to_offset(b, 1)
    branch := buffer_state(b)
    defer state_free(&branch)
    text_buffer_write_raw(b, transmute([]u8)string("b"))
    text_buffer_undo(b)
    cur := buffer_state(b)
    defer state_free(&cur)
    testing.expect(t, state_eq(&cur, &branch))
    text_buffer_write_raw(b, transmute([]u8)string("x"))
    text_buffer_redo(b)
    got := text_buffer_flatten(b, context.temp_allocator)
    testing.expect(t, bytes.equal(got, transmute([]u8)string("axtail")))
    assert_round_trip(t, b, &branch, transmute([]u8)string("axtail"))
}

@(test)
test_undo_redo_replace_all :: proc(t: ^testing.T) {
    Case :: struct{ crlf: bool, pattern, replacement, expected: string }
    cases := []Case{
        {false, "cat", "lion", "lion\nlion lion\n"},
        {true, "cat", "", "\r\n \r\n"},
        {false, "^", ">", ">cat\n>cat cat\n"},
        {true, "(c)(at)", "$2$1", "atc\r\natc atc\r\n"},
    }
    for c in cases {
        initial := c.crlf ? "cat\r\ncat cat\r\n" : "cat\ncat cat\n"
        b := prep_buffer(string(initial))
        defer release_buffer(b)
        text_buffer_set_crlf(b, c.crlf)
        text_buffer_cursor_move_to_logical(b, Point{1, 1})
        before := buffer_state(b)
        defer state_free(&before)
        ok := text_buffer_find_and_replace_all(b, c.pattern, Search_Options{use_regex = true}, transmute([]u8)c.replacement)
        testing.expect(t, ok)
        assert_round_trip(t, b, &before, transmute([]u8)c.expected)
    }
}

@(test)
test_undo_redo_indentation :: proc(t: ^testing.T) {
    Case :: struct{ initial: string, direction: Coord, beg, end: Coord, expected: string }
    cases := []Case{
        {"a\nb\nc", 1, 0, 2, "\ta\n\tb\nc"},
        {"\ta\n\tb\nc", -1, 2, 0, "a\nb\nc"},
    }
    for c in cases {
        b := prep_buffer(c.initial)
        defer release_buffer(b)
        text_buffer_set_indent_with_tabs(b, true)
        text_buffer_cursor_move_to_logical(b, Point{0, c.beg})
        text_buffer_selection_update_logical(b, Point{0, c.end})
        before := buffer_state(b)
        defer state_free(&before)
        text_buffer_indent_change(b, c.direction)
        assert_round_trip(t, b, &before, transmute([]u8)c.expected)
    }
}

@(test)
test_undo_redo_move_lines :: proc(t: ^testing.T) {
    Case :: struct{ crlf: bool, beg, end: Coord, direction: Move_Line_Direction, expected: string }
    cases := []Case{
        {false, 1, 2, .Up, "bb\ncc\naa\ndd\n"},
        {true, 2, 1, .Down, "aa\r\ndd\r\nbb\r\ncc\r\n"},
    }
    for c in cases {
        initial := c.crlf ? "aa\r\nbb\r\ncc\r\ndd\r\n" : "aa\nbb\ncc\ndd\n"
        b := prep_buffer(string(initial))
        defer release_buffer(b)
        text_buffer_set_crlf(b, c.crlf)
        text_buffer_cursor_move_to_logical(b, Point{1, c.beg})
        text_buffer_selection_update_logical(b, Point{1, c.end})
        before := buffer_state(b)
        defer state_free(&before)
        text_buffer_move_selected_lines(b, c.direction)
        assert_round_trip(t, b, &before, transmute([]u8)c.expected)
    }

    Auto_Case :: struct{ y: Coord, direction: Move_Line_Direction, expected: string }
    auto_cases := []Auto_Case{
        {1, .Down, "  a\nb\n  \n"},
        {2, .Up, "  a\nb\n\n"},
    }
    for c in auto_cases {
        b := prep_auto_indent("  a\nb\n")
        defer release_buffer(b)
        text_buffer_cursor_move_to_offset(b, 3)
        text_buffer_write_canon(b, transmute([]u8)string("\n"))
        text_buffer_cursor_move_to_logical(b, Point{0, c.y})
        before := buffer_state(b)
        defer state_free(&before)
        text_buffer_move_selected_lines(b, c.direction)
        assert_round_trip(t, b, &before, transmute([]u8)c.expected)
    }
}

@(test)
test_undo_redo_uses_current_layout :: proc(t: ^testing.T) {
    b := prep_buffer("\tabcdefghij\nlast")
    defer release_buffer(b)
    before := buffer_state(b)
    defer state_free(&before)
    ok := text_buffer_find_and_replace_all(b, "a", Search_Options{}, transmute([]u8)string("\talpha\n"))
    testing.expect(t, ok)
    after := buffer_state(b)
    defer state_free(&after)

    Settings :: struct{ wrap: bool, width: Coord, tab: Coord }
    settings := []Settings{Settings{true, 4, 4}, Settings{true, 8, 8}, Settings{false, 20, 4}}
    for s in settings {
        text_buffer_set_word_wrap(b, s.wrap)
        text_buffer_set_width(b, s.width)
        text_buffer_set_tab_size(b, s.tab)

        text_buffer_undo(b)
        cur := buffer_state(b)
        defer state_free(&cur)
        testing.expect(t, state_eq(&cur, &before))
        assert_layout(t, b)

        text_buffer_set_word_wrap(b, true)
        text_buffer_set_width(b, 6)
        text_buffer_set_tab_size(b, 2)

        text_buffer_redo(b)
        cur2 := buffer_state(b)
        defer state_free(&cur2)
        testing.expect(t, state_eq(&cur2, &after))
        assert_layout(t, b)
    }
}

@(test)
test_undo_redo_multiline_replacement_with_wrapping :: proc(t: ^testing.T) {
    trailing_cases := []bool{false, true}
    for trailing_newline in trailing_cases {
        eof_cases := []bool{false, true}
        for delete_to_eof in eof_cases {
            original := strings_concat2("abcd\nefgh\nijkl\nmnop\nuntouched suffix", trailing_newline ? "\n" : "")
            defer delete(original)
            b := prep_buffer(string(original))
            defer release_buffer(b)
            text_buffer_set_word_wrap(b, true)
            text_buffer_set_width(b, 4)
            text_buffer_cursor_move_to_offset(b, 1)
            end := delete_to_eof ? len(original) : 17
            text_buffer_selection_update_offset(b, end)
            before := buffer_state(b)
            defer state_free(&before)
            text_buffer_write_raw(b, transmute([]u8)string("XX\n\tY"))
            expected := strings_concat2("aXX\n\tY", string(original[end:]))
            defer delete(expected)
            assert_round_trip(t, b, &before, expected)
        }
    }
}

@(test)
test_undo_redo_newline_format :: proc(t: ^testing.T) {
    crlf_cases := []bool{false, true}
    for crlf in crlf_cases {
        normalized := crlf ? "a\nb\nc" : "a\r\nb\r\nc"
        b := prep_buffer("a\r\nb\nc")
        defer release_buffer(b)
        text_buffer_set_crlf(b, crlf)
        text_buffer_cursor_move_to_logical(b, Point{1, 1})
        text_buffer_selection_update_logical(b, Point{1, 2})
        initial := buffer_state(b)
        defer state_free(&initial)
        text_buffer_normalize_newlines(b, !crlf)
        testing.expect(t, text_buffer_is_dirty(b))
        cur := buffer_state(b)
        defer state_free(&cur)
        testing.expect(t, state_eq(&cur, &initial))
        testing.expect(t, text_buffer_is_crlf(b) == !crlf)
        out := buf_write_file_bytes(b)
        defer delete(out)
        testing.expectf(t, bytes.equal(out, transmute([]u8)normalized), "normalized got %q", string(out))

        text_buffer_undo(b)
        testing.expect(t, text_buffer_is_dirty(b))
        cur2 := buffer_state(b)
        defer state_free(&cur2)
        testing.expect(t, state_eq(&cur2, &initial))
        testing.expect(t, text_buffer_is_crlf(b) == crlf)
        out2 := buf_write_file_bytes(b)
        defer delete(out2)
        testing.expect(t, bytes.equal(out2, transmute([]u8)string("a\r\nb\nc")))
        testing.expect(t, !text_buffer_is_dirty(b))

        text_buffer_redo(b)
        testing.expect(t, text_buffer_is_crlf(b) == !crlf)
        out3 := buf_write_file_bytes(b)
        defer delete(out3)
        testing.expect(t, bytes.equal(out3, transmute([]u8)normalized))

        text_buffer_normalize_newlines(b, !crlf)
        text_buffer_undo(b)
        out4 := buf_write_file_bytes(b)
        defer delete(out4)
        testing.expect(t, bytes.equal(out4, transmute([]u8)string("a\r\nb\nc")))
    }
}

@(test)
test_newline_format_interleaves_with_text_history :: proc(t: ^testing.T) {
    b := prep_buffer("tail")
    defer release_buffer(b)
    initial := buffer_state(b)
    defer state_free(&initial)
    text_buffer_write_raw(b, transmute([]u8)string("x\n"))
    first := buffer_state(b)
    defer state_free(&first)
    text_buffer_normalize_newlines(b, true)
    text_buffer_write_raw(b, transmute([]u8)string("y\n"))
    last := buffer_state(b)
    defer state_free(&last)
    testing.expect(t, bytes.equal(last.text, transmute([]u8)string("x\ny\r\ntail")))

    text_buffer_undo(b)
    cur := buffer_state(b)
    defer state_free(&cur)
    testing.expect(t, state_eq(&cur, &first))
    out := buf_write_file_bytes(b)
    defer delete(out)
    testing.expect(t, bytes.equal(out, transmute([]u8)string("x\r\ntail")))

    text_buffer_undo(b)
    cur2 := buffer_state(b)
    defer state_free(&cur2)
    testing.expect(t, state_eq(&cur2, &first))
    out2 := buf_write_file_bytes(b)
    defer delete(out2)
    testing.expect(t, bytes.equal(out2, transmute([]u8)string("x\ntail")))

    text_buffer_undo(b)
    cur3 := buffer_state(b)
    defer state_free(&cur3)
    testing.expect(t, state_eq(&cur3, &initial))
    testing.expect(t, !text_buffer_is_crlf(b))

    text_buffer_redo(b)
    cur4 := buffer_state(b)
    defer state_free(&cur4)
    testing.expect(t, state_eq(&cur4, &first))

    text_buffer_redo(b)
    testing.expect(t, text_buffer_is_crlf(b))

    text_buffer_redo(b)
    cur5 := buffer_state(b)
    defer state_free(&cur5)
    testing.expect(t, state_eq(&cur5, &last))
    out3 := buf_write_file_bytes(b)
    defer delete(out3)
    testing.expect(t, bytes.equal(out3, transmute([]u8)string("x\r\ny\r\ntail")))
    assert_layout(t, b)
}

@(test)
test_changing_newline_format_discards_redo :: proc(t: ^testing.T) {
    b := prep_buffer("a\r\nb\n")
    defer release_buffer(b)
    text_buffer_normalize_newlines(b, true)
    text_buffer_undo(b)
    text_buffer_normalize_newlines(b, false)
    text_buffer_redo(b)
    testing.expect(t, !text_buffer_is_crlf(b))
    out := buf_write_file_bytes(b)
    defer delete(out)
    testing.expect(t, bytes.equal(out, transmute([]u8)string("a\nb\n")))
}

@(test)
test_replace_all_at_end_of_text :: proc(t: ^testing.T) {
    final_cases := []bool{false, true}
    for final_newline in final_cases {
        expected := final_newline ? "FooFoo FooFoo\n" : "FooFoo FooFoo"
        b := prep_buffer("foo foo")
        defer release_buffer(b)
        text_buffer_set_insert_final_newline(b, final_newline)
        before := buffer_state(b)
        defer state_free(&before)
        ok := text_buffer_find_and_replace_all(b, "foo", Search_Options{}, transmute([]u8)string("FooFoo"))
        testing.expect(t, ok)
        assert_round_trip(t, b, &before, transmute([]u8)expected)
    }
}

@(test)
test_find_after_edit_without_match :: proc(t: ^testing.T) {
    b := prep_buffer("bar ")
    defer release_buffer(b)
    ok := text_buffer_find_and_select(b, "foo", Search_Options{})
    testing.expect(t, ok)
    testing.expect(t, !text_buffer_has_selection(b))

    ok = text_buffer_find_and_replace(b, "foo", Search_Options{}, transmute([]u8)string("x"))
    testing.expect(t, ok)
    got := text_buffer_flatten(b, context.temp_allocator)
    testing.expect(t, bytes.equal(got, transmute([]u8)string("bar ")))

    text_buffer_write_raw(b, transmute([]u8)string("foo foo "))

    expected := [][2]int{{0, 3}, {4, 7}, {0, 3}}
    for e in expected {
        ok = text_buffer_find_and_select(b, "foo", Search_Options{})
        testing.expect(t, ok)
        beg, end, has := text_buffer_selection_range(b)
        testing.expectf(t, has && beg.offset == e[0] && end.offset == e[1], "got %d:%d want %d:%d", beg.offset, end.offset, e[0], e[1])
    }
}

@(test)
test_replace_at_end_wraps_to_first_match :: proc(t: ^testing.T) {
    b := prep_buffer("foo foo")
    defer release_buffer(b)
    ok1 := text_buffer_find_and_select(b, "foo", Search_Options{})
    ok2 := text_buffer_find_and_select(b, "foo", Search_Options{})
    ok3 := text_buffer_find_and_replace(b, "foo", Search_Options{}, transmute([]u8)string("Foo"))
    testing.expect(t, ok1 && ok2 && ok3)
    got := text_buffer_flatten(b, context.temp_allocator)
    testing.expect(t, bytes.equal(got, transmute([]u8)string("foo Foo")))
    beg, end, has := text_buffer_selection_range(b)
    testing.expect(t, has && beg.offset == 0 && end.offset == 3)
}

@(test)
test_replace_one_zero_width :: proc(t: ^testing.T) {
    b := prep_buffer("a\nb\n")
    defer release_buffer(b)
    text_buffer_set_insert_final_newline(b, true)
    for _ in 0 ..< 6 {
        ok := text_buffer_find_and_replace(b, "$", Search_Options{use_regex = true}, transmute([]u8)string("x"))
        testing.expect(t, ok)
    }
    got := text_buffer_flatten(b, context.temp_allocator)
    testing.expectf(t, bytes.equal(got, transmute([]u8)string("axx\nbxx\nx\n")), "got %q", string(got))
}

@(test)
test_replace_all_zero_width :: proc(t: ^testing.T) {
    b := prep_buffer("a\nb\n")
    defer release_buffer(b)
    text_buffer_set_insert_final_newline(b, true)
    ok := text_buffer_find_and_replace_all(b, "$", Search_Options{use_regex = true}, transmute([]u8)string("x"))
    testing.expect(t, ok)
    got := text_buffer_flatten(b, context.temp_allocator)
    testing.expectf(t, bytes.equal(got, transmute([]u8)string("ax\nbx\nx\n")), "got %q", string(got))
}

strings_concat2 :: proc(a, b: string) -> []u8 {
    out := make([]u8, len(a) + len(b))
    copy(out[:len(a)], transmute([]u8)a)
    copy(out[len(a):], transmute([]u8)b)
    return out
}

strings_concat3 :: proc(a, b, c: string) -> []u8 {
    out := make([]u8, len(a) + len(b) + len(c))
    copy(out[:len(a)], transmute([]u8)a)
    copy(out[len(a):len(a) + len(b)], transmute([]u8)b)
    copy(out[len(a) + len(b):], transmute([]u8)c)
    return out
}

strings_contains_byte :: proc(s: string, b: u8) -> bool {
    return strings.index_byte(s, b) >= 0
}
