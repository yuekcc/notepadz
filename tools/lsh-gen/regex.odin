package lsh_gen

import "core:fmt"

R_Empty :: struct {}
R_Literal :: struct {
    text: string,
    case_insensitive: bool,
}
R_Char_Class :: struct {
    cs: Charset,
}
R_Concat :: struct {
    parts: [dynamic]^Regex,
}
R_Alt :: struct {
    alts: [dynamic]^Regex,
}
R_Repeat :: struct {
    inner: ^Regex,
    min, max: u32,
}
R_Group :: struct {
    inner: ^Regex,
    capturing: bool,
}
R_End_Of_Line :: struct {}
R_Word_End :: struct {}
R_Dot :: struct {}

Regex :: union {
    R_Empty,
    R_Literal,
    R_Char_Class,
    R_Concat,
    R_Alt,
    R_Repeat,
    R_Group,
    R_End_Of_Line,
    R_Word_End,
    R_Dot,
}

new_regex :: proc(r: Regex) -> ^Regex {
    p := new(Regex)
    p^ = r
    return p
}

ascii_word_charset :: proc() -> Charset {
    cs := charset_no()
    charset_set_range(&cs, int('0'), int('9'), true)
    charset_set_range(&cs, int('A'), int('Z'), true)
    charset_set(&cs, '_', true)
    charset_set_range(&cs, int('a'), int('z'), true)
    charset_set_range(&cs, 0xC2, 0xF4, true)
    charset_set_range(&cs, 0x80, 0xBF, true)
    return cs
}

ascii_whitespace_charset :: proc() -> Charset {
    cs := charset_no()
    charset_set(&cs, ' ', true)
    charset_set(&cs, '\t', true)
    charset_set(&cs, '\n', true)
    charset_set(&cs, '\r', true)
    charset_set(&cs, 0x0B, true)
    charset_set(&cs, 0x0C, true)
    return cs
}

ascii_digit_charset :: proc() -> Charset {
    cs := charset_no()
    charset_set_range(&cs, int('0'), int('9'), true)
    return cs
}

Atom_Kind :: enum u8 {
    Empty,
    Meta,
    Char,
    WordEnd,
    Class,
}

Atom :: struct {
    kind: Atom_Kind,
    ch: u8,
    cs: Charset,
}

Regex_Parser :: struct {
    input: string,
    pos: int,
    case_insensitive: bool,
    err: string,
}

rp_fail :: proc(p: ^Regex_Parser, format: string, args: ..any) -> bool {
    p.err = fmt.aprintf(format, ..args)
    return false
}

rp_peek :: proc(p: ^Regex_Parser) -> (u8, bool) {
    if p.pos >= len(p.input) do return 0, false
    return p.input[p.pos], true
}

rp_advance :: proc(p: ^Regex_Parser) -> (u8, bool) {
    b, ok := rp_peek(p)
    if !ok do return 0, false
    p.pos += 1
    return b, true
}

rp_expect :: proc(p: ^Regex_Parser, expected: u8) -> bool {
    c, ok := rp_advance(p)
    if !ok do return rp_fail(p, "expected '%c', found end of pattern", expected)
    if c != expected do return rp_fail(p, "expected '%c', found '%c' at position %d", expected, c, p.pos)
    return true
}

rp_parse_alternation :: proc(p: ^Regex_Parser) -> (^Regex, bool) {
    first, ok := rp_parse_concatenation(p)
    if !ok do return nil, false
    alts := make([dynamic]^Regex)
    append(&alts, first)
    for {
        c, has := rp_peek(p)
        if !has || c != '|' do break
        rp_advance(p)
        part, ok2 := rp_parse_concatenation(p)
        if !ok2 do return nil, false
        append(&alts, part)
    }
    if len(alts) == 1 do return alts[0], true
    return new_regex(R_Alt{alts = alts}), true
}

