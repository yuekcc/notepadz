package main

import "core:fmt"
import "core:math/bits"
import "core:os"
import "core:time"
import x86 "core:simd/x86"

load_bin_end :: proc(path: string) -> []u8 {
    data, err := os.read_entire_file(path, context.allocator)
    if err != nil do return nil
    pos := 0
    slen := int(u32(data[0]) | (u32(data[1]) << 8) | (u32(data[2]) << 16) | (u32(data[3]) << 24))
    pos = 4 + slen
    elen := int(u32(data[pos]) | (u32(data[pos + 1]) << 8) | (u32(data[pos + 2]) << 16) | (u32(data[pos + 3]) << 24))
    pos += 4
    out := make([]u8, elen)
    copy(out, data[pos:pos + elen])
    delete(data)
    return out
}

scan_newlines_scalar :: proc(data: []u8) -> int {
    count := 0
    for i in 0 ..< len(data) {
        if data[i] == '\n' do count += 1
    }
    return count
}

@(enable_target_feature="sse2")
scan_newlines_simd :: proc(data: []u8) -> int {
    count := 0
    i := 0
    splat := x86._mm_set1_epi8('\n')
    for i + 16 <= len(data) {
        v := x86._mm_loadu_si128(cast(^x86.__m128i)raw_data(data[i:]))
        eq := x86._mm_cmpeq_epi8(v, splat)
        mask := u32(x86._mm_movemask_epi8(eq))
        count += int(bits.count_ones(mask))
        i += 16
    }
    for i < len(data) {
        if data[i] == '\n' do count += 1
        i += 1
    }
    return count
}

lines_fwd_scalar :: proc(data: []u8, offset: int, line, line_stop: i64) -> (int, i64) {
    it := offset
    l := line
    if l < line_stop {
        for it < len(data) {
            c := data[it]
            it += 1
            if c == '\n' {
                l += 1
                if l == line_stop do break
            }
        }
    }
    return it, l
}

@(enable_target_feature="sse2")
lines_fwd_simd :: proc(data: []u8, offset: int, line, line_stop: i64) -> (int, i64) {
    it := offset
    l := line
    if l >= line_stop do return it, l
    needed := int(line_stop - l)
    splat := x86._mm_set1_epi8('\n')
    for it + 16 <= len(data) {
        v := x86._mm_loadu_si128(cast(^x86.__m128i)raw_data(data[it:]))
        eq := x86._mm_cmpeq_epi8(v, splat)
        mask := u32(x86._mm_movemask_epi8(eq))
        if mask != 0 {
            cnt := int(bits.count_ones(mask))
            if cnt < needed {
                needed -= cnt
                l += i64(cnt)
                it += 16
                continue
            }
            for mask != 0 {
                bit := int(bits.count_trailing_zeros(mask))
                mask &= mask - 1
                needed -= 1
                l += 1
                if needed == 0 {
                    return it + bit + 1, l
                }
            }
        }
        it += 16
    }
    for it < len(data) {
        c := data[it]
        it += 1
        if c == '\n' {
            l += 1
            needed -= 1
            if needed == 0 do break
        }
    }
    return it, l
}

main :: proc() {
    content := load_bin_end("testdata/rustcode.bin")
    if content == nil {
        fmt.println("missing trace")
        os.exit(1)
    }
    defer delete(content)
    iters := 3000
    // verify counts
    c0 := scan_newlines_scalar(content)
    c1 := scan_newlines_simd(content)
    fmt.printfln("content=%d bytes newlines=%d simd=%d equal=%v", len(content), c0, c1, c0 == c1)

    t0 := time.tick_now()
    acc := 0
    for r in 0 ..< iters {
        acc += scan_newlines_scalar(content)
    }
    ms_s := time.duration_milliseconds(time.tick_diff(t0, time.tick_now()))
    t1 := time.tick_now()
    acc2 := 0
    for r in 0 ..< iters {
        acc2 += scan_newlines_simd(content)
    }
    ms_v := time.duration_milliseconds(time.tick_diff(t1, time.tick_now()))
    mb := f64(len(content)) * f64(iters) / (1024.0 * 1024.0)
    fmt.printfln("newline scan: scalar=%.3f ms (%.1f MiB/s) simd=%.3f ms (%.1f MiB/s) speedup=%.2fx acc=%d/%d", ms_s, mb / (ms_s / 1000.0), ms_v, mb / (ms_v / 1000.0), ms_s / ms_v, acc, acc2)

    // line stepping over the content: find each line start 1 line at a time
    lines_total := c0 + 1
    t2 := time.tick_now()
    for r in 0 ..< 200 {
        off := 0
        line: i64 = 0
        for line < i64(lines_total) {
            noff, nline := lines_fwd_scalar(content, off, line, line + 1)
            if noff == off && nline == line do break
            off, line = noff, nline
        }
    }
    ms_ls := time.duration_milliseconds(time.tick_diff(t2, time.tick_now()))
    t3 := time.tick_now()
    for r in 0 ..< 200 {
        off := 0
        line: i64 = 0
        for line < i64(lines_total) {
            noff, nline := lines_fwd_simd(content, off, line, line + 1)
            if noff == off && nline == line do break
            off, line = noff, nline
        }
    }
    ms_lv := time.duration_milliseconds(time.tick_diff(t3, time.tick_now()))
    fmt.printfln("line stepping (200 passes): scalar=%.3f ms simd=%.3f ms speedup=%.2fx", ms_ls, ms_lv, ms_ls / ms_lv)
}
