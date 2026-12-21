package main

import "core:fmt"
import "core:strings"
import "core:time"
import ec "../edit_core"

main :: proc() {
    ref := "In the quiet twilight, dreams unfold, soft whispers of a story untold.\n" +
        "月明かりが静かに照らし出し、夢を見る心の奥で詩が静かに囁かれる\n" +
        "Stars collide in the early light of hope, echoing the silent call of the night.\n" +
        "夜の静寂、希望と孤独が混ざり合うその中で詩が永遠に続く\n"
    sb := strings.builder_make()
    defer strings.builder_destroy(&sb)
    for i in 0 ..< 10 do strings.write_string(&sb, ref)
    data := transmute([]u8)strings.to_string(sb)
    iters := 2000
    total_runes := 0
    {
        it := ec.Utf8_Chars{source = data, offset = 0}
        for {
            r, ok := ec.utf8_chars_next(&it)
            if !ok do break
            total_runes += 1
            _ = ec.ucd_grapheme_cluster_lookup(r)
        }
    }
    t0 := time.tick_now()
    acc := 0
    for i in 0 ..< iters {
        it := ec.Utf8_Chars{source = data, offset = 0}
        for {
            r, ok := ec.utf8_chars_next(&it)
            if !ok do break
            acc += ec.ucd_grapheme_cluster_lookup(r)
        }
    }
    ms := time.duration_milliseconds(time.tick_diff(t0, time.tick_now()))
    lookups := f64(total_runes) * f64(iters)
    ns := ms * 1e6 / lookups
    mb := f64(len(data)) * f64(iters) / (1024.0 * 1024.0)
    fmt.printfln("unicode table lookup: bytes=%d runes=%d iters=%d time=%.3f ms ns/lookup=%.2f text=%.1f MiB/s acc=%d", len(data), total_runes, iters, ms, ns, mb / (ms / 1000.0), acc)
    fmt.printfln("table size: 17688 bytes (stage0 544*u16 + stage1 2355*u16 + stage2 4079*u16 + stage3 1752*u16 + join rules)")
}
