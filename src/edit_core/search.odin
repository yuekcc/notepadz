package edit_core

import "core:mem"

Search_Options :: struct {
    match_case: bool,
    whole_word: bool,
    use_regex: bool,
}

Regex_Op :: enum u8 {
    Char,
    Any,
    Class,
    Split,
    Jmp,
    Save,
    Bol,
    Eol,
    WordB,
    Match,
}

Regex_Range :: struct {
    lo, hi: rune,
}

Regex_Class :: struct {
    negate: bool,
    ranges: []Regex_Range,
}

@(private)
REGEX_RANGES_DIGIT := [?]Regex_Range{{'0', '9'}}
@(private)
REGEX_RANGES_WORD := [?]Regex_Range{{'a', 'z'}, {'A', 'Z'}, {'0', '9'}, {'_', '_'}}
@(private)
REGEX_RANGES_SPACE := [?]Regex_Range{{' ', ' '}, {'\t', '\r'}}

Regex_Inst :: struct {
    op: Regex_Op,
    ch: rune,
    x, y: int,
    class_idx: int,
}

Regex_Prog :: struct {
    insts: [dynamic]Regex_Inst,
    classes: [dynamic]Regex_Class,
    group_count: int,
}

Node_Kind :: enum u8 {
    Empty,
    Literal,
    Dot,
    Class,
    Bol,
    Eol,
    WordB,
    Group,
    NonGroup,
    Concat,
    Alt,
    Repeat,
}

Regex_Node :: struct {
    kind: Node_Kind,
    ch: rune,
    cls: Regex_Class,
    group: int,
    children: [dynamic]^Regex_Node,
    min, max: int,
    greedy: bool,
}

Regex_Parser :: struct {
    runes: []rune,
    pos: int,
    group_count: int,
    ok: bool,
}

Compiled_Regex :: struct {
    prog: Regex_Prog,
    group_count: int,
    literal: bool,
    literal_text: []u8, // owned bytes for literal fast path
    match_case: bool,
    whole_word: bool,
}

regex_parser_peek :: proc(p: ^Regex_Parser) -> (rune, bool) {
    if p.pos < len(p.runes) do return p.runes[p.pos], true
    return 0, false
}

regex_parser_next :: proc(p: ^Regex_Parser) -> (rune, bool) {
    if p.pos < len(p.runes) {
        r := p.runes[p.pos]
        p.pos += 1
        return r, true
    }
    return 0, false
}

regex_new_node :: proc(kind: Node_Kind) -> ^Regex_Node {
    n := new(Regex_Node)
    n.kind = kind
    n.max = 1
    n.greedy = true
    return n
}

regex_free_node :: proc(n: ^Regex_Node) {
    if n == nil do return
    for c in n.children do regex_free_node(c)
    delete(n.children)
    if n.kind == .Class && n.cls.ranges != nil {
        delete(n.cls.ranges)
    }
    free(n)
}

regex_parse_escape :: proc(p: ^Regex_Parser) -> rune {
    r, ok := regex_parser_next(p)
    if !ok {
        p.ok = false
        return 0
    }
    switch r {
    case 'n': return '\n'
    case 'r': return '\r'
    case 't': return '\t'
    case 'v': return '\v'
    case 'f': return '\f'
    }
    return r
}

regex_parse_class :: proc(p: ^Regex_Parser) -> Regex_Class {
    cls := Regex_Class{}
    ranges := make([dynamic]Regex_Range)
    if r, ok := regex_parser_peek(p); ok && r == '^' {
        p.pos += 1
        cls.negate = true
    }
    first := true
    for {
        r, ok := regex_parser_peek(p)
        if !ok {
            p.ok = false
            break
        }
        if r == ']' && !first {
            p.pos += 1
            break
        }
        first = false
        p.pos += 1
        if r == '\\' {
            esc, ok2 := regex_parser_next(p)
            if !ok2 {
                p.ok = false
                break
            }
            switch esc {
            case 'd':
                append(&ranges, ..REGEX_RANGES_DIGIT[:])
                continue
            case 'w':
                append(&ranges, ..REGEX_RANGES_WORD[:])
                continue
            case 's':
                append(&ranges, ..REGEX_RANGES_SPACE[:])
                continue
            case 'n': r = '\n'
            case 'r': r = '\r'
            case 't': r = '\t'
            }
        }
        lo := r
        hi := r
        if p.pos + 1 < len(p.runes) && p.runes[p.pos] == '-' && p.runes[p.pos + 1] != ']' {
            p.pos += 1
            p.pos += 1
            r2 := p.runes[p.pos - 1]
            if r2 == '\\' {
                r2 = regex_parse_escape(p)
            }
            hi = r2
        }
        append(&ranges, Regex_Range{lo, hi})
    }
    cls.ranges = ranges[:]
    return cls
}

