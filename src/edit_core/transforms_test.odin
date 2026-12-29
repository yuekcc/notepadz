package edit_core

import "core:testing"

@(test)
test_transform_sort_lines_scope_and_undo :: proc(t: ^testing.T) {
    b := prep_buffer("b\na\nc\n")
    defer release_buffer(b)
    before := buffer_state(b)
    defer state_free(&before)

    ok := text_buffer_sort_lines(b, .Ascending)
    testing.expect(t, ok)
    got := text_buffer_flatten(b, context.temp_allocator)
    testing.expectf(t, string(got) == "a\nb\nc\n", "got %q", string(got))
    testing.expect(t, text_buffer_cursor_logical_pos(b) == Point{0, 0})
    testing.expect(t, !text_buffer_has_selection(b))

    text_buffer_undo(b)
    cur := buffer_state(b)
    defer state_free(&cur)
    testing.expect(t, state_eq(&cur, &before))

    text_buffer_redo(b)
    got2 := text_buffer_flatten(b, context.temp_allocator)
    testing.expectf(t, string(got2) == "a\nb\nc\n", "redo got %q", string(got2))

    ok = text_buffer_sort_lines(b, .Ascending)
    testing.expect(t, !ok)
}

@(test)
test_transform_sort_selection_lines :: proc(t: ^testing.T) {
    b := prep_buffer("z\nd\nb\na\nx\n")
    defer release_buffer(b)
    text_buffer_cursor_move_to_logical(b, Point{0, 1})
    text_buffer_selection_update_logical(b, Point{0, 3})

    // 选区终点在第 3 行行首，只覆盖第 1、2 行 d 与 b。
    testing.expect(t, !text_buffer_sort_lines(b, .Descending))
    got := text_buffer_flatten(b, context.temp_allocator)
    testing.expectf(t, string(got) == "z\nd\nb\na\nx\n", "unchanged got %q", string(got))

    text_buffer_cursor_move_to_logical(b, Point{0, 1})
    text_buffer_selection_update_logical(b, Point{0, 3})
    testing.expect(t, text_buffer_sort_lines(b, .Ascending))
    got = text_buffer_flatten(b, context.temp_allocator)
    testing.expectf(t, string(got) == "z\nb\nd\na\nx\n", "selection sort got %q", string(got))

    // 选区从行中到行中，仍按完整行处理。
    text_buffer_cursor_move_to_logical(b, Point{1, 0})
    text_buffer_selection_update_logical(b, Point{1, 2})
    testing.expect(t, text_buffer_sort_lines(b, .Descending))
    got = text_buffer_flatten(b, context.temp_allocator)
    testing.expectf(t, string(got) == "z\nd\nb\na\nx\n", "whole lines got %q", string(got))
}

@(test)
test_transform_dedupe_and_blank_lines :: proc(t: ^testing.T) {
    b := prep_buffer("apple\n\nbanana\napple\n  \nbanana\n")
    defer release_buffer(b)
    before := buffer_state(b)
    defer state_free(&before)

    testing.expect(t, text_buffer_delete_duplicate_lines(b))
    got := text_buffer_flatten(b, context.temp_allocator)
    testing.expectf(t, string(got) == "apple\n\nbanana\n  \n", "dedupe got %q", string(got))
    text_buffer_undo(b)
    cur := buffer_state(b)
    defer state_free(&cur)
    testing.expect(t, state_eq(&cur, &before))

    testing.expect(t, text_buffer_delete_blank_lines(b))
    got = text_buffer_flatten(b, context.temp_allocator)
    testing.expectf(t, string(got) == "apple\nbanana\napple\nbanana\n", "blank got %q", string(got))
    text_buffer_undo(b)
    cur2 := buffer_state(b)
    defer state_free(&cur2)
    testing.expect(t, state_eq(&cur2, &before))
}

