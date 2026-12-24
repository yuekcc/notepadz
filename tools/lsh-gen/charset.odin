package lsh_gen

Charset :: [4]u64

charset_no :: proc() -> Charset {
    return {}
}

charset_yes :: proc() -> Charset {
    return {~u64(0), ~u64(0), ~u64(0), ~u64(0)}
}

charset_eq :: proc(a, b: Charset) -> bool {
    return a[0] == b[0] && a[1] == b[1] && a[2] == b[2] && a[3] == b[3]
}

charset_invert :: proc(cs: ^Charset) {
    for i in 0 ..< 4 do cs[i] = ~cs[i]
}

charset_get :: proc(cs: ^Charset, b: u8) -> bool {
    hi := int(b) / 64
    lo := int(b) % 64
    return (cs[hi] & (u64(1) << u64(lo))) != 0
}

charset_set :: proc(cs: ^Charset, b: u8, value: bool) {
    hi := int(b) / 64
    lo := int(b) % 64
    mask := u64(1) << u64(lo)
    if value {
        cs[hi] |= mask
    } else {
        cs[hi] &= ~mask
    }
}

charset_set_range :: proc(cs: ^Charset, start, end: int, value: bool) {
    for b in start ..= end {
        charset_set(cs, u8(b), value)
    }
}

charset_merge :: proc(cs: ^Charset, other: ^Charset) {
    for i in 0 ..< 4 do cs[i] |= other[i]
}

charset_fold_case :: proc(cs: ^Charset) {
    for lower in u8('a') ..= u8('z') {
        upper := lower - 32
        if charset_get(cs, lower) || charset_get(cs, upper) {
            charset_set(cs, lower, true)
            charset_set(cs, upper, true)
        }
    }
}

charset_is_superset_of :: proc(cs: ^Charset, other: ^Charset) -> bool {
    for i in 0 ..< 4 {
        if (other[i] & ~cs[i]) != 0 do return false
    }
    return true
}

charset_covers_none :: proc(cs: ^Charset) -> bool {
    return cs[0] == 0 && cs[1] == 0 && cs[2] == 0 && cs[3] == 0
}

charset_covers_all :: proc(cs: ^Charset) -> bool {
    return cs[0] == ~u64(0) && cs[1] == ~u64(0) && cs[2] == ~u64(0) && cs[3] == ~u64(0)
}

charset_get_and_reset_lowest :: proc(cs: ^Charset) -> (u8, bool) {
    for hi in 0 ..< 4 {
        bits := cs[hi]
        if bits != 0 {
            lo := 0
            for (bits & (u64(1) << u64(lo))) == 0 do lo += 1
            cs[hi] &= ~(u64(1) << u64(lo))
            return u8(hi * 64 + lo), true
        }
    }
    return 0, false
}

charset_serialize :: proc(cs: ^Charset) -> [16]u16 {
    arr: [16]u16
    for lo in 0 ..< 16 {
        u: u16
        for hi in 0 ..< 16 {
            if charset_get(cs, u8(hi * 16 + lo)) do u |= u16(1) << u16(hi)
        }
        arr[lo] = u
    }
    return arr
}
