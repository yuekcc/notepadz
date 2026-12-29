package highlight

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"

Test_Doc :: struct {
    data: []u8,
}

test_read_fwd :: proc(ctx: rawptr, off: int) -> []u8 {
    d := cast(^Test_Doc)ctx
    if off >= len(d.data) do return nil
    return d.data[off:]
}

@(test)
test_glob_match :: proc(t: ^testing.T) {
    Case :: struct {
        pattern, name: string,
        expected: bool,
    }
    windows := ODIN_OS == .Windows
    cases := []Case{
        {"", "", true},
        {"x", "", false},
        {"", "x", false},
        {"abc", "abc", true},
        {"*", "abc", true},
        {"*c", "abc", true},
        {"*b", "abc", false},
        {"a*", "abc", true},
        {"b*", "abc", false},
        {"a*", "a", true},
        {"*a", "a", true},
        {"a*b*c*d*e*", "axbxcxdxe", true},
        {"a*b*c*d*e*", "axbxcxdxexxx", true},
        {"*x", "xxx", true},
        {"a*", "ab/c", false},
        {"a*b", "a/b", false},
        {"a*/b", "abc/b", true},
        {"a*/b", "a/c/b", false},
        {"a*b*c*d*e*/f", "axbxcxdxe/f", true},
        {"a*b*c*d*e*/f", "axbxcxdxexxx/f", true},
        {"a*b*c*d*e*/f", "axbxcxdxe/xxx/f", false},
        {"a*b*c*d*e*/f", "axbxcxdxexxx/fff", false},
        {"*", "", true},
        {"**", "", true},
        {"a**", "a", true},
        {"**a", "a", true},
        {"**", "abc", true},
        {"**", "foo/baz/bar", true},
        {"**c", "abc", true},
        {"**b", "abc", false},
        {"a**c", "ac", true},
        {"a**c", "abc", true},
        {"a**c", "abd", false},
        {"a**d", "abc", false},
        {"a**c", "a/bc", true},
        {"a**c", "ab/c", true},
        {"a**c", "a/b/c", true},
        {"a/**c", "ac", false},
        {"a/**c", "a/c", true},
        {"a/**c", "b/c", false},
        {"a/**c", "a/d", false},
        {"a/**c", "a/b/c", true},
        {"a/**c", "a/b/d", false},
        {"a/**c", "d/b/c", false},
        {"a**/c", "ac", false},
        {"a**/c", "a/c", true},
        {"a**/c", "b/c", false},
        {"a**/c", "a/d", false},
        {"a**/c", "a/b/c", true},
        {"a**/c", "a/b/d", false},
        {"a**/c", "d/b/c", false},
        {"a/**/c", "ac", false},
        {"a/**/c", "a/c", true},
        {"a/**/c", "b/c", false},
        {"a/**/c", "a/d", false},
        {"a/**/c", "a/bc", false},
        {"a/**/c", "a/b/c", true},
        {"a/**/c", "a/b/d", false},
        {"a/**/c", "d/b/c", false},
        {"a*b**c", "abc", true},
        {"a*b**c", "aXbYc", true},
        {"a*b**c", "aXb/Yc", true},
        {"a*b**c", "aXbY/Yc", true},
        {"a*b**c", "aXb/Y/c", true},
        {"a*b**c", "a/XbYc", false},
        {"a*b**c", "aX/XbYc", false},
        {"a*b**c", "a/X/bYc", false},
        {"a**b*c", "abc", true},
        {"a**b*c", "aXbYc", true},
        {"a**b*c", "aXb/Yc", false},
        {"a**b*c", "aXbY/Yc", false},
        {"a**b*c", "aXb/Y/c", false},
        {"a**b*c", "a/XbYc", true},
        {"a**b*c", "aX/XbYc", true},
        {"a**b*c", "a/X/bYc", true},
        {"a**b*c", "a/b/bc", true},
        {"a/**/*c", "a/b/c", true},
        {"a**b**c", "abc", true},
        {"a**b**c", "aXbYc", true},
        {"a**b**c", "aXb/Yc", true},
        {"a**b**c", "aXbY/Yc", true},
        {"a**b**c", "aXb/Y/c", true},
        {"a**b**c", "a/XbYc", true},
        {"a**b**c", "aX/XbYc", true},
        {"a**b**c", "a/X/bYc", true},
        {"*.txt", "file.TXT", true},
        {"**/*.rs", "dir/file.RS", true},
        {"**/*.rs", "foo.rs", true},
        {"**/*.rs", "dir/foo.rs", true},
        {"**/*.rs", "dir/sub/foo.rs", true},
        {"**/*.rs", "foo.txt", false},
        {"**/*.rs", "dir/foo.txt", false},
        {"**/Cargo.toml", "Cargo.toml", true},
        {"**/Cargo.toml", "dir/Cargo.toml", true},
        {"**/Cargo.toml", "dir/sub/Cargo.toml", true},
        {"**/Cargo.toml", "Cargo.lock", false},
        {"**/Cargo.toml", "dir/Cargo.lock", false},
        {"a*b", `a\b`, !windows},
        {"a/**/c", `a\c`, windows},
        {`a\b`, `a\b`, !windows},
        {"**/a/b", `a\b`, windows},
        {`**/a\b`, "a/b", false},
    }
    for c in cases {
        got := glob_match(c.pattern, c.name)
        testing.expectf(t, got == c.expected, "glob(%q, %q) got %v want %v", c.pattern, c.name, got, c.expected)
    }
}