@(test)
test_transform_case_selection_and_landing :: proc(t: ^testing.T) {
    b := prep_buffer("hello_world fooBar 中文abc\n")
    defer release_buffer(b)
    before := buffer_state(b)
    defer state_free(&before)

    testing.expect(t, text_buffer_transform_case(b, .Upper))
    got := text_buffer_flatten(b, context.temp_allocator)
    testing.expectf(t, string(got) == "HELLO_WORLD FOOBAR 中文ABC\n", "upper %q", string(got))
    testing.expect(t, text_buffer_cursor_logical_pos(b) == Point{0, 0})
    text_buffer_undo(b)
    cur := buffer_state(b)
    defer state_free(&cur)
    testing.expect(t, state_eq(&cur, &before))

    text_buffer_cursor_move_to_logical(b, Point{6, 0})
    text_buffer_selection_update_logical(b, Point{11, 0})
    before_sel := buffer_state(b)
    defer state_free(&before_sel)
    testing.expect(t, text_buffer_transform_case(b, .Upper))
    got = text_buffer_flatten(b, context.temp_allocator)
    testing.expectf(t, string(got) == "hello_WORLD fooBar 中文abc\n", "sel upper %q", string(got))
    beg, fin, has := text_buffer_selection_range(b)
    testing.expect(t, has && beg.offset == 6 && fin.offset == 11)
    testing.expect(t, b.cursor.offset == 11)

    text_buffer_undo(b)
    cur2 := buffer_state(b)
    defer state_free(&cur2)
    testing.expect(t, state_eq(&cur2, &before_sel))

    text_buffer_clear_selection(b)
    testing.expect(t, text_buffer_transform_case(b, .Title))
    got = text_buffer_flatten(b, context.temp_allocator)
    testing.expectf(t, string(got) == "Hello_World FooBar 中文abc\n", "title %q", string(got))
}

@(test)
test_transform_convert_indent :: proc(t: ^testing.T) {
    b := prep_buffer("  a\n\tb\n    c\n")
    defer release_buffer(b)
    before := buffer_state(b)
    defer state_free(&before)
    text_buffer_set_tab_size(b, 2)

    testing.expect(t, text_buffer_convert_indent(b, true))
    got := text_buffer_flatten(b, context.temp_allocator)
    testing.expectf(t, string(got) == "\ta\n\tb\n\t\tc\n", "to tabs %q", string(got))
    text_buffer_undo(b)
    cur := buffer_state(b)
    defer state_free(&cur)
    testing.expect(t, state_eq(&cur, &before))

    testing.expect(t, text_buffer_convert_indent(b, false))
    got = text_buffer_flatten(b, context.temp_allocator)
    testing.expectf(t, string(got) == "  a\n  b\n    c\n", "to spaces %q", string(got))
}

@(test)
test_transform_trim_trailing_whitespace :: proc(t: ^testing.T) {
    b := prep_buffer("a  \nb\t\nc\n")
    defer release_buffer(b)
    before := buffer_state(b)
    defer state_free(&before)

    testing.expect(t, text_buffer_format_whitespace(b))
    got := text_buffer_flatten(b, context.temp_allocator)
    testing.expectf(t, string(got) == "a\nb\nc\n", "format %q", string(got))
    text_buffer_undo(b)
    cur := buffer_state(b)
    defer state_free(&cur)
    testing.expect(t, state_eq(&cur, &before))

    testing.expect(t, !text_buffer_format_whitespace(b, true))
}

