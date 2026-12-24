package lsh_gen

import "core:strings"

optimize :: proc(program: ^Program) {
    optimize_noop(program)
    optimize_redundant_offset_backup_restore(program)
    optimize_highlight_kind_values(program)
}

skip_noops :: proc(p: ^Program, target_in: Node_Id) -> Node_Id {
    target := target_in
    for {
        if _, is_noop := p.nodes[target].instr.(Op_Noop); !is_noop do break
        next := p.nodes[target].next
        if next == NODE_NONE do break
        target = next
    }
    return target
}

optimize_noop :: proc(p: ^Program) {
    for i in 0 ..< len(p.functions) {
        p.functions[i].body = skip_noops(p, p.functions[i].body)
    }

    for fi in 0 ..< len(p.functions) {
        w := visit_nodes_from(p, p.functions[fi].body)
        defer graph_walker_destroy(&w)
        for {
            current, ok := walker_next(&w, p)
            if !ok do break
            if _, is_noop := p.nodes[current].instr.(Op_Noop); is_noop do continue

            if p.nodes[current].next != NODE_NONE {
                p.nodes[current].next = skip_noops(p, p.nodes[current].next)
            }

            if op_if, is_if := p.nodes[current].instr.(Op_If); is_if {
                op_if.then = skip_noops(p, op_if.then)
                p.nodes[current].instr = op_if
            }
        }
    }
}

optimize_redundant_offset_backup_restore :: proc(p: ^Program) {
    off_reg := get_reg(.Input_Offset)

    for fi in 0 ..< len(p.functions) {
        w := visit_nodes_from(p, p.functions[fi].body)
        defer graph_walker_destroy(&w)
        for {
            current, ok := walker_next(&w, p)
            if !ok do break
            op_mov, is_mov := p.nodes[current].instr.(Op_Mov)
            if !is_mov || op_mov.src != off_reg || reg_is_physical(op_mov.dst) do continue

            next_cond := p.nodes[current].next
            for next_cond != NODE_NONE {
                cond_node := p.nodes[next_cond]
                if _, is_if := cond_node.instr.(Op_If); !is_if do break
                restore_id := cond_node.next
                if restore_id == NODE_NONE do break
                restore := p.nodes[restore_id]
                restore_mov, is_restore := restore.instr.(Op_Mov)
                if !is_restore || restore_mov.dst != off_reg || restore_mov.src != op_mov.dst do break
                next := restore.next
                p.nodes[next_cond].next = next
                next_cond = next
            }
        }
    }

    for fi in 0 ..< len(p.functions) {
        used := make([]bool, p.register_count)
        defer delete(used)

        w := visit_nodes_from(p, p.functions[fi].body)
        for {
            current, ok := walker_next(&w, p)
            if !ok do break
            switch op in p.nodes[current].instr {
            case Op_Mov:
                used[op.src] = true
            case Op_If:
                if cmp, is_cmp := op.condition.(Cond_Cmp); is_cmp {
                    used[cmp.lhs] = true
                    used[cmp.rhs] = true
                }
            case Op_Noop, Op_Mov_Imm, Op_Mov_Kind, Op_Add_Imm, Op_Call, Op_Return, Op_Flush, Op_Await_Input:
            }
        }
        graph_walker_destroy(&w)

        w2 := visit_nodes_from(p, p.functions[fi].body)
        defer graph_walker_destroy(&w2)
        for {
            current, ok := walker_next(&w2, p)
            if !ok do break
            op_mov, is_mov := p.nodes[current].instr.(Op_Mov)
            if !is_mov do continue
            if !reg_is_physical(op_mov.src) || reg_is_physical(op_mov.dst) || used[op_mov.dst] do continue
            p.nodes[current].instr = Op_Noop{}
        }
    }

    optimize_noop(p)
}

split_cmp :: proc(a, b: string) -> int {
    ai, bi := 0, 0
    for {
        a_end := ai
        for a_end < len(a) && a[a_end] != '.' do a_end += 1
        b_end := bi
        for b_end < len(b) && b[b_end] != '.' do b_end += 1
        c := str_cmp(a[ai:a_end], b[bi:b_end])
        if c != 0 do return c
        a_done := a_end >= len(a)
        b_done := b_end >= len(b)
        if a_done && b_done do return 0
        if a_done do return -1
        if b_done do return 1
        ai = a_end + 1
        bi = b_end + 1
    }
}

highlight_kind_less :: proc(a, b: Highlight_Kind_Info) -> bool {
    na := strings.contains_rune(a.identifier, '.')
    nb := strings.contains_rune(b.identifier, '.')
    if na != nb do return !na
    if !na {
        if a.identifier == "other" && b.identifier != "other" do return true
        if b.identifier == "other" && a.identifier != "other" do return false
    }
    return split_cmp(a.identifier, b.identifier) < 0
}

optimize_highlight_kind_values :: proc(p: ^Program) {
    kinds := p.highlight_kinds
    for i := 1; i < len(kinds); i += 1 {
        cur := kinds[i]
        j := i - 1
        for j >= 0 && highlight_kind_less(cur, kinds[j]) {
            kinds[j + 1] = kinds[j]
            j -= 1
        }
        kinds[j + 1] = cur
    }

    mapping := make([]u32, len(kinds))
    defer delete(mapping)
    for i in 0 ..< len(kinds) {
        mapping[kinds[i].value] = u32(i)
        kinds[i].value = u32(i)
    }

    for fi in 0 ..< len(p.functions) {
        w := visit_nodes_from(p, p.functions[fi].body)
        defer graph_walker_destroy(&w)
        for {
            current, ok := walker_next(&w, p)
            if !ok do break
            op_mk, is_mk := p.nodes[current].instr.(Op_Mov_Kind)
            if !is_mk do continue
            op_mk.kind = mapping[op_mk.kind]
            p.nodes[current].instr = op_mk
        }
    }
}