@(test)
test_language_for_path :: proc(t: ^testing.T) {
    testing.expect(t, language_id_for_path("src/main.rs") == "rust")
    testing.expect(t, language_id_for_path("Makefile") == "makefile")
    testing.expect(t, language_id_for_path("dir/GNUmakefile") == "makefile")
    testing.expect(t, language_id_for_path("dir/Makefile.local") == "makefile")
    testing.expect(t, language_id_for_path("rules.mk") == "makefile")
    testing.expect(t, language_id_for_path("script.fish") == "fish")
    testing.expect(t, language_id_for_path("boot.s") == "gas")
    testing.expect(t, language_id_for_path("app.desktop") == "properties")
    testing.expect(t, language_id_for_path("COMMIT_EDITMSG") == "git-commit")
    testing.expect(t, language_id_for_path("git-rebase-todo") == "git-rebase")
    testing.expect(t, language_id_for_path("Cargo.toml") == "toml")
    testing.expect(t, language_id_for_path("page.html") == "xml")
    testing.expect(t, language_id_for_path("data.jsonc") == "json")
    testing.expect(t, language_id_for_path(".gitignore") == "ignore")
    testing.expect(t, language_id_for_path("rules.lsh") == "lsh")
    testing.expect(t, language_id_for_path("prog.cs") == "csharp")
    testing.expect(t, language_id_for_path("prog.h") == "cpp")
    testing.expect(t, language_id_for_path("prog.c") == "c")
    testing.expect(t, language_id_for_path("batch.bat") == "")
    testing.expect(t, len(LANGUAGES) == 30)
    testing.expect(t, HIGHLIGHT_KIND_COUNT == 22)
}

