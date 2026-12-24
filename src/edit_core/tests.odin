package edit_core

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:testing"

@(private)
expect_cursor :: proc(t: ^testing.T, got, want: Cursor, label: string) {
    if got != want {
        testing.expectf(
            t,
            false,
            "%s: got offset=%d logical=%d,%d visual=%d,%d column=%d wrap=%v; want offset=%d logical=%d,%d visual=%d,%d column=%d wrap=%v",
            label,
            got.offset, got.logical_pos.x, got.logical_pos.y, got.visual_pos.x, got.visual_pos.y, got.column, got.wrap_opp,
            want.offset, want.logical_pos.x, want.logical_pos.y, want.visual_pos.x, want.visual_pos.y, want.column, want.wrap_opp,
        )
    }
}

@(test)
test_utf8_chars_next :: proc(t: ^testing.T) {
    Case :: struct {
        src: []u8,
        expected: [dynamic]struct {
            ch: rune,
            off: int,
        },
    }
    check :: proc(t: ^testing.T, src: []u8, expected: []struct{ch: rune, off: int}) {
        it := Utf8_Chars{source = src, offset = 0}
        for e in expected {
            ch, ok := utf8_chars_next(&it)
            if !testing.expect(t, ok) do return
            testing.expectf(t, ch == e.ch && it.offset == e.off, "src=%x got %x at %d want %x at %d", src, ch, it.offset, e.ch, e.off)
        }
        _, ok := utf8_chars_next(&it)
        testing.expect(t, !ok)
        testing.expect(t, it.offset == len(src))
    }
    R :: 0xFFFD
    check(t, []u8{}, nil)
    check(t, []u8{0, 'a', 0x7F}, []struct{ch: rune, off: int}{{0, 1}, {'a', 2}, {0x7F, 3}})
    check(t, []u8{0xC2, 0x80, 0xDF, 0xBF}, []struct{ch: rune, off: int}{{0x80, 2}, {0x7FF, 4}})
    check(t, []u8{0xE0, 0xA0, 0x80, 0xED, 0x9F, 0xBF}, []struct{ch: rune, off: int}{{0x800, 3}, {0xD7FF, 6}})
    check(t, []u8{0xF0, 0x90, 0x80, 0x80, 0xF4, 0x8F, 0xBF, 0xBF}, []struct{ch: rune, off: int}{{0x10000, 4}, {0x10FFFF, 8}})
    check(t, []u8{0xE2, 0x82, 0xAC, 0xF1, 0x91, 0xA2, 0xB3}, []struct{ch: rune, off: int}{{0x20AC, 3}, {0x518B3, 7}})
    check(t, []u8{0x80, 0xBF, 0xF5, 0xFF, 'a'}, []struct{ch: rune, off: int}{{R, 1}, {R, 2}, {R, 3}, {R, 4}, {'a', 5}})
    check(t, []u8{0xC2}, []struct{ch: rune, off: int}{{R, 1}})
    check(t, []u8{0xE1, 0x80}, []struct{ch: rune, off: int}{{R, 2}})
    check(t, []u8{0xF1, 0x80}, []struct{ch: rune, off: int}{{R, 2}})
    check(t, []u8{0xF1, 0x80, 0x80}, []struct{ch: rune, off: int}{{R, 3}})
    check(t, []u8{0xC2, 'a'}, []struct{ch: rune, off: int}{{R, 1}, {'a', 2}})
    check(t, []u8{0xE1, 0xC2, 0x80}, []struct{ch: rune, off: int}{{R, 1}, {0x80, 3}})
    check(t, []u8{0xF1, 'a'}, []struct{ch: rune, off: int}{{R, 1}, {'a', 2}})
    check(t, []u8{0xF1, 0x80, 'a'}, []struct{ch: rune, off: int}{{R, 2}, {'a', 3}})
    check(t, []u8{0xF1, 0x80, 0x80, 0xC2, 0x80}, []struct{ch: rune, off: int}{{R, 3}, {0x80, 5}})
    check(t, []u8{0xC1, 0xBF}, []struct{ch: rune, off: int}{{R, 1}, {R, 2}})
    check(t, []u8{0xE0, 0x9F}, []struct{ch: rune, off: int}{{R, 1}, {R, 2}})
    check(t, []u8{0xED, 0xA0}, []struct{ch: rune, off: int}{{R, 1}, {R, 2}})
    check(t, []u8{0xF0, 0x8F}, []struct{ch: rune, off: int}{{R, 1}, {R, 2}})
    check(t, []u8{0xF4, 0x90}, []struct{ch: rune, off: int}{{R, 1}, {R, 2}})
}