rp_parse_concatenation :: proc(p: ^Regex_Parser) -> (^Regex, bool) {
    parts := make([dynamic]^Regex)
    for {
        c, has := rp_peek(p)
        if !has do break
        if c == '|' || c == ')' do break
        part, ok := rp_parse_quantified(p)
        if !ok do return nil, false
        append(&parts, part)
    }
    if len(parts) == 0 do return new_regex(R_Empty{}), true
    if len(parts) == 1 do return parts[0], true
    return new_regex(R_Concat{parts = parts}), true
}

rp_parse_quantified :: proc(p: ^Regex_Parser) -> (^Regex, bool) {
    base, ok := rp_parse_primary(p)
    if !ok do return nil, false
    min_v, max_v: u32
    c, has := rp_peek(p)
    if !has do return base, true
    switch c {
    case '?':
        rp_advance(p)
        min_v, max_v = 0, 1
    case '*':
        rp_advance(p)
        min_v, max_v = 0, max(u32)
    case '+':
        rp_advance(p)
        min_v, max_v = 1, max(u32)
    case '{':
        mn, mx, ok2 := rp_parse_repetition_bounds(p)
        if !ok2 do return nil, false
        min_v, max_v = mn, mx
    case:
        return base, true
    }
    return new_regex(R_Repeat{inner = base, min = min_v, max = max_v}), true
}

rp_parse_repetition_bounds :: proc(p: ^Regex_Parser) -> (min_v, max_v: u32, ok: bool) {
    if !rp_expect(p, '{') do return 0, 0, false
    min_v, ok = rp_parse_number(p)
    if !ok do return 0, 0, false
    max_v = min_v
    c, has := rp_peek(p)
    if has && c == ',' {
        rp_advance(p)
        c2, has2 := rp_peek(p)
        if has2 && c2 == '}' {
            max_v = max(u32)
        } else {
            max_v, ok = rp_parse_number(p)
            if !ok do return 0, 0, false
        }
    }
    if !rp_expect(p, '}') do return 0, 0, false
    return min_v, max_v, true
}

rp_parse_number :: proc(p: ^Regex_Parser) -> (u32, bool) {
    start := p.pos
    for {
        c, has := rp_peek(p)
        if !has || c < '0' || c > '9' do break
        rp_advance(p)
    }
    if start == p.pos {
        rp_fail(p, "expected number")
        return 0, false
    }
    v: u32
    for i in start ..< p.pos {
        v = v * 10 + u32(p.input[i] - '0')
    }
    return v, true
}

rp_parse_primary :: proc(p: ^Regex_Parser) -> (^Regex, bool) {
    c, has := rp_peek(p)
    if !has do return new_regex(R_Empty{}), true
    switch c {
    case '(':
        return rp_parse_group(p)
    case '[':
        return rp_parse_char_class(p)
    case '.':
        rp_advance(p)
        return new_regex(R_Dot{}), true
    case '$':
        rp_advance(p)
        return new_regex(R_End_Of_Line{}), true
    }
    return rp_parse_literal(p)
}

rp_parse_literal :: proc(p: ^Regex_Parser) -> (^Regex, bool) {
    lit := make([dynamic]u8)
    prev_atom_lit_len := 0
    prev_atom_pos := p.pos
    stop := false
    result: ^Regex = nil

    for !stop {
        start := p.pos
        atom, ok := rp_parse_atom(p)
        if !ok do return nil, false
        switch atom.kind {
        case .Meta:
            if atom.ch == '?' || atom.ch == '*' || atom.ch == '+' || atom.ch == '{' {
                if prev_atom_lit_len == 0 {
                    p.pos = start
                } else {
                    resize(&lit, prev_atom_lit_len)
                    p.pos = prev_atom_pos
                }
            } else {
                p.pos = start
            }
            stop = true
        case .Char:
            prev_atom_lit_len = len(lit)
            prev_atom_pos = start
            append(&lit, atom.ch)
        case .WordEnd:
            if len(lit) == 0 {
                result = new_regex(R_Word_End{})
            } else {
                p.pos = start
            }
            stop = true
        case .Class:
            if len(lit) == 0 {
                result = new_regex(R_Char_Class{cs = atom.cs})
            } else {
                p.pos = start
            }
            stop = true
        case .Empty:
            p.pos = start
            stop = true
        }
    }

    if result != nil do return result, true
    if len(lit) == 0 {
        c, has := rp_peek(p)
        if !has {
            rp_fail(p, "unexpected character '\\0' at position %d", p.pos)
            return nil, false
        }
        rp_fail(p, "unexpected character '%c' at position %d", c, p.pos)
        return nil, false
    }
    return new_regex(R_Literal{text = string(lit[:]), case_insensitive = p.case_insensitive}), true
}

