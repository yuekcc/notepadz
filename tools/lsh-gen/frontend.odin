package lsh_gen

import "core:fmt"
import "core:strings"

Regex_Span :: struct {
    src, dst_good, dst_bad: Node_Id,
    capture_groups: []Capture_Pair,
}

Parser_Context :: struct {
    loop_start: Node_Id,
    loop_exit: Node_Id,
    capture_groups: []Capture_Pair,
}

Parser :: struct {
    program: ^Program,
    path: string,
    src: string,
    pos: int,
    token_start: int,
    await_or_call_count: int,
    contexts: [dynamic]Parser_Context,
    variables: map[string]Reg_Id,
    err: Compile_Error,
}

p_fail :: proc(p: ^Parser, format: string, args: ..any) -> bool {
    line, col := p_position(p)
    p.err = Compile_Error{
        path = p.path,
        line = line,
        column = col,
        message = fmt.aprintf(format, ..args),
    }
    return false
}

p_run :: proc(p: ^Parser) -> bool {
    for !p_is_at_eof(p) {
        f, ok := p_parse_function(p)
        if !ok do return false
        append(&p.program.functions, f)
    }
    return true
}

p_parse_attributes :: proc(p: ^Parser) -> (Function_Attributes, bool) {
    attrs: Function_Attributes
    for {
        c, has := p_peek(p)
        if !has || c != '#' do break
        p.pos += 1
        if !p_expect(p, '[') do return attrs, false
        key, ok := p_read_identifier(p)
        if !ok do return attrs, false
        if !p_expect(p, '=') do return attrs, false
        value, ok2 := p_read_string(p)
        if !ok2 do return attrs, false
        if !p_expect(p, ']') do return attrs, false
        switch key {
        case "display_name":
            attrs.display_name = value
        case "path":
            append(&attrs.paths, value)
        case:
            p_fail(p, "unknown attribute '%s'", key)
            return attrs, false
        }
    }
    return attrs, true
}

p_parse_function :: proc(p: ^Parser) -> (Function, bool) {
    p.variables = make(map[string]Reg_Id)
    p.variables["off"] = get_reg(.Input_Offset)

    attrs, ok := p_parse_attributes(p)
    if !ok do return Function{}, false

    public := false
    if p_is_keyword(p, "pub") {
        p.pos += 3
        public = true
    }

    if !p_expect_keyword(p, "fn") do return Function{}, false
    name, ok2 := p_read_identifier(p)
    if !ok2 do return Function{}, false
    if !p_expect(p, '(') do return Function{}, false
    if !p_expect(p, ')') do return Function{}, false

    span, ok3 := p_parse_block(p)
    if !ok3 do return Function{}, false

    if node_wants_next(p.program, span.last) {
        end := alloc_iri(p.program, Op_Return{})
        p.program.nodes[span.last].next = end
    }

    return Function{name = name, attributes = attrs, body = span.first, public = public}, true
}

node_wants_next :: proc(p: ^Program, id: Node_Id) -> bool {
    node := p.nodes[id]
    if node.next != NODE_NONE do return false
    switch op in node.instr {
    case Op_Mov:
        if op.dst == get_reg(.Program_Counter) do return false
    case Op_Mov_Imm:
        if op.dst == get_reg(.Program_Counter) do return false
    case Op_Return:
        return false
    case Op_Noop, Op_Mov_Kind, Op_Add_Imm, Op_If, Op_Call, Op_Flush, Op_Await_Input:
    }
    return true
}

p_parse_block :: proc(p: ^Parser) -> (Fragment, bool) {
    if !p_expect(p, '{') do return Fragment{}, false

    result: Fragment
    has_result := false

    for {
        c, has := p_peek(p)
        if !has || c == '}' do break
        s, ok := p_parse_statement(p)
        if !ok do return Fragment{}, false
        if has_result {
            p.program.nodes[result.last].next = s.first
            result.last = s.last
        } else {
            result = s
            has_result = true
        }
    }

    if !p_expect(p, '}') do return Fragment{}, false
    if has_result do return result, true
    node := alloc_noop(p.program)
    return Fragment{first = node, last = node}, true
}