@(test)
test_utf8_decode_last :: proc(t: ^testing.T) {
    R :: 0xFFFD
    check :: proc(t: ^testing.T, src: []u8, ch: rune, rest_len: int, ok: bool) {
        got, rest, gok := utf8_decode_last(src)
        testing.expectf(t, gok == ok && (!ok || (got == ch && len(rest) == rest_len)), "src=%x got %x/%d/%v want %x/%d/%v", src, got, len(rest), gok, ch, rest_len, ok)
    }
    check(t, []u8{}, 0, 0, false)
    check(t, []u8{0xFF, 0x7F}, 0x7F, 1, true)
    check(t, []u8{0xC2, 0x80}, 0x80, 0, true)
    check(t, []u8{0xFF, 0xE2, 0x82, 0xAC}, 0x20AC, 1, true)
    check(t, []u8{0xFF, 0xF4, 0x8F, 0xBF, 0xBF}, 0x10FFFF, 1, true)
    check(t, []u8{0xC2}, R, 0, true)
    check(t, []u8{0xE1, 0x80}, R, 0, true)
    check(t, []u8{0xFF, 0xF0, 0x90, 0x80}, R, 1, true)
    check(t, []u8{0x80}, R, 0, true)
    check(t, []u8{0x80, 0x80, 0x80, 0x80, 0x80}, R, 4, true)
    check(t, []u8{0xC2, 0x80, 0x80}, R, 2, true)
    check(t, []u8{'a', 0x80}, R, 1, true)
    check(t, []u8{0xFF}, R, 0, true)
    check(t, []u8{0xC1, 0xBF}, R, 1, true)
    check(t, []u8{0xE0, 0x9F}, R, 1, true)
    check(t, []u8{0xED, 0xA0}, R, 1, true)
    check(t, []u8{0xF0, 0x8F}, R, 1, true)
    check(t, []u8{0xF4, 0x90, 0x80, 0x80}, R, 3, true)
}

@(test)
test_graphemes_may_join :: proc(t: ^testing.T) {
    Case :: struct{ l, r: string, joins: bool }
    cases := []Case{
        {"", "a", false}, {"a", "", false}, {"a", "b", false},
        {"\r", "\n", true}, {"a", "界", false}, {"界", "a", false},
        {"a", "\u0301", true}, {"\u0600", "a", true}, {"\u1100", "\u1161", true},
    }
    for c in cases {
        testing.expectf(t, graphemes_may_join(transmute([]u8)c.l, transmute([]u8)c.r) == c.joins, "%q | %q", c.l, c.r)
    }
}

@(test)
test_measure_forward_newline_start :: proc(t: ^testing.T) {
    s := Slice_Doc{data = transmute([]u8)string("foo\nbar")}
    cfg := measurement_config_new(doc_from_slice(&s))
    got := measurement_goto_visual(&cfg, Point{0, 1})
    expect_cursor(t, got, Cursor{offset = 4, logical_pos = Point{0, 1}, visual_pos = Point{0, 1}, column = 0, wrap_opp = false}, "newline_start")
}

@(test)
test_measure_forward_clipped_wide_char :: proc(t: ^testing.T) {
    s := Slice_Doc{data = transmute([]u8)string("a😶‍🌫️b")}
    cfg := measurement_config_new(doc_from_slice(&s))
    got := measurement_goto_visual(&cfg, Point{2, 0})
    expect_cursor(t, got, Cursor{offset = 1, logical_pos = Point{1, 0}, visual_pos = Point{1, 0}, column = 1, wrap_opp = false}, "clipped")
}

