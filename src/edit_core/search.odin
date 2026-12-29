package edit_core

import "base:runtime"
import "core:bytes"
import "core:math/bits"
import x86 "core:simd/x86"
import "core:text/regex"
import rc "core:text/regex/common"
import rvm "core:text/regex/virtual_machine"
import "core:unicode/utf8"

Search_Options :: struct {
    match_case: bool,
    whole_word: bool,
    use_regex: bool,
}

Anchor_Kind :: enum u8 {
    Line_Start,
    Line_End,
}

Anchor_Slot :: struct {
    slot: int,
    kind: Anchor_Kind,
}

Compiled_Regex :: struct {
    regex: regex.Regular_Expression,
    has_regex: bool,
    literal: bool,
    literal_text: []u8, // owned bytes for literal fast path
    match_case: bool,
    whole_word: bool,
    group_count: int,
    user_slots: [dynamic]int,       // user group g -> capture slot index
    anchor_slots: [dynamic]Anchor_Slot,
    has_line_start: bool,
}

Regex_Pattern_Transform :: struct {
    src: [dynamic]u8,
    group_count: int,
    user_slots: [dynamic]int,
    anchor_slots: [dynamic]Anchor_Slot,
    next_slot: int,
    has_line_start: bool,
    ok: bool,
}

regex_transform_destroy :: proc(t: ^Regex_Pattern_Transform) {
    delete(t.src)
    delete(t.user_slots)
    delete(t.anchor_slots)
}

regex_transform_add_group :: proc(t: ^Regex_Pattern_Transform) -> (slot: int, ok: bool) {
    if t.next_slot >= rc.MAX_CAPTURE_GROUPS {
        t.ok = false
        return 0, false
    }
    slot = t.next_slot
    t.next_slot += 1
    return slot, true
}

@(private)
IS_BRANCH_END :: proc(pattern: string, pos: int) -> bool {
    if pos >= len(pattern) do return true
    c := pattern[pos]
    return c == '|' || c == ')'
}

regex_transform_pattern :: proc(pattern: string) -> Regex_Pattern_Transform {
    t := Regex_Pattern_Transform{ok = true, next_slot = 1}
    t.src = make([dynamic]u8, 0, len(pattern) + 8)
    t.user_slots = make([dynamic]int)
    t.anchor_slots = make([dynamic]Anchor_Slot)
    append(&t.user_slots, 0)

    in_class := false
    branch_start := true
    i := 0
    for i < len(pattern) && t.ok {
        c := pattern[i]
        if in_class {
            if c == '\\' && i + 1 < len(pattern) {
                append(&t.src, '\\', pattern[i + 1])
                i += 2
                continue
            }
            append(&t.src, c)
            i += 1
            if c == ']' do in_class = false
            continue
        }
        switch c {
        case '\\':
            if i + 1 < len(pattern) {
                append(&t.src, '\\', pattern[i + 1])
                i += 2
            } else {
                append(&t.src, c)
                i += 1
            }
            branch_start = false
        case '[':
            append(&t.src, '[')
            i += 1
            if i < len(pattern) && pattern[i] == '^' {
                append(&t.src, '^')
                i += 1
            }
            if i < len(pattern) && pattern[i] == ']' {
                append(&t.src, ']')
                i += 1
            }
            in_class = true
            branch_start = false
        case '(':
            append(&t.src, '(')
            i += 1
            if i < len(pattern) && pattern[i] == '?' {
                append(&t.src, '?')
                i += 1
                if i < len(pattern) {
                    append(&t.src, pattern[i])
                    i += 1
                }
                branch_start = true
            } else {
                t.group_count += 1
                slot, ok := regex_transform_add_group(&t)
                if !ok do break
                append(&t.user_slots, slot)
                branch_start = true
            }
        case ')':
            append(&t.src, ')')
            i += 1
            branch_start = false
        case '|':
            append(&t.src, '|')
            i += 1
            branch_start = true
        case '^':
            if branch_start {
                // Multiline line start: consume the preceding newline (or assert start of text).
                slot, ok := regex_transform_add_group(&t)
                if !ok do break
                append(&t.src, ..transmute([]u8)string("(^|\\n)"))
                append(&t.anchor_slots, Anchor_Slot{slot, .Line_Start})
                t.has_line_start = true
            } else {
                append(&t.src, '^')
            }
            i += 1
            branch_start = false
        case '$':
            if IS_BRANCH_END(pattern, i + 1) {
                // Multiline line end: consume the newline (or assert end of text).
                slot, ok := regex_transform_add_group(&t)
                if !ok do break
                append(&t.src, ..transmute([]u8)string("(\\r\\n|\\n|$)"))
                append(&t.anchor_slots, Anchor_Slot{slot, .Line_End})
            } else {
                append(&t.src, '$')
            }
            i += 1
            branch_start = false
        case '.':
            append(&t.src, ..transmute([]u8)string("[^\\n\\r]"))
            i += 1
            branch_start = false
        case:
            append(&t.src, c)
            i += 1
            branch_start = false
        }
    }
    if !t.ok {
        regex_transform_destroy(&t)
        return Regex_Pattern_Transform{}
    }
    return t
}

