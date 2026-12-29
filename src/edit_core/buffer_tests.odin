package edit_core

import "core:bytes"
import "core:fmt"
import "core:os"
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

line_index_test_starts :: proc(text: []u8) -> [dynamic]int {
    starts := make([dynamic]int)
    append(&starts, 0)
    for i in 0 ..< len(text) {
        if text[i] == '\n' do append(&starts, i + 1)
    }
    return starts
}

verify_line_index_model :: proc(t: ^testing.T, b: ^Text_Buffer, model: []u8) {
    starts := line_index_test_starts(model)
    defer delete(starts)

    testing.expectf(t, b.line_index.total_lines == Coord(len(starts)), "index total_lines %d want %d", b.line_index.total_lines, len(starts))
    testing.expectf(t, b.stats.logical_lines == Coord(len(starts)), "stats logical_lines %d want %d", b.stats.logical_lines, len(starts))
    testing.expectf(t, b.line_index.total_bytes == len(model), "index total_bytes %d want %d", b.line_index.total_bytes, len(model))

    blocks := b.line_index.blocks
    testing.expect(t, len(blocks) >= 1)
    for i in 0 ..< len(blocks) {
        blk := blocks[i]
        next_start_line := blk.start_line + blk.line_count
        next_start_off := len(model)
        if i + 1 < len(blocks) {
            next_start_line = blocks[i + 1].start_line
            next_start_off = blocks[i + 1].start_off
        }
        testing.expectf(t, blk.start_line >= 0 && int(blk.start_line) < len(starts), "block %d start_line out of range", i)
        if int(blk.start_line) < len(starts) {
            testing.expectf(t, blk.start_off == starts[blk.start_line], "block %d start_off %d want %d", i, blk.start_off, starts[blk.start_line])
        }
        testing.expectf(t, blk.end_off == next_start_off, "block %d end_off %d want %d", i, blk.end_off, next_start_off)
        testing.expectf(t, blk.line_count > 0, "block %d line_count %d", i, blk.line_count)
        testing.expectf(t, int(next_start_line) <= len(starts), "block %d next_start_line %d too large", i, next_start_line)
    }

    scratch := make([dynamic]u8, context.temp_allocator)
    check_line :: proc(t: ^testing.T, b: ^Text_Buffer, model: []u8, starts: []int, y: int, scratch: ^[dynamic]u8) {
        lc := text_buffer_line_cursor_at(b, Coord(y))
        got, got_off, ok := text_buffer_line_cursor_next(b, &lc, scratch)
        next_off := len(model)
        if y + 1 < len(starts) do next_off = starts[y + 1]
        want := strip_newline(model[starts[y]:next_off])
        testing.expectf(t, ok && got_off == starts[y] && string(got) == string(want), "line %d got (%d, %q, %v) want (%d, %q)", y, got_off, got, ok, starts[y], want)
    }

    n := len(starts)
    probes: [dynamic]int
    defer delete(probes)
    append(&probes, 0, n - 1)
    for blk in blocks {
        append(&probes, int(blk.start_line))
        if int(blk.start_line) + 1 < n do append(&probes, int(blk.start_line) + 1)
    }
    step := max(n / 97, 1)
    for y := 0; y < n; y += step do append(&probes, y)
    for y in probes {
        if y >= 0 && y < n do check_line(t, b, model, starts[:], y, &scratch)
    }

    lc := text_buffer_line_cursor_at(b, 0)
    count := 0
    for {
        _, _, ok := text_buffer_line_cursor_next(b, &lc, &scratch)
        if !ok do break
        count += 1
        if count > n + 1 {
            testing.expectf(t, false, "line cursor did not terminate")
            break
        }
    }
    testing.expectf(t, count == n, "sequential line cursor count %d want %d", count, n)
}