@(test)
test_measure_forward_word_wrap :: proc(t: ^testing.T) {
    s := Slice_Doc{data = transmute([]u8)string("foo bar \nbaz")}
    doc := doc_from_slice(&s)
    cfg := measurement_with_word_wrap_column(measurement_config_new(doc), 6)
    c := measurement_goto_logical(&cfg, Point{5, 0})
    expect_cursor(t, c, Cursor{offset = 5, logical_pos = Point{5, 0}, visual_pos = Point{1, 1}, column = 5}, "logical5")

    cfg = measurement_with_word_wrap_column(measurement_config_new(doc), 6)
    c = measurement_goto_visual(&cfg, Point{9223372036854775807, 0})
    expect_cursor(t, c, Cursor{offset = 4, logical_pos = Point{4, 0}, visual_pos = Point{4, 0}, column = 4, wrap_opp = true}, "visual max 0")

    cfg = measurement_with_cursor(measurement_with_word_wrap_column(measurement_config_new(doc), 6), Cursor{offset = 1, logical_pos = Point{1, 0}, visual_pos = Point{1, 0}, column = 1})
    c = measurement_goto_visual(&cfg, Point{5, 0})
    expect_cursor(t, c, Cursor{offset = 4, logical_pos = Point{4, 0}, visual_pos = Point{4, 0}, column = 4, wrap_opp = true}, "visual 5 0")
    c = measurement_goto_visual(&cfg, Point{0, 1})
    expect_cursor(t, c, Cursor{offset = 4, logical_pos = Point{4, 0}, visual_pos = Point{0, 1}, column = 4}, "visual 0 1")
    c = measurement_goto_visual(&cfg, Point{5, 1})
    expect_cursor(t, c, Cursor{offset = 8, logical_pos = Point{8, 0}, visual_pos = Point{4, 1}, column = 8}, "visual 5 1")
    c = measurement_goto_visual(&cfg, Point{0, 2})
    expect_cursor(t, c, Cursor{offset = 9, logical_pos = Point{0, 1}, visual_pos = Point{0, 2}, column = 0}, "visual 0 2")
    c = measurement_goto_visual(&cfg, Point{5, 2})
    expect_cursor(t, c, Cursor{offset = 12, logical_pos = Point{3, 1}, visual_pos = Point{3, 2}, column = 3}, "visual 5 2")
}

@(test)
test_measure_forward_word_wrap_lookahead :: proc(t: ^testing.T) {
    // lookahead 必须在文本末尾停止，而不是反复测量最后一个字符簇直到超出折行宽度
    s := Slice_Doc{data = transmute([]u8)string("foo bar")}
    cfg := measurement_with_word_wrap_column(measurement_config_new(doc_from_slice(&s)), 8)
    cursor := measurement_goto_logical(&cfg, Point{6, 0})
    expect_cursor(t, cursor, Cursor{offset = 6, logical_pos = Point{6, 0}, visual_pos = Point{6, 0}, column = 6, wrap_opp = true}, "eof_lookahead")

    // 视觉目标落在宽字符中间时，lookahead 要包含该字符簇
    s2 := Slice_Doc{data = transmute([]u8)string("a b\uFF04cd e")}
    cfg2 := measurement_with_word_wrap_column(measurement_config_new(doc_from_slice(&s2)), 6)
    cursor2 := measurement_goto_visual(&cfg2, Point{4, 0})
    testing.expect(t, cursor2.logical_pos == Point{2, 0})
    testing.expect(t, cursor2.visual_pos == Point{2, 0})
}