regex_compile_pattern :: proc(pattern: string, options: Search_Options) -> (Compiled_Regex, bool) {
    result := Compiled_Regex{}
    result.match_case = options.match_case
    result.whole_word = options.whole_word
    if !options.use_regex {
        result.literal = true
        bytes := make([]u8, len(pattern))
        copy(bytes, transmute([]u8)pattern)
        result.literal_text = bytes
        return result, true
    }

    t := regex_transform_pattern(pattern)
    if !t.ok do return result, false
    defer regex_transform_destroy(&t)

    flags := regex.Flags{.Unicode}
    if !options.match_case do flags += {.Case_Insensitive}
    compiled, err := regex.create(string(t.src[:]), flags)
    if err != nil do return result, false

    result.regex = compiled
    result.has_regex = true
    result.group_count = t.group_count
    result.user_slots = t.user_slots
    result.anchor_slots = t.anchor_slots
    result.has_line_start = t.has_line_start
    t.user_slots = nil
    t.anchor_slots = nil
    return result, true
}

regex_destroy :: proc(r: ^Compiled_Regex) {
    if r.has_regex {
        regex.destroy(r.regex)
        r.has_regex = false
    }
    if r.user_slots != nil do delete(r.user_slots)
    if r.anchor_slots != nil do delete(r.anchor_slots)
    if r.literal_text != nil do delete(r.literal_text)
    r.user_slots = nil
    r.anchor_slots = nil
    r.literal_text = nil
}

Regex_Match :: struct {
    start, end: int,
    caps: [dynamic]int,
}

regex_match_destroy :: proc(m: ^Regex_Match) {
    if m.caps != nil do delete(m.caps)
}

regex_is_word :: proc(r: rune) -> bool {
    if r == '_' do return true
    if r >= '0' && r <= '9' do return true
    if r >= 'a' && r <= 'z' do return true
    if r >= 'A' && r <= 'Z' do return true
    if r >= 0x80 do return true
    return false
}

regex_rune_at :: proc(text: string, off: int) -> rune {
    if off < 0 || off >= len(text) do return 0
    r, _ := utf8.decode_rune_in_string(text[off:])
    return r
}

regex_rune_before :: proc(text: string, off: int) -> rune {
    if off <= 0 || off > len(text) do return 0
    p := off - 1
    for p > 0 && (text[p] & 0xc0) == 0x80 do p -= 1
    r, _ := utf8.decode_rune_in_string(text[p:])
    return r
}

regex_next_rune_offset :: proc(text: string, off: int) -> int {
    if off < 0 || off >= len(text) do return len(text) + 1
    _, size := utf8.decode_rune_in_string(text[off:])
    if size <= 0 do return off + 1
    return off + size
}