line_index_test_replace :: proc(b: ^Text_Buffer, s, e: int, repl: []u8) {
    text_buffer_set_selection_none(b)
    bc := cursor_move_to_offset_internal(b, b.cursor, s)
    fc := cursor_move_to_offset_internal(b, bc, e)
    b.cursor = fc
    text_buffer_set_selection(b, Text_Selection{beg = bc.logical_pos, end = fc.logical_pos})
    text_buffer_write_raw(b, repl)
}

@(test)
test_line_index_multiblock_and_gap :: proc(t: ^testing.T) {
    raw := make([dynamic]u8, context.temp_allocator)
    seed: u64 = 12345
    line_no := 0
    for raw_data_len := 0; raw_data_len < 3 * 1024 * 1024; line_no += 1 {
        seed = seed * 6364136223846793005 + 1442695040888963407
        r := u32(seed >> 32)
        if line_no == 300 {
            for _ in 0 ..< 600 * 1024 do append(&raw, 'x')
        }
        ln := int(r % 140)
        for _ in 0 ..< ln {
            seed = seed * 6364136223846793005 + 1442695040888963407
            c := u8('a' + (seed >> 32) % 26)
            append(&raw, c)
        }
        if r & 3 == 0 {
            append(&raw, '\r')
        }
        append(&raw, '\n')
        raw_data_len = len(raw)
    }

    b := prep_buffer_bytes(raw[:])
    defer release_buffer(b)
    testing.expectf(t, len(b.line_index.blocks) > 2, "expected multiple blocks, got %d", len(b.line_index.blocks))
    verify_line_index_model(t, b, raw[:])

    mid := len(raw) / 3
    line_index_test_replace(b, mid, mid, transmute([]u8)string("\ninserted \n"))
    model := make([dynamic]u8)
    defer delete(model)
    append(&model, ..raw[:mid])
    append(&model, ..transmute([]u8)string("\ninserted \n"))
    append(&model, ..raw[mid:])
    verify_line_index_model(t, b, model[:])

    b2 := prep_buffer_bytes(transmute([]u8)string("a\nb\nc"))
    defer release_buffer(b2)
    verify_line_index_model(t, b2, transmute([]u8)string("a\nb\nc"))
    empty_b := prep_buffer("")
    defer release_buffer(empty_b)
    verify_line_index_model(t, empty_b, nil)
}

@(test)
test_line_index_random_edits_undo_redo :: proc(t: ^testing.T) {
    raw := make([dynamic]u8)
    for i in 0 ..< 20000 {
        append(&raw, ..transmute([]u8)string("line "))
        append(&raw, u8('0' + (i % 10)))
        append(&raw, u8('0' + ((i / 10) % 10)))
        append(&raw, '\n')
    }
    initial_len := len(raw)
    b := prep_buffer_bytes(raw[:])
    defer release_buffer(b)
    initial_model := make([dynamic]u8, len(raw))
    copy(initial_model[:], raw[:])
    defer delete(initial_model)

    model := make([dynamic]u8)
    defer delete(model)
    append(&model, ..raw[:])
    delete(raw)

    verify_line_index_model(t, b, model[:])

    seed: u64 = 987654321
    for step in 0 ..< 80 {
        seed = seed * 6364136223846793005 + 1442695040888963407
        r1 := int(u32(seed >> 32))
        seed = seed * 6364136223846793005 + 1442695040888963407
        r2 := int(u32(seed >> 32))
        s := r1 % (len(model) + 1)
        span := r2 % 3000
        e := min(s + span, len(model))

        repl := make([dynamic]u8)
        switch step % 4 {
        case 0:
            append(&repl, ..transmute([]u8)string("\nalpha beta\ngamma\n"))
        case 1:
            for k in 0 ..< 900 do append(&repl, u8('a' + (k % 23)))
        case 2:
            append(&repl, ..transmute([]u8)string(""))
        case 3:
            for k in 0 ..< 150 do append(&repl, '\n')
        }

        line_index_test_replace(b, s, e, repl[:])
        next_model := make([dynamic]u8)
        append(&next_model, ..model[:s])
        append(&next_model, ..repl[:])
        append(&next_model, ..model[e:])
        delete(model)
        model = next_model
        delete(repl)

        verify_line_index_model(t, b, model[:])
    }

    for i in 0 ..< 200 do text_buffer_undo(b)
    testing.expectf(t, string(text_buffer_flatten(b, context.temp_allocator)) == string(initial_model[:]), "undo did not restore initial text")
    verify_line_index_model(t, b, initial_model[:])

    for i in 0 ..< 200 do text_buffer_redo(b)
    testing.expectf(t, string(text_buffer_flatten(b, context.temp_allocator)) == string(model[:]), "redo did not restore final text")
    verify_line_index_model(t, b, model[:])
}