p_parse_statement :: proc(p: ^Parser) -> (Fragment, bool) {
    if p_is_keyword(p, "var") do return p_parse_var_declaration(p)
    if p_is_keyword(p, "loop") do return p_parse_loop(p)
    if p_is_keyword(p, "until") do return p_parse_until(p)
    if p_is_keyword(p, "break") do return p_parse_break(p)
    if p_is_keyword(p, "continue") do return p_parse_continue(p)
    if p_is_keyword(p, "return") do return p_parse_return(p)
    if p_is_keyword(p, "if") do return p_parse_if(p)
    if p_is_keyword(p, "await") do return p_parse_await(p)
    if p_is_keyword(p, "yield") do return p_parse_yield(p)
    c, has := p_peek(p)
    if has && is_ident_start(c) do return p_parse_identifier_stmt(p)
    p_mark(p)
    p_fail(p, "unexpected token")
    return Fragment{}, false
}

p_parse_loop :: proc(p: ^Parser) -> (Fragment, bool) {
    if !p_expect_keyword(p, "loop") do return Fragment{}, false
    loop_start := alloc_noop(p.program)
    loop_exit := alloc_noop(p.program)
    return p_parse_until_impl(p, loop_start, loop_start, loop_exit)
}

p_parse_until :: proc(p: ^Parser) -> (Fragment, bool) {
    if !p_expect_keyword(p, "until") do return Fragment{}, false
    re, ok := p_parse_if_regex(p)
    if !ok do return Fragment{}, false
    loop_exit := alloc_noop(p.program)
    p.program.nodes[re.dst_good].next = loop_exit
    return p_parse_until_impl(p, re.src, re.dst_bad, loop_exit)
}

p_parse_until_impl :: proc(p: ^Parser, loop_start, loop_good, loop_exit: Node_Id) -> (Fragment, bool) {
    saved_line := alloc_vreg(p.program)
    saved_offset := alloc_vreg(p.program)
    first := alloc_iri(p.program, Op_Mov{dst = saved_line, src = get_reg(.Input_Line)})
    save_offset := alloc_ir(p.program, Node{
        next = loop_start,
        instr = Op_Mov{dst = saved_offset, src = get_reg(.Input_Offset)},
    })

    append(&p.contexts, Parser_Context{
        loop_start = loop_start,
        loop_exit = loop_exit,
    })
    await_count := p.await_or_call_count
    block, ok := p_parse_block(p)
    pop(&p.contexts)
    if !ok do return Fragment{}, false

    advance := alloc_ir(p.program, Node{
        next = first,
        instr = Op_Add_Imm{dst = get_reg(.Input_Offset), imm = 1},
    })
    if p.await_or_call_count != await_count {
        advance = alloc_ir(p.program, Node{
            next = first,
            instr = Op_If{
                condition = Cond_Cmp{lhs = get_reg(.Input_Line), rhs = saved_line, op = .Eq},
                then = advance,
            },
        })
    }
    advance_check := alloc_ir(p.program, Node{
        next = first,
        instr = Op_If{
            condition = Cond_Cmp{lhs = get_reg(.Input_Offset), rhs = saved_offset, op = .Eq},
            then = advance,
        },
    })

    p.program.nodes[first].next = save_offset
    p.program.nodes[loop_good].next = block.first

    interesting := collect_interesting_charset(p.program, loop_start)
    fast_skip: Node_Id
    if charset_covers_all(&interesting) {
        fast_skip = advance_check
    } else {
        skip_charset := interesting
        charset_invert(&skip_charset)
        csid := intern_charset(p.program, &skip_charset)
        fast_skip = alloc_ir(p.program, Node{
            next = advance_check,
            instr = Op_If{
                condition = Cond_Charset{cs = csid, min = 1, max = max(u32)},
                then = advance_check,
            },
        })
    }

    if node_wants_next(p.program, block.last) {
        p.program.nodes[block.last].next = fast_skip
    }

    return Fragment{first = first, last = loop_exit}, true
}