regex_parse_atom :: proc(p: ^Regex_Parser) -> ^Regex_Node {
    r, ok := regex_parser_peek(p)
    if !ok do return regex_new_node(.Empty)
    switch r {
    case '(':
        p.pos += 1
        non_capture := false
        if p.pos + 1 < len(p.runes) && p.runes[p.pos] == '?' && p.runes[p.pos + 1] == ':' {
            non_capture = true
            p.pos += 2
        }
        child := regex_parse_alt(p)
        if !p.ok do return child
        r2, ok2 := regex_parser_next(p)
        if !ok2 || r2 != ')' {
            p.ok = false
            return child
        }
        if non_capture {
            n := regex_new_node(.NonGroup)
            append(&n.children, child)
            return n
        }
        p.group_count += 1
        n := regex_new_node(.Group)
        n.group = p.group_count
        append(&n.children, child)
        return n
    case '[':
        p.pos += 1
        cls := regex_parse_class(p)
        n := regex_new_node(.Class)
        n.cls = cls
        return n
    case '.':
        p.pos += 1
        return regex_new_node(.Dot)
    case '^':
        p.pos += 1
        return regex_new_node(.Bol)
    case '$':
        p.pos += 1
        return regex_new_node(.Eol)
    case '\\':
        p.pos += 1
        esc, ok2 := regex_parser_next(p)
        if !ok2 {
            p.ok = false
            return regex_new_node(.Empty)
        }
        if esc == 'b' {
            return regex_new_node(.WordB)
        }
        if esc == 'd' || esc == 'w' || esc == 's' {
            n := regex_new_node(.Class)
            ranges := make([dynamic]Regex_Range)
            switch esc {
            case 'd': append(&ranges, ..REGEX_RANGES_DIGIT[:])
            case 'w': append(&ranges, ..REGEX_RANGES_WORD[:])
            case 's': append(&ranges, ..REGEX_RANGES_SPACE[:])
            }
            n.cls.ranges = ranges[:]
            return n
        }
        n := regex_new_node(.Literal)
        switch esc {
        case 'n': n.ch = '\n'
        case 'r': n.ch = '\r'
        case 't': n.ch = '\t'
        case 'v': n.ch = '\v'
        case 'f': n.ch = '\f'
        case: n.ch = esc
        }
        return n
    case '*', '+', '?':
        p.ok = false
        p.pos += 1
        return regex_new_node(.Empty)
    }
    p.pos += 1
    n := regex_new_node(.Literal)
    n.ch = r
    return n
}

regex_parse_repeat :: proc(p: ^Regex_Parser) -> ^Regex_Node {
    atom := regex_parse_atom(p)
    for p.ok {
        r, ok := regex_parser_peek(p)
        if !ok do break
        min := 1
        max := 1
        matched := true
        switch r {
        case '*':
            p.pos += 1
            min = 0
            max = -1
        case '+':
            p.pos += 1
            min = 1
            max = -1
        case '?':
            p.pos += 1
            min = 0
            max = 1
        case '{':
            save := p.pos
            p.pos += 1
            v1 := 0
            digits := 0
            for p.pos < len(p.runes) && p.runes[p.pos] >= '0' && p.runes[p.pos] <= '9' {
                v1 = v1 * 10 + int(p.runes[p.pos] - '0')
                p.pos += 1
                digits += 1
            }
            if digits == 0 {
                p.pos = save
                matched = false
            } else if p.pos < len(p.runes) && p.runes[p.pos] == '}' {
                p.pos += 1
                min = v1
                max = v1
            } else if p.pos < len(p.runes) && p.runes[p.pos] == ',' {
                p.pos += 1
                if p.pos < len(p.runes) && p.runes[p.pos] == '}' {
                    p.pos += 1
                    min = v1
                    max = -1
                } else {
                    v2 := 0
                    d2 := 0
                    for p.pos < len(p.runes) && p.runes[p.pos] >= '0' && p.runes[p.pos] <= '9' {
                        v2 = v2 * 10 + int(p.runes[p.pos] - '0')
                        p.pos += 1
                        d2 += 1
                    }
                    if d2 == 0 || p.pos >= len(p.runes) || p.runes[p.pos] != '}' {
                        p.ok = false
                        break
                    }
                    p.pos += 1
                    min = v1
                    max = v2
                }
            } else {
                p.ok = false
                break
            }
        case:
            matched = false
        }
        if !matched do break
        lazy := false
        if p.pos < len(p.runes) && p.runes[p.pos] == '?' {
            lazy = true
            p.pos += 1
        }
        n := regex_new_node(.Repeat)
        n.min = min
        n.max = max
        n.greedy = !lazy
        append(&n.children, atom)
        atom = n
    }
    return atom
}

