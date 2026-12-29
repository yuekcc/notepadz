package main

import "core:bytes"
import "core:fmt"
import "core:os"
import "core:time"
import ec "../edit_core"

Patch :: struct {
    offset: int,
    del_len: int,
    text: []u8,
}

Trace :: struct {
    start: []u8,
    end: []u8,
    patches: []Patch,
}

read_u32 :: proc(data: []u8, pos: ^int) -> int {
    v := u32(data[pos^]) | (u32(data[pos^ + 1]) << 8) | (u32(data[pos^ + 2]) << 16) | (u32(data[pos^ + 3]) << 24)
    pos^ += 4
    return int(v)
}

load_trace :: proc(path: string) -> (Trace, bool) {
    data, err := os.read_entire_file(path, context.allocator)
    if err != nil do return Trace{}, false
    pos := 0
    slen := read_u32(data, &pos)
    start := data[pos:pos + slen]
    pos += slen
    elen := read_u32(data, &pos)
    end := data[pos:pos + elen]
    pos += elen
    ntx := read_u32(data, &pos)
    total_patches := 0
    scan := pos
    for t in 0 ..< ntx {
        np := read_u32(data, &scan)
        total_patches += np
        for i in 0 ..< np {
            _ = read_u32(data, &scan)
            _ = read_u32(data, &scan)
            ilen := read_u32(data, &scan)
            scan += ilen
        }
    }
    patches := make([]Patch, total_patches)
    pi := 0
    for t in 0 ..< ntx {
        np := read_u32(data, &pos)
        for i in 0 ..< np {
            off := read_u32(data, &pos)
            dl := read_u32(data, &pos)
            il := read_u32(data, &pos)
            patches[pi] = Patch{off, dl, data[pos:pos + il]}
            pos += il
            pi += 1
        }
    }
    return Trace{start = start, end = end, patches = patches}, true
}

Op_Kind :: enum u8 { Move, Replace, Insert, Delete }
Op :: struct {
    kind: Op_Kind,
    pos: ec.Point,
    len: int,
    text: []u8,
}

build_ops :: proc(tr: ^Trace) -> ([dynamic]Op, bool) {
    ops := make([dynamic]Op)
    tb, ok := ec.text_buffer_new(false)
    if !ok do return ops, false
    defer ec.text_buffer_destroy(&tb)
    ec.text_buffer_set_crlf(&tb, false)
    ec.text_buffer_write_raw(&tb, tr.start)
    for p in tr.patches {
        if p.offset != ec.text_buffer_cursor_offset(&tb) {
            ec.text_buffer_cursor_move_to_offset(&tb, p.offset)
            append(&ops, Op{kind = .Move, pos = ec.text_buffer_cursor_logical_pos(&tb)})
        }
        if p.del_len > 0 && len(p.text) > 0 {
            ec.text_buffer_selection_update_delta(&tb, .Grapheme, ec.Coord(p.del_len))
            ec.text_buffer_write_raw(&tb, p.text)
            append(&ops, Op{kind = .Replace, len = p.del_len, text = p.text})
        } else if p.del_len > 0 {
            ec.text_buffer_delete(&tb, .Grapheme, ec.Coord(p.del_len))
            append(&ops, Op{kind = .Delete, len = p.del_len})
        } else {
            ec.text_buffer_write_raw(&tb, p.text)
            append(&ops, Op{kind = .Insert, text = p.text})
        }
    }
    got := ec.text_buffer_flatten(&tb, context.allocator)
    defer delete(got)
    ok2 := bytes.equal(got, tr.end)
    return ops, ok2
}


run_gap :: proc(tr: ^Trace) -> (ok: bool, ms: f64, mem_commit: int) {
    gb, gok := ec.gap_buffer_new(false)
    if !gok do return false, 0, 0
    defer ec.gap_buffer_destroy(&gb)
    t0 := time.tick_now()
    _ = ec.gap_buffer_replace(&gb, 0, 9223372036854775807, tr.start)
    for p in tr.patches {
        _ = ec.gap_buffer_replace(&gb, p.offset, p.offset + p.del_len, p.text)
    }
    dt := time.tick_diff(t0, time.tick_now())
    ms = time.duration_milliseconds(dt)
    out := make([dynamic]u8)
    defer delete(out)
    ec.gap_buffer_extract_raw(&gb, 0, ec.gap_buffer_len(&gb), &out, 0)
    return bytes.equal(out[:], tr.end), ms, gb.commit
}

