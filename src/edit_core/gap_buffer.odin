package edit_core

import "core:mem"
import "core:sys/windows"

LARGE_CAPACITY :: 64 * 1024 * 1024 * 1024
LARGE_ALLOC_CHUNK :: 64 * 1024
LARGE_GAP_CHUNK :: 4 * 1024
SMALL_CAPACITY :: 128 * 1024
SMALL_ALLOC_CHUNK :: 256
SMALL_GAP_CHUNK :: 16

Gap_Buffer :: struct {
    text: [^]u8,
    reserve: int,
    commit: int,
    text_length: int,
    gap_off: int,
    gap_len: int,
    generation: u32,
    generation_counter: u32,
    small: bool,
}

gb_alloc_chunk :: proc(b: ^Gap_Buffer) -> int {
    return b.small ? SMALL_ALLOC_CHUNK : LARGE_ALLOC_CHUNK
}

gb_gap_chunk :: proc(b: ^Gap_Buffer) -> int {
    return b.small ? SMALL_GAP_CHUNK : LARGE_GAP_CHUNK
}

virtual_reserve :: proc(size: int) -> ([^]u8, bool) {
    p := windows.VirtualAlloc(nil, uint(size), windows.MEM_RESERVE, windows.PAGE_NOACCESS)
    if p == nil do return nil, false
    return ([^]u8)(p), true
}

virtual_commit :: proc(base: [^]u8, offset: int, size: int) -> bool {
    p := windows.VirtualAlloc(rawptr(uintptr(base) + uintptr(offset)), uint(size), windows.MEM_COMMIT, windows.PAGE_READWRITE)
    return p != nil
}

virtual_release :: proc(base: [^]u8) {
    _ = windows.VirtualFree(rawptr(base), 0, windows.MEM_RELEASE)
}

gap_buffer_new :: proc(small: bool) -> (Gap_Buffer, bool) {
    reserve := small ? SMALL_CAPACITY : LARGE_CAPACITY
    text, ok := virtual_reserve(reserve)
    if !ok do return Gap_Buffer{}, false
    return Gap_Buffer{
        text = text,
        reserve = reserve,
        commit = 0,
        text_length = 0,
        gap_off = 0,
        gap_len = 0,
        generation = 0,
        generation_counter = 0,
        small = small,
    }, true
}

gap_buffer_destroy :: proc(b: ^Gap_Buffer) {
    if b.text != nil {
        virtual_release(b.text)
        b.text = nil
    }
}

gap_buffer_try_reserve :: proc(b: ^Gap_Buffer, bytes: int) -> bool {
    if bytes <= b.reserve do return true
    new_bytes := max(bytes, b.reserve + b.reserve / 2, b.reserve + 16 * 1024 * 1024)
    if new_bytes < bytes do return false
    new_bytes = new_bytes & ~int(LARGE_ALLOC_CHUNK - 1)
    if new_bytes < bytes {
        new_bytes += LARGE_ALLOC_CHUNK
    }
    ptr, ok := virtual_reserve(new_bytes)
    if !ok do return false

    physical_len := b.text_length + b.gap_len
    need_commit := (physical_len + LARGE_ALLOC_CHUNK - 1) & ~int(LARGE_ALLOC_CHUNK - 1)
    if need_commit > new_bytes do need_commit = new_bytes
    if need_commit > 0 && !virtual_commit(ptr, 0, need_commit) {
        virtual_release(ptr)
        return false
    }
    if physical_len > 0 {
        mem.copy(rawptr(uintptr(ptr)), rawptr(uintptr(b.text)), physical_len)
    }

    virtual_release(b.text)
    b.text = ptr
    b.reserve = new_bytes
    b.commit = need_commit
    return true
}

gap_buffer_len :: proc(b: ^Gap_Buffer) -> int {
    return b.text_length
}

gap_buffer_generation :: proc(b: ^Gap_Buffer) -> u32 {
    return b.generation
}