rp_parse_group :: proc(p: ^Regex_Parser) -> (^Regex, bool) {
    if !rp_expect(p, '(') do return nil, false
    c, has := rp_peek(p)
    if has && c == '?' {
        rp_advance(p)
        c2, has2 := rp_peek(p)
        if has2 && c2 == ':' {
            rp_advance(p)
            inner, ok := rp_parse_alternation(p)
            if !ok do return nil, false
            if !rp_expect(p, ')') do return nil, false
            return new_regex(R_Group{inner = inner, capturing = false}), true
        }
        if has2 && c2 == 'i' {
            rp_advance(p)
            if !rp_expect(p, ':') do return nil, false
            old := p.case_insensitive
            p.case_insensitive = true
            inner, ok := rp_parse_alternation(p)
            p.case_insensitive = old
            if !ok do return nil, false
            if !rp_expect(p, ')') do return nil, false
            return new_regex(R_Group{inner = inner, capturing = false}), true
        }
        rp_fail(p, "unsupported group modifier")
        return nil, false
    }
    inner, ok := rp_parse_alternation(p)
    if !ok do return nil, false
    if !rp_expect(p, ')') do return nil, false
    return new_regex(R_Group{inner = inner, capturing = true}), true
}

rp_parse_char_class :: proc(p: ^Regex_Parser) -> (^Regex, bool) {
    if !rp_expect(p, '[') do return nil, false
    negated := false
    c, has := rp_peek(p)
    if has && c == '^' {
        rp_advance(p)
        negated = true
    }

    charset := charset_no()

    c, has = rp_peek(p)
    if has && (c == ']' || c == '-') {
        charset_set(&charset, c, true)
        rp_advance(p)
    }

    done := false
    for !done {
        atom, ok := rp_parse_atom(p)
        if !ok do return nil, false
        if atom.kind == .Meta {
            if atom.ch == ']' {
                done = true
                continue
            }
        }
        if atom.kind == .Meta || atom.kind == .Char {
            start := atom.ch
            end := start
            if p.pos < len(p.input) && p.input[p.pos] == '-' && !(p.pos + 1 < len(p.input) && p.input[p.pos + 1] == ']') {
                rp_advance(p)
                atom2, ok2 := rp_parse_atom(p)
                if !ok2 do return nil, false
                if atom2.kind == .Empty {
                    rp_fail(p, "unexpected end of pattern in character class")
                    return nil, false
                }
                if atom2.kind == .Class {
                    rp_fail(p, "cannot use character class in character class range")
                    return nil, false
                }
                if atom2.kind == .WordEnd {
                    end = '>'
                } else {
                    end = atom2.ch
                }
            }
            if start > end {
                rp_fail(p, "invalid character range '%c'-'%c'", start, end)
                return nil, false
            }
            charset_set_range(&charset, int(start), int(end), true)
        } else if atom.kind == .Class {
            charset_merge(&charset, &atom.cs)
        } else if atom.kind == .WordEnd {
            charset_set(&charset, '>', true)
        } else {
            rp_fail(p, "unexpected end of pattern in character class")
            return nil, false
        }
    }

    if p.case_insensitive do charset_fold_case(&charset)
    if negated do charset_invert(&charset)
    return new_regex(R_Char_Class{cs = charset}), true
}