@(test)
test_highlighter_multiline_comment :: proc(t: ^testing.T) {
    src := "let a = 1;\n/* start\nmiddle\nend */ let b = 2;\n"
    td := Test_Doc{data = transmute([]u8)src}
    doc := Doc{ctx = rawptr(&td), read_forward = test_read_fwd}
    lang, _ := language_for_id("rust")

    h: Highlighter
    highlighter_init(&h, doc, lang.entrypoint)
    defer highlighter_destroy(&h)
    spans := make([dynamic]Highlight_Span, context.temp_allocator)

    // line 0
    highlighter_parse_next_line(&h, &spans)
    line_start := spans[0].start
    testing.expect(t, line_start == 0)
    has_let := false
    has_num := false
    for i := 0; i + 1 < len(spans); i += 1 {
        s := spans[i].start - line_start
        e := spans[i + 1].start - line_start
        if spans[i].kind == .KeywordOther && s == 0 && e == 3 do has_let = true
        if spans[i].kind == .ConstantNumeric && s == 8 && e == 9 do has_num = true
    }
    testing.expect(t, has_let && has_num)

    // line 1: block comment starts
    highlighter_parse_next_line(&h, &spans)
    line_start = spans[0].start
    testing.expect(t, line_start == 11)
    testing.expect(t, len(spans) == 2 && spans[0].kind == .Comment && spans[1].start - line_start == 8)

    // line 2: comment state persists across lines
    highlighter_parse_next_line(&h, &spans)
    line_start = spans[0].start
    testing.expect(t, line_start == 20)
    testing.expect(t, len(spans) == 2 && spans[0].kind == .Comment && spans[1].start - line_start == 6)

    // line 3: comment ends, then code continues on the same line
    highlighter_parse_next_line(&h, &spans)
    line_start = spans[0].start
    testing.expect(t, line_start == 27)
    has_comment := false
    has_let = false
    for i := 0; i + 1 < len(spans); i += 1 {
        s := spans[i].start - line_start
        e := spans[i + 1].start - line_start
        if spans[i].kind == .Comment && s == 0 && e == 6 do has_comment = true
        if spans[i].kind == .KeywordOther && s == 7 && e == 10 do has_let = true
    }
    testing.expect(t, has_comment && has_let)
}

@(test)
test_markdown_embedded_language :: proc(t: ^testing.T) {
    src := "```json\n{\"a\": true}\n```\n"
    td := Test_Doc{data = transmute([]u8)src}
    doc := Doc{ctx = rawptr(&td), read_forward = test_read_fwd}
    lang, _ := language_for_id("markdown")

    h: Highlighter
    highlighter_init(&h, doc, lang.entrypoint)
    defer highlighter_destroy(&h)
    spans := make([dynamic]Highlight_Span, context.temp_allocator)

    highlighter_parse_next_line(&h, &spans) // fence
    highlighter_parse_next_line(&h, &spans) // json line
    line_start := spans[0].start
    found := false
    for i := 0; i + 1 < len(spans); i += 1 {
        s := spans[i].start - line_start
        e := spans[i + 1].start - line_start
        if spans[i].kind == .ConstantLanguage && s == 6 && e == 10 do found = true
    }
    testing.expectf(t, found, "embedded json true not highlighted")
}

fresh_line_spans :: proc(doc: Doc, entrypoint: u32, target: int) -> []Highlight_Span {
    h: Highlighter
    highlighter_init(&h, doc, entrypoint)
    defer highlighter_destroy(&h)
    spans := make([dynamic]Highlight_Span, context.temp_allocator)
    for h.logical_pos_y <= target {
        highlighter_parse_next_line(&h, &spans)
    }
    res := make([]Highlight_Span, len(spans), context.temp_allocator)
    copy(res, spans[:])
    return res
}

spans_equal :: proc(a, b: []Highlight_Span) -> bool {
    if len(a) != len(b) do return false
    for i in 0 ..< len(a) {
        if a[i] != b[i] do return false
    }
    return true
}

