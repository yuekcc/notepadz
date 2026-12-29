package highlight

CACHE_INTERVAL :: 1024
MAX_CHECKPOINTS :: 4096

Highlighter_Cache :: struct {
    checkpoints: [dynamic]Highlighter_State,
}

cache_new :: proc() -> Highlighter_Cache {
    return Highlighter_Cache{}
}

cache_destroy :: proc(c: ^Highlighter_Cache) {
    for &cp in c.checkpoints {
        highlighter_state_destroy(&cp)
    }
    delete(c.checkpoints)
    c.checkpoints = nil
}

cache_clear :: proc(c: ^Highlighter_Cache) {
    for &cp in c.checkpoints {
        highlighter_state_destroy(&cp)
    }
    clear(&c.checkpoints)
}

// 返回 checkpoints 中 logical_pos_y <= line 的最后一个元素下标，无则返回 -1。
cache_find_checkpoint :: proc(c: ^Highlighter_Cache, line: int) -> int {
    lo, hi := 0, len(c.checkpoints)
    for lo < hi {
        mid := int(uint(lo + hi) >> 1)
        if c.checkpoints[mid].logical_pos_y <= line {
            lo = mid + 1
        } else {
            hi = mid
        }
    }
    return lo - 1
}

cache_compact_checkpoints :: proc(c: ^Highlighter_Cache) {
    n := len(c.checkpoints)
    if n <= MAX_CHECKPOINTS do return

    kept := make([dynamic]Highlighter_State, 0, MAX_CHECKPOINTS, context.allocator)
    for r in 0 ..< n {
        keep := r == 0 || (r % 2 == 1)
        if keep {
            if len(kept) < MAX_CHECKPOINTS {
                append(&kept, c.checkpoints[r])
                continue
            }
        }
        highlighter_state_destroy(&c.checkpoints[r])
    }

    // 保留项的所有权已移入 kept，旧底层数组只释放容器本身。
    delete(c.checkpoints)
    c.checkpoints = kept
}

cache_insert_checkpoint_sorted :: proc(c: ^Highlighter_Cache, h: ^Highlighter) {
    line := h.logical_pos_y
    lo, hi := 0, len(c.checkpoints)
    for lo < hi {
        mid := int(uint(lo + hi) >> 1)
        if c.checkpoints[mid].logical_pos_y < line {
            lo = mid + 1
        } else {
            hi = mid
        }
    }
    if lo < len(c.checkpoints) && c.checkpoints[lo].logical_pos_y == line do return

    snap := highlighter_snapshot(h)
    old_len := len(c.checkpoints)
    append(&c.checkpoints, Highlighter_State{})
    copy(c.checkpoints[lo + 1:old_len + 1], c.checkpoints[lo:old_len])
    c.checkpoints[lo] = snap
}

cache_invalidate_from :: proc(c: ^Highlighter_Cache, line: int) {
    n := (line + CACHE_INTERVAL - 1) / CACHE_INTERVAL
    threshold := n * CACHE_INTERVAL
    keep := 0
    for keep < len(c.checkpoints) && c.checkpoints[keep].logical_pos_y < threshold {
        keep += 1
    }
    for i in keep ..< len(c.checkpoints) {
        highlighter_state_destroy(&c.checkpoints[i])
    }
    resize(&c.checkpoints, keep)
}

cache_parse_line :: proc(c: ^Highlighter_Cache, h: ^Highlighter, line: int, out: ^[dynamic]Highlight_Span) {
    _, _ = cache_parse_line_budget(c, h, line, out, max(int) / 4)
}

// 从检查点或当前位置回放到目标行并解析目标行。
// 只有“回放跳过”的行消耗 budget；目标行本身定位后总会解析。
// 返回 parsed 表示本行已解析到 out；若预算耗尽仍未追到目标行，返回 false，进度保留在 h 中供下一帧继续。
cache_parse_line_budget :: proc(c: ^Highlighter_Cache, h: ^Highlighter, line: int, out: ^[dynamic]Highlight_Span, budget: int) -> (parsed: bool, remaining_budget: int) {
    clear(out)
    if line < 0 do return false, budget
    rem := max(budget, 0)

    if line != h.logical_pos_y {
        ci := cache_find_checkpoint(c, line)
        should_restore := false
        if line < h.logical_pos_y {
            should_restore = true
        } else if ci >= 0 && c.checkpoints[ci].logical_pos_y > h.logical_pos_y {
            should_restore = true
        }

        if should_restore {
            if ci >= 0 && c.checkpoints[ci].logical_pos_y <= line {
                highlighter_restore(h, &c.checkpoints[ci])
            } else {
                highlighter_reset(h)
            }
        }
    }

    for h.logical_pos_y < line {
        if rem <= 0 do return false, 0
        cache_parse_line_impl(c, h, out)
        rem -= 1
        if len(c.checkpoints) > MAX_CHECKPOINTS do cache_compact_checkpoints(c)
    }

    if h.logical_pos_y > line {
        highlighter_reset(h)
        for h.logical_pos_y < line {
            if rem <= 0 do return false, 0
            cache_parse_line_impl(c, h, out)
            rem -= 1
            if len(c.checkpoints) > MAX_CHECKPOINTS do cache_compact_checkpoints(c)
        }
    }

    cache_parse_line_impl(c, h, out)
    if len(c.checkpoints) > MAX_CHECKPOINTS do cache_compact_checkpoints(c)
    return true, rem
}

cache_parse_line_impl :: proc(c: ^Highlighter_Cache, h: ^Highlighter, out: ^[dynamic]Highlight_Span) {
    if h.logical_pos_y >= 0 && h.logical_pos_y % CACHE_INTERVAL == 0 {
        cache_insert_checkpoint_sorted(c, h)
    }
    highlighter_parse_next_line(h, out)
}