rp_parse_atom :: proc(p: ^Regex_Parser) -> (Atom, bool) {
    c, has := rp_advance(p)
    if !has do return Atom{kind = .Empty}, true
    switch c {
    case '(', ')', '[', ']', '{', '}', '|', '?', '*', '+', '.', '^', '$':
        return Atom{kind = .Meta, ch = c}, true
    case '\\':
        ce, has2 := rp_advance(p)
        if !has2 {
            rp_fail(p, "unexpected end of pattern after backslash")
            return Atom{}, false
        }
        switch ce {
        case '>':
            return Atom{kind = .WordEnd}, true
        case 'w':
            return Atom{kind = .Class, cs = ascii_word_charset()}, true
        case 'W':
            cs := ascii_word_charset()
            charset_invert(&cs)
            return Atom{kind = .Class, cs = cs}, true
        case 'd':
            return Atom{kind = .Class, cs = ascii_digit_charset()}, true
        case 'D':
            cs := ascii_digit_charset()
            charset_invert(&cs)
            return Atom{kind = .Class, cs = cs}, true
        case 's':
            return Atom{kind = .Class, cs = ascii_whitespace_charset()}, true
        case 'S':
            cs := ascii_whitespace_charset()
            charset_invert(&cs)
            return Atom{kind = .Class, cs = cs}, true
        case 't':
            return Atom{kind = .Char, ch = '\t'}, true
        case 'x':
            if p.pos + 1 < len(p.input) {
                hi, ok1 := hex_digit(p.input[p.pos])
                lo, ok2 := hex_digit(p.input[p.pos + 1])
                if ok1 && ok2 {
                    p.pos += 2
                    return Atom{kind = .Char, ch = hi * 16 + lo}, true
                }
            }
            rp_fail(p, "invalid hex escape sequence")
            return Atom{}, false
        case:
            if !(ce >= '0' && ce <= '9') && !(ce >= 'a' && ce <= 'z') && !(ce >= 'A' && ce <= 'Z') {
                return Atom{kind = .Char, ch = ce}, true
            }
            rp_fail(p, "unknown escape sequence '\\%c'", ce)
            return Atom{}, false
        }
    case:
        return Atom{kind = .Char, ch = c}, true
    }
}

hex_digit :: proc(c: u8) -> (u8, bool) {
    if c >= '0' && c <= '9' do return c - '0', true
    if c >= 'a' && c <= 'f' do return c - 'a' + 10, true
    if c >= 'A' && c <= 'F' do return c - 'A' + 10, true
    return 0, false
}

Capture_Pair :: struct {
    start, end: Reg_Id,
}

Code_Gen :: struct {
    program: ^Program,
    captures: [dynamic]Capture_Pair,
    dst_good: Node_Id,
    dst_bad: Node_Id,
    err: string,
}

cg_fail :: proc(cg: ^Code_Gen, format: string, args: ..any) -> bool {
    cg.err = fmt.aprintf(format, ..args)
    return false
}

