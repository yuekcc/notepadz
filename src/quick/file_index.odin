package quick

import "core:os"
import "core:slice"
import "core:strings"

File_Index :: struct {
    root: string,
    files: [dynamic]string,
}

file_index_destroy :: proc(idx: ^File_Index) {
    delete(idx.root)
    for f in idx.files do delete(f)
    delete(idx.files)
    idx^ = {}
}

@(private)
Ignore_Rule :: struct {
    pattern: string,
    base: string,
    base_len: int,
    negated: bool,
    dir_only: bool,
    anchored: bool,
}

@(private)
glob_class_match :: proc(pat: []u8, pi: int, ch: u8) -> (matched: bool, next_pi: int, ok: bool) {
    // pat[pi] == '['
    i := pi + 1
    neg := false
    if i < len(pat) && (pat[i] == '!' || pat[i] == '^') {
        neg = true
        i += 1
    }
    hit := false
    first := true
    for i < len(pat) {
        if pat[i] == ']' && !first {
            if neg do hit = !hit
            return hit, i + 1, true
        }
        first = false
        lo := pat[i]
        if i + 2 < len(pat) && pat[i + 1] == '-' && pat[i + 2] != ']' {
            hi := pat[i + 2]
            if ch >= lo && ch <= hi do hit = true
            i += 3
        } else {
            if ch == lo do hit = true
            i += 1
        }
    }
    return false, pi, false
}

@(private)
glob_match_at :: proc(pat, name: []u8, pi_in, ni_in: int) -> bool {
    pi := pi_in
    ni := ni_in
    for pi < len(pat) {
        c := pat[pi]
        if c == '*' {
            if pi + 1 < len(pat) && pat[pi + 1] == '*' {
                rest := pi + 2
                if rest < len(pat) && pat[rest] == '/' {
                    // '**/' 可匹配零层或多层目录
                    if glob_match_at(pat, name, rest + 1, ni) do return true
                    for k := ni; k < len(name); k += 1 {
                        if name[k] == '/' && glob_match_at(pat, name, rest + 1, k + 1) do return true
                    }
                    return false
                }
                for k := ni; k <= len(name); k += 1 {
                    if glob_match_at(pat, name, rest, k) do return true
                }
                return false
            }
            for k := ni; k <= len(name); k += 1 {
                if glob_match_at(pat, name, pi + 1, k) do return true
                if k < len(name) && name[k] == '/' do break
            }
            return false
        }
        if c == '?' {
            if ni >= len(name) || name[ni] == '/' do return false
            pi += 1
            ni += 1
            continue
        }
        if c == '[' {
            if ni >= len(name) do return false
            matched, next_pi, ok := glob_class_match(pat, pi, name[ni])
            if !ok {
                if ni >= len(name) || name[ni] != '[' do return false
                pi += 1
                ni += 1
                continue
            }
            if !matched do return false
            pi = next_pi
            ni += 1
            continue
        }
        if ni >= len(name) || name[ni] != c do return false
        pi += 1
        ni += 1
    }
    return ni == len(name)
}

@(private)
gitignore_glob_match :: proc(pattern, name: string) -> bool {
    return glob_match_at(transmute([]u8)pattern, transmute([]u8)name, 0, 0)
}

@(private)
parse_ignore_rule :: proc(line: string, base: string) -> (rule: Ignore_Rule, ok: bool) {
    s := strings.trim_right_space(line)
    if len(s) == 0 || s[0] == '#' do return rule, false
    if s[0] == '!' {
        rule.negated = true
        s = s[1:]
    }
    if len(s) == 0 do return rule, false
    if s[len(s) - 1] == '/' {
        rule.dir_only = true
        s = s[:len(s) - 1]
    }
    if len(s) == 0 do return rule, false
    if s[0] == '/' {
        rule.anchored = true
        s = s[1:]
    } else if strings.contains_rune(s, '/') {
        rule.anchored = true
    }
    if len(s) == 0 do return rule, false
    // 仅反斜杠转义前导 # 或 ! 的情况不在本索引器支持范围内
    rule.pattern = strings.clone(s)
    rule.base = base
    rule.base_len = len(base)
    return rule, true
}

@(private)
rule_matches :: proc(rule: ^Ignore_Rule, rel: string, is_dir: bool) -> bool {
    if rule.dir_only && !is_dir do return false
    sub := rel
    if rule.base_len > 0 {
        if len(rel) <= rule.base_len || !strings.has_prefix(rel, rule.base[:rule.base_len]) do return false
        sub = rel[rule.base_len:]
    }
    if rule.anchored {
        return gitignore_glob_match(rule.pattern, sub)
    }
    base_off := strings.last_index_byte(sub, '/') + 1
    return gitignore_glob_match(rule.pattern, sub[base_off:])
}