regex_is_bounded_word :: proc(text: string, start, end: int) -> bool {
    left_word := regex_is_word(regex_rune_before(text, start))
    right_word := regex_is_word(regex_rune_at(text, start))
    if left_word == right_word do return false
    left_word = regex_is_word(regex_rune_before(text, end))
    right_word = regex_is_word(regex_rune_at(text, end))
    return left_word != right_word
}

regex_vm_run :: proc(re: ^Compiled_Regex, text: string, start: int) -> (captured: [2 * rc.MAX_CAPTURE_GROUPS]int, ok: bool) {
    runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
    old_allocator := context.allocator
    context.allocator = context.temp_allocator
    defer context.allocator = old_allocator

    if start < 0 || start > len(text) do return captured, false
    vm := rvm.create(re.regex.program, text)
    defer rvm.destroy(vm)
    vm.class_data = re.regex.class_data
    vm.string_pointer = start
    if start > 0 {
        prev := regex_rune_before(text, start)
        vm.last_rune = prev
        vm.current_rune = prev
    }
    saved, matched := rvm.run(&vm, true)
    if !matched || saved == nil do return captured, false
    captured = saved^
    return captured, true
}

regex_build_match :: proc(re: ^Compiled_Regex, text: string, saved: []int) -> (m: Regex_Match, reject: bool, ok: bool) {
    if len(saved) < 2 do return m, false, false
    raw_start := saved[0]
    raw_end := saved[1]
    if raw_start < 0 || raw_end < 0 || raw_start > raw_end do return m, false, false

    start := raw_start
    end := raw_end
    for anchor in re.anchor_slots {
        a := saved[2 * anchor.slot]
        b := saved[2 * anchor.slot + 1]
        if a < 0 || b < 0 do continue
        switch anchor.kind {
        case .Line_Start:
            if b > a && b == len(text) {
                reject = true
            }
            if b > start do start = b
        case .Line_End:
            if a < end do end = a
        }
    }
    if start > end do start = end

    caps := make([dynamic]int, context.allocator)
    resize(&caps, 2 * (re.group_count + 1))
    for i in 0 ..< len(caps) do caps[i] = -1
    caps[0] = start
    caps[1] = end
    for g in 1 ..= re.group_count {
        if g >= len(re.user_slots) do break
        slot := re.user_slots[g]
        si := 2 * slot
        if si + 1 < len(saved) {
            ga := saved[si]
            gb := saved[si + 1]
            if ga >= 0 && gb >= 0 {
                // Groups containing a consumed line-anchor newline shrink to the real span.
                if ga < start do ga = start
                if gb > end do gb = end
                if ga > gb do ga = gb
            }
            caps[2 * g] = ga
            caps[2 * g + 1] = gb
        }
    }
    return Regex_Match{start = start, end = end, caps = caps}, reject, true
}

regex_search_from :: proc(re: ^Compiled_Regex, text: string, start: int) -> (Regex_Match, bool) {
    cur := max(start, 0)
    for {
        saved, ok := regex_vm_run(re, text, cur)
        if !ok do return Regex_Match{}, false
        m, reject, mok := regex_build_match(re, text, saved[:])
        if !mok do return Regex_Match{}, false
        if reject || (re.whole_word && !regex_is_bounded_word(text, m.start, m.end)) {
            next := regex_next_rune_offset(text, m.start)
            regex_match_destroy(&m)
            if next <= cur do next = cur + 1
            if next > len(text) do return Regex_Match{}, false
            cur = next
            continue
        }
        return m, true
    }
}

ascii_fold_byte :: proc "contextless" (c: u8) -> u8 {
    if c >= 'A' && c <= 'Z' do return c + 32
    return c
}

literal_match_make :: proc(start, end: int) -> Regex_Match {
    caps := make([dynamic]int, context.allocator)
    append(&caps, start, end)
    return Regex_Match{start = start, end = end, caps = caps}
}