cg_emit :: proc(cg: ^Code_Gen, regex: ^Regex, on_match, on_fail: Node_Id) -> (Node_Id, bool) {
    switch r in regex^ {
    case R_Empty:
        return on_match, true
    case R_Literal:
        return cg_emit_literal(cg, r.text, r.case_insensitive, on_match, on_fail)
    case R_Char_Class:
        cs := r.cs
        return cg_emit_charset(cg, &cs, 1, 1, on_match, on_fail)
    case R_Dot:
        cs := charset_yes()
        return cg_emit_charset(cg, &cs, 1, 1, on_match, on_fail)
    case R_End_Of_Line:
        node := alloc_iri(cg.program, Op_If{condition = Cond_End_Of_Line{}, then = on_match})
        cg.program.nodes[node].next = on_fail
        return node, true
    case R_Word_End:
        cs := ascii_word_charset()
        return cg_emit_charset(cg, &cs, 1, 1, on_fail, on_match)
    case R_Concat:
        current := on_match
        for i := len(r.parts) - 1; i >= 0; i -= 1 {
            node, ok := cg_emit(cg, r.parts[i], current, on_fail)
            if !ok do return NODE_NONE, false
            current = node
        }
        return current, true
    case R_Alt:
        current_fail := on_fail
        for i := len(r.alts) - 1; i >= 0; i -= 1 {
            node, ok := cg_emit_for_backtracking(cg, r.alts[i], on_match, current_fail)
            if !ok do return NODE_NONE, false
            current_fail = node
        }
        return current_fail, true
    case R_Repeat:
        return cg_emit_repeat(cg, r.inner, r.min, r.max, on_match, on_fail)
    case R_Group:
        if r.capturing {
            start_reg := alloc_vreg(cg.program)
            end_reg := alloc_vreg(cg.program)
            off_reg := get_reg(.Input_Offset)
            save_end := alloc_iri(cg.program, Op_Mov{dst = end_reg, src = off_reg})
            cg.program.nodes[save_end].next = on_match
            inner_node, ok := cg_emit(cg, r.inner, save_end, on_fail)
            if !ok do return NODE_NONE, false
            append(&cg.captures, Capture_Pair{start = start_reg, end = end_reg})
            save_start := alloc_iri(cg.program, Op_Mov{dst = start_reg, src = off_reg})
            cg.program.nodes[save_start].next = inner_node
            return save_start, true
        }
        return cg_emit(cg, r.inner, on_match, on_fail)
    }
    return NODE_NONE, false
}

cg_emit_for_backtracking :: proc(cg: ^Code_Gen, inner: ^Regex, on_match, on_fail: Node_Id) -> (Node_Id, bool) {
    off_reg := get_reg(.Input_Offset)
    saved := alloc_vreg(cg.program)
    restore := alloc_iri(cg.program, Op_Mov{dst = off_reg, src = saved})
    cg.program.nodes[restore].next = on_fail
    entry, ok := cg_emit(cg, inner, on_match, restore)
    if !ok do return NODE_NONE, false
    save := alloc_iri(cg.program, Op_Mov{dst = saved, src = off_reg})
    cg.program.nodes[save].next = entry
    return save, true
}

cg_emit_repeat :: proc(cg: ^Code_Gen, inner: ^Regex, min, max_v: u32, on_match, on_fail: Node_Id) -> (Node_Id, bool) {
    if min == 0 && max_v == max(u32) {
        if _, is_dot := inner^.(R_Dot); is_dot {
            off_reg := get_reg(.Input_Offset)
            skip := alloc_iri(cg.program, Op_Mov_Imm{dst = off_reg, imm = max(u32)})
            cg.program.nodes[skip].next = on_match
            return skip, true
        }
    }
    if min >= 1 && max_v == max(u32) {
        if _, is_dot := inner^.(R_Dot); is_dot {
            cs := charset_yes()
            return cg_emit_charset(cg, &cs, min, max_v, on_match, on_fail)
        }
    }
    if r, is_class := inner^.(R_Char_Class); is_class {
        cs := r.cs
        return cg_emit_charset(cg, &cs, min, max_v, on_match, on_fail)
    }
    if r, is_lit := inner^.(R_Literal); is_lit && len(r.text) == 1 {
        if min == 0 && max_v == 1 {
            return cg_emit(cg, inner, on_match, on_match)
        }
        b := r.text[0]
        cs := charset_no()
        if r.case_insensitive {
            charset_set(&cs, ascii_lower(b), true)
            charset_set(&cs, ascii_upper(b), true)
        } else {
            charset_set(&cs, b, true)
        }
        return cg_emit_charset(cg, &cs, min, max_v, on_match, on_fail)
    }
    if max_v == max(u32) {
        cg_fail(cg, "unbounded repetition on complex patterns are not yet supported (would require loops)")
        return NODE_NONE, false
    }
    current := on_match
    for _ in min ..< max_v {
        node, ok := cg_emit_for_backtracking(cg, inner, current, current)
        if !ok do return NODE_NONE, false
        current = node
    }
    for _ in 0 ..< min {
        node, ok := cg_emit(cg, inner, current, on_fail)
        if !ok do return NODE_NONE, false
        current = node
    }
    return current, true
}