run_textbuffer :: proc(tr: ^Trace, ops: []Op) -> (ok: bool, ms: f64) {
    tb, gok := ec.text_buffer_new(false)
    if !gok do return false, 0
    defer ec.text_buffer_destroy(&tb)
    t0 := time.tick_now()
    ec.text_buffer_set_crlf(&tb, false)
    ec.text_buffer_write_raw(&tb, tr.start)
    for op in ops {
        switch op.kind {
        case .Move:
            ec.text_buffer_cursor_move_to_logical(&tb, op.pos)
        case .Replace:
            ec.text_buffer_selection_update_delta(&tb, .Grapheme, ec.Coord(op.len))
            ec.text_buffer_write_raw(&tb, op.text)
        case .Insert:
            ec.text_buffer_write_raw(&tb, op.text)
        case .Delete:
            ec.text_buffer_delete(&tb, .Grapheme, ec.Coord(op.len))
        }
    }
    dt := time.tick_diff(t0, time.tick_now())
    ms = time.duration_milliseconds(dt)
    got := ec.text_buffer_flatten(&tb, context.allocator)
    defer delete(got)
    return bytes.equal(got, tr.end), ms
}

// Growable contiguous array buffer.
Array_Buf :: struct {
    data: [dynamic]u8,
}

arr_replace :: proc(a: ^Array_Buf, start, end_in: int, src: []u8) {
    n := len(a.data)
    s := min(max(start, 0), n)
    e := min(max(end_in, 0), n)
    if e < s do e = s
    del := e - s
    ins := len(src)
    if del == 0 && ins == 0 do return
    old_len := n
    new_len := old_len - del + ins
    if new_len > old_len do resize(&a.data, new_len)
    if ins > del {
        tail := old_len - e
        if tail > 0 {
            for i := tail - 1; i >= 0; i -= 1 {
                a.data[s + ins + i] = a.data[e + i]
            }
        }
    } else if ins < del {
        tail := old_len - e
        if tail > 0 {
            for i in 0 ..< tail {
                a.data[s + ins + i] = a.data[e + i]
            }
        }
    }
    if ins > 0 {
        for i in 0 ..< ins {
            a.data[s + i] = src[i]
        }
    }
    if new_len < old_len do resize(&a.data, new_len)
}

run_array :: proc(tr: ^Trace) -> (ok: bool, ms: f64, mem_cap: int) {
    a := Array_Buf{data = make([dynamic]u8)}
    defer delete(a.data)
    t0 := time.tick_now()
    arr_replace(&a, 0, 9223372036854775807, tr.start)
    for p in tr.patches {
        arr_replace(&a, p.offset, p.offset + p.del_len, p.text)
    }
    dt := time.tick_diff(t0, time.tick_now())
    ms = time.duration_milliseconds(dt)
    return bytes.equal(a.data[:], tr.end), ms, cap(a.data)
}

// Piece table backed by an implicit treap of pieces.
PT_Node :: struct {
    src: u8, // 0 = original, 1 = added
    start, len: int,
    left, right: int,
    prio: u32,
    size: int,
}

Piece_Table :: struct {
    nodes: [dynamic]PT_Node,
    free: [dynamic]int,
    root: int,
    original: []u8,
    added: [dynamic]u8,
    rng: u32,
    live: int,
    peak_live: int,
}

pt_size :: proc(pt: ^Piece_Table, idx: int) -> int {
    if idx < 0 do return 0
    return pt.nodes[idx].size
}

pt_update :: proc(pt: ^Piece_Table, idx: int) {
    if idx < 0 do return
    pt.nodes[idx].size = pt_size(pt, pt.nodes[idx].left) + pt.nodes[idx].len + pt_size(pt, pt.nodes[idx].right)
}

pt_rand :: proc(pt: ^Piece_Table) -> u32 {
    x := pt.rng
    x ~= x << 13
    x ~= x >> 17
    x ~= x << 5
    pt.rng = x
    return x
}

pt_alloc :: proc(pt: ^Piece_Table, src: u8, start, length: int) -> int {
    idx: int
    if len(pt.free) > 0 {
        idx = pop(&pt.free)
    } else {
        idx = len(pt.nodes)
        append(&pt.nodes, PT_Node{})
    }
    pt.nodes[idx] = PT_Node{src = src, start = start, len = length, left = -1, right = -1, prio = pt_rand(pt), size = length}
    pt.live += 1
    if pt.live > pt.peak_live do pt.peak_live = pt.live
    return idx
}

pt_release :: proc(pt: ^Piece_Table, idx: int) {
    if idx < 0 do return
    pt_release(pt, pt.nodes[idx].left)
    pt_release(pt, pt.nodes[idx].right)
    pt.live -= 1
    append(&pt.free, idx)
}

pt_merge :: proc(pt: ^Piece_Table, a, b: int) -> int {
    if a < 0 do return b
    if b < 0 do return a
    if pt.nodes[a].prio > pt.nodes[b].prio {
        pt.nodes[a].right = pt_merge(pt, pt.nodes[a].right, b)
        pt_update(pt, a)
        return a
    }
    pt.nodes[b].left = pt_merge(pt, a, pt.nodes[b].left)
    pt_update(pt, b)
    return b
}