p_parse_break :: proc(p: ^Parser) -> (Fragment, bool) {
    if !p_expect_keyword(p, "break") do return Fragment{}, false
    if !p_expect(p, ';') do return Fragment{}, false
    exit := NODE_NONE
    if len(p.contexts) > 0 do exit = p.contexts[len(p.contexts) - 1].loop_exit
    if exit == NODE_NONE {
        p_fail(p, "loop control statement outside of a loop")
        return Fragment{}, false
    }
    ir := alloc_noop(p.program)
    p.program.nodes[ir].next = exit
    return Fragment{first = ir, last = ir}, true
}

p_parse_continue :: proc(p: ^Parser) -> (Fragment, bool) {
    if !p_expect_keyword(p, "continue") do return Fragment{}, false
    if !p_expect(p, ';') do return Fragment{}, false
    start := NODE_NONE
    if len(p.contexts) > 0 do start = p.contexts[len(p.contexts) - 1].loop_start
    if start == NODE_NONE {
        p_fail(p, "loop control statement outside of a loop")
        return Fragment{}, false
    }
    ir := alloc_noop(p.program)
    p.program.nodes[ir].next = start
    return Fragment{first = ir, last = ir}, true
}

p_parse_return :: proc(p: ^Parser) -> (Fragment, bool) {
    if !p_expect_keyword(p, "return") do return Fragment{}, false
    if !p_expect(p, ';') do return Fragment{}, false
    ir := alloc_iri(p.program, Op_Return{})
    return Fragment{first = ir, last = ir}, true
}

p_parse_if :: proc(p: ^Parser) -> (Fragment, bool) {
    if !p_expect_keyword(p, "if") do return Fragment{}, false
    c, has := p_peek(p)
    if has && c == '/' do return p_parse_if_regex_chain(p)
    return p_parse_if_comparison(p)
}

p_parse_if_regex_chain :: proc(p: ^Parser) -> (Fragment, bool) {
    prev := NODE_NONE
    save_reg := alloc_vreg(p.program)
    first := alloc_iri(p.program, Op_Mov{dst = save_reg, src = get_reg(.Input_Offset)})
    last := alloc_noop(p.program)

    for {
        re, ok := p_parse_if_regex(p)
        if !ok do return Fragment{}, false

        loop_start, loop_exit := NODE_NONE, NODE_NONE
        if len(p.contexts) > 0 {
            ctx := p.contexts[len(p.contexts) - 1]
            loop_start = ctx.loop_start
            loop_exit = ctx.loop_exit
        }
        append(&p.contexts, Parser_Context{
            loop_start = loop_start,
            loop_exit = loop_exit,
            capture_groups = re.capture_groups,
        })
        bl, ok2 := p_parse_block(p)
        pop(&p.contexts)
        if !ok2 do return Fragment{}, false

        anchor := prev == NODE_NONE ? first : prev
        p.program.nodes[anchor].next = re.src
        p.program.nodes[re.dst_good].next = bl.first
        if node_wants_next(p.program, bl.last) {
            p.program.nodes[bl.last].next = last
        }

        dst_bad := alloc_iri(p.program, Op_Mov{dst = get_reg(.Input_Offset), src = save_reg})
        p.program.nodes[re.dst_bad].next = dst_bad

        if !p_is_keyword(p, "else") {
            p.program.nodes[dst_bad].next = last
            break
        }

        p.pos += 4

        if !p_is_keyword(p, "if") {
            bl2, ok3 := p_parse_block(p)
            if !ok3 do return Fragment{}, false
            p.program.nodes[dst_bad].next = bl2.first
            if node_wants_next(p.program, bl2.last) {
                p.program.nodes[bl2.last].next = last
            }
            break
        }

        if !p_expect_keyword(p, "if") do return Fragment{}, false
        prev = dst_bad
    }

    return Fragment{first = first, last = last}, true
}