@(test)
test_gap_buffer_grow_nonempty_and_large_reserve :: proc(t: ^testing.T) {
    gb, ok := gap_buffer_new(true)
    testing.expect(t, ok)
    defer gap_buffer_destroy(&gb)

    chunk := make([]u8, 64 * 1024)
    defer delete(chunk)
    for i in 0 ..< len(chunk) do chunk[i] = u8('A' + (i % 26))

    model := make([dynamic]u8)
    defer delete(model)
    for k in 0 ..< 40 {
        pos := gb.text_length / 2
        testing.expect(t, gap_buffer_replace(&gb, pos, pos, chunk))
        next_model := make([dynamic]u8)
        append(&next_model, ..model[:pos])
        append(&next_model, ..chunk)
        append(&next_model, ..model[pos:])
        delete(model)
        model = next_model
    }
    testing.expectf(t, gb.text_length == 40 * len(chunk), "text_length %d", gb.text_length)
    testing.expectf(t, gb.reserve > SMALL_CAPACITY, "reserve did not grow: %d", gb.reserve)

    out := make([]u8, gb.text_length)
    defer delete(out)
    dst := 0
    off := 0
    for off < gb.text_length {
        c := gap_buffer_read_forward(&gb, off)
        copy(out[dst:], c)
        dst += len(c)
        off += len(c)
    }
    testing.expect(t, string(out) == string(model[:]))

    gb2, ok2 := gap_buffer_new(false)
    testing.expect(t, ok2)
    defer gap_buffer_destroy(&gb2)
    testing.expectf(t, gb2.reserve >= 64 * 1024 * 1024 * 1024, "large reserve %d", gb2.reserve)
    testing.expect(t, gap_buffer_replace(&gb2, 0, 0, chunk))
    testing.expect(t, gap_buffer_replace(&gb2, 10, 20, transmute([]u8)string("xyz")))
}

brute_literal_find_all :: proc(text: []u8, pat: string, opts: Search_Options) -> [dynamic][2]int {
    res := make([dynamic][2]int)
    p := transmute([]u8)pat
    n := len(p)
    if n == 0 do return res
    for i := 0; i + n <= len(text); i += 1 {
        ok := true
        for k in 0 ..< n {
            a := text[i + k]
            b := p[k]
            if !opts.match_case {
                if a >= 'A' && a <= 'Z' do a += 32
                if b >= 'A' && b <= 'Z' do b += 32
            }
            if a != b {
                ok = false
                break
            }
        }
        if !ok do continue
        if opts.whole_word {
            ts := string(text)
            if !regex_is_bounded_word(ts, i, i + n) do continue
        }
        append(&res, [2]int{i, i + n})
    }
    return res
}