@(test)
test_measure_forward_word_wrap_resume :: proc(t: ^testing.T) {
    s := Slice_Doc{data = transmute([]u8)string("a bcdefgh")}
    doc := doc_from_slice(&s)
    cfg := measurement_with_word_wrap_column(measurement_config_new(doc), 6)
    c := measurement_goto_logical(&cfg, Point{4, 0})
    testing.expect(t, c.visual_pos == Point{2, 1} && !c.wrap_opp)
    cfg2 := measurement_with_cursor(cfg, c)
    end := measurement_goto_offset(&cfg2, len(s.data))
    cfg3 := measurement_with_word_wrap_column(measurement_config_new(doc), 6)
    want := measurement_goto_offset(&cfg3, len(s.data))
    testing.expect(t, end == want && end.visual_pos == Point{1, 2})
}

@(test)
test_measure_forward_tabs :: proc(t: ^testing.T) {
    s := Slice_Doc{data = transmute([]u8)string("a\tb\tc")}
    cfg := measurement_with_tab_size(measurement_config_new(doc_from_slice(&s)), 4)
    got := measurement_goto_visual(&cfg, Point{4, 0})
    expect_cursor(t, got, Cursor{offset = 2, logical_pos = Point{2, 0}, visual_pos = Point{4, 0}, column = 4}, "tabs")
}

@(test)
test_measure_forward_chunk_boundaries :: proc(t: ^testing.T) {
    chunks := [][]u8{transmute([]u8)string("Hello"), transmute([]u8)string("\U0001F469\U0001F3FB"), transmute([]u8)string("World")}
    d := Chunked_Doc{chunks = chunks[:]}
    cfg := measurement_config_new(doc_from_chunked(&d))
    c := measurement_goto_visual(&cfg, Point{5 + 2 + 3, 0})
    testing.expect(t, c.offset == 5 + 8 + 3)
    testing.expect(t, c.logical_pos == Point{5 + 1 + 3, 0})
}

@(test)
test_exact_wrap :: proc(t: ^testing.T) {
    chunks := [][]u8{transmute([]u8)string("foo "), transmute([]u8)string("bar"), transmute([]u8)string(".\n"), transmute([]u8)string("abc")}
    d := Chunked_Doc{chunks = chunks[:]}
    doc := doc_from_chunked(&d)
    cfg := measurement_with_word_wrap_column(measurement_config_new(doc), 7)
    M :: 9223372036854775807
    expect_cursor(t, measurement_goto_visual(&cfg, Point{7, 0}), Cursor{offset = 4, logical_pos = Point{4, 0}, visual_pos = Point{4, 0}, column = 4, wrap_opp = true}, "end0")
    expect_cursor(t, measurement_goto_visual(&cfg, Point{0, 1}), Cursor{offset = 4, logical_pos = Point{4, 0}, visual_pos = Point{0, 1}, column = 4}, "beg1")
    expect_cursor(t, measurement_goto_visual(&cfg, Point{M, 1}), Cursor{offset = 8, logical_pos = Point{8, 0}, visual_pos = Point{4, 1}, column = 8}, "end1")
    expect_cursor(t, measurement_goto_visual(&cfg, Point{0, 2}), Cursor{offset = 9, logical_pos = Point{0, 1}, visual_pos = Point{0, 2}, column = 0}, "beg2")
    expect_cursor(t, measurement_goto_visual(&cfg, Point{M, 2}), Cursor{offset = 12, logical_pos = Point{3, 1}, visual_pos = Point{3, 2}, column = 3}, "end2")
}

@(test)
test_force_wrap :: proc(t: ^testing.T) {
    s := Slice_Doc{data = transmute([]u8)string("// aaaaaaaaaaaa")}
    cfg := measurement_with_word_wrap_column(measurement_config_new(doc_from_slice(&s)), 8)
    M :: 9223372036854775807
    expect_cursor(t, measurement_goto_visual(&cfg, Point{M, 0}), Cursor{offset = 3, logical_pos = Point{3, 0}, visual_pos = Point{3, 0}, column = 3, wrap_opp = true}, "end0")
    expect_cursor(t, measurement_goto_visual(&cfg, Point{0, 1}), Cursor{offset = 3, logical_pos = Point{3, 0}, visual_pos = Point{0, 1}, column = 3}, "beg0")
    expect_cursor(t, measurement_goto_logical(&cfg, Point{4, 0}), Cursor{offset = 4, logical_pos = Point{4, 0}, visual_pos = Point{1, 1}, column = 4}, "off1")
    expect_cursor(t, measurement_goto_visual(&cfg, Point{M, 1}), Cursor{offset = 11, logical_pos = Point{11, 0}, visual_pos = Point{8, 1}, column = 11, wrap_opp = true}, "end1")
    expect_cursor(t, measurement_goto_visual(&cfg, Point{M, 2}), Cursor{offset = 15, logical_pos = Point{15, 0}, visual_pos = Point{4, 2}, column = 15}, "end2")
}

