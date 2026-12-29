package quick

import "core:unicode"
import "core:unicode/utf8"

MAX_FUZZY_RUNES :: 1024

@(private)
decode_candidate :: proc(s: string, orig: []rune, lower: []rune) -> int {
    n := 0
    off := 0
    for off < len(s) && n < len(orig) {
        r, size := utf8.decode_rune_in_string(s[off:])
        if size <= 0 do break
        orig[n] = r
        lower[n] = unicode.to_lower(r)
        n += 1
        off += size
    }
    return n
}

@(private)
is_separator_rune :: proc(r: rune) -> bool {
    switch r {
    case '/', '\\', '_', '-', '.', ' ', '\t':
        return true
    }
    return false
}

@(private)
boundary_bonus :: proc(orig: []rune, i: int) -> i32 {
    if i == 0 do return 24
    prev := orig[i - 1]
    if is_separator_rune(prev) do return 20
    if orig[i] >= 'A' && orig[i] <= 'Z' && prev >= 'a' && prev <= 'z' do return 14
    if (orig[i] >= '0' && orig[i] <= '9') && !(prev >= '0' && prev <= '9') do return 6
    return 0
}

// 贪心匹配：每个查询字符取最近的可用匹配，权重为连续、词边界与起始位置奖励。
fuzzy_score_greedy :: proc(query, candidate: string) -> (score: i32, ok: bool) {
    if len(query) == 0 do return 0, true
    if len(candidate) == 0 do return 0, false

    orig: [MAX_FUZZY_RUNES]rune
    lower: [MAX_FUZZY_RUNES]rune
    clen := decode_candidate(candidate, orig[:], lower[:])
    if clen == 0 do return 0, false

    total: i32 = 0
    prev_idx := -2
    qoff := 0
    qcount := 0
    for qoff < len(query) {
        qr, qsize := utf8.decode_rune_in_string(query[qoff:])
        if qsize <= 0 do break
        qoff += qsize
        if unicode.is_white_space(qr) do continue
        qcount += 1
        ql := unicode.to_lower(qr)
        found := -1
        start := prev_idx + 1
        if start < 0 do start = 0
        for j := start; j < clen; j += 1 {
            if lower[j] == ql {
                found = j
                break
            }
        }
        if found < 0 do return 0, false
        total += 10 + boundary_bonus(orig[:], found)
        if qcount > 1 && found == prev_idx + 1 do total += 18
        if qcount > 1 {
            gap := found - prev_idx - 1
            if gap > 1 {
                pen := gap - 1
                if pen > 8 do pen = 8
                total -= i32(pen)
            }
        }
        if qcount == 1 && found > 0 {
            pen := found
            if pen > 12 do pen = 12
            total -= i32(pen)
        }
        prev_idx = found
    }
    if qcount == 0 do return 0, true
    total -= i32(clen / 16)
    return total, true
}

// 动态规划：在保持查询顺序的前提下选择总得分最高的候选字符位置。
fuzzy_score_dp :: proc(query, candidate: string) -> (score: i32, ok: bool) {
    if len(query) == 0 do return 0, true
    if len(candidate) == 0 do return 0, false

    orig: [MAX_FUZZY_RUNES]rune
    lower: [MAX_FUZZY_RUNES]rune
    clen := decode_candidate(candidate, orig[:], lower[:])
    if clen == 0 do return 0, false

    qrunes: [MAX_FUZZY_RUNES]rune
    qlen := 0
    qoff := 0
    for qoff < len(query) && qlen < len(qrunes) {
        qr, qsize := utf8.decode_rune_in_string(query[qoff:])
        if qsize <= 0 do break
        qoff += qsize
        if unicode.is_white_space(qr) do continue
        qrunes[qlen] = unicode.to_lower(qr)
        qlen += 1
    }
    if qlen == 0 do return 0, true

    NEG :: i32(-1000000000)
    prev: [MAX_FUZZY_RUNES]i32
    cur: [MAX_FUZZY_RUNES]i32
    for j in 0 ..< clen {
        prev[j] = NEG
        cur[j] = NEG
    }

    GAP_PENALTY :: i32(2)
    CONSEC_BONUS :: i32(18)
    MATCH_BASE :: i32(10)

    for qi in 0 ..< qlen {
        for j in 0 ..< clen do cur[j] = NEG
        best_gap := NEG // max(prev[k] + GAP_PENALTY*k) for k < j-1
        for j in 0 ..< clen {
            if qi > 0 {
                k_gap := j - 2
                if k_gap >= 0 && prev[k_gap] > NEG / 2 {
                    cand := prev[k_gap] + GAP_PENALTY * i32(k_gap)
                    if cand > best_gap do best_gap = cand
                }
            }
            if lower[j] != qrunes[qi] do continue
            base := MATCH_BASE + boundary_bonus(orig[:], j)
            if qi == 0 {
                pen := j
                if pen > 12 do pen = 12
                cur[j] = base - i32(pen)
            } else {
                best := NEG
                if j > 0 && prev[j - 1] > NEG / 2 {
                    best = prev[j - 1] + CONSEC_BONUS
                }
                if best_gap > NEG / 2 {
                    gap_score := best_gap - GAP_PENALTY * i32(j - 1)
                    if gap_score > best do best = gap_score
                }
                if best > NEG / 2 do cur[j] = best + base
            }
        }
        tmp := prev
        prev = cur
        cur = tmp
    }

    best: i32 = NEG
    for j in 0 ..< clen {
        if prev[j] > best do best = prev[j]
    }
    if best <= NEG / 2 do return 0, false
    best -= i32(clen / 16)
    return best, true
}