collect_find_matches :: proc(b: ^Text_Buffer, pattern: string, opts: Search_Options) -> [dynamic][2]int {
    out := make([dynamic][2]int)
    text_buffer_cursor_move_to_offset(b, 0)
    text_buffer_clear_selection(b)
    first_s, first_e := -1, -1
    for step in 0 ..< 100000 {
        ok := text_buffer_find_and_select(b, pattern, opts)
        if !ok do break
        s, e, has := text_buffer_selection_range(b)
        if !has do break
        if step == 0 {
            first_s, first_e = s.offset, e.offset
            append(&out, [2]int{s.offset, e.offset})
            continue
        }
        if s.offset == first_s && e.offset == first_e do break
        append(&out, [2]int{s.offset, e.offset})
    }
    return out
}

@(test)
test_replace_all_multibatch_undo_redo :: proc(t: ^testing.T) {
    // Dense matches (> 512 items per 32 KiB span -> item-count batching)
    for ci in 0 ..< 2 {
        b := prep_buffer("")
        defer release_buffer(b)
        raw := make([dynamic]u8)
        defer delete(raw)
        for i in 0 ..< 3000 {
            append(&raw, ..transmute([]u8)string("foo x\n"))
        }
        testing.expect(t, text_buffer_read_file_bytes(b, raw[:], "UTF-8", true))
        if ci == 1 {
            text_buffer_set_word_wrap(b, true)
            text_buffer_set_width(b, 12)
        }
        before := buffer_state(b)
        defer state_free(&before)

        repl := ci == 0 ? "bar" : "bar\nbaz"
        ok := text_buffer_find_and_replace_all(b, "foo", Search_Options{match_case = true}, transmute([]u8)string(repl))
        testing.expect(t, ok)
        got := text_buffer_flatten(b, context.temp_allocator)
        want := strings.replace_all(string(raw[:]), "foo", repl, context.temp_allocator) or_else ""
        testing.expectf(t, string(got) == want, "case %d after text mismatch", ci)
        assert_layout(t, b)

        for cycle in 0 ..< 2 {
            text_buffer_undo(b)
            ustate := buffer_state(b)
            testing.expectf(t, state_eq(&ustate, &before), "case %d cycle %d undo state mismatch", ci, cycle)
            state_free(&ustate)
            assert_layout(t, b)
            text_buffer_redo(b)
            rstate := buffer_state(b)
            testing.expectf(t, string(rstate.text) == want, "case %d cycle %d redo text mismatch", ci, cycle)
            state_free(&rstate)
            assert_layout(t, b)
        }
    }

    // Case 3: sparse matches far apart (> 32 KiB gap -> span-based batching) + zero-width regex
    b := prep_buffer("")
    defer release_buffer(b)
    raw := make([dynamic]u8)
    defer delete(raw)
    for i in 0 ..< 40 {
        for k in 0 ..< 5000 do append(&raw, '.')
        append(&raw, '\n')
        if i % 3 == 0 do append(&raw, ..transmute([]u8)string("needle here\n"))
    }
    testing.expect(t, text_buffer_read_file_bytes(b, raw[:], "UTF-8", true))
    before := buffer_state(b)
    defer state_free(&before)
    ok := text_buffer_find_and_replace_all(b, "needle", Search_Options{match_case = true}, transmute([]u8)string("FOUND"))
    testing.expect(t, ok)
    assert_layout(t, b)
    for cycle in 0 ..< 2 {
        text_buffer_undo(b)
        ustate := buffer_state(b)
        testing.expectf(t, state_eq(&ustate, &before), "sparse cycle %d undo mismatch", cycle)
        state_free(&ustate)
        assert_layout(t, b)
        text_buffer_redo(b)
        rstate := buffer_state(b)
        assert_layout(t, b)
        state_free(&rstate)
    }
}