regex_parse_concat :: proc(p: ^Regex_Parser) -> ^Regex_Node {
    n := regex_new_node(.Concat)
    for p.ok {
        r, ok := regex_parser_peek(p)
        if !ok do break
        if r == ')' || r == '|' do break
        append(&n.children, regex_parse_repeat(p))
    }
    if len(n.children) == 1 {
        c := n.children[0]
        delete(n.children)
        free(n)
        return c
    }
    return n
}

regex_parse_alt :: proc(p: ^Regex_Parser) -> ^Regex_Node {
    first := regex_parse_concat(p)
    if !p.ok do return first
    if r, ok := regex_parser_peek(p); !ok || r != '|' {
        return first
    }
    alt := regex_new_node(.Alt)
    append(&alt.children, first)
    for p.ok {
        r, ok := regex_parser_peek(p)
        if !ok || r != '|' do break
        p.pos += 1
        append(&alt.children, regex_parse_concat(p))
    }
    return alt
}

regex_emit_node :: proc(prog: ^Regex_Prog, n: ^Regex_Node) {
    switch n.kind {
    case .Empty:
    case .Literal:
        append(&prog.insts, Regex_Inst{op = .Char, ch = n.ch})
    case .Dot:
        append(&prog.insts, Regex_Inst{op = .Any})
    case .Class:
        ci := len(prog.classes)
        ranges := make([]Regex_Range, len(n.cls.ranges))
        copy(ranges, n.cls.ranges)
        append(&prog.classes, Regex_Class{negate = n.cls.negate, ranges = ranges})
        append(&prog.insts, Regex_Inst{op = .Class, class_idx = ci})
    case .Bol:
        append(&prog.insts, Regex_Inst{op = .Bol})
    case .Eol:
        append(&prog.insts, Regex_Inst{op = .Eol})
    case .WordB:
        append(&prog.insts, Regex_Inst{op = .WordB})
    case .Group:
        append(&prog.insts, Regex_Inst{op = .Save, x = n.group * 2})
        regex_emit_node(prog, n.children[0])
        append(&prog.insts, Regex_Inst{op = .Save, x = n.group * 2 + 1})
    case .NonGroup:
        regex_emit_node(prog, n.children[0])
    case .Concat:
        for c in n.children do regex_emit_node(prog, c)
    case .Alt:
        regex_emit_alt(prog, n.children[:])
    case .Repeat:
        child := n.children[0]
        for i in 0 ..< n.min {
            regex_emit_node(prog, child)
        }
        if n.max == -1 {
            loop_pc := len(prog.insts)
            split_pc := len(prog.insts)
            append(&prog.insts, Regex_Inst{op = .Split, x = split_pc + 1, y = 0})
            regex_emit_node(prog, child)
            append(&prog.insts, Regex_Inst{op = .Jmp, x = loop_pc})
            end_pc := len(prog.insts)
            if n.greedy {
                prog.insts[split_pc].x = split_pc + 1
                prog.insts[split_pc].y = end_pc
            } else {
                prog.insts[split_pc].x = end_pc
                prog.insts[split_pc].y = split_pc + 1
            }
        } else {
            extra := n.max - n.min
            for i in 0 ..< extra {
                split_pc := len(prog.insts)
                append(&prog.insts, Regex_Inst{op = .Split, x = 0, y = 0})
                child_pc := len(prog.insts)
                regex_emit_node(prog, child)
                end_pc := len(prog.insts)
                if n.greedy {
                    prog.insts[split_pc].x = child_pc
                    prog.insts[split_pc].y = end_pc
                } else {
                    prog.insts[split_pc].x = end_pc
                    prog.insts[split_pc].y = child_pc
                }
            }
        }
    }
}

