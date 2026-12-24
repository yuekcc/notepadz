package highlight

CACHE_INTERVAL :: 1024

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

cache_invalidate_from :: proc(c: ^Highlighter_Cache, line: int) {
    n := (line + CACHE_INTERVAL - 1) / CACHE_INTERVAL
    if n >= len(c.checkpoints) do return
    for i in n ..< len(c.checkpoints) {
        highlighter_state_destroy(&c.checkpoints[i])
    }
    resize(&c.checkpoints, n)
}

cache_parse_line :: proc(c: ^Highlighter_Cache, h: ^Highlighter, line: int, out: ^[dynamic]Highlight_Span) {
    if line != h.logical_pos_y {
        if len(c.checkpoints) > 0 {
            n := line / CACHE_INTERVAL
            if n >= len(c.checkpoints) do n = len(c.checkpoints) - 1
            highlighter_restore(h, &c.checkpoints[n])
        }
        for h.logical_pos_y < line {
            cache_parse_line_impl(c, h, out)
        }
    }
    cache_parse_line_impl(c, h, out)
}

cache_parse_line_impl :: proc(c: ^Highlighter_Cache, h: ^Highlighter, out: ^[dynamic]Highlight_Span) {
    if h.logical_pos_y / CACHE_INTERVAL == len(c.checkpoints) {
        append(&c.checkpoints, highlighter_snapshot(h))
    }
    highlighter_parse_next_line(h, out)
}