@(test)
test_force_wrap_wide :: proc(t: ^testing.T) {
    text := "䷀䷁䷂䷃䷄䷅䷆䷇䷈䷉"
    expected := []string{"䷀䷁", "䷂䷃", "䷄䷅", "䷆䷇", "䷈䷉"}
    s := Slice_Doc{data = transmute([]u8)text}
    cfg := measurement_with_word_wrap_column(measurement_config_new(doc_from_slice(&s)), 5)
    for exp, y in expected {
        beg := measurement_goto_visual(&cfg, Point{0, Coord(y)})
        end := measurement_goto_visual(&cfg, Point{5, Coord(y)})
        testing.expectf(t, string(s.data[beg.offset:end.offset]) == exp, "y=%d got %q want %q", y, string(s.data[beg.offset:end.offset]), exp)
    }
}

@(test)
test_force_wrap_column :: proc(t: ^testing.T) {
    s := Slice_Doc{data = transmute([]u8)string("// aaaaaaaaaaaa")}
    cfg := measurement_with_word_wrap_column(measurement_config_new(doc_from_slice(&s)), 8)
    M :: 9223372036854775807
    end0 := measurement_goto_visual(&cfg, Point{M, 0})
    expect_cursor(t, end0, Cursor{offset = 3, logical_pos = Point{3, 0}, visual_pos = Point{3, 0}, column = 3, wrap_opp = true}, "end0")
    expect_cursor(t, measurement_goto_visual(&cfg, Point{end0.visual_pos.x, 1}), Cursor{offset = 6, logical_pos = Point{6, 0}, visual_pos = Point{3, 1}, column = 6}, "mid1")
    expect_cursor(t, measurement_goto_visual(&cfg, Point{end0.visual_pos.x, 2}), Cursor{offset = 14, logical_pos = Point{14, 0}, visual_pos = Point{3, 2}, column = 14}, "mid2")
}

@(test)
test_any_wrap :: proc(t: ^testing.T) {
    s := Slice_Doc{data = transmute([]u8)string("// ------------")}
    cfg := measurement_with_word_wrap_column(measurement_config_new(doc_from_slice(&s)), 8)
    M :: 9223372036854775807
    expect_cursor(t, measurement_goto_visual(&cfg, Point{M, 0}), Cursor{offset = 8, logical_pos = Point{8, 0}, visual_pos = Point{8, 0}, column = 8, wrap_opp = true}, "end0")
    expect_cursor(t, measurement_goto_visual(&cfg, Point{M, 1}), Cursor{offset = 15, logical_pos = Point{15, 0}, visual_pos = Point{7, 1}, column = 15, wrap_opp = true}, "end1")
}

@(test)
test_any_wrap_wide :: proc(t: ^testing.T) {
    text := "零一二三四五六七八九"
    expected := []string{"零一", "二三", "四五", "六七", "八九"}
    s := Slice_Doc{data = transmute([]u8)text}
    cfg := measurement_with_word_wrap_column(measurement_config_new(doc_from_slice(&s)), 5)
    for exp, y in expected {
        beg := measurement_goto_visual(&cfg, Point{0, Coord(y)})
        end := measurement_goto_visual(&cfg, Point{5, Coord(y)})
        testing.expectf(t, string(s.data[beg.offset:end.offset]) == exp, "y=%d got %q want %q", y, string(s.data[beg.offset:end.offset]), exp)
    }
}