p_parse_if_comparison :: proc(p: ^Parser) -> (Fragment, bool) {
    lhs_name, ok := p_read_identifier(p)
    if !ok do return Fragment{}, false
    lhs_vreg, ok2 := p_get_variable(p, lhs_name)
    if !ok2 do return Fragment{}, false

    p_mark(p)
    op: Comparison_Op
    if p_is_str(p, "==") {
        p.pos += 2
        op = .Eq
    } else if p_is_str(p, "!=") {
        p.pos += 2
        op = .Ne
    } else if p_is_str(p, "<=") {
        p.pos += 2
        op = .Le
    } else if p_is_str(p, ">=") {
        p.pos += 2
        op = .Ge
    } else if p_is_str(p, "<") {
        p.pos += 1
        op = .Lt
    } else if p_is_str(p, ">") {
        p.pos += 1
        op = .Gt
    } else {
        p_fail(p, "expected comparison operator (==, !=, <, >, <=, >=)")
        return Fragment{}, false
    }

    rhs_name, ok3 := p_read_identifier(p)
    if !ok3 do return Fragment{}, false
    rhs_vreg, ok4 := p_get_variable(p, rhs_name)
    if !ok4 do return Fragment{}, false

    dst_good := alloc_noop(p.program)
    dst_bad := alloc_noop(p.program)
    cmp := alloc_ir(p.program, Node{
        next = dst_bad,
        instr = Op_If{
            condition = Cond_Cmp{lhs = lhs_vreg, rhs = rhs_vreg, op = op},
            then = dst_good,
        },
    })

    bl, ok5 := p_parse_block(p)
    if !ok5 do return Fragment{}, false
    p.program.nodes[dst_good].next = bl.first

    end := alloc_noop(p.program)
    next := end
    if p_is_keyword(p, "else") {
        p.pos += 4
        else_bl: Fragment
        if p_is_keyword(p, "if") {
            f, ok6 := p_parse_if(p)
            if !ok6 do return Fragment{}, false
            else_bl = f
        } else {
            f, ok6 := p_parse_block(p)
            if !ok6 do return Fragment{}, false
            else_bl = f
        }
        if node_wants_next(p.program, else_bl.last) {
            p.program.nodes[else_bl.last].next = end
        }
        next = else_bl.first
    }

    p.program.nodes[dst_bad].next = next
    if node_wants_next(p.program, bl.last) {
        p.program.nodes[bl.last].next = end
    }

    return Fragment{first = cmp, last = end}, true
}

p_parse_if_regex :: proc(p: ^Parser) -> (Regex_Span, bool) {
    pattern, ok := p_read_regex(p)
    if !ok do return Regex_Span{}, false
    dst_good := alloc_noop(p.program)
    dst_bad := alloc_noop(p.program)
    src, captures, ok2, err := regex_parse(p.program, pattern, dst_good, dst_bad)
    if !ok2 {
        p_fail(p, "%s", err)
        return Regex_Span{}, false
    }
    return Regex_Span{
        src = src,
        dst_good = dst_good,
        dst_bad = dst_bad,
        capture_groups = captures,
    }, true
}

p_parse_await :: proc(p: ^Parser) -> (Fragment, bool) {
    if !p_expect_keyword(p, "await") do return Fragment{}, false
    ident, ok := p_read_identifier(p)
    if !ok do return Fragment{}, false
    if ident != "input" {
        p_fail(p, "expected 'input' after await")
        return Fragment{}, false
    }
    if !p_expect(p, ';') do return Fragment{}, false
    p.await_or_call_count += 1
    ir := alloc_iri(p.program, Op_Await_Input{})
    return Fragment{first = ir, last = ir}, true
}

chain_append :: proc(p: ^Program, first: ^Node_Id, last: ^Node_Id, instr: Op) {
    node := alloc_iri(p, instr)
    if first^ == NODE_NONE {
        first^ = node
    } else {
        p.nodes[last^].next = node
    }
    last^ = node
}

