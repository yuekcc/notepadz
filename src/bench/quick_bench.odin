package main

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:time"
import quick "../quick"

Cmd_Entry :: struct {
    id: string,
    title: string,
    keywords: string,
}

Cmd_Query :: struct {
    query: string,
    expected: string,
}

File_Query :: struct {
    query: string,
    expected: []string,
}

split_fields :: proc(line: string, sep: u8) -> []string {
    return strings.split(line, string([]u8{sep}), context.temp_allocator)
}

load_commands :: proc(path: string) -> [dynamic]Cmd_Entry {
    out := make([dynamic]Cmd_Entry)
    data, err := os.read_entire_file(path, context.allocator)
    if err != nil do return out
    defer delete(data)
    text := string(data)
    for line in strings.split_lines_iterator(&text) {
        l := strings.trim_space(line)
        if len(l) == 0 || l[0] == '#' do continue
        cols := split_fields(l, '\t')
        if len(cols) < 2 do continue
        kw := len(cols) > 2 ? cols[2] : ""
        append(&out, Cmd_Entry{id = strings.clone(cols[0]), title = strings.clone(cols[1]), keywords = strings.clone(kw)})
    }
    return out
}

load_cmd_queries :: proc(path: string) -> [dynamic]Cmd_Query {
    out := make([dynamic]Cmd_Query)
    data, err := os.read_entire_file(path, context.allocator)
    if err != nil do return out
    defer delete(data)
    text := string(data)
    for line in strings.split_lines_iterator(&text) {
        l := strings.trim_space(line)
        if len(l) == 0 || l[0] == '#' do continue
        cols := split_fields(l, '\t')
        if len(cols) < 2 do continue
        append(&out, Cmd_Query{query = strings.clone(cols[0]), expected = strings.clone(cols[1])})
    }
    return out
}

load_file_queries :: proc(path: string) -> [dynamic]File_Query {
    out := make([dynamic]File_Query)
    data, err := os.read_entire_file(path, context.allocator)
    if err != nil do return out
    defer delete(data)
    text := string(data)
    for line in strings.split_lines_iterator(&text) {
        l := strings.trim_space(line)
        if len(l) == 0 || l[0] == '#' do continue
        cols := split_fields(l, '\t')
        if len(cols) < 2 do continue
        exp := make([dynamic]string)
        for part in strings.split(cols[1], "|", context.temp_allocator) {
            append(&exp, strings.clone(strings.trim_space(part)))
        }
        append(&out, File_Query{query = strings.clone(cols[0]), expected = exp[:]})
    }
    return out
}

load_files :: proc(path: string) -> [dynamic]string {
    out := make([dynamic]string)
    data, err := os.read_entire_file(path, context.allocator)
    if err != nil do return out
    defer delete(data)
    text := string(data)
    for line in strings.split_lines_iterator(&text) {
        l := strings.trim_right(line, "\r")
        if len(l) == 0 do continue
        append(&out, strings.clone(l))
    }
    return out
}

contains_str :: proc(list: []string, s: string) -> bool {
    for x in list {
        if x == s do return true
    }
    return false
}

command_candidate :: proc(e: Cmd_Entry, buffer: []u8, with_alias: bool) -> string {
    pos := 0
    pos += copy(buffer[pos:], transmute([]u8)e.title)
    if with_alias && len(e.keywords) > 0 {
        buffer[pos] = ' '
        pos += 1
        pos += copy(buffer[pos:], transmute([]u8)e.keywords)
    }
    return string(buffer[:pos])
}

run_commands :: proc(cmds: []Cmd_Entry, queries: []Cmd_Query, use_dp: bool, with_alias: bool) {
    out := make([dynamic]quick.Fuzzy_Rank, context.allocator)
    defer delete(out)
    cand_buf: [4096]u8
    hits1 := 0
    hits3 := 0
    cjk_total, cjk_hit1 := 0, 0
    eng_total, eng_hit1 := 0, 0
    total_ms: f64 = 0
    const_iters := 200
    for q in queries {
        iters := const_iters
        t0 := time.tick_now()
        for _ in 0 ..< iters {
            clear(&out)
            for e, i in cmds {
                cand := command_candidate(e, cand_buf[:], with_alias)
                score: i32
                ok: bool
                if use_dp {
                    score, ok = quick.fuzzy_score_dp(q.query, cand)
                } else {
                    score, ok = quick.fuzzy_score_greedy(q.query, cand)
                }
                if !ok do continue
                append(&out, quick.Fuzzy_Rank{index = i, score = score})
            }
            for i in 0 ..< len(out) {
                j := i
                for j > 0 && out[j].score > out[j - 1].score {
                    out[j], out[j - 1] = out[j - 1], out[j]
                    j -= 1
                }
            }
        }
        dt := time.duration_milliseconds(time.tick_diff(t0, time.tick_now()))
        total_ms += dt / f64(iters)
        hit1 := false
        hit3 := false
        for r, rank in out {
            if cmds[r.index].id == q.expected {
                if rank == 0 do hit1 = true
                if rank < 3 do hit3 = true
                break
            }
        }
        if hit1 do hits1 += 1
        if hit3 do hits3 += 1
        if len(q.query) > 0 && q.query[0] < 0x80 {
            eng_total += 1
            if hit1 do eng_hit1 += 1
        } else {
            cjk_total += 1
            if hit1 do cjk_hit1 += 1
        }
    }
    n := len(queries)
    fmt.printfln("commands scorer=%s alias=%v queries=%d top1=%.1f%% top3=%.1f%% mean_ms=%.4f cjk_top1=%.1f%% eng_top1=%.1f%%",
        use_dp ? "dp" : "greedy", with_alias, n,
        100.0 * f64(hits1) / f64(n), 100.0 * f64(hits3) / f64(n), total_ms / f64(n),
        cjk_total > 0 ? 100.0 * f64(cjk_hit1) / f64(cjk_total) : 0,
        eng_total > 0 ? 100.0 * f64(eng_hit1) / f64(eng_total) : 0)
}