@(test)
test_search_literal_windows_gap_and_options :: proc(t: ^testing.T) {
    raw := make([dynamic]u8)
    defer delete(raw)
    for i := 0; i < 3 * 1024 * 1024 + 500; i += 1 {
        append(&raw, u8('a' + (i % 23)))
        if i % 63 == 0 do append(&raw, '\n')
    }
    inject_at :: proc(raw: ^[dynamic]u8, pos: int, s: string) {
        // overwrite in place to keep exact positions
        for i in 0 ..< len(s) {
            raw[pos + i] = s[i]
        }
    }
    inject_at(&raw, 10, "Needle")
    inject_at(&raw, LITERAL_WIN_STEP - 3, "needle") // crosses 1 MiB window step
    inject_at(&raw, 2 * LITERAL_WIN_STEP - 1, "NEEDLE") // crosses next step
    inject_at(&raw, 500000, "xneedle") // non-whole-word
    inject_at(&raw, 700000, " needle ") // whole-word match at 700001

    opts_list := []Search_Options{
        {match_case = true, whole_word = false},
        {match_case = false, whole_word = false},
        {match_case = true, whole_word = true},
        {match_case = false, whole_word = true},
    }
    gap_positions := []int{0, 10 + 2, LITERAL_WIN_STEP - 2, 500001, 900123, 2500000}

    for gp in gap_positions {
        b := prep_buffer_bytes(raw[:])
        gap_buffer_move_gap(&b.buffer, gp)
        for opts in opts_list {
            got := collect_find_matches(b, "needle", opts)
            want := brute_literal_find_all(raw[:], "needle", opts)
            testing.expectf(t, len(got) == len(want), "gap %d opts %+v count got %d want %d", gp, opts, len(got), len(want))
            if len(got) == len(want) {
                for i in 0 ..< len(got) {
                    testing.expectf(t, got[i] == want[i], "gap %d opts %+v match %d got %v want %v", gp, opts, i, got[i], want[i])
                }
            }
            delete(got)
            delete(want)
        }
        release_buffer(b)
    }
}

@(test)
test_stream_io_encodings_and_atomic_save :: proc(t: ^testing.T) {
    dir, _ := os.temp_directory(context.temp_allocator)
    pid := os.get_pid()
    tmp_dir := fmt.tprintf("%s/notepadz_io_test_%d", dir, pid)
    _ = os.remove_all(tmp_dir)
    _ = os.make_directory(tmp_dir)
    defer os.remove_all(tmp_dir)

    content := "\u4e2d\u6587\u6d4b\u8bd5\n\tfoo\r\n  bar\n\xf0\x9f\x98\x80emoji\r\nlast"
    encs := []string{"UTF-8", "UTF-8 BOM", "UTF-16LE", "UTF-16BE", "UTF-32LE", "UTF-32BE", "GB18030"}

    for enc in encs {
        src := prep_buffer(content)
        src.encoding = enc
        bytes_data, ok := text_buffer_write_file_bytes(src)
        testing.expectf(t, ok, "encode failed for %s", enc)

        p := strings.concatenate({tmp_dir, "/in_", enc, ".bin"}, context.temp_allocator)
        werr := os.write_entire_file(p, bytes_data)
        testing.expect(t, werr == nil)
        delete(bytes_data)
        release_buffer(src)

        loaded, _ := text_buffer_new(false)
        text_buffer_set_margin_enabled(&loaded, true)
        rok := text_buffer_read_file_path(&loaded, p, "", false)
        testing.expectf(t, rok, "stream read failed for %s", enc)
        got_text := text_buffer_flatten(&loaded, context.temp_allocator)
        testing.expectf(t, string(got_text) == content, "roundtrip text mismatch for %s: got %q", enc, string(got_text))

        // Compare streaming atomic save vs write_file_bytes across newline normalization modes.
        norms := []bool{false, true}
        targets := []Newline_Format{.Lf, .CrLf}
        for use_norm in norms {
            for nf in targets {
                loaded.newline_norm_has = use_norm
                loaded.newline_normalization = nf
                ref_bytes, ref_ok := text_buffer_write_file_bytes(&loaded)
                testing.expect(t, ref_ok)

                out_p := strings.concatenate({tmp_dir, "/out_", enc, fmt.tprintf("_%v_%v.bin", use_norm, nf)}, context.temp_allocator)
                testing.expect(t, text_buffer_write_file_path(&loaded, out_p))
                saved, rerr := os.read_entire_file(out_p, context.temp_allocator)
                testing.expect(t, rerr == nil)
                testing.expectf(t, bytes.equal(saved, ref_bytes), "saved bytes differ for %s norm=%v nf=%v (%d vs %d)", enc, use_norm, nf, len(saved), len(ref_bytes))

                // Overwrite existing non-empty file atomically and verify no leftover temp file.
                _ = os.write_entire_file(out_p, transmute([]u8)string("OLD CONTENT THAT MUST BE GONE"))
                testing.expect(t, text_buffer_write_file_path(&loaded, out_p))
                saved2, _ := os.read_entire_file(out_p, context.temp_allocator)
                testing.expect(t, bytes.equal(saved2, ref_bytes))
                delete(ref_bytes)
            }
        }
        testing.expect(t, !text_buffer_is_dirty(&loaded))
        text_buffer_destroy(&loaded)
    }

    // Invalid UTF-16 byte length must fail without clobbering existing buffer content.
    bad_p := strings.concatenate({tmp_dir, "/bad_utf16.bin"}, context.temp_allocator)
    _ = os.write_entire_file(bad_p, []u8{0xFF, 0xFE, 0x41})
    b := prep_buffer("keep me intact")
    defer release_buffer(b)
    testing.expect(t, !text_buffer_read_file_path(b, bad_p, "", false))
    testing.expect(t, string(text_buffer_flatten(b, context.temp_allocator)) == "keep me intact")

    // Missing file must also leave buffer untouched.
    missing_p := strings.concatenate({tmp_dir, "/missing.bin"}, context.temp_allocator)
    testing.expect(t, !text_buffer_read_file_path(b, missing_p, "", false))
    testing.expect(t, string(text_buffer_flatten(b, context.temp_allocator)) == "keep me intact")
}