p_parse_yield :: proc(p: ^Parser) -> (Fragment, bool) {
    if !p_expect_keyword(p, "yield") do return Fragment{}, false

    c, has := p_peek(p)
    if has && c == '$' {
        p.pos += 1
        capture_index, ok := p_read_integer(p)
        if !ok do return Fragment{}, false
        if capture_index == 0 {
            p_fail(p, "invalid capture group index")
            return Fragment{}, false
        }
        idx := int(capture_index) - 1

        kw, ok2 := p_read_identifier(p)
        if !ok2 do return Fragment{}, false
        if kw != "as" {
            p_fail(p, "expected 'as' after capture group reference")
            return Fragment{}, false
        }

        color, ok3 := p_read_identifier(p)
        if !ok3 do return Fragment{}, false
        kind := intern_highlight_kind(p.program, color)
        if !p_expect(p, ';') do return Fragment{}, false

        start_reg, end_reg: Reg_Id
        if len(p.contexts) == 0 {
            p_fail(p, "no regex context available for capture group reference")
            return Fragment{}, false
        }
        ctx := p.contexts[len(p.contexts) - 1]
        if idx >= len(ctx.capture_groups) {
            p_fail(p, "capture group $%d not found in current context", idx + 1)
            return Fragment{}, false
        }
        start_reg = ctx.capture_groups[idx].start
        end_reg = ctx.capture_groups[idx].end

        hs_preg := get_reg(.Highlight_Start)
        off_preg := get_reg(.Input_Offset)
        off_vreg := alloc_vreg(p.program)
        kind_vreg := alloc_vreg(p.program)

        first := Node_Id(NODE_NONE)
        last := Node_Id(NODE_NONE)
        chain_append(p.program, &first, &last, Op_Mov{dst = off_vreg, src = off_preg})
        chain_append(p.program, &first, &last, Op_Mov{dst = hs_preg, src = start_reg})
        chain_append(p.program, &first, &last, Op_Mov{dst = off_preg, src = end_reg})
        chain_append(p.program, &first, &last, Op_Mov_Kind{dst = kind_vreg, kind = kind})
        chain_append(p.program, &first, &last, Op_Flush{kind = kind_vreg})
        chain_append(p.program, &first, &last, Op_Mov{dst = off_preg, src = off_vreg})
        return Fragment{first = first, last = last}, true
    }

    color, ok := p_read_identifier(p)
    if !ok do return Fragment{}, false
    kind := intern_highlight_kind(p.program, color)
    if !p_expect(p, ';') do return Fragment{}, false

    vreg := alloc_vreg(p.program)
    first := Node_Id(NODE_NONE)
    last := Node_Id(NODE_NONE)
    chain_append(p.program, &first, &last, Op_Mov_Kind{dst = vreg, kind = kind})
    chain_append(p.program, &first, &last, Op_Flush{kind = vreg})
    return Fragment{first = first, last = last}, true
}

p_parse_var_declaration :: proc(p: ^Parser) -> (Fragment, bool) {
    if !p_expect_keyword(p, "var") do return Fragment{}, false
    name, ok := p_read_identifier(p)
    if !ok do return Fragment{}, false
    if !p_expect(p, '=') do return Fragment{}, false
    expr, vreg, ok2 := p_parse_expression(p)
    if !ok2 do return Fragment{}, false
    if !p_expect(p, ';') do return Fragment{}, false

    if _, exists := p.variables[name]; exists {
        p_fail(p, "variable '%s' already declared", name)
        return Fragment{}, false
    }
    p.variables[name] = vreg
    return expr, true
}

