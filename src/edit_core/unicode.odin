package edit_core

import "core:mem"

AMBIGUOUS_WIDTH: int = 1

setup_ambiguous_width :: proc(width: Coord) {
    AMBIGUOUS_WIDTH = int(width)
}

// WHATWG / ICU-compatible UTF-8 decoder. Invalid sequences are replaced with U+FFFD.
Utf8_Chars :: struct {
    source: []u8,
    offset: int,
}

utf8_chars_new :: proc(source: []u8, offset: int = 0) -> Utf8_Chars {
    return Utf8_Chars{source = source, offset = offset}
}

utf8_chars_is_empty :: proc(it: ^Utf8_Chars) -> bool {
    return len(it.source) == 0
}

utf8_chars_len :: proc(it: ^Utf8_Chars) -> int {
    return len(it.source)
}

utf8_chars_offset :: proc(it: ^Utf8_Chars) -> int {
    return it.offset
}

utf8_chars_seek :: proc(it: ^Utf8_Chars, offset: int) {
    it.offset = offset
}

utf8_chars_has_next :: proc(it: ^Utf8_Chars) -> bool {
    return it.offset < len(it.source)
}

utf8_chars_next_slow :: proc(it: ^Utf8_Chars, c: u8) -> rune {
    if it.offset >= len(it.source) {
        return 0xFFFD
    }

    cp := u32(c)

    if cp < 0xE0 {
        if cp < 0xC2 {
            return 0xFFFD
        }
        cp &= ~u32(0xE0)
    } else if cp < 0xF0 {
        BITS_80_9F :: u8(1 << 0b100)
        BITS_A0_BF :: u8(1 << 0b101)
        BITS_BOTH :: u8(BITS_80_9F | BITS_A0_BF)
        LEAD_TRAIL1_BITS := [16]u8{
            BITS_A0_BF, BITS_BOTH, BITS_BOTH, BITS_BOTH,
            BITS_BOTH, BITS_BOTH, BITS_BOTH, BITS_BOTH,
            BITS_BOTH, BITS_BOTH, BITS_BOTH, BITS_BOTH,
            BITS_BOTH, BITS_80_9F, BITS_BOTH, BITS_BOTH,
        }
        cp &= ~u32(0xF0)
        t := u32(it.source[it.offset])
        if LEAD_TRAIL1_BITS[cp] & (1 << (t >> 5)) == 0 {
            return 0xFFFD
        }
        cp = (cp << 6) | (t & 0x3F)
        it.offset += 1
        if it.offset >= len(it.source) {
            return 0xFFFD
        }
    } else {
        TRAIL1_LEAD_BITS := [16]u8{
            0b00000, 0b00000, 0b00000, 0b00000,
            0b00000, 0b00000, 0b00000, 0b00000,
            0b11110, 0b01111, 0b01111, 0b01111,
            0b00000, 0b00000, 0b00000, 0b00000,
        }
        cp &= ~u32(0xF0)
        if cp > 4 {
            return 0xFFFD
        }
        t := u32(it.source[it.offset])
        if TRAIL1_LEAD_BITS[t >> 4] & (1 << cp) == 0 {
            return 0xFFFD
        }
        cp = (cp << 6) | (t & 0x3F)
        it.offset += 1
        if it.offset >= len(it.source) {
            return 0xFFFD
        }
        t2 := u32(it.source[it.offset]) - 0x80
        if t2 > 0x3F {
            return 0xFFFD
        }
        cp = (cp << 6) | t2
        it.offset += 1
        if it.offset >= len(it.source) {
            return 0xFFFD
        }
    }

    t := u32(it.source[it.offset]) - 0x80
    if t > 0x3F {
        return 0xFFFD
    }
    cp = (cp << 6) | t
    it.offset += 1
    return rune(cp)
}

utf8_chars_next :: proc(it: ^Utf8_Chars) -> (r: rune, ok: bool) {
    if it.offset >= len(it.source) {
        return 0, false
    }
    c := it.source[it.offset]
    it.offset += 1
    if (c & 0x80) == 0 {
        return rune(c), true
    }
    return utf8_chars_next_slow(it, c), true
}

utf8_decode_last :: proc(source: []u8) -> (r: rune, rest: []u8, ok: bool) {
    if len(source) == 0 do return 0, source, false
    ch := source[len(source) - 1]
    if ch < 0x80 {
        return rune(ch), source[:len(source) - 1], true
    }
    return utf8_decode_last_slow(source)
}

utf8_decode_last_slow :: proc(source: []u8) -> (r: rune, rest: []u8, ok: bool) {
    if len(source) == 0 do return 0, source, false
    i := len(source)
    lim := max(len(source) - 4, 0)
    for {
        if i == 0 {
            return 0xFFFD, source[:len(source) - 1], true
        }
        c := source[i - 1]
        i -= 1
        if c & 0xC0 != 0x80 {
            rest_len := i
            it := Utf8_Chars{source = source, offset = rest_len + 1}
            r2 := utf8_chars_next_slow(&it, c)
            if it.offset == len(source) {
                return r2, source[:rest_len], true
            }
            break
        }
        if i <= lim {
            break
        }
    }
    return 0xFFFD, source[:len(source) - 1], true
}

graphemes_may_join :: proc(left, right: []u8) -> bool {
    lr, _, lok := utf8_decode_last(left)
    if !lok do return false
    it := Utf8_Chars{source = right, offset = 0}
    rr, rok := utf8_chars_next(&it)
    if !rok do return false
    lp := ucd_grapheme_cluster_lookup(lr)
    rp := ucd_grapheme_cluster_lookup(rr)
    state := ucd_grapheme_cluster_joins(0, lp, rp)
    return !ucd_grapheme_cluster_joins_done(state)
}

skip_newline :: proc(text: []u8, offset: int) -> int {
    off := offset
    if off >= len(text) do return off
    if text[off] == '\r' do off += 1
    if off >= len(text) do return off
    if text[off] == '\n' do off += 1
    return off
}

strip_newline :: proc(text: []u8) -> []u8 {
    t := text
    if len(t) > 0 && t[len(t) - 1] == '\n' {
        t = t[:len(t) - 1]
    }
    if len(t) > 0 && t[len(t) - 1] == '\r' {
        t = t[:len(t) - 1]
    }
    return t
}