run_files :: proc(files: []string, queries: []File_Query, use_dp: bool, use_recent: bool) {
    out := make([dynamic]quick.Fuzzy_Rank, context.allocator)
    defer delete(out)
    hits1 := 0
    hits3 := 0
    total_ms: f64 = 0
    iters := 20
    for q in queries {
        recents: []string
        if use_recent && len(q.expected) > 0 {
            recents = q.expected[:1]
        }
        t0 := time.tick_now()
        for _ in 0 ..< iters {
            quick.rank_fuzzy(q.query, files, recents, use_dp, &out)
        }
        dt := time.duration_milliseconds(time.tick_diff(t0, time.tick_now()))
        total_ms += dt / f64(iters)
        hit1, hit3 := false, false
        for r, rank in out {
            if contains_str(q.expected, files[r.index]) {
                if rank == 0 do hit1 = true
                if rank < 3 do hit3 = true
                break
            }
        }
        if hit1 do hits1 += 1
        if hit3 do hits3 += 1
    }
    n := len(queries)
    fmt.printfln("files scorer=%s recent=%v queries=%d files=%d top1=%.1f%% top3=%.1f%% mean_ms=%.4f",
        use_dp ? "dp" : "greedy", use_recent, n, len(files),
        100.0 * f64(hits1) / f64(n), 100.0 * f64(hits3) / f64(n), total_ms / f64(n))
}

main :: proc() {
    args := os.args[1:]
    if len(args) >= 2 && args[0] == "--index-bench" {
        runs := 5
        if len(args) >= 3 {
            v, ok := strconv.parse_int(args[2])
            if ok do runs = v
        }
        best: f64 = 1e9
        count := 0
        for _ in 0 ..< runs {
            t0 := time.tick_now()
            idx := quick.file_index_build(args[1])
            dt := time.duration_milliseconds(time.tick_diff(t0, time.tick_now()))
            count = len(idx.files)
            quick.file_index_destroy(&idx)
            if dt < best do best = dt
        }
        fmt.printfln("index_bench root=%s files=%d runs=%d best_ms=%.3f mean_ms=%.3f", args[1], count, runs, best, best)
        return
    }
    if len(args) >= 2 && args[0] == "--dump-files" {
        idx := quick.file_index_build(args[1])
        defer quick.file_index_destroy(&idx)
        for f in idx.files {
            fmt.println(f)
        }
        return
    }
    debug_files := len(args) > 0 && args[0] == "--debug-files"
    dir := "testdata/command-palette"
    if len(args) > 0 && args[0] != "--debug-files" do dir = args[0]
    cmds := load_commands(strings.concatenate({dir, "/commands.tsv"}, context.temp_allocator))
    cqueries := load_cmd_queries(strings.concatenate({dir, "/queries.tsv"}, context.temp_allocator))
    files := load_files(strings.concatenate({dir, "/files.txt"}, context.temp_allocator))
    fqueries := load_file_queries(strings.concatenate({dir, "/file_queries.tsv"}, context.temp_allocator))
    fmt.printfln("corpus commands=%d cmd_queries=%d files=%d file_queries=%d", len(cmds), len(cqueries), len(files), len(fqueries))

    if debug_files {
        out := make([dynamic]quick.Fuzzy_Rank, context.allocator)
        defer delete(out)
        for q in fqueries {
            quick.rank_fuzzy(q.query, files[:], nil, true, &out)
            fmt.printf("query %-14s want=%-60s => ", q.query, strings.join(q.expected[:], "|", context.temp_allocator))
            for r, rank in out {
                if rank >= 3 do break
                fmt.printf("%s(%.0f) ", files[r.index], f64(r.score))
            }
            fmt.println()
        }
        return
    }
    for use_dp in ([2]bool{false, true}) {
        for with_alias in ([2]bool{false, true}) {
            run_commands(cmds[:], cqueries[:], use_dp, with_alias)
        }
    }
    for use_dp in ([2]bool{false, true}) {
        for use_recent in ([2]bool{false, true}) {
            run_files(files[:], fqueries[:], use_dp, use_recent)
        }
    }
}