p_parse_identifier_stmt :: proc(p: ^Parser) -> (Fragment, bool) {
    name, ok := p_read_identifier(p)
    if !ok do return Fragment{}, false

    c, has := p_peek(p)
    if has && c == '(' {
        p.pos += 1
        if !p_expect(p, ')') do return Fragment{}, false
        if !p_expect(p, ';') do return Fragment{}, false
        p.await_or_call_count += 1
        sid := intern_string(p.program, name)
        ir := alloc_iri(p.program, Op_Call{name = sid})
        return Fragment{first = ir, last = ir}, true
    }
    if has && c == '=' && !p_is_str(p, "==") {
        p.pos += 1
        expr, vreg, ok2 := p_parse_expression(p)
        if !ok2 do return Fragment{}, false
        if !p_expect(p, ';') do return Fragment{}, false
        p.variables[name] = vreg
        return expr, true
    }
    if has && c == '+' && p_is_str(p, "+=") {
        lhs_vreg, ok2 := p_get_variable(p, name)
        if !ok2 do return Fragment{}, false
        p.pos += 2
        val, ok3 := p_read_integer(p)
        if !ok3 do return Fragment{}, false
        if !p_expect(p, ';') do return Fragment{}, false
        ir := alloc_iri(p.program, Op_Add_Imm{dst = lhs_vreg, imm = val})
        p.variables[name] = lhs_vreg
        return Fragment{first = ir, last = ir}, true
    }

    p_mark(p)
    p_fail(p, "expected '(', '=' or '+=' after identifier")
    return Fragment{}, false
}

p_parse_expression :: proc(p: ^Parser) -> (Fragment, Reg_Id, bool) {
    p_mark(p)
    lhs_span: Fragment
    lhs_vreg: Reg_Id

    c, has := p_peek(p)
    if has && c >= '0' && c <= '9' {
        val, ok := p_read_integer(p)
        if !ok do return Fragment{}, 0, false
        vreg := alloc_vreg(p.program)
        ir := alloc_iri(p.program, Op_Mov_Imm{dst = vreg, imm = val})
        lhs_span = Fragment{first = ir, last = ir}
        lhs_vreg = vreg
    } else if has && is_ident_start(c) {
        name, ok := p_read_identifier(p)
        if !ok do return Fragment{}, 0, false
        vreg, ok2 := p_get_variable(p, name)
        if !ok2 do return Fragment{}, 0, false
        noop := alloc_noop(p.program)
        lhs_span = Fragment{first = noop, last = noop}
        lhs_vreg = vreg
    } else {
        p_fail(p, "expected integer or identifier in expression")
        return Fragment{}, 0, false
    }

    c2, has2 := p_peek(p)
    if has2 && c2 == '+' && !p_is_str(p, "+=") {
        p.pos += 1
        val, ok := p_read_integer(p)
        if !ok do return Fragment{}, 0, false
        add_ir := alloc_iri(p.program, Op_Add_Imm{dst = lhs_vreg, imm = val})
        p.program.nodes[lhs_span.last].next = add_ir
        return Fragment{first = lhs_span.first, last = add_ir}, lhs_vreg, true
    }
    if reg_is_physical(lhs_vreg) {
        dst := alloc_vreg(p.program)
        node := alloc_iri(p.program, Op_Mov{dst = dst, src = lhs_vreg})
        return Fragment{first = node, last = node}, dst, true
    }
    return lhs_span, lhs_vreg, true
}

p_get_variable :: proc(p: ^Parser, name: string) -> (Reg_Id, bool) {
    if v, ok := p.variables[name]; ok do return v, true
    p_fail(p, "undefined variable '%s'", name)
    return 0, false
}

is_ident_start :: proc(c: u8) -> bool {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_'
}

is_ident_char :: proc(c: u8) -> bool {
    return is_ident_start(c) || (c >= '0' && c <= '9') || c == '.'
}

p_rest :: proc(p: ^Parser) -> string {
    return p.src[p.pos:]
}

p_skip_whitespace_comments :: proc(p: ^Parser) {
    for {
        for p.pos < len(p.src) {
            c := p.src[p.pos]
            if c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\x0c' {
                p.pos += 1
            } else {
                break
            }
        }
        if strings.has_prefix(p.src[p.pos:], "//") {
            p.pos += 2
            for p.pos < len(p.src) && p.src[p.pos] != '\n' do p.pos += 1
        } else {
            break
        }
    }
}