gap_buffer_set_generation :: proc(b: ^Gap_Buffer, generation: u32) {
    b.generation = generation
}

gap_buffer_bump_generation :: proc(b: ^Gap_Buffer) {
    b.generation_counter = b.generation_counter + 1
    b.generation = b.generation_counter
}

gap_buffer_move_gap :: proc(b: ^Gap_Buffer, off: int) {
    if b.gap_len > 0 {
        left := off < b.gap_off
        move_src := left ? off : b.gap_off + b.gap_len
        move_dst := left ? off + b.gap_len : b.gap_off
        move_len := left ? b.gap_off - off : off - b.gap_off
        if move_len > 0 {
            mem.copy(
                rawptr(uintptr(b.text) + uintptr(move_dst)),
                rawptr(uintptr(b.text) + uintptr(move_src)),
                move_len,
            )
        }
    }
    b.gap_off = off
}

gap_buffer_delete_text :: proc(b: ^Gap_Buffer, delete: int) {
    b.gap_len += delete
    b.text_length -= delete
}

gap_buffer_enlarge_gap :: proc(b: ^Gap_Buffer, len: int) -> bool {
    gap_chunk := gb_gap_chunk(b)
    alloc_chunk := gb_alloc_chunk(b)
    gap_len_old := b.gap_len
    if len > max(int) - gap_chunk do return false
    gap_len_new := (len + gap_chunk - 1) & ~int(gap_chunk - 1)
    max_gap := b.reserve - b.text_length
    if gap_len_new > max_gap {
        if !gap_buffer_try_reserve(b, b.text_length + gap_len_new + gap_chunk) do return false
        max_gap = b.reserve - b.text_length
        if gap_len_new > max_gap do gap_len_new = max_gap
        if gap_len_new < len do return false
    }

    bytes_old := b.commit
    bytes_new := b.text_length + gap_len_new

    if bytes_new > bytes_old {
        bytes_new_r := (bytes_new + alloc_chunk - 1) & ~int(alloc_chunk - 1)
        if bytes_new_r > b.reserve do bytes_new_r = b.reserve
        if bytes_new_r > bytes_old {
            if !virtual_commit(b.text, bytes_old, bytes_new_r - bytes_old) {
                return false
            }
            b.commit = bytes_new_r
        }
    }

    gap_beg := uintptr(b.text) + uintptr(b.gap_off)
    if b.text_length - b.gap_off > 0 {
        mem.copy(
            rawptr(gap_beg + uintptr(gap_len_new)),
            rawptr(gap_beg + uintptr(gap_len_old)),
            b.text_length - b.gap_off,
        )
    }
    b.gap_len = gap_len_new
    return true
}

gap_buffer_ensure_edit :: proc(b: ^Gap_Buffer, off: int, len: int, delete: int) -> bool {
    o := off
    if o > b.text_length do o = b.text_length
    if o < 0 do o = 0
    d := delete
    if d < 0 do d = 0
    if d > b.text_length - o do d = b.text_length - o
    if len < 0 do return false

    final_text := b.text_length - d + len
    if final_text < b.text_length - d do return false
    gap_chunk := gb_gap_chunk(b)
    needed_gap := len
    if b.gap_len + d > needed_gap do needed_gap = b.gap_len + d
    if needed_gap + gap_chunk < needed_gap do return false
    needed_gap += gap_chunk

    physical_needed := final_text + needed_gap
    if physical_needed > b.reserve && !gap_buffer_try_reserve(b, physical_needed) do return false

    alloc_chunk := gb_alloc_chunk(b)
    commit_needed := (physical_needed + alloc_chunk - 1) & ~int(alloc_chunk - 1)
    if commit_needed > b.reserve do commit_needed = b.reserve
    if commit_needed > b.commit {
        if !virtual_commit(b.text, b.commit, commit_needed - b.commit) do return false
        b.commit = commit_needed
    }
    return true
}