@(enable_target_feature="sse2")
literal_find_cs :: proc(hay: []u8, pat: []u8, start: int) -> int #no_bounds_check {
    n := len(pat)
    limit := len(hay) - n
    i := max(start, 0)
    if i > limit do return -1

    v0 := x86._mm_set1_epi8(i8(pat[0]))
    if n == 1 {
        for i + 15 <= limit {
            v := x86._mm_loadu_si128(cast(^x86.__m128i)raw_data(hay[i:]))
            mask := u32(x86._mm_movemask_epi8(x86._mm_cmpeq_epi8(v, v0)))
            for mask != 0 {
                bit := int(bits.count_trailing_zeros(mask))
                mask &= mask - 1
                return i + bit
            }
            i += 16
        }
        for i <= limit {
            if hay[i] == pat[0] do return i
            i += 1
        }
        return -1
    }

    vlast := x86._mm_set1_epi8(i8(pat[n - 1]))
    for i + n + 14 < len(hay) && i + 15 <= limit {
        v := x86._mm_loadu_si128(cast(^x86.__m128i)raw_data(hay[i:]))
        vt := x86._mm_loadu_si128(cast(^x86.__m128i)raw_data(hay[i + n - 1:]))
        m := u32(x86._mm_movemask_epi8(x86._mm_cmpeq_epi8(v, v0))) & u32(x86._mm_movemask_epi8(x86._mm_cmpeq_epi8(vt, vlast)))
        for m != 0 {
            bit := int(bits.count_trailing_zeros(m))
            m &= m - 1
            cand := i + bit
            if bytes.equal(hay[cand:cand + n], pat) do return cand
        }
        i += 16
    }
    for i <= limit {
        if hay[i] == pat[0] && hay[i + n - 1] == pat[n - 1] && bytes.equal(hay[i:i + n], pat) do return i
        i += 1
    }
    return -1
}

@(enable_target_feature="sse2")
literal_find_ci :: proc(hay: []u8, pat: []u8, start: int) -> int #no_bounds_check {
    n := len(pat)
    limit := len(hay) - n
    i := max(start, 0)
    if i > limit do return -1

    fold_buf: [256]u8
    if n <= len(fold_buf) {
        for k in 1 ..< n do fold_buf[k] = ascii_fold_byte(pat[k])
    }

    c0 := ascii_fold_byte(pat[0])
    is_alpha := c0 >= 'a' && c0 <= 'z'
    v0 := x86._mm_set1_epi8(i8(c0))
    v1 := x86._mm_set1_epi8(i8(c0 - 32))

    for i + 15 <= limit {
        v := x86._mm_loadu_si128(cast(^x86.__m128i)raw_data(hay[i:]))
        m: u32
        if is_alpha {
            m1 := x86._mm_cmpeq_epi8(v, v0)
            m2 := x86._mm_cmpeq_epi8(v, v1)
            m = u32(x86._mm_movemask_epi8(x86._mm_or_si128(m1, m2)))
        } else {
            m = u32(x86._mm_movemask_epi8(x86._mm_cmpeq_epi8(v, v0)))
        }
        for m != 0 {
            bit := int(bits.count_trailing_zeros(m))
            m &= m - 1
            cand := i + bit
            ok := true
            if n <= len(fold_buf) {
                for k in 1 ..< n {
                    if ascii_fold_byte(hay[cand + k]) != fold_buf[k] {
                        ok = false
                        break
                    }
                }
            } else {
                for k in 1 ..< n {
                    if ascii_fold_byte(hay[cand + k]) != ascii_fold_byte(pat[k]) {
                        ok = false
                        break
                    }
                }
            }
            if ok do return cand
        }
        i += 16
    }

    for i <= limit {
        if ascii_fold_byte(hay[i]) == c0 {
            ok := true
            for k in 1 ..< n {
                if ascii_fold_byte(hay[i + k]) != ascii_fold_byte(pat[k]) {
                    ok = false
                    break
                }
            }
            if ok do return i
        }
        i += 1
    }
    return -1
}