p_peek :: proc(p: ^Parser) -> (u8, bool) {
    p_skip_whitespace_comments(p)
    if p.pos >= len(p.src) do return 0, false
    return p.src[p.pos], true
}

p_is_str :: proc(p: ^Parser, s: string) -> bool {
    return strings.has_prefix(p.src[p.pos:], s)
}

p_is_at_eof :: proc(p: ^Parser) -> bool {
    p_skip_whitespace_comments(p)
    return p.pos >= len(p.src)
}

p_mark :: proc(p: ^Parser) {
    p_skip_whitespace_comments(p)
    p.token_start = p.pos
}

p_position :: proc(p: ^Parser) -> (int, int) {
    before := p.src[:p.token_start]
    line := 1
    last_nl := -1
    for i in 0 ..< len(before) {
        if before[i] == '\n' {
            line += 1
            last_nl = i
        }
    }
    column := last_nl < 0 ? p.token_start + 1 : p.token_start - last_nl
    return line, column
}

p_expect :: proc(p: ^Parser, ch: u8) -> bool {
    p_mark(p)
    if p.pos < len(p.src) && p.src[p.pos] == ch {
        p.pos += 1
        return true
    }
    p_fail(p, "expected '%c'", ch)
    return false
}

p_expect_keyword :: proc(p: ^Parser, kw: string) -> bool {
    p_mark(p)
    if strings.has_prefix(p.src[p.pos:], kw) {
        after := p.pos + len(kw)
        if after >= len(p.src) || !is_ident_char(p.src[after]) {
            p.pos = after
            return true
        }
    }
    p_fail(p, "expected '%s'", kw)
    return false
}

p_is_keyword :: proc(p: ^Parser, kw: string) -> bool {
    p_skip_whitespace_comments(p)
    if !strings.has_prefix(p.src[p.pos:], kw) do return false
    after := p.pos + len(kw)
    return after >= len(p.src) || !is_ident_char(p.src[after])
}

p_read_identifier :: proc(p: ^Parser) -> (string, bool) {
    p_mark(p)
    start := p.pos
    if p.pos >= len(p.src) || !is_ident_start(p.src[p.pos]) {
        p_fail(p, "expected identifier")
        return "", false
    }
    p.pos += 1
    for p.pos < len(p.src) && is_ident_char(p.src[p.pos]) do p.pos += 1
    return p.src[start:p.pos], true
}

p_read_integer :: proc(p: ^Parser) -> (u32, bool) {
    p_mark(p)
    start := p.pos
    for p.pos < len(p.src) && p.src[p.pos] >= '0' && p.src[p.pos] <= '9' do p.pos += 1
    if start == p.pos {
        p_fail(p, "expected integer")
        return 0, false
    }
    v: u64
    for i in start ..< p.pos {
        v = v * 10 + u64(p.src[i] - '0')
        if v > u64(max(u32)) {
            p_fail(p, "invalid integer")
            return 0, false
        }
    }
    return u32(v), true
}

p_read_string :: proc(p: ^Parser) -> (string, bool) {
    p_mark(p)
    if !p_expect(p, '"') do return "", false
    start := p.pos
    end := p_find_closing_delimiter(p, '"')
    p.pos = end
    if !p_expect(p, '"') do return "", false
    return p.src[start:end], true
}

p_read_regex :: proc(p: ^Parser) -> (string, bool) {
    p_mark(p)
    if !p_expect(p, '/') do return "", false
    start := p.pos
    end := p_find_closing_delimiter(p, '/')
    p.pos = end
    if !p_expect(p, '/') do return "", false
    return p.src[start:end], true
}

p_find_closing_delimiter :: proc(p: ^Parser, delim: u8) -> int {
    i := p.pos
    for i < len(p.src) {
        if p.src[i] == '\\' {
            i += 2
        } else if p.src[i] == delim {
            return i
        } else {
            i += 1
        }
    }
    return len(p.src)
}
