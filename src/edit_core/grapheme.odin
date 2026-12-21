package edit_core

// Full UAX #29 extended grapheme cluster boundary rules evaluated on top of
// the cluster properties stored in the generated UCD table. The table's join
// LUT is optimized for layout and intentionally approximates a few rules
// (GB9c/GB11), so conformance uses this exact rule evaluation.

Cluster_Props :: enum u8 {
    Other = 0,
    CR = 1,
    LF = 2,
    Control = 3,
    Extend = 4,
    RI = 5,
    Prepend = 6,
    HangulL = 7,
    HangulV = 8,
    HangulT = 9,
    HangulLV = 10,
    HangulLVT = 11,
    InCBLinker = 12,
    InCBConsonant = 13,
    ExtPic = 14,
    ZWJ = 15,
}

grapheme_cluster_props :: proc(cp: rune) -> Cluster_Props {
    v := ucd_grapheme_cluster_lookup(cp)
    return Cluster_Props(v & 31)
}

@(private)
is_control_like :: proc(p: Cluster_Props) -> bool {
    return p == .Control || p == .CR || p == .LF
}

grapheme_break_before :: proc(cps: []rune, i: int) -> bool {
    if i <= 0 || i >= len(cps) do return true
    left := grapheme_cluster_props(cps[i - 1])
    right := grapheme_cluster_props(cps[i])

    // GB3
    if left == .CR && right == .LF do return false
    // GB4, GB5
    if is_control_like(left) || is_control_like(right) do return true
    // GB6, GB7, GB8
    if left == .HangulL && (right == .HangulL || right == .HangulV || right == .HangulLV || right == .HangulLVT) do return false
    if (left == .HangulLV || left == .HangulV) && (right == .HangulV || right == .HangulT) do return false
    if (left == .HangulLVT || left == .HangulT) && right == .HangulT do return false
    // GB9, GB9a (SpacingMark is folded into Extend in the table)
    if right == .Extend || right == .ZWJ || right == .InCBLinker do return false
    // GB9b
    if left == .Prepend do return false
    // GB9c: InCB=Consonant [Extend|Linker]* Linker [Extend|Linker]* x InCB=Consonant
    if right == .InCBConsonant {
        j := i - 1
        saw_linker := false
        for j >= 0 {
            p := grapheme_cluster_props(cps[j])
            if p == .Extend || p == .ZWJ {
                j -= 1
                continue
            }
            if p == .InCBLinker {
                saw_linker = true
                j -= 1
                continue
            }
            if p == .InCBConsonant && saw_linker {
                return false
            }
            break
        }
    }
    // GB11: ExtPict Extend* ZWJ x ExtPict
    if right == .ExtPic {
        j := i - 1
        if j >= 0 && grapheme_cluster_props(cps[j]) == .ZWJ {
            j -= 1
            for j >= 0 && grapheme_cluster_props(cps[j]) == .Extend {
                j -= 1
            }
            if j >= 0 && grapheme_cluster_props(cps[j]) == .ExtPic {
                return false
            }
        }
    }
    // GB12, GB13
    if left == .RI && right == .RI {
        count := 0
        j := i - 1
        for j >= 0 && grapheme_cluster_props(cps[j]) == .RI {
            count += 1
            j -= 1
        }
        if count % 2 == 1 do return false
    }
    // GB999
    return true
}

// Splits UTF-8 text into extended grapheme clusters, returning byte offsets
// of each cluster start plus the end offset.
grapheme_cluster_offsets :: proc(text: []u8, allocator := context.allocator) -> [dynamic]int {
    cps := make([dynamic]rune, allocator)
    rune_offs := make([dynamic]int, allocator)
    offs := make([dynamic]int, allocator)
    defer delete(cps)
    defer delete(rune_offs)

    it := Utf8_Chars{source = text, offset = 0}
    for {
        off := it.offset
        r, ok := utf8_chars_next(&it)
        if !ok do break
        append(&cps, r)
        append(&rune_offs, off)
    }
    append(&offs, 0)
    if len(cps) == 0 {
        return offs
    }
    for i in 1 ..< len(cps) {
        if grapheme_break_before(cps[:], i) {
            append(&offs, rune_offs[i])
        }
    }
    append(&offs, len(text))
    return offs
}
