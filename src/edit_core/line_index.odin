package edit_core

import "core:bytes"

LINE_BLOCK_TARGET_BYTES :: 512 * 1024

Line_Block :: struct {
    start_off: int,
    end_off: int,
    start_line: Coord,
    line_count: Coord,
}

Line_Index :: struct {
    blocks: [dynamic]Line_Block,
    total_lines: Coord,
    total_bytes: int,
}

Line_Cursor :: struct {
    off: int,
    line: Coord,
}

line_index_reset_empty :: proc(li: ^Line_Index) {
    clear(&li.blocks)
    append(&li.blocks, Line_Block{start_off = 0, end_off = 0, start_line = 0, line_count = 1})
    li.total_lines = 1
    li.total_bytes = 0
}

line_index_count_newlines_range :: proc(b: ^Text_Buffer, start, end: int) -> Coord {
    n: Coord = 0
    cur := start
    for cur < end {
        chunk := text_buffer_read_forward(b, cur)
        if len(chunk) == 0 do break
        m := min(len(chunk), end - cur)
        _, l := lines_fwd_simple(chunk[:m], 0, 0, Coord(m) + 1)
        n += l
        cur += m
    }
    return n
}

line_index_find_first_nl_from :: proc(b: ^Text_Buffer, from, limit: int) -> (int, bool) {
    cur := from
    for cur < limit {
        chunk := text_buffer_read_forward(b, cur)
        if len(chunk) == 0 do break
        m := min(len(chunk), limit - cur)
        pos, l := lines_fwd_simple(chunk[:m], 0, 0, 1)
        if l == 1 do return cur + pos, true
        cur += m
    }
    return limit, false
}

line_index_append_blocks_for_span :: proc(b: ^Text_Buffer, rs, re_new: int, start_line: Coord, at_eof: bool, out: ^[dynamic]Line_Block) -> Coord {
    cur_block_start := rs
    cur_block_line := start_line
    total_nl: Coord = 0

    for re_new - cur_block_start > LINE_BLOCK_TARGET_BYTES {
        after_nl, found := line_index_find_first_nl_from(b, cur_block_start + LINE_BLOCK_TARGET_BYTES, re_new)
        if !found do break
        lc := line_index_count_newlines_range(b, cur_block_start, after_nl)
        if lc < 1 do lc = 1
        append(out, Line_Block{
            start_off = cur_block_start,
            end_off = after_nl,
            start_line = cur_block_line,
            line_count = lc,
        })
        cur_block_line += lc
        cur_block_start = after_nl
        total_nl += lc
    }

    nl_left := line_index_count_newlines_range(b, cur_block_start, re_new)
    total_nl += nl_left
    final_lc := nl_left + (at_eof ? 1 : 0)
    if final_lc < 1 do final_lc = 1
    append(out, Line_Block{
        start_off = cur_block_start,
        end_off = re_new,
        start_line = cur_block_line,
        line_count = final_lc,
    })
    return total_nl + (at_eof ? 1 : 0)
}

line_index_rebuild_all :: proc(b: ^Text_Buffer) {
    li := &b.line_index
    clear(&li.blocks)
    text_len := b.buffer.text_length
    line_index_append_blocks_for_span(b, 0, text_len, 0, true, &li.blocks)
    last := li.blocks[len(li.blocks) - 1]
    li.total_lines = last.start_line + last.line_count
    li.total_bytes = text_len
    b.stats.logical_lines = li.total_lines
}

line_index_block_for_line :: proc(li: ^Line_Index, y: Coord) -> int {
    n := len(li.blocks)
    if n == 0 do return 0
    lo, hi := 0, n
    for lo < hi {
        mid := int(uint(lo + hi) >> 1)
        if li.blocks[mid].start_line <= y {
            lo = mid + 1
        } else {
            hi = mid
        }
    }
    idx := lo - 1
    if idx < 0 do idx = 0
    return idx
}

line_index_block_for_offset :: proc(li: ^Line_Index, off: int) -> int {
    n := len(li.blocks)
    if n == 0 do return 0
    lo, hi := 0, n
    for lo < hi {
        mid := int(uint(lo + hi) >> 1)
        if li.blocks[mid].start_off <= off {
            lo = mid + 1
        } else {
            hi = mid
        }
    }
    idx := lo - 1
    if idx < 0 do idx = 0
    return idx
}

