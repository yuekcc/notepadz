package main

import "core:fmt"
import "core:os"
import "core:strings"
import "core:time"
import quick "../quick"

Entry :: struct { id, title, keywords: string }
Query :: struct { query, expected: string }
Scenario :: struct { name: string, has_file, has_sel, editable, has_project: bool }

list_contains :: proc(list: []string, s: string) -> bool {
    for x in list {
        if x == s do return true
    }
    return false
}

needs_file := []string{
    "reopen_with_encoding", "save_with_encoding", "copy_path", "copy_relative_path",
    "open_in_terminal", "reveal_in_explorer",
}
needs_selection := []string{
    "cut", "copy", "clear_selection", "format_selection", "select_word",
}
needs_editable := []string{
    "undo", "redo", "cut", "paste", "save_with_encoding", "toggle_overtype",
    "move_line_up", "move_line_down", "delete_duplicate_lines", "delete_blank_lines",
    "sort_lines_asc", "sort_lines_desc", "upper_case", "lower_case", "title_case",
    "json_pretty", "json_minify", "format_document", "format_selection",
    "convert_indent_spaces", "convert_indent_tabs", "indent_increase", "indent_decrease",
    "split_right", "split_down", "replace_in_files", "toggle_comment",
    "duplicate_line", "delete_line",
}

available_in :: proc(id: string, sc: Scenario) -> bool {
    if list_contains(needs_file[:], id) && !sc.has_file do return false
    if list_contains(needs_selection[:], id) && !sc.has_sel do return false
    if list_contains(needs_editable[:], id) && !sc.editable do return false
    return true
}

Ranked :: struct { idx: int, score: i32 }

rank_all :: proc(query: string, cmds: []Entry, out: ^[dynamic]Ranked) {
    clear(out)
    for c, i in cmds {
        cand := strings.concatenate({c.title, " ", c.keywords}, context.temp_allocator)
        score, ok := quick.fuzzy_score_greedy(query, cand)
        if len(query) == 0 do ok = true
        if ok do append(out, Ranked{i, score})
    }
    // 稳定插入排序
    for i in 1 ..< len(out) {
        cur := out[i]
        j := i
        for j > 0 {
            prev := out[j - 1]
            if prev.score >= cur.score do break
            out[j] = prev
            j -= 1
        }
        out[j] = cur
    }
}

Policy_Stats :: struct {
    shown_sum: int,
    down_avail_sum: int,
    avail_count: int,
    first_enter_ok_avail: int,
    unavailable_queries: int,
    unavailable_informed: int,
    first_enter_dead: int,
    dead_entries_sum: int,
}