cg_emit_literal :: proc(cg: ^Code_Gen, s_in: string, case_insensitive: bool, on_match, on_fail: Node_Id) -> (Node_Id, bool) {
    if len(s_in) == 0 do return on_match, true
    s := s_in
    if case_insensitive {
        lower := make([]u8, len(s_in))
        for i in 0 ..< len(s_in) do lower[i] = ascii_lower(s_in[i])
        s = string(lower)
    }
    sid := intern_string(cg.program, s)
    condition: Condition
    if case_insensitive {
        condition = Cond_Prefix_Insensitive{s = sid}
    } else {
        condition = Cond_Prefix{s = sid}
    }
    node := alloc_iri(cg.program, Op_If{condition = condition, then = on_match})
    cg.program.nodes[node].next = on_fail
    return node, true
}

cg_emit_charset :: proc(cg: ^Code_Gen, cs: ^Charset, min, max_v: u32, on_match, on_fail: Node_Id) -> (Node_Id, bool) {
    next := min == 0 ? on_match : on_fail

    if max_v == 1 {
        cs_copy := cs^
        chars: [2]struct {
            ch: u8,
            insensitive: bool,
        }
        count := 0
        for i in 0 ..< 2 {
            idx, ok := charset_get_and_reset_lowest(&cs_copy)
            if !ok do break
            insensitive := (idx >= 'A' && idx <= 'Z') && charset_get(&cs_copy, ascii_lower(idx))
            if insensitive {
                idx = ascii_lower(idx)
                charset_set(&cs_copy, idx, false)
            }
            chars[count] = {ch = idx, insensitive = insensitive}
            count += 1
        }
        if count > 0 && charset_covers_none(&cs_copy) {
            for i := count - 1; i >= 0; i -= 1 {
                buf := [1]u8{chars[i].ch}
                node, ok := cg_emit_literal(cg, string(buf[:]), chars[i].insensitive, on_match, next)
                if !ok do return NODE_NONE, false
                next = node
            }
            return next, true
        }
    }

    csid := intern_charset(cg.program, cs)
    condition := Cond_Charset{cs = csid, min = min, max = max_v}
    node := alloc_iri(cg.program, Op_If{condition = condition, then = on_match})
    cg.program.nodes[node].next = next
    return node, true
}

regex_parse :: proc(program: ^Program, pattern: string, dst_good, dst_bad: Node_Id) -> (Node_Id, []Capture_Pair, bool, string) {
    parser := Regex_Parser{input = pattern}
    regex, ok := rp_parse_alternation(&parser)
    if !ok do return NODE_NONE, nil, false, parser.err
    if parser.pos < len(parser.input) {
        c := parser.input[parser.pos]
        return NODE_NONE, nil, false, fmt.aprintf("unexpected character '%c' at position %d", c, parser.pos)
    }

    cg := Code_Gen{program = program, dst_good = dst_good, dst_bad = dst_bad}
    entry, ok2 := cg_emit(&cg, regex, dst_good, dst_bad)
    if !ok2 do return NODE_NONE, nil, false, cg.err

    for i, j := 0, len(cg.captures) - 1; i < j; i, j = i + 1, j - 1 {
        cg.captures[i], cg.captures[j] = cg.captures[j], cg.captures[i]
    }
    return entry, cg.captures[:], true, ""
}