@(test)
test_transform_json_pretty_preserves_jsonc :: proc(t: ^testing.T) {
    src := "{\"a\":1,\"b\":[1,2,],// c\n\"s\":\"\\uD83D\\uDE03\",\"z\":{}}"
    b := prep_buffer(src)
    defer release_buffer(b)
    before := buffer_state(b)
    defer state_free(&before)

    testing.expect(t, text_buffer_json_format(b, false))
    pretty := text_buffer_flatten(b, context.temp_allocator)
    expect := "{\n    \"a\": 1,\n    \"b\": [\n        1,\n        2,\n    ],\n    // c\n    \"s\": \"\\uD83D\\uDE03\",\n    \"z\": {}\n}"
    testing.expectf(t, string(pretty) == expect, "pretty got:\n%s", string(pretty))
    testing.expect(t, text_buffer_cursor_logical_pos(b) == Point{0, 0})
    before_minify := buffer_state(b)
    defer state_free(&before_minify)

    testing.expect(t, text_buffer_json_format(b, true))
    mini := text_buffer_flatten(b, context.temp_allocator)
    expect_mini := "{\"a\":1,\"b\":[1,2,],// c\n\"s\":\"\\uD83D\\uDE03\",\"z\":{}}"
    testing.expectf(t, string(mini) == expect_mini, "minify got %q", string(mini))

    text_buffer_undo(b)
    cur := buffer_state(b)
    defer state_free(&cur)
    testing.expect(t, state_eq(&cur, &before_minify))
    text_buffer_undo(b)
    cur2 := buffer_state(b)
    defer state_free(&cur2)
    testing.expect(t, state_eq(&cur2, &before))
}

@(test)
test_transform_json_invalid_and_selection :: proc(t: ^testing.T) {
    b := prep_buffer("{\"a\": [1, 2}")
    defer release_buffer(b)
    before := buffer_state(b)
    defer state_free(&before)
    testing.expect(t, !text_buffer_json_format(b, false))
    cur := buffer_state(b)
    defer state_free(&cur)
    testing.expect(t, state_eq(&cur, &before))

    b2 := prep_buffer("x {\"a\":1} y")
    defer release_buffer(b2)
    text_buffer_cursor_move_to_logical(b2, Point{2, 0})
    text_buffer_selection_update_logical(b2, Point{9, 0})
    testing.expect(t, text_buffer_json_format(b2, false))
    got := text_buffer_flatten(b2, context.temp_allocator)
    testing.expectf(t, string(got) == "x {\n    \"a\": 1\n} y", "sel json got %q", string(got))
}

@(test)
test_transform_crlf_lines :: proc(t: ^testing.T) {
    b := prep_buffer("b\r\na\r\n")
    defer release_buffer(b)
    text_buffer_set_crlf(b, true)
    testing.expect(t, text_buffer_sort_lines(b, .Ascending))
    got := text_buffer_flatten(b, context.temp_allocator)
    testing.expectf(t, string(got) == "a\r\nb\r\n", "crlf got %q", string(got))
}

@(test)
test_transform_json_root_array :: proc(t: ^testing.T) {
    b := prep_buffer("[{\"i\":1,\"s\":\"x\",\"ok\":true},{\"i\":2,\"s\":\"y\",\"ok\":true}]\n")
    defer release_buffer(b)
    testing.expect(t, text_buffer_json_format(b, false))
    got := text_buffer_flatten(b, context.temp_allocator)
    testing.expectf(t, string(got) == "[\n    {\n        \"i\": 1,\n        \"s\": \"x\",\n        \"ok\": true\n    },\n    {\n        \"i\": 2,\n        \"s\": \"y\",\n        \"ok\": true\n    }\n]\n", "got:\n%s", string(got))
}

@(test)
test_transform_format_selection_scope :: proc(t: ^testing.T) {
    b := prep_buffer("a  \nb  \nc  \n")
    defer release_buffer(b)
    text_buffer_cursor_move_to_logical(b, Point{0, 0})
    text_buffer_selection_update_logical(b, Point{1, 0})
    testing.expect(t, text_buffer_format_whitespace(b, false))
    got := text_buffer_flatten(b, context.temp_allocator)
    testing.expectf(t, string(got) == "a\nb\nc\n", "document got %q", string(got))

    b2 := prep_buffer("a  \nb  \nc  \n")
    defer release_buffer(b2)
    text_buffer_cursor_move_to_logical(b2, Point{0, 0})
    text_buffer_selection_update_logical(b2, Point{1, 0})
    testing.expect(t, text_buffer_format_whitespace(b2, true))
    got2 := text_buffer_flatten(b2, context.temp_allocator)
    testing.expectf(t, string(got2) == "a\nb  \nc  \n", "selection got %q", string(got2))
}