main :: proc() {
    cmds: [dynamic]Entry
    cdata, err1 := os.read_entire_file("testdata/command-palette/commands.tsv", context.allocator)
    if err1 != nil {
        fmt.eprintln("missing commands.tsv")
        os.exit(1)
    }
    defer delete(cdata)
    text := string(cdata)
    for line in strings.split_lines_iterator(&text) {
        l := strings.trim_space(line)
        if len(l) == 0 || l[0] == '#' do continue
        cols := strings.split(l, "\t", context.temp_allocator)
        if len(cols) < 2 do continue
        kw := len(cols) > 2 ? strings.clone(cols[2]) : ""
        append(&cmds, Entry{strings.clone(cols[0]), strings.clone(cols[1]), kw})
    }
    queries: [dynamic]Query
    qdata, err2 := os.read_entire_file("testdata/command-palette/queries.tsv", context.allocator)
    if err2 != nil {
        fmt.eprintln("missing queries.tsv")
        os.exit(1)
    }
    defer delete(qdata)
    text = string(qdata)
    for line in strings.split_lines_iterator(&text) {
        l := strings.trim_space(line)
        if len(l) == 0 || l[0] == '#' do continue
        cols := strings.split(l, "\t", context.temp_allocator)
        if len(cols) < 2 do continue
        append(&queries, Query{strings.clone(cols[0]), strings.clone(cols[1])})
    }

    scenarios := []Scenario{
        {"untitled-editable", false, false, true, false},
        {"file-editable", true, false, true, true},
        {"file-selection", true, true, true, true},
        {"file-readonly-selection", true, true, false, true},
    }
    policies := []string{"hide", "disabled-skip", "disabled-selectable"}
    ranked := make([dynamic]Ranked, context.allocator)
    defer delete(ranked)
    t0 := time.tick_now()

    total := [3]Policy_Stats{}
    for sc in scenarios {
        stats := [3]Policy_Stats{}
        for q in queries {
            expected_idx := -1
            for c, i in cmds {
                if c.id == q.expected {
                    expected_idx = i
                    break
                }
            }
            if expected_idx < 0 do continue
            rank_all(q.query, cmds[:], &ranked)
            expected_avail := available_in(q.expected, sc)
            for pi in 0 ..< 3 {
                st := &stats[pi]
                hide := pi == 0
                skip := pi == 1
                // 可见列表
                shown: [dynamic]int
                defer delete(shown)
                for r in ranked {
                    if hide && !available_in(cmds[r.idx].id, sc) do continue
                    append(&shown, r.idx)
                }
                st.shown_sum += len(shown)
                if !expected_avail {
                    st.unavailable_queries += 1
                    if !hide do st.unavailable_informed += 1
                }
                // 按下箭头到达目标需要的次数
                down := 0
                found := false
                for idx in shown {
                    av := available_in(cmds[idx].id, sc)
                    if skip && !av do continue
                    if idx == expected_idx {
                        found = true
                        break
                    }
                    down += 1
                }
                if expected_avail && found {
                    st.avail_count += 1
                    st.down_avail_sum += down
                    if down == 0 do st.first_enter_ok_avail += 1
                }
                // 回车第一项是否会落在不可用项上（误触）
                if len(shown) > 0 {
                    first := cmds[shown[0]].id
                    if pi == 2 {
                        dead := 0
                        for idx in shown {
                            if !available_in(cmds[idx].id, sc) do dead += 1
                        }
                        st.dead_entries_sum += dead
                        if !available_in(first, sc) do st.first_enter_dead += 1
                    }
                }
            }
            _ = expected_avail
        }
        for pi in 0 ..< 3 {
            st := stats[pi]
            total[pi].shown_sum += st.shown_sum
            total[pi].down_avail_sum += st.down_avail_sum
            total[pi].avail_count += st.avail_count
            total[pi].first_enter_ok_avail += st.first_enter_ok_avail
            total[pi].unavailable_queries += st.unavailable_queries
            total[pi].unavailable_informed += st.unavailable_informed
            total[pi].first_enter_dead += st.first_enter_dead
            total[pi].dead_entries_sum += st.dead_entries_sum
            n := len(queries)
            avg_shown := f64(st.shown_sum) / f64(n)
            avg_down := st.avail_count > 0 ? f64(st.down_avail_sum) / f64(st.avail_count) : 0
            enter_ok := st.avail_count > 0 ? 100.0 * f64(st.first_enter_ok_avail) / f64(st.avail_count) : 0
            informed := st.unavailable_queries > 0 ? 100.0 * f64(st.unavailable_informed) / f64(st.unavailable_queries) : 100.0
            dead_rate := n > 0 ? 100.0 * f64(st.first_enter_dead) / f64(n) : 0
            fmt.printfln("policy scenario=%s policy=%s avg_shown=%.1f avg_down_avail=%.2f first_enter_success=%.1f%% unavailable_informed=%.1f%% dead_first_enter=%.1f%% avg_dead_entries=%.1f",
                sc.name, policies[pi], avg_shown, avg_down, enter_ok, informed, dead_rate, f64(st.dead_entries_sum) / f64(n))
        }
    }
    fmt.printfln("policy summary queries=%d scenarios=%d elapsed_ms=%.2f", len(queries), len(scenarios), time.duration_milliseconds(time.tick_diff(t0, time.tick_now())))
    for pi in 0 ..< 3 {
        st := total[pi]
        fmt.printfln("policy_total policy=%s avg_down_avail=%.2f first_enter_success=%.1f%% unavailable_informed=%.1f%% dead_first_enter=%.1f%% avg_dead_entries=%.1f",
            policies[pi],
            st.avail_count > 0 ? f64(st.down_avail_sum) / f64(st.avail_count) : 0,
            st.avail_count > 0 ? 100.0 * f64(st.first_enter_ok_avail) / f64(st.avail_count) : 0,
            st.unavailable_queries > 0 ? 100.0 * f64(st.unavailable_informed) / f64(st.unavailable_queries) : 100.0,
            st.avail_count > 0 ? 100.0 * f64(st.first_enter_dead) / f64(st.avail_count) : 0,
            f64(st.dead_entries_sum) / f64(len(queries)),
        )
    }
}
