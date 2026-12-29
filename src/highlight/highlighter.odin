package highlight

import "core:bytes"

MAX_LINE_LEN :: 32 * 1024

Doc :: struct {
    ctx: rawptr,
    read_forward: proc(ctx: rawptr, off: int) -> []u8,
}

Highlighter_State :: struct {
    offset: int,
    logical_pos_y: int,
    state: Runtime_State,
}

Highlighter :: struct {
    doc: Doc,
    offset: int,
    logical_pos_y: int,
    runtime: Runtime,
}

highlighter_init :: proc(h: ^Highlighter, doc: Doc, entrypoint: u32) {
    h.doc = doc
    h.offset = 0
    h.logical_pos_y = 0
    runtime_init(&h.runtime, entrypoint)
}

highlighter_destroy :: proc(h: ^Highlighter) {
    runtime_destroy(&h.runtime)
}

highlighter_reset :: proc(h: ^Highlighter) {
    clear(&h.runtime.stack)
    h.runtime.registers = Registers{}
    h.runtime.registers.regs[Register.Program_Counter] = h.runtime.entrypoint
    h.offset = 0
    h.logical_pos_y = 0
}

highlighter_set_entrypoint :: proc(h: ^Highlighter, entrypoint: u32) {
    h.runtime.entrypoint = entrypoint
    highlighter_reset(h)
}

highlighter_snapshot :: proc(h: ^Highlighter) -> Highlighter_State {
    return Highlighter_State{
        offset = h.offset,
        logical_pos_y = h.logical_pos_y,
        state = runtime_snapshot(&h.runtime),
    }
}

highlighter_state_destroy :: proc(s: ^Highlighter_State) {
    runtime_state_destroy(&s.state)
}

highlighter_restore :: proc(h: ^Highlighter, s: ^Highlighter_State) {
    h.offset = s.offset
    h.logical_pos_y = s.logical_pos_y
    runtime_restore(&h.runtime, &s.state)
}

strip_newline :: proc(line: []u8) -> []u8 {
    res := line
    if len(res) > 0 && res[len(res) - 1] == '\n' {
        res = res[:len(res) - 1]
    }
    if len(res) > 0 && res[len(res) - 1] == '\r' {
        res = res[:len(res) - 1]
    }
    return res
}

line_scan :: proc(chunk: []u8) -> (int, bool) {
    idx := bytes.index_byte(chunk, '\n')
    if idx >= 0 do return idx + 1, true
    return len(chunk), false
}

highlighter_read_next_line :: proc(h: ^Highlighter) -> (int, []u8) {
    h.logical_pos_y += 1
    line_beg := h.offset

    chunk := h.doc.read_forward(h.doc.ctx, h.offset)
    if len(chunk) == 0 do return line_beg, nil

    off, line_found := line_scan(chunk)
    h.offset += off
    if line_found do return line_beg, chunk[:off]

    line_buf := make([dynamic]u8, context.temp_allocator)
    end := min(off, MAX_LINE_LEN)
    end = min(end, len(chunk))
    append(&line_buf, ..chunk[:end])

    for {
        chunk = h.doc.read_forward(h.doc.ctx, h.offset)
        if len(chunk) == 0 do break
        off2, line_found2 := line_scan(chunk)
        if len(line_buf) < MAX_LINE_LEN {
            end2 := min(off2, MAX_LINE_LEN - len(line_buf))
            end2 = min(end2, len(chunk))
            append(&line_buf, ..chunk[:end2])
        }
        h.offset += off2
        if line_found2 do break
    }

    return line_beg, line_buf[:]
}

highlighter_parse_next_line :: proc(h: ^Highlighter, out: ^[dynamic]Highlight_Span) {
    clear(out)
    line_off, line := highlighter_read_next_line(h)
    if len(line) == 0 || len(line) >= MAX_LINE_LEN do return

    line = strip_newline(line)
    runtime_parse_next_line(&h.runtime, line, out)
    for &span in out {
        span.start = line_off + min(span.start, len(line))
    }
}