@(test)
test_cache_seek_and_invalidate :: proc(t: ^testing.T) {
    src := "let a = 1;\n/* start\nmiddle\nend */ let b = 2;\nlet c = 3;\nlet d = 4;\n"
    td := Test_Doc{data = transmute([]u8)src}
    doc := Doc{ctx = rawptr(&td), read_forward = test_read_fwd}
    lang, _ := language_for_id("rust")

    cache := cache_new()
    defer cache_destroy(&cache)
    h: Highlighter
    highlighter_init(&h, doc, lang.entrypoint)
    defer highlighter_destroy(&h)
    spans := make([dynamic]Highlight_Span, context.temp_allocator)

    cache_parse_line(&cache, &h, 4, &spans)
    testing.expect(t, spans_equal(spans[:], fresh_line_spans(doc, lang.entrypoint, 4)))

    cache_parse_line(&cache, &h, 1, &spans)
    testing.expect(t, spans_equal(spans[:], fresh_line_spans(doc, lang.entrypoint, 1)))

    cache_parse_line(&cache, &h, 3, &spans)
    testing.expect(t, spans_equal(spans[:], fresh_line_spans(doc, lang.entrypoint, 3)))

    // 修改第 2 行，使块注释提前结束，再重新解析后续行
    src2 := "let a = 1;\n/* start\nend */\nlet b = 2;\nlet c = 3;\nlet d = 4;\n"
    td.data = transmute([]u8)src2
    cache_invalidate_from(&cache, 2)
    fresh_h: Highlighter
    highlighter_init(&fresh_h, doc, lang.entrypoint)
    defer highlighter_destroy(&fresh_h)
    cache_parse_line(&cache, &fresh_h, 4, &spans)
    testing.expect(t, spans_equal(spans[:], fresh_line_spans(doc, lang.entrypoint, 4)))
}

@(test)
test_cache_checkpoints_and_invalidate :: proc(t: ^testing.T) {
    data := make([dynamic]u8)
    defer delete(data)
    for _ in 0 ..< 2100 {
        append(&data, ..transmute([]u8)string("let x = 1;\n"))
    }
    td := Test_Doc{data = data[:]}
    doc := Doc{ctx = rawptr(&td), read_forward = test_read_fwd}
    lang, _ := language_for_id("rust")

    cache := cache_new()
    defer cache_destroy(&cache)
    h: Highlighter
    highlighter_init(&h, doc, lang.entrypoint)
    defer highlighter_destroy(&h)
    spans := make([dynamic]Highlight_Span, context.temp_allocator)

    cache_parse_line(&cache, &h, 2000, &spans)
    testing.expect(t, spans_equal(spans[:], fresh_line_spans(doc, lang.entrypoint, 2000)))
    testing.expect(t, len(cache.checkpoints) == 2)

    cache_parse_line(&cache, &h, 1500, &spans)
    testing.expect(t, spans_equal(spans[:], fresh_line_spans(doc, lang.entrypoint, 1500)))

    // 修改第 500 行：let -> if，使关键字种类变化
    line_off := 500 * 11
    data[line_off] = 'i'
    data[line_off + 1] = 'f'
    data[line_off + 2] = ' '
    cache_invalidate_from(&cache, 500)
    testing.expect(t, len(cache.checkpoints) == 1)

    h2: Highlighter
    highlighter_init(&h2, doc, lang.entrypoint)
    defer highlighter_destroy(&h2)
    cache_parse_line(&cache, &h2, 1500, &spans)
    testing.expect(t, spans_equal(spans[:], fresh_line_spans(doc, lang.entrypoint, 1500)))
}