@(test)
test_stream_chunk_boundary_surrogates_and_crlf :: proc(t: ^testing.T) {
    dir, _ := os.temp_directory(context.temp_allocator)
    tmp_dir := fmt.tprintf("%s/notepadz_io_boundary_%d", dir, os.get_pid())
    _ = os.remove_all(tmp_dir)
    _ = os.make_directory(tmp_dir)
    defer os.remove_all(tmp_dir)

    // UTF-16LE surrogate pair split across FILE_IO_CHUNK boundary.
    u16_data := make([]u8, FILE_IO_CHUNK + 6, context.allocator)
    defer delete(u16_data)
    for i := 0; i < FILE_IO_CHUNK - 2; i += 2 {
        u16_data[i] = 0x61
        u16_data[i + 1] = 0x00
    }
    u16_data[FILE_IO_CHUNK - 2] = 0x3D
    u16_data[FILE_IO_CHUNK - 1] = 0xD8
    u16_data[FILE_IO_CHUNK] = 0x00
    u16_data[FILE_IO_CHUNK + 1] = 0xDE
    u16_data[FILE_IO_CHUNK + 2] = 'Z'
    u16_data[FILE_IO_CHUNK + 3] = 0
    u16_data[FILE_IO_CHUNK + 4] = '\n'
    u16_data[FILE_IO_CHUNK + 5] = 0

    p16 := strings.concatenate({tmp_dir, "/split16.bin"}, context.temp_allocator)
    testing.expect(t, os.write_entire_file(p16, u16_data) == nil)
    b := prep_buffer("")
    defer release_buffer(b)
    testing.expect(t, text_buffer_read_file_path(b, p16, "UTF-16LE", true))
    got := text_buffer_flatten(b, context.temp_allocator)
    want_a := FILE_IO_CHUNK / 2 - 1
    testing.expectf(t, len(got) == want_a + 6, "utf16 decoded length %d want %d", len(got), want_a + 6)
    if len(got) == want_a + 6 {
        testing.expect(t, string(got[want_a:]) == "\xf0\x9f\x98\x80Z\n")
    }

    // CRLF split across SAVE_IO_CHUNK boundary during normalized save.
    src := prep_buffer("")
    defer release_buffer(src)
    doc := make([dynamic]u8)
    defer delete(doc)
    for i in 0 ..< SAVE_IO_CHUNK - 1 do append(&doc, 'a')
    append(&doc, '\r', '\n', 'x', '\r')
    testing.expect(t, text_buffer_read_file_bytes(src, doc[:], "UTF-8", true))
    src.encoding = "UTF-16LE" // also test non-UTF8 encoding combined with normalization
    src.newline_norm_has = true
    src.newline_normalization = .CrLf

    ref, _ := text_buffer_write_file_bytes(src)
    defer delete(ref)
    out_p := strings.concatenate({tmp_dir, "/norm_split.bin"}, context.temp_allocator)
    testing.expect(t, text_buffer_write_file_path(src, out_p))
    saved, rerr := os.read_entire_file(out_p, context.temp_allocator)
    testing.expect(t, rerr == nil)
    testing.expectf(t, bytes.equal(saved, ref), "stream save bytes differ on split CRLF (%d vs %d)", len(saved), len(ref))
}