regex_emit_alt :: proc(prog: ^Regex_Prog, children: []^Regex_Node) {
    if len(children) == 1 {
        regex_emit_node(prog, children[0])
        return
    }
    split_pc := len(prog.insts)
    append(&prog.insts, Regex_Inst{op = .Split})
    left_pc := len(prog.insts)
    regex_emit_node(prog, children[0])
    jmp_pc := len(prog.insts)
    append(&prog.insts, Regex_Inst{op = .Jmp})
    right_pc := len(prog.insts)
    regex_emit_alt(prog, children[1:])
    end_pc := len(prog.insts)
    prog.insts[split_pc].x = left_pc
    prog.insts[split_pc].y = right_pc
    prog.insts[jmp_pc].x = end_pc
}

regex_compile_pattern :: proc(pattern: string, options: Search_Options) -> (Compiled_Regex, bool) {
    result := Compiled_Regex{}
    result.match_case = options.match_case
    result.whole_word = options.whole_word
    if !options.use_regex && !options.whole_word {
        result.literal = true
        bytes := make([]u8, len(pattern))
        copy(bytes, transmute([]u8)pattern)
        result.literal_text = bytes
        result.group_count = 0
        return result, true
    }

    // Build the effective regex source.
    src := make([dynamic]u8, context.temp_allocator)
    if options.whole_word {
        append(&src, '\\', 'b')
    }
    if options.use_regex {
        if options.whole_word {
            append(&src, '(', '?', ':')
        }
        for i in 0 ..< len(pattern) do append(&src, pattern[i])
        if options.whole_word {
            append(&src, ')')
        }
    } else {
        // escape regex metacharacters for literal + whole word
        for i in 0 ..< len(pattern) {
            c := pattern[i]
            if c == '*' || c == '?' || c == '+' || c == '[' || c == '(' || c == ')' ||
               c == '{' || c == '}' || c == '^' || c == '$' || c == '|' || c == '\\' || c == '.' {
                append(&src, '\\')
            }
            append(&src, c)
        }
    }
    if options.whole_word {
        append(&src, '\\', 'b')
    }

    // Decode pattern runes.
    runes := make([dynamic]rune, context.temp_allocator)
    it := Utf8_Chars{source = src[:], offset = 0}
    for {
        r, ok := utf8_chars_next(&it)
        if !ok do break
        append(&runes, r)
    }
    parser := Regex_Parser{runes = runes[:], pos = 0, group_count = 0, ok = true}
    root := regex_parse_alt(&parser)
    if parser.pos != len(parser.runes) {
        parser.ok = false
    }
    if !parser.ok {
        regex_free_node(root)
        if result.literal_text != nil do delete(result.literal_text)
        return result, false
    }
    result.prog = Regex_Prog{insts = make([dynamic]Regex_Inst), classes = make([dynamic]Regex_Class), group_count = parser.group_count}
    regex_emit_node(&result.prog, root)
    append(&result.prog.insts, Regex_Inst{op = .Match})
    result.group_count = parser.group_count
    regex_free_node(root)
    return result, true
}

regex_destroy :: proc(r: ^Compiled_Regex) {
    for c in r.prog.classes {
        delete(c.ranges)
    }
    delete(r.prog.insts)
    delete(r.prog.classes)
    if r.literal_text != nil do delete(r.literal_text)
}

regex_rune_eq :: proc(a_in, b_in: rune, ignore_case: bool) -> bool {
    if a_in == b_in do return true
    if !ignore_case do return false
    a := a_in
    b := b_in
    if a >= 'A' && a <= 'Z' do a += 32
    if b >= 'A' && b <= 'Z' do b += 32
    return a == b
}

regex_class_match :: proc(cls: Regex_Class, r: rune, ignore_case: bool) -> bool {
    hit := false
    rr := r
    if ignore_case && rr >= 'A' && rr <= 'Z' do rr += 32
    ru := r
    if ignore_case && ru >= 'a' && ru <= 'z' do ru -= 32
    for rng in cls.ranges {
        if (r >= rng.lo && r <= rng.hi) || (ignore_case && (rr >= rng.lo && rr <= rng.hi || ru >= rng.lo && ru <= rng.hi)) {
            hit = true
            break
        }
    }
    if cls.negate do return !hit
    return hit
}

regex_is_word :: proc(r: rune) -> bool {
    if r == '_' do return true
    if r >= '0' && r <= '9' do return true
    if r >= 'a' && r <= 'z' do return true
    if r >= 'A' && r <= 'Z' do return true
    if r >= 0x80 do return true
    return false
}