regex_search_literal :: proc(re: ^Compiled_Regex, text: string, start: int) -> (Regex_Match, bool) {
    pat := re.literal_text
    n := len(pat)
    if n == 0 do return Regex_Match{}, false
    hay := transmute([]u8)text
    if len(hay) < n do return Regex_Match{}, false

    i := max(start, 0)
    for {
        found: int
        if re.match_case {
            found = literal_find_cs(hay, pat, i)
        } else {
            found = literal_find_ci(hay, pat, i)
        }
        if found < 0 do return Regex_Match{}, false
        if !re.whole_word || regex_is_bounded_word(text, found, found + n) {
            return literal_match_make(found, found + n), true
        }
        i = found + 1
    }
}

regex_search_bytes :: proc(re: ^Compiled_Regex, text: []u8, start_byte: int) -> (Regex_Match, bool) {
    text_str := string(text)
    if re.literal {
        return regex_search_literal(re, text_str, start_byte)
    }
    pos := max(start_byte, 0)
    if pos > len(text) do return Regex_Match{}, false

    if re.has_line_start && pos > 0 && pos < len(text) && text[pos - 1] == '\n' {
        saved, ok := regex_vm_run(re, text_str, pos - 1)
        if ok {
            m, reject, mok := regex_build_match(re, text_str, saved[:])
            if mok && !reject && m.start >= pos && (!re.whole_word || regex_is_bounded_word(text_str, m.start, m.end)) {
                return m, true
            }
            regex_match_destroy(&m)
        }
    }
    return regex_search_from(re, text_str, pos)
}

// Replacement parsing, mirroring Rust's find_parse_replacement.
Replacement_Part_Kind :: enum u8 {
    Text,
    Group,
}

Replacement_Part :: struct {
    kind: Replacement_Part_Kind,
    text: [dynamic]u8,
    group: int,
}

replacement_parts_destroy :: proc(parts: ^[dynamic]Replacement_Part) {
    for p in parts^ {
        if p.kind == .Text && p.text != nil do delete(p.text)
    }
    delete(parts^)
}

parse_replacement :: proc(replacement: []u8, group_count: int) -> [dynamic]Replacement_Part {
    res := make([dynamic]Replacement_Part)
    if group_count < 0 do return res
    text := make([dynamic]u8)
    text_beg := 0
    off := 0
    for {
        // find next '$' or '\\'
        off = text_beg
        for off < len(replacement) && replacement[off] != '$' && replacement[off] != '\\' do off += 1
        if text_beg < off {
            for k in text_beg ..< off do append(&text, replacement[k])
        }
        for off < len(replacement) && replacement[off] == '\\' {
            off += 2
            ch := u8('\\')
            if off - 1 < len(replacement) do ch = replacement[off - 1]
            switch ch {
            case 'n': append(&text, '\n')
            case 'r': append(&text, '\r')
            case 't': append(&text, '\t')
            case: append(&text, ch)
            }
        }
        group := -1
        if off < len(replacement) && replacement[off] == '$' {
            beg := off
            end := off + 1
            acc := 0
            acc_bad := true
            if end < len(replacement) {
                ch := replacement[end]
                if ch == '$' {
                    beg += 1
                    end += 1
                } else if ch >= '0' && ch <= '9' {
                    acc_bad = false
                    for {
                        acc = acc * 10 + int(replacement[end] - '0')
                        if acc > group_count do acc_bad = true
                        end += 1
                        if !(end < len(replacement) && replacement[end] >= '0' && replacement[end] <= '9') do break
                    }
                }
            }
            if !acc_bad {
                group = acc
            } else {
                for k in beg ..< end do append(&text, replacement[k])
            }
            off = end
        }
        if len(text) > 0 {
            append(&res, Replacement_Part{kind = .Text, text = text})
            text = make([dynamic]u8)
        }
        if group >= 0 {
            append(&res, Replacement_Part{kind = .Group, group = group})
        }
        text_beg = off
        if text_beg >= len(replacement) do break
    }
    if len(text) > 0 {
        append(&res, Replacement_Part{kind = .Text, text = text})
    } else {
        delete(text)
    }
    return res
}