@(test)
test_highlight_corpus_golden :: proc(t: ^testing.T) {
    expected_data, err := os.read_entire_file("testdata/highlighting-tests.expected", context.temp_allocator)
    if err != nil {
        testing.expectf(t, false, "cannot read expected file: %v", err)
        return
    }
    expected_text := string(expected_data)
    exp_line_no := 0

    dir := "testdata/highlighting-tests"
    entries, derr := os.read_all_directory_by_path(dir, context.temp_allocator)
    if derr != nil {
        testing.expectf(t, false, "cannot read corpus dir: %v", derr)
        return
    }
    names := make([dynamic]string)
    defer delete(names)
    for e in entries {
        append(&names, e.name)
    }
    // 保持与生成工具一致的排序
    for i := 1; i < len(names); i += 1 {
        cur := names[i]
        j := i - 1
        for j >= 0 && names[j] > cur {
            names[j + 1] = names[j]
            j -= 1
        }
        names[j + 1] = cur
    }

    for name in names {
        path := strings.concatenate({dir, "/", name}, context.temp_allocator)
        lang_id := language_id_for_path(path)
        expected_header, ok := strings.split_lines_iterator(&expected_text)
        if !ok {
            testing.expectf(t, false, "expected file ended early at %s", name)
            return
        }
        actual_header := fmt.tprintf("file %s %s", name, len(lang_id) > 0 ? lang_id : "-")
        if !testing.expectf(t, expected_header == actual_header, "line %d got %q want %q", exp_line_no, actual_header, expected_header) {
            return
        }
        exp_line_no += 1
        if len(lang_id) == 0 do continue

        lang, _ := language_for_id(lang_id)
        data, rerr := os.read_entire_file(path, context.temp_allocator)
        if rerr != nil {
            testing.expectf(t, false, "cannot read %s", path)
            return
        }
        td := Test_Doc{data = data}
        doc := Doc{ctx = rawptr(&td), read_forward = test_read_fwd}
        h: Highlighter
        highlighter_init(&h, doc, lang.entrypoint)
        spans := make([dynamic]Highlight_Span, context.temp_allocator)
        line_no := 0
        for h.offset < len(data) {
            highlighter_parse_next_line(&h, &spans)
            sb := strings.builder_make(context.temp_allocator)
            count := 0
            if len(spans) > 0 {
                line_start := spans[0].start
                for i := 0; i + 1 < len(spans); i += 1 {
                    if spans[i].kind == .Other do continue
                    s := spans[i].start - line_start
                    e := spans[i + 1].start - line_start
                    fmt.sbprintf(&sb, " %d-%d:%v", s, e, spans[i].kind)
                    count += 1
                }
            }
            actual_line := fmt.tprintf("%d %d%s", line_no, count, strings.to_string(sb))
            expected_line, ok2 := strings.split_lines_iterator(&expected_text)
            if !ok2 {
                testing.expectf(t, false, "expected file ended early at %s line %d", name, line_no)
                highlighter_destroy(&h)
                return
            }
            if !testing.expectf(t, expected_line == actual_line, "%s line %d got %q want %q", name, line_no, actual_line, expected_line) {
                highlighter_destroy(&h)
                return
            }
            exp_line_no += 1
            line_no += 1
        }
        highlighter_destroy(&h)
    }
}

Chunked_Test_Doc :: struct {
    data: []u8,
    chunk_size: int,
}

chunked_read_fwd :: proc(ctx: rawptr, off: int) -> []u8 {
    d := cast(^Chunked_Test_Doc)ctx
    if off >= len(d.data) do return nil
    end := min(len(d.data), off + d.chunk_size)
    return d.data[off:end]
}

@(test)
test_long_line_cross_chunk_offset_alignment :: proc(t: ^testing.T) {
    data := make([dynamic]u8)
    defer delete(data)
    // 80 KB 单行（远超 MAX_LINE_LEN=32768），后接正常 Rust 代码行
    for i in 0 ..< 80 * 1024 do append(&data, 'a')
    append(&data, '\n')
    append(&data, ..transmute([]u8)string("let alpha = 1;\n/* multi\nline */ let beta = 2;\n"))

    td_full := Test_Doc{data = data[:]}
    doc_full := Doc{ctx = rawptr(&td_full), read_forward = test_read_fwd}
    lang, _ := language_for_id("rust")

    chunk_sizes := []int{37, 16384, 40000, 90000}
    for cs in chunk_sizes {
        td := Chunked_Test_Doc{data = data[:], chunk_size = cs}
        doc := Doc{ctx = rawptr(&td), read_forward = chunked_read_fwd}

        h_full: Highlighter
        highlighter_init(&h_full, doc_full, lang.entrypoint)
        h_chunk: Highlighter
        highlighter_init(&h_chunk, doc, lang.entrypoint)

        s_full := make([dynamic]Highlight_Span, context.temp_allocator)
        s_chunk := make([dynamic]Highlight_Span, context.temp_allocator)

        for line in 0 ..< 4 {
            highlighter_parse_next_line(&h_full, &s_full)
            highlighter_parse_next_line(&h_chunk, &s_chunk)
            testing.expectf(t, h_full.offset == h_chunk.offset, "cs %d line %d offset got %d want %d", cs, line, h_chunk.offset, h_full.offset)
            testing.expectf(t, h_full.logical_pos_y == h_chunk.logical_pos_y, "cs %d line %d logical y mismatch", cs, line)
            testing.expectf(t, spans_equal(s_chunk[:], s_full[:]), "cs %d line %d spans differ", cs, line)
        }
        highlighter_destroy(&h_full)
        highlighter_destroy(&h_chunk)
    }
}