@(test)
test_wrap_tab :: proc(t: ^testing.T) {
    s := Slice_Doc{data = transmute([]u8)string("foo \t b")}
    cfg := measurement_with_tab_size(measurement_with_word_wrap_column(measurement_config_new(doc_from_slice(&s)), 8), 4)
    M :: 9223372036854775807
    expect_cursor(t, measurement_goto_visual(&cfg, Point{M, 0}), Cursor{offset = 4, logical_pos = Point{4, 0}, visual_pos = Point{4, 0}, column = 4, wrap_opp = true}, "end0")
    expect_cursor(t, measurement_goto_visual(&cfg, Point{0, 1}), Cursor{offset = 4, logical_pos = Point{4, 0}, visual_pos = Point{0, 1}, column = 4}, "beg1")
    expect_cursor(t, measurement_goto_visual(&cfg, Point{M, 1}), Cursor{offset = 7, logical_pos = Point{7, 0}, visual_pos = Point{6, 1}, column = 10, wrap_opp = true}, "end1")
}

@(test)
test_crlf :: proc(t: ^testing.T) {
    s := Slice_Doc{data = transmute([]u8)string("a\r\nbcd\r\ne")}
    cfg := measurement_config_new(doc_from_slice(&s))
    got := measurement_goto_visual(&cfg, Point{9223372036854775807, 1})
    expect_cursor(t, got, Cursor{offset = 6, logical_pos = Point{3, 1}, visual_pos = Point{3, 1}, column = 3}, "crlf")
}

@(test)
test_wrapped_cursor_can_seek_backward :: proc(t: ^testing.T) {
    s := Slice_Doc{data = transmute([]u8)string("hello world")}
    cfg := measurement_with_word_wrap_column(measurement_config_new(doc_from_slice(&s)), 10)
    got := measurement_goto_visual(&cfg, Point{2, 1})
    expect_cursor(t, got, Cursor{offset = 8, logical_pos = Point{8, 0}, visual_pos = Point{2, 1}, column = 8}, "seek_back")
}

@(test)
test_highlight_new_languages :: proc(t: ^testing.T) {
    testing.expect(t, language_id_for_filename("src/main.rs") == "rust")
    testing.expect(t, language_id_for_filename("Makefile") == "makefile")
    testing.expect(t, language_id_for_filename("dir/GNUmakefile") == "makefile")
    testing.expect(t, language_id_for_filename("Makefile.local") == "makefile")
    testing.expect(t, language_id_for_filename("rules.mk") == "makefile")
    testing.expect(t, language_id_for_filename("script.fish") == "fish")
    testing.expect(t, language_id_for_filename("boot.s") == "gas")
    testing.expect(t, language_id_for_filename("app.desktop") == "properties")

    tokens := make([dynamic]Highlight_Token, context.temp_allocator)
    in_block := false
    tokenize_line("fish", transmute([]u8)string("echo $USER # hi"), &in_block, &tokens)
    has_var := false
    has_comment := false
    for tk in tokens {
        if tk.kind == .Constant && tk.start == 5 && tk.end == 10 do has_var = true
        if tk.kind == .Comment && tk.start == 11 do has_comment = true
    }
    testing.expect(t, has_var && has_comment)

    clear(&tokens)
    in_block = false
    tokenize_line("makefile", transmute([]u8)string("all: $(OBJECTS) # deps"), &in_block, &tokens)
    has_target := false
    has_var = false
    has_comment = false
    for tk in tokens {
        if tk.kind == .Function && tk.start == 0 && tk.end == 3 do has_target = true
        if tk.kind == .Constant && tk.start == 5 && tk.end == 15 do has_var = true
        if tk.kind == .Comment && tk.start == 16 do has_comment = true
    }
    testing.expect(t, has_target && has_var && has_comment)

    clear(&tokens)
    in_block = false
    tokenize_line("gas", transmute([]u8)string("mov %rax, #5 # load"), &in_block, &tokens)
    has_reg := false
    has_comment = false
    for tk in tokens {
        if tk.kind == .Type && tk.start == 4 && tk.end == 8 do has_reg = true
        if tk.kind == .Comment && tk.start == 13 do has_comment = true
    }
    testing.expect(t, has_reg && has_comment)

    clear(&tokens)
    in_block = false
    tokenize_line("properties", transmute([]u8)string("[Desktop Entry]"), &in_block, &tokens)
    testing.expect(t, len(tokens) == 1 && tokens[0].kind == .Meta && tokens[0].start == 0 && tokens[0].end == 15)
}