text_buffer_line_cursor_at :: proc(b: ^Text_Buffer, line: Coord) -> Line_Cursor {
    total := b.line_index.total_lines
    if total < 1 do total = 1
    y := clamp(line, Coord(0), total - 1)
    bi := line_index_block_for_line(&b.line_index, y)
    if len(b.line_index.blocks) == 0 do return Line_Cursor{off = 0, line = y}
    blk := b.line_index.blocks[bi]

    off := blk.start_off
    limit := blk.end_off
    remaining := y - blk.start_line
    if remaining < 0 do remaining = 0
    for remaining > 0 && off < limit {
        chunk := text_buffer_read_forward(b, off)
        if len(chunk) == 0 do break
        n := min(len(chunk), limit - off)
        pos, l := lines_fwd_simple(chunk[:n], 0, 0, remaining)
        off += pos
        if l >= remaining do break
        remaining -= l
    }
    return Line_Cursor{off = off, line = y}
}

text_buffer_line_cursor_next :: proc(b: ^Text_Buffer, lc: ^Line_Cursor, scratch: ^[dynamic]u8) -> (content: []u8, line_start_off: int, ok: bool) {
    total := b.line_index.total_lines
    line_start_off = lc.off
    if lc.line < 0 || lc.line >= total do return nil, line_start_off, false

    text_len := b.buffer.text_length
    lc.line += 1
    if lc.off >= text_len {
        clear(scratch)
        return scratch[:0], line_start_off, true
    }

    chunk := text_buffer_read_forward(b, lc.off)
    if len(chunk) == 0 {
        lc.off = text_len
        return scratch[:0], line_start_off, true
    }
    if idx := bytes.index_byte(chunk, '\n'); idx >= 0 {
        raw := chunk[:idx + 1]
        lc.off += idx + 1
        return strip_newline(raw), line_start_off, true
    }

    next_off := lc.off + len(chunk)
    next_chunk := text_buffer_read_forward(b, next_off)
    if len(next_chunk) == 0 {
        lc.off = text_len
        return strip_newline(chunk), line_start_off, true
    }
    end2 := len(next_chunk)
    if idx2 := bytes.index_byte(next_chunk, '\n'); idx2 >= 0 {
        end2 = idx2 + 1
    }
    clear(scratch)
    append(scratch, ..chunk)
    append(scratch, ..next_chunk[:end2])
    lc.off = next_off + end2
    return strip_newline(scratch[:]), line_start_off, true
}

text_buffer_line_start_offset :: proc(b: ^Text_Buffer, line: Coord) -> int {
    lc := text_buffer_line_cursor_at(b, line)
    return lc.off
}

line_start_offset_near :: proc(b: ^Text_Buffer, pos: int) -> int {
    text_len := b.buffer.text_length
    cur := clamp(pos, 0, text_len)
    for cur > 0 {
        chunk := text_buffer_read_backward(b, cur)
        if len(chunk) == 0 do break
        if idx := bytes.last_index_byte(chunk, '\n'); idx >= 0 {
            return cur - len(chunk) + idx + 1
        }
        cur -= len(chunk)
    }
    return 0
}

next_line_offset_after :: proc(b: ^Text_Buffer, pos: int) -> int {
    text_len := b.buffer.text_length
    cur := clamp(pos, 0, text_len)
    for cur < text_len {
        chunk := text_buffer_read_forward(b, cur)
        if len(chunk) == 0 do break
        n := min(len(chunk), text_len - cur)
        if idx := bytes.index_byte(chunk[:n], '\n'); idx >= 0 {
            return cur + idx + 1
        }
        cur += n
    }
    return text_len
}

line_index_line_at_offset :: proc(b: ^Text_Buffer, off: int) -> Coord {
    total := b.line_index.total_lines
    if total < 1 do return 0
    text_len := b.buffer.text_length
    o := clamp(off, 0, text_len)
    bi := line_index_block_for_offset(&b.line_index, o)
    blk := b.line_index.blocks[bi]

    cur := blk.start_off
    nl: Coord = 0
    for cur < o {
        chunk := text_buffer_read_forward(b, cur)
        if len(chunk) == 0 do break
        n := min(len(chunk), o - cur)
        _, l := lines_fwd_simple(chunk[:n], 0, 0, Coord(n) + 1)
        nl += l
        cur += n
    }
    y := blk.start_line + nl
    if y < 0 do y = 0
    if y >= total do y = total - 1
    return y
}