regex_run :: proc(prog: ^Regex_Prog, pc, pos: int, runes: []rune, offs: []int, caps: []int, ignore_case: bool, steps: ^int) -> bool {
    steps^ += 1
    if steps^ > 2_000_000 do return false
    inst := prog.insts[pc]
    switch inst.op {
    case .Match:
        caps[1] = offs[pos]
        return true
    case .Char:
        if pos >= len(runes) do return false
        if !regex_rune_eq(runes[pos], inst.ch, ignore_case) do return false
        return regex_run(prog, pc + 1, pos + 1, runes, offs, caps, ignore_case, steps)
    case .Any:
        if pos >= len(runes) do return false
        if runes[pos] == '\n' || runes[pos] == '\r' do return false
        return regex_run(prog, pc + 1, pos + 1, runes, offs, caps, ignore_case, steps)
    case .Class:
        if pos >= len(runes) do return false
        if !regex_class_match(prog.classes[inst.class_idx], runes[pos], ignore_case) do return false
        return regex_run(prog, pc + 1, pos + 1, runes, offs, caps, ignore_case, steps)
    case .Split:
        if regex_run(prog, inst.x, pos, runes, offs, caps, ignore_case, steps) do return true
        return regex_run(prog, inst.y, pos, runes, offs, caps, ignore_case, steps)
    case .Jmp:
        return regex_run(prog, inst.x, pos, runes, offs, caps, ignore_case, steps)
    case .Save:
        old := caps[inst.x]
        caps[inst.x] = offs[pos]
        if regex_run(prog, pc + 1, pos, runes, offs, caps, ignore_case, steps) do return true
        caps[inst.x] = old
        return false
    case .Bol:
        ok := pos == 0 || (pos > 0 && pos < len(runes) && runes[pos - 1] == '\n')
        if !ok do return false
        return regex_run(prog, pc + 1, pos, runes, offs, caps, ignore_case, steps)
    case .Eol:
        ok := pos == len(runes) || (pos < len(runes) && runes[pos] == '\n') || (pos + 1 < len(runes) && runes[pos] == '\r' && runes[pos + 1] == '\n')
        if !ok do return false
        return regex_run(prog, pc + 1, pos, runes, offs, caps, ignore_case, steps)
    case .WordB:
        left := pos > 0 && regex_is_word(runes[pos - 1])
        right := pos < len(runes) && regex_is_word(runes[pos])
        if left == right do return false
        return regex_run(prog, pc + 1, pos, runes, offs, caps, ignore_case, steps)
    }
    return false
}

Regex_Match :: struct {
    start, end: int,
    caps: [dynamic]int,
}

regex_match_destroy :: proc(m: ^Regex_Match) {
    if m.caps != nil do delete(m.caps)
}

regex_search_bytes :: proc(regex: ^Compiled_Regex, text: []u8, start_byte: int) -> (Regex_Match, bool) {
    if regex.literal {
        pat := regex.literal_text
        if len(pat) == 0 do return Regex_Match{}, false
        if start_byte > len(text) do return Regex_Match{}, false
        i := max(start_byte, 0)
        for i + len(pat) <= len(text) {
            ok := true
            for k in 0 ..< len(pat) {
                a := text[i + k]
                b := pat[k]
                if !regex.match_case {
                    if a >= 'A' && a <= 'Z' do a += 32
                    if b >= 'A' && b <= 'Z' do b += 32
                }
                if a != b {
                    ok = false
                    break
                }
            }
            if ok {
                caps := make([dynamic]int, context.allocator)
                append(&caps, i, i + len(pat))
                return Regex_Match{start = i, end = i + len(pat), caps = caps}, true
            }
            i += 1
        }
        return Regex_Match{}, false
    }

    runes := make([dynamic]rune, context.temp_allocator)
    offs := make([dynamic]int, context.temp_allocator)
    it := Utf8_Chars{source = text, offset = 0}
    for {
        off := it.offset
        r, ok := utf8_chars_next(&it)
        if !ok do break
        append(&runes, r)
        append(&offs, off)
    }
    append(&offs, len(text))

    start_idx := 0
    for start_idx < len(runes) && offs[start_idx] < start_byte do start_idx += 1
    nslots := (regex.group_count + 1) * 2
    for i := start_idx; i <= len(runes); i += 1 {
        caps := make([dynamic]int, context.allocator)
        resize(&caps, nslots)
        for k in 0 ..< nslots do caps[k] = -1
        caps[0] = offs[i]
        steps := 0
        if regex_run(&regex.prog, 0, i, runes[:], offs[:], caps[:], !regex.match_case, &steps) {
            return Regex_Match{start = offs[i], end = caps[1], caps = caps}, true
        }
        delete(caps)
    }
    return Regex_Match{}, false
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