pt_split :: proc(pt: ^Piece_Table, root, k: int) -> (int, int) {
    if root < 0 do return -1, -1
    lsize := pt_size(pt, pt.nodes[root].left)
    plen := pt.nodes[root].len
    if k < lsize {
        a, new_left := pt_split(pt, pt.nodes[root].left, k)
        pt.nodes[root].left = new_left
        pt_update(pt, root)
        return a, root
    }
    if k > lsize + plen {
        new_right, b := pt_split(pt, pt.nodes[root].right, k - lsize - plen)
        pt.nodes[root].right = new_right
        pt_update(pt, root)
        return root, b
    }
    if k == lsize {
        a := pt.nodes[root].left
        pt.nodes[root].left = -1
        pt_update(pt, root)
        return a, root
    }
    if k == lsize + plen {
        b := pt.nodes[root].right
        pt.nodes[root].right = -1
        pt_update(pt, root)
        return root, b
    }
    // split inside piece
    off := k - lsize
    old_right := pt.nodes[root].right
    old_src := pt.nodes[root].src
    old_start := pt.nodes[root].start
    pt.nodes[root].len = off
    pt.nodes[root].right = -1
    pt_update(pt, root)
    rp := pt_alloc(pt, old_src, old_start + off, plen - off)
    b := pt_merge(pt, rp, old_right)
    return root, b
}

pt_replace :: proc(pt: ^Piece_Table, start, del_in: int, src: []u8) {
    total := pt_size(pt, pt.root)
    s := min(max(start, 0), total)
    d := min(max(del_in, 0), total - s)
    a, b := pt_split(pt, pt.root, s)
    mid, c := pt_split(pt, b, d)
    pt_release(pt, mid)
    new_idx := -1
    if len(src) > 0 {
        add_start := len(pt.added)
        append(&pt.added, ..src)
        new_idx = pt_alloc(pt, 1, add_start, len(src))
    }
    pt.root = pt_merge(pt, pt_merge(pt, a, new_idx), c)
}

pt_flatten_into :: proc(pt: ^Piece_Table, idx: int, out: ^[dynamic]u8) {
    if idx < 0 do return
    pt_flatten_into(pt, pt.nodes[idx].left, out)
    n := pt.nodes[idx]
    if n.len > 0 {
        if n.src == 0 {
            append(out, ..pt.original[n.start:n.start + n.len])
        } else {
            append(out, ..pt.added[n.start:n.start + n.len])
        }
    }
    pt_flatten_into(pt, pt.nodes[idx].right, out)
}

run_piece :: proc(tr: ^Trace) -> (ok: bool, ms: f64, mem_bytes: int) {
    pt := Piece_Table{nodes = make([dynamic]PT_Node), free = make([dynamic]int), root = -1, original = tr.start, added = make([dynamic]u8), rng = 12345}
    defer delete(pt.nodes)
    defer delete(pt.free)
    defer delete(pt.added)
    t0 := time.tick_now()
    pt_replace(&pt, 0, 0, tr.start)
    for p in tr.patches {
        pt_replace(&pt, p.offset, p.del_len, p.text)
    }
    dt := time.tick_diff(t0, time.tick_now())
    ms = time.duration_milliseconds(dt)
    out := make([dynamic]u8)
    defer delete(out)
    pt_flatten_into(&pt, pt.root, &out)
    mem_bytes = pt.live * size_of(PT_Node) + len(pt.added) + len(pt.original)
    return bytes.equal(out[:], tr.end), ms, mem_bytes
}

main :: proc() {
    tr, ok := load_trace("testdata/rustcode.bin")
    if !ok {
        fmt.println("failed to load trace")
        os.exit(1)
    }
    ops, ops_ok := build_ops(&tr)
    fmt.printfln("trace: start=%d end=%d patches=%d ops=%d ops_end_ok=%v", len(tr.start), len(tr.end), len(tr.patches), len(ops), ops_ok)
    if !ops_ok do os.exit(1)

    // Gap buffer direct
    gap_ok: bool
    gap_ms: f64
    gap_mem: int
    for i in 0 ..< 5 {
        gap_ok, gap_ms, gap_mem = run_gap(&tr)
        if !gap_ok do fmt.println("gap end mismatch")
        if i == 0 {
            fmt.printfln("gap_buffer vm: ok=%v first=%.3f ms commit=%d bytes reserve=%d", gap_ok, gap_ms, gap_mem, ec.LARGE_CAPACITY)
        }
    }
    fmt.printfln("gap_buffer vm: last=%.3f ms", gap_ms)

    arr_ok, arr_ms, arr_mem := run_array(&tr)
    fmt.printfln("array growable: ok=%v time=%.3f ms cap=%d bytes", arr_ok, arr_ms, arr_mem)

    pt_ok, pt_ms, pt_mem := run_piece(&tr)
    fmt.printfln("piece_table treap: ok=%v time=%.3f ms live_mem=%d bytes", pt_ok, pt_ms, pt_mem)

    tb_ok, tb_ms := run_textbuffer(&tr, ops[:])
    fmt.printfln("text_buffer replay: ok=%v time=%.3f ms", tb_ok, tb_ms)
    if !gap_ok || !arr_ok || !pt_ok || !tb_ok do os.exit(1)
}