count_newlines_bytes :: proc(src: []u8) -> Coord {
    if len(src) == 0 do return 0
    _, l := lines_fwd_simple(src, 0, 0, Coord(len(src)) + 1)
    return l
}

line_index_fast_single_block_plan :: proc(b: ^Text_Buffer, s, e: int, src: []u8) -> (block_idx: int, delta_bytes: int, line_delta: Coord, ok: bool) {
    li := &b.line_index
    if len(li.blocks) == 0 do return -1, 0, 0, false
    delta_bytes = len(src) - (e - s)
    bi := line_index_block_for_offset(li, s)
    blk := li.blocks[bi]
    is_last := bi == len(li.blocks) - 1
    if !is_last && e >= blk.end_off do return -1, 0, 0, false
    new_block_bytes := (blk.end_off - blk.start_off) + delta_bytes
    if new_block_bytes > LINE_BLOCK_TARGET_BYTES * 2 do return -1, 0, 0, false

    old_nl := line_index_count_newlines_range(b, s, e)
    new_nl := count_newlines_bytes(src)
    return bi, delta_bytes, new_nl - old_nl, true
}

line_index_apply_single_block_fast :: proc(b: ^Text_Buffer, bi: int, delta_bytes: int, line_delta: Coord, new_text_len: int) {
    li := &b.line_index
    li.blocks[bi].end_off += delta_bytes
    li.blocks[bi].line_count += line_delta
    for j in bi + 1 ..< len(li.blocks) {
        li.blocks[j].start_off += delta_bytes
        li.blocks[j].end_off += delta_bytes
        li.blocks[j].start_line += line_delta
    }
    li.total_lines += line_delta
    li.total_bytes = new_text_len
    b.stats.logical_lines = li.total_lines
}

line_index_apply_edit :: proc(b: ^Text_Buffer, start, old_end: int, new_len: int) {
    li := &b.line_index
    old_text_len := li.total_bytes
    new_text_len := b.buffer.text_length
    delta_bytes := new_text_len - old_text_len

    s := clamp(start, 0, old_text_len)
    e := clamp(old_end, s, old_text_len)
    if s == e && new_len == 0 {
        li.total_bytes = new_text_len
        return
    }
    if len(li.blocks) == 0 {
        line_index_rebuild_all(b)
        return
    }

    blocks := li.blocks[:]
    first_b := line_index_block_for_offset(li, s)
    last_b := len(blocks) - 1
    lo, hi := first_b, len(blocks)
    for lo < hi {
        mid := int(uint(lo + hi) >> 1)
        if blocks[mid].end_off > e {
            hi = mid
        } else {
            lo = mid + 1
        }
    }
    if lo < len(blocks) do last_b = lo

    rs := blocks[first_b].start_off
    re_old := blocks[last_b].end_off
    re_new := re_old + delta_bytes
    start_line := blocks[first_b].start_line
    end_line_boundary := li.total_lines
    if last_b + 1 < len(blocks) do end_line_boundary = blocks[last_b + 1].start_line
    old_span_lines := end_line_boundary - start_line

    new_blocks := make([dynamic]Line_Block, context.allocator)
    defer delete(new_blocks)
    new_span_lines := line_index_append_blocks_for_span(b, rs, re_new, start_line, last_b == len(li.blocks) - 1, &new_blocks)
    line_delta := new_span_lines - old_span_lines

    for j in last_b + 1 ..< len(li.blocks) {
        li.blocks[j].start_off += delta_bytes
        li.blocks[j].end_off += delta_bytes
        li.blocks[j].start_line += line_delta
    }

    remove_n := last_b - first_b + 1
    add_n := len(new_blocks)
    old_n := len(li.blocks)
    tail_count := old_n - (first_b + remove_n)
    if add_n > remove_n {
        resize(&li.blocks, old_n + add_n - remove_n)
        copy(li.blocks[first_b + add_n:first_b + add_n + tail_count], li.blocks[first_b + remove_n:old_n])
    } else if add_n < remove_n {
        copy(li.blocks[first_b + add_n:first_b + add_n + tail_count], li.blocks[first_b + remove_n:old_n])
        resize(&li.blocks, old_n + add_n - remove_n)
    }
    if add_n > 0 {
        copy(li.blocks[first_b:first_b + add_n], new_blocks[:])
    }

    li.total_lines += line_delta
    li.total_bytes = new_text_len
    b.stats.logical_lines = li.total_lines
}