@(test)
test_settings_parse :: proc(t: ^testing.T) {
    s, ok := settings_parse(transmute([]u8)string("{\n}\n"))
    testing.expect(t, ok && s.auto_indent && s.trim_auto_whitespace && s.scroll_beyond_last_line)

    s, ok = settings_parse(transmute([]u8)string("{\n  // 注释\n  \"editor.autoIndent\": \"none\",\n  \"editor.trimAutoWhitespace\": false,\n  \"editor.scrollBeyondLastLine\": false,\n}\n"))
    testing.expect(t, ok && !s.auto_indent && !s.trim_auto_whitespace && !s.scroll_beyond_last_line)

    s, ok = settings_parse(transmute([]u8)string(`{"editor.autoIndent": "keep", "other.key": 1}`))
    testing.expect(t, ok && s.auto_indent)

    _, ok = settings_parse(transmute([]u8)string(`{"editor.autoIndent": "bogus"}`))
    testing.expect(t, !ok)
    _, ok = settings_parse(transmute([]u8)string(`{"editor.trimAutoWhitespace": 1}`))
    testing.expect(t, !ok)
    _, ok = settings_parse(transmute([]u8)string(`{"editor.scrollBeyondLastLine": "no"}`))
    testing.expect(t, !ok)
    _, ok = settings_parse(transmute([]u8)string(`[]`))
    testing.expect(t, !ok)
    _, ok = settings_parse(transmute([]u8)string(`{bad`))
    testing.expect(t, !ok)
}

@(test)
test_strip_newline :: proc(t: ^testing.T) {
    testing.expect(t, string(strip_newline(transmute([]u8)string("hello\n"))) == "hello")
    testing.expect(t, string(strip_newline(transmute([]u8)string("hello\r\n"))) == "hello")
    testing.expect(t, string(strip_newline(transmute([]u8)string("hello"))) == "hello")
}

@(test)
test_word_navigation_split_newline :: proc(t: ^testing.T) {
    Case :: struct{ text: string, gap, forward, backward: int }
    cases := []Case{
        {"\r\n", 1, 2, 0},
        {"Hello \r\n World", 7, 14, 0},
        {"\r\n\r\n", 1, 2, 0},
        {"\r\n\r\n", 3, 4, 2},
        {"\rX", 1, 0, 1},
    }
    for c in cases {
        doc, ok := gap_buffer_new(true)
        testing.expect(t, ok)
        gap_buffer_replace(&doc, 0, 0, transmute([]u8)c.text)
        gap := gap_buffer_allocate_gap(&doc, c.gap, 0, 0)
        _ = gap
        testing.expect(t, string(gap_buffer_read_forward(&doc, 0)) == c.text[:c.gap])
        testing.expect(t, string(gap_buffer_read_backward(&doc, len(c.text))) == c.text[c.gap:])
        d := doc_from_gap_buffer(&doc)
        testing.expectf(t, word_forward(d, c.gap - 1) == c.forward && word_backward(d, c.gap + 1) == c.backward, "%q gap %d", c.text, c.gap)
        gap_buffer_destroy(&doc)
    }
}