@(test)
test_cache_budget_replay_and_compaction :: proc(t: ^testing.T) {
    data := make([dynamic]u8)
    defer delete(data)
    total_lines := 20000
    for i in 0 ..< total_lines {
        if i % 97 == 10 {
            append(&data, ..transmute([]u8)string("/* start comment\n"))
        } else if i % 97 == 23 {
            append(&data, ..transmute([]u8)string("end */ let v = 7;\n"))
        } else {
            append(&data, ..transmute([]u8)string("let x = 42; // line\n"))
        }
    }
    td := Test_Doc{data = data[:]}
    doc := Doc{ctx = rawptr(&td), read_forward = test_read_fwd}
    lang, _ := language_for_id("rust")

    cache := cache_new()
    defer cache_destroy(&cache)
    h: Highlighter
    highlighter_init(&h, doc, lang.entrypoint)
    defer highlighter_destroy(&h)

    first_spans := make([dynamic]Highlight_Span, context.temp_allocator)
    p0, _ := cache_parse_line_budget(&cache, &h, 5000, &first_spans, 300)
    testing.expect(t, !p0)
    testing.expectf(t, h.logical_pos_y == 300, "first budget step reached line %d want 300", h.logical_pos_y)

    targets := []int{15000, 300, 19990, 5000}
    for target in targets {
        spans := make([dynamic]Highlight_Span, context.temp_allocator)
        budget := 300
        frames := 0
        for {
            parsed, _ := cache_parse_line_budget(&cache, &h, target, &spans, budget)
            frames += 1
            testing.expectf(t, frames < 5000, "budgeted replay did not converge for target %d", target)
            if !parsed do continue

            want := fresh_line_spans(doc, lang.entrypoint, target)
            testing.expectf(t, spans_equal(spans[:], want), "budgeted spans mismatch for target %d", target)
            break
        }
    }

    // 直接测试检查点抽稀压缩的有序性与所有权释放
    big_cache := cache_new()
    defer cache_destroy(&big_cache)
    for i in 0 ..< MAX_CHECKPOINTS + 37 {
        st := Highlighter_State{offset = i * 1024, logical_pos_y = i * 1024}
        st.state.stack = make([]u32, 2)
        st.state.stack[0] = u32(i)
        append(&big_cache.checkpoints, st)
    }
    cache_compact_checkpoints(&big_cache)
    testing.expect(t, len(big_cache.checkpoints) <= MAX_CHECKPOINTS)
    testing.expect(t, big_cache.checkpoints[0].logical_pos_y == 0)
    for i in 1 ..< len(big_cache.checkpoints) {
        testing.expect(t, big_cache.checkpoints[i].logical_pos_y > big_cache.checkpoints[i - 1].logical_pos_y)
    }
    ci := cache_find_checkpoint(&big_cache, 50 * 1024)
    testing.expect(t, ci >= 0 && big_cache.checkpoints[ci].logical_pos_y <= 50 * 1024)
    testing.expect(t, big_cache.checkpoints[ci].state.stack[0] == u32(big_cache.checkpoints[ci].logical_pos_y / 1024))
}