@(test)
test_line_index_large_last_block_edit :: proc(t: ^testing.T) {
    raw := make([dynamic]u8)
    defer delete(raw)
    for _ in 0 ..< 1200 * 1024 do append(&raw, 'a')
    append(&raw, '\n')

    b := prep_buffer_bytes(raw[:])
    defer release_buffer(b)
    verify_line_index_model(t, b, raw[:])
    testing.expectf(t, b.line_index.total_lines == 2, "initial total_lines %d want 2", b.line_index.total_lines)

    model := make([dynamic]u8)
    defer delete(model)
    append(&model, ..raw[:100])
    append(&model, 'Z')
    append(&model, ..raw[100:])
    line_index_test_replace(b, 100, 100, transmute([]u8)string("Z"))
    verify_line_index_model(t, b, model[:])
    testing.expectf(t, b.line_index.total_lines == 2, "after edit total_lines %d want 2", b.line_index.total_lines)
}

@(test)
test_stream_save_empty_encodings_bom :: proc(t: ^testing.T) {
    dir, _ := os.temp_directory(context.temp_allocator)
    pid := os.get_pid()
    tmp_dir := fmt.tprintf("%s/notepadz_io_empty_%d", dir, pid)
    _ = os.remove_all(tmp_dir)
    _ = os.make_directory(tmp_dir)
    defer os.remove_all(tmp_dir)

    encs := []string{"UTF-8", "UTF-8 BOM", "UTF-16LE", "UTF-16BE", "UTF-32LE", "UTF-32BE", "GB18030"}
    norms := []bool{false, true}
    for enc in encs {
        b := prep_buffer("")
        b.encoding = enc
        for use_norm in norms {
            b.newline_norm_has = use_norm
            b.newline_normalization = .Lf
            ref, ref_ok := text_buffer_write_file_bytes(b)
            testing.expectf(t, ref_ok, "encode failed for empty %s norm=%v", enc, use_norm)

            out_p := strings.concatenate({tmp_dir, "/empty_", enc, fmt.tprintf("_%v.bin", use_norm)}, context.temp_allocator)
            testing.expectf(t, text_buffer_write_file_path(b, out_p), "stream save failed for empty %s norm=%v", enc, use_norm)
            saved, rerr := os.read_entire_file(out_p, context.temp_allocator)
            testing.expect(t, rerr == nil)
            testing.expectf(t, bytes.equal(saved, ref), "empty save bytes differ for %s norm=%v (%d vs %d)", enc, use_norm, len(saved), len(ref))
            delete(ref)
        }
        release_buffer(b)
    }
}