@(test)
test_word_navigation :: proc(t: ^testing.T) {
    Case :: struct{ text: string, offset, expected: int }
    fwd := []Case{
        {"", 0, 0}, {"Hello World", 2, 5}, {"Hello,World", 0, 5}, {" \t Hello", 0, 8},
        {" \t ", 0, 3}, {"\n\nHello", 0, 1}, {"\r\n \t Hello", 0, 10}, {"\r", 0, 0},
        {",Hello", 0, 6}, {".,!Hello", 0, 3},
    }
    for c in fwd {
        s := Slice_Doc{data = transmute([]u8)c.text}
        got := word_forward(doc_from_slice(&s), c.offset)
        testing.expectf(t, got == c.expected, "forward %q at %d got %d want %d", c.text, c.offset, got, c.expected)
    }
    bwd := []Case{
        {"", 0, 0}, {"Hello World", 11, 6}, {"Hello,World", 10, 6}, {"Hello \t ", 8, 0},
        {" \t ", 3, 0}, {"Hello\n\n", 7, 6}, {"Hello \t \r\n", 10, 0}, {"Hello\r", 6, 0},
        {"Hello,", 6, 0}, {"Hello.,!", 8, 5},
    }
    for c in bwd {
        s := Slice_Doc{data = transmute([]u8)c.text}
        got := word_backward(doc_from_slice(&s), c.offset)
        testing.expectf(t, got == c.expected, "backward %q at %d got %d want %d", c.text, c.offset, got, c.expected)
    }
}

@(test)
test_word_select :: proc(t: ^testing.T) {
    Case :: struct{ text: string, offset, beg, end: int }
    cases := []Case{
        {"", 0, 0, 0}, {"héllo", 3, 0, 6}, {"Hello World", 6, 6, 11}, {"Hello World", 11, 6, 11},
        {"Hello.,!World", 6, 5, 8}, {"Hello \t World", 6, 5, 8}, {"\nHello\n", 3, 1, 6},
        {"Hello\r\nWorld", 5, 0, 5}, {"Hello\n\n", 6, 6, 6}, {"Hello\r\n", 7, 7, 7},
    }
    for c in cases {
        s := Slice_Doc{data = transmute([]u8)c.text}
        b, e := word_select(doc_from_slice(&s), c.offset)
        testing.expectf(t, b == c.beg && e == c.end, "select %q at %d got %d..%d want %d..%d", c.text, c.offset, b, e, c.beg, c.end)
    }
}

@(test)
test_uax29_grapheme_break_test :: proc(t: ^testing.T) {
    data, err := os.read_entire_file("testdata/GraphemeBreakTest-16.0.0.txt", context.allocator)
    if err != nil {
        testing.expectf(t, false, "cannot read GraphemeBreakTest: %v", err)
        return
    }
    defer delete(data)
    text := string(data)
    total := 0
    failed := 0
    first_fail := ""
    for line in strings.split_lines_iterator(&text) {
        l := strings.trim_space(line)
        if len(l) == 0 || l[0] == '#' do continue
        if hi := strings.index_byte(l, '#'); hi >= 0 {
            l = strings.trim_space(l[:hi])
        }
        // tokens: ÷/× and hex codepoints separated by spaces
        cps := make([dynamic]rune, context.temp_allocator)
        boundaries := make([dynamic]bool, context.temp_allocator)
        tokens := strings.fields(l, context.temp_allocator)
        if len(tokens) < 3 do continue
        expect_break := true
        ki := 0
        for tok in tokens {
            if tok == "÷" {
                expect_break = true
            } else if tok == "×" {
                expect_break = false
            } else {
                v, ok := strconv.parse_int(tok, 16)
                if !ok do continue
                append(&cps, rune(v))
                append(&boundaries, expect_break)
                ki += 1
            }
        }
        if len(cps) == 0 do continue
        total += 1
        line_ok := true
        for i in 1 ..< len(cps) {
            got := grapheme_break_before(cps[:], i)
            want := boundaries[i]
            if got != want {
                line_ok = false
                if failed < 5 {
                    fmt.printfln("UAX29 mismatch line: %s at cp index %d", l, i)
                }
                break
            }
        }
        if !line_ok {
            failed += 1
            if first_fail == "" do first_fail = l
        }
    }
    fmt.printfln("UAX #29 GraphemeBreakTest: %d/%d lines passed", total - failed, total)
    testing.expectf(t, failed == 0, "%d of %d lines failed, first: %s", failed, total, first_fail)
    testing.expect(t, total > 600)
}