gap_buffer_allocate_gap :: proc(b: ^Gap_Buffer, off: int, len: int, delete: int) -> ([]u8, bool) {
    o := off
    if o > b.text_length do o = b.text_length
    if o < 0 do o = 0
    d := delete
    if d < 0 do d = 0
    if d > b.text_length - o do d = b.text_length - o

    if !gap_buffer_ensure_edit(b, o, len, d) do return nil, false

    if o != b.gap_off {
        gap_buffer_move_gap(b, o)
    }
    if d > 0 {
        gap_buffer_delete_text(b, d)
    }
    if len > b.gap_len {
        if !gap_buffer_enlarge_gap(b, len) do return nil, false
    }
    gap_buffer_bump_generation(b)
    return (cast([^]u8)(uintptr(b.text) + uintptr(b.gap_off)))[:b.gap_len], true
}

gap_buffer_commit_gap :: proc(b: ^Gap_Buffer, len: int) {
    b.text_length += len
    b.gap_off += len
    b.gap_len -= len
}

gap_buffer_replace :: proc(b: ^Gap_Buffer, start: int, end: int, src: []u8) -> bool {
    del := end - start
    if del < 0 do del = 0
    gap, ok := gap_buffer_allocate_gap(b, start, len(src), del)
    if !ok do return false
    n := min(len(gap), len(src))
    if n > 0 {
        copy(gap[:n], src[:n])
    }
    gap_buffer_commit_gap(b, n)
    return n == len(src)
}

gap_buffer_clear :: proc(b: ^Gap_Buffer) {
    b.gap_off = 0
    b.gap_len += b.text_length
    gap_buffer_bump_generation(b)
    b.text_length = 0
}

gap_buffer_read_forward :: proc(b: ^Gap_Buffer, off: int) -> []u8 {
    o := off
    if o > b.text_length do o = b.text_length
    if o < b.gap_off {
        return (cast([^]u8)(uintptr(b.text) + uintptr(o)))[:b.gap_off - o]
    }
    return (cast([^]u8)(uintptr(b.text) + uintptr(o + b.gap_len)))[:b.text_length - o]
}

gap_buffer_read_backward :: proc(b: ^Gap_Buffer, off: int) -> []u8 {
    o := off
    if o > b.text_length do o = b.text_length
    if o <= b.gap_off {
        return (cast([^]u8)(uintptr(b.text)))[:o]
    }
    return (cast([^]u8)(uintptr(b.text) + uintptr(b.gap_off + b.gap_len)))[:o - b.gap_off]
}

gb_doc_read_forward :: proc(ctx: rawptr, off: int) -> []u8 {
    return gap_buffer_read_forward(cast(^Gap_Buffer)ctx, off)
}

gb_doc_read_backward :: proc(ctx: rawptr, off: int) -> []u8 {
    return gap_buffer_read_backward(cast(^Gap_Buffer)ctx, off)
}

doc_from_gap_buffer :: proc(b: ^Gap_Buffer) -> Doc {
    return Doc{ctx = rawptr(b), forward = gb_doc_read_forward, backward = gb_doc_read_backward}
}

gap_buffer_extract_raw :: proc(b: ^Gap_Buffer, start, end: int, out: ^[dynamic]u8, out_off: int) {
    e := end
    if e > b.text_length do e = b.text_length
    beg := start
    if beg > e do beg = e
    if beg >= e do return

    off := out_off
    if off > len(out^) do off = len(out^)
    old_len := len(out^)
    total := e - beg
    resize(out, old_len + total)
    // shift existing tail
    if old_len > off {
        copy(out^[off + total:old_len + total], out^[off:old_len])
    }
    // copy chunks
    dst := off
    cur := beg
    for cur < e {
        chunk := gap_buffer_read_forward(b, cur)
        n := min(len(chunk), e - cur)
        copy(out^[dst:dst + n], chunk[:n])
        dst += n
        cur += n
    }
}
