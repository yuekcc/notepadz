package quick

import "core:strings"
import "core:testing"

@(test)
test_fuzzy_scorers_match_and_case :: proc(t: ^testing.T) {
    for use_dp in ([2]bool{false, true}) {
        score_fn := use_dp ? fuzzy_score_dp : fuzzy_score_greedy
        s1, ok1 := score_fn("json", "JSON Minify")
        s2, ok2 := score_fn("json", "src/data/light_modern.json")
        _, miss := score_fn("zzz", "JSON Minify")
        testing.expect(t, ok1 && ok2 && !miss)
        testing.expectf(t, s1 > 0 && s2 > 0 && s1 > s2, "dp=%v json scores %d %d", use_dp, s1, s2)
        _, empty_ok := score_fn("", "anything")
        testing.expect(t, empty_ok)
        _, no_match := score_fn("abc", "")
        testing.expect(t, !no_match)
    }
}

@(test)
test_fuzzy_prefers_boundaries_and_consecutive :: proc(t: ^testing.T) {
    score_fn := fuzzy_score_dp
    a, _ := score_fn("gtf", "Go To File")
    b, _ := score_fn("gtf", "get_this_from_settings")
    testing.expectf(t, a > b, "boundary match %d should beat scattered %d", a, b)
    c, _ := score_fn("min", "minify")
    d, _ := score_fn("min", "command_palette_minify")
    testing.expectf(t, c > d, "short consecutive %d should beat longer %d", c, d)
}

@(test)
test_file_index_respects_gitignore :: proc(t: ^testing.T) {
    idx := file_index_build("testdata/gitignore_fixture")
    defer file_index_destroy(&idx)
    joined := strings.join(idx.files[:], "\n", context.temp_allocator)
    expected := strings.join([]string{
        ".gitignore",
        "build/keep.sh",
        "keep.txt",
        "nested/.gitignore",
        "nested/important.gen",
        "nested/public.txt",
        "nested/temp/keep.txt",
        "src/main.odin",
    }, "\n", context.temp_allocator)
    testing.expectf(t, joined == expected, "got:\n%s\nwant:\n%s", joined, expected)
}

@(test)
test_file_index_matches_repo_gitignore :: proc(t: ^testing.T) {
    idx := file_index_build(".")
    defer file_index_destroy(&idx)
    for f in idx.files {
        testing.expectf(t, !strings.has_prefix(f, "build/cui_clang/"), "ignored dir leaked: %s", f)
        testing.expectf(t, !strings.has_suffix(f, ".exe"), "ignored exe leaked: %s", f)
    }
    found := false
    for f in idx.files {
        if f == "build/build_cui_clang.sh" do found = true
    }
    testing.expect(t, found)
}

@(test)
test_rank_fuzzy_recent_boost :: proc(t: ^testing.T) {
    cands := []string{"src/gui/main.odin", "src/edit_core/main.odin", "README.md"}
    out := make([dynamic]Fuzzy_Rank, context.temp_allocator)
    rank_fuzzy("main", cands, nil, false, &out)
    testing.expect(t, len(out) == 2)
    before := out[0].index
    rank_fuzzy("main", cands, []string{"src/edit_core/main.odin"}, false, &out)
    testing.expectf(t, out[0].index == 1 && out[0].recent && before == 0, "recent boost got %d recent=%v", out[0].index, out[0].recent)
}