@(private)
is_ignored :: proc(rules: []Ignore_Rule, rel: string, is_dir: bool) -> bool {
    ignored := false
    for &rule in rules {
        if rule_matches(&rule, rel, is_dir) {
            ignored = !rule.negated
        }
    }
    return ignored
}

@(private)
load_gitignore_rules :: proc(abs_dir, base_rel: string, rules: ^[dynamic]Ignore_Rule, owned: ^[dynamic]string) {
    path := strings.concatenate({abs_dir, "/.gitignore"}, context.temp_allocator)
    data, err := os.read_entire_file(path, context.temp_allocator)
    if err != nil do return
    base := ""
    if len(base_rel) > 0 {
        base = strings.concatenate({base_rel, "/"}, context.temp_allocator)
    }
    text := string(data)
    for raw in strings.split_lines_iterator(&text) {
        line := strings.trim_right(raw, "\r")
        if r, ok := parse_ignore_rule(line, base); ok {
            if len(r.base) > 0 {
                r.base = strings.clone(r.base)
                append(owned, r.base)
            }
            append(owned, r.pattern)
            append(rules, r)
        }
    }
}

@(private)
File_Index_Build_State :: struct {
    idx: ^File_Index,
    owned: [dynamic]string,
    rules: [dynamic]Ignore_Rule,
}

@(private)
walk_dir :: proc(st: ^File_Index_Build_State, abs_dir, rel_dir: string) {
    rules_start := len(st.rules)
    defer resize(&st.rules, rules_start)

    load_gitignore_rules(abs_dir, rel_dir, &st.rules, &st.owned)

    entries, err := os.read_all_directory_by_path(abs_dir, context.temp_allocator)
    if err != nil do return
    // 按名称排序，保证输出稳定
    slice.sort_by(entries, proc(a, b: os.File_Info) -> bool {
        return strings.compare(a.name, b.name) < 0
    })

    for fi in entries {
        name := fi.name
        if name == "." || name == ".." do continue
        if fi.type == .Directory {
            if name == ".git" do continue
            rel := len(rel_dir) == 0 ? strings.clone(name, context.temp_allocator) : strings.concatenate({rel_dir, "/", name}, context.temp_allocator)
            if is_ignored(st.rules[:], rel, true) do continue
            sub_abs := strings.concatenate({abs_dir, "/", name}, context.temp_allocator)
            walk_dir(st, sub_abs, rel)
        } else if fi.type == .Regular || fi.type == .Undetermined {
            rel := len(rel_dir) == 0 ? strings.clone(name, context.temp_allocator) : strings.concatenate({rel_dir, "/", name}, context.temp_allocator)
            if is_ignored(st.rules[:], rel, false) do continue
            append(&st.idx.files, strings.clone(rel))
        }
    }
}

file_index_build :: proc(root: string) -> File_Index {
    idx := File_Index{
        root = strings.clone(root),
        files = make([dynamic]string),
    }
    st := File_Index_Build_State{
        idx = &idx,
        owned = make([dynamic]string),
        rules = make([dynamic]Ignore_Rule),
    }
    defer {
        for s in st.owned do delete(s)
        delete(st.owned)
        delete(st.rules)
    }
    walk_dir(&st, root, "")
    slice.sort_by(idx.files[:], proc(a, b: string) -> bool {
        return strings.compare(a, b) < 0
    })
    return idx
}

file_index_full_path :: proc(idx: ^File_Index, rel: string, allocator := context.allocator) -> string {
    full := strings.concatenate({idx.root, "/", rel}, allocator)
    when ODIN_OS == .Windows {
        b := transmute([]u8)full
        for i in 0 ..< len(b) {
            if b[i] == '/' do b[i] = '\\'
        }
    }
    return full
}

Fuzzy_Rank :: struct {
    index: int,
    score: i32,
    recent: bool,
}

rank_fuzzy :: proc(query: string, candidates: []string, recents: []string, use_dp: bool, out: ^[dynamic]Fuzzy_Rank) {
    clear(out)
    for cand, i in candidates {
        score: i32
        ok: bool
        if use_dp {
            score, ok = fuzzy_score_dp(query, cand)
        } else {
            score, ok = fuzzy_score_greedy(query, cand)
        }
        if len(query) == 0 do ok = true
        if !ok do continue
        is_recent := false
        for r in recents {
            if r == cand {
                is_recent = true
                score += 40
                break
            }
        }
        append(out, Fuzzy_Rank{index = i, score = score, recent = is_recent})
    }
    slice.sort_by(out[:], proc(a, b: Fuzzy_Rank) -> bool {
        if a.score != b.score do return a.score > b.score
        if a.recent != b.recent do return a.recent
        return a.index < b.index
    })
}
