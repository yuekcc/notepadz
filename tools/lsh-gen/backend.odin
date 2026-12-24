package lsh_gen

import "core:fmt"

MAX_ENCODED_SIZE :: 1 + 4 * 4
NODE_UNVISITED :: -1

Asm_Instr :: struct {
    op: u8,
    lo: u8,
    hi: u8,
    a, b, c, d: u32,
}

asm_mov :: proc(dst, src: u8) -> Asm_Instr {
    return Asm_Instr{op = 0, lo = dst, hi = src}
}
asm_add :: proc(dst, src: u8) -> Asm_Instr {
    return Asm_Instr{op = 1, lo = dst, hi = src}
}
asm_sub :: proc(dst, src: u8) -> Asm_Instr {
    return Asm_Instr{op = 2, lo = dst, hi = src}
}
asm_mov_imm :: proc(dst: u8, imm: u32) -> Asm_Instr {
    return Asm_Instr{op = 3, lo = dst, a = imm}
}
asm_add_imm :: proc(dst: u8, imm: u32) -> Asm_Instr {
    return Asm_Instr{op = 4, lo = dst, a = imm}
}
asm_sub_imm :: proc(dst: u8, imm: u32) -> Asm_Instr {
    return Asm_Instr{op = 5, lo = dst, a = imm}
}
asm_call :: proc(tgt: u32) -> Asm_Instr {
    return Asm_Instr{op = 6, a = tgt}
}
asm_return :: proc() -> Asm_Instr {
    return Asm_Instr{op = 7}
}
asm_jump :: proc(op: u8, lhs, rhs: u8, tgt: u32) -> Asm_Instr {
    return Asm_Instr{op = op, lo = lhs, hi = rhs, a = tgt}
}
asm_jump_eol :: proc(tgt: u32) -> Asm_Instr {
    return Asm_Instr{op = 14, a = tgt}
}
asm_jump_charset :: proc(idx, min_v, max_v, tgt: u32) -> Asm_Instr {
    return Asm_Instr{op = 15, a = idx, b = min_v, c = max_v, d = tgt}
}
asm_jump_prefix :: proc(op: u8, idx, tgt: u32) -> Asm_Instr {
    return Asm_Instr{op = op, a = idx, b = tgt}
}
asm_flush :: proc(kind: u8) -> Asm_Instr {
    return Asm_Instr{op = 18, lo = kind}
}
asm_await :: proc() -> Asm_Instr {
    return Asm_Instr{op = 19}
}

append_u32_le :: proc(buf: ^[dynamic]u8, v: u32) {
    append(buf, u8(v & 0xff), u8((v >> 8) & 0xff), u8((v >> 16) & 0xff), u8((v >> 24) & 0xff))
}

encode_instruction :: proc(buf: ^[dynamic]u8, ins: Asm_Instr) {
    append(buf, ins.op)
    switch ins.op {
    case 0, 1, 2, 8, 9, 10, 11, 12, 13:
        append(buf, (ins.hi << 4) | ins.lo)
        if ins.op >= 8 do append_u32_le(buf, ins.a)
    case 3, 4, 5:
        append(buf, ins.lo)
        append_u32_le(buf, ins.a)
    case 6, 14:
        append_u32_le(buf, ins.a)
    case 7, 19:
    case 15:
        append_u32_le(buf, ins.a)
        append_u32_le(buf, ins.b)
        append_u32_le(buf, ins.c)
        append_u32_le(buf, ins.d)
    case 16, 17:
        append_u32_le(buf, ins.a)
        append_u32_le(buf, ins.b)
    case 18:
        append(buf, ins.lo)
    }
}

asm_address_offset :: proc(ins: Asm_Instr) -> (int, bool) {
    switch ins.op {
    case 3, 4, 5:
        return 2, true
    case 6:
        return 1, true
    case 8, 9, 10, 11, 12, 13:
        return 2, true
    case 14:
        return 1, true
    case 15:
        return 13, true
    case 16, 17:
        return 5, true
    }
    return 0, false
}

Entrypoint :: struct {
    name: string,
    display_name: string,
    paths: [dynamic]string,
    address: int,
}

Assembly :: struct {
    instructions: [dynamic]u8,
    entrypoints: [dynamic]Entrypoint,
    charsets: [dynamic]Charset,
    strings: [dynamic]string,
    highlight_kinds: [dynamic]Highlight_Kind_Info,
}

Relocation_Kind :: enum u8 {
    By_Name,
    By_Node,
}

Relocation :: struct {
    kind: Relocation_Kind,
    offset: int,
    name: string,
    node: Node_Id,
}

Backend :: struct {
    program: ^Program,
    node_offsets: []int,
    register_allocations: []int,
    assembly: Assembly,
    relocations: [dynamic]Relocation,
    functions_seen: map[string]int,
    charsets_seen: map[int]int,
    strings_seen: map[int]int,
}

Live_Interval :: struct {
    vreg_id: int,
    start, end: int,
}

Liveness_Analysis :: struct {
    program: ^Program,
    nodes: [dynamic]Node_Id,
    successors: [dynamic][dynamic]int,
    live_in: [][]bool,
    live_out: [][]bool,
    node_to_idx: map[Node_Id]int,
}

backend_new :: proc(program: ^Program) -> Backend {
    b: Backend
    b.program = program
    b.node_offsets = make([]int, len(program.nodes))
    for i in 0 ..< len(b.node_offsets) do b.node_offsets[i] = NODE_UNVISITED
    b.register_allocations = make([]int, program.register_count)
    for i in 0 ..< len(b.register_allocations) do b.register_allocations[i] = -1
    for i in 0 ..< REGISTER_COUNT do b.register_allocations[i] = i
    b.functions_seen = make(map[string]int)
    b.charsets_seen = make(map[int]int)
    b.strings_seen = make(map[int]int)
    return b
}

backend_compile :: proc(b: ^Backend) -> (Assembly, bool, Compile_Error) {
    for fi in 0 ..< len(b.program.functions) {
        f := &b.program.functions[fi]
        if !backend_allocate_registers(b, f) {
            return b.assembly, false, Compile_Error{message = "out of physical registers"}
        }
        entrypoint_offset := len(b.assembly.instructions)
        b.functions_seen[f.name] = entrypoint_offset
        if !backend_generate_code(b, f) {
            return b.assembly, false, Compile_Error{message = "code generation failed"}
        }
        backend_process_relocations(b)
    }

    if len(b.relocations) > 0 {
        names := make([dynamic]string)
        defer delete(names)
        for r in b.relocations {
            if r.kind == .By_Name do append(&names, r.name)
        }
        if len(names) > 0 {
            msg := "unresolved function call names: "
            for n, i in names {
                if i > 0 do msg = strings_concat(msg, ", ")
                msg = strings_concat(msg, n)
            }
            return b.assembly, false, Compile_Error{message = msg}
        }
        return b.assembly, false, Compile_Error{message = "unresolved IR nodes"}
    }

    for fi in 0 ..< len(b.program.functions) {
        f := &b.program.functions[fi]
        if !f.public do continue
        ep: Entrypoint
        ep.name = strings_clone(f.name)
        ep.display_name = len(f.attributes.display_name) > 0 ? strings_clone(f.attributes.display_name) : ep.name
        for p in f.attributes.paths do append(&ep.paths, strings_clone(p))
        ep.address = b.node_offsets[f.body]
        append(&b.assembly.entrypoints, ep)
    }

    for hk in b.program.highlight_kinds {
        append(&b.assembly.highlight_kinds, Highlight_Kind_Info{identifier = strings_clone(hk.identifier), value = hk.value})
    }
    return b.assembly, true, Compile_Error{}
}

strings_clone :: proc(s: string) -> string {
    out := make([]u8, len(s))
    copy(out, transmute([]u8)s)
    return string(out)
}

strings_concat :: proc(a, b: string) -> string {
    out := make([]u8, len(a) + len(b))
    copy(out[:len(a)], transmute([]u8)a)
    copy(out[len(a):], transmute([]u8)b)
    return string(out)
}

backend_allocate_registers :: proc(b: ^Backend, f: ^Function) -> bool {
    analysis := liveness_new(f, b.program)
    if len(analysis.nodes) == 0 {
        liveness_destroy(&analysis)
        return true
    }
    liveness_compute(&analysis)
    intervals := liveness_compute_intervals(&analysis, b.program.register_count)
    defer delete(intervals)
    liveness_destroy(&analysis)

    allocation, ok := linear_scan_allocation(intervals)
    defer delete(allocation)
    if !ok do return false
    for reg, phys in allocation {
        b.register_allocations[reg] = phys
    }
    return true
}

linear_scan_allocation :: proc(intervals: []Live_Interval) -> (map[int]int, bool) {
    allocation := make(map[int]int)
    if len(intervals) == 0 do return allocation, true

    active := make([dynamic]Live_Interval)
    defer delete(active)

    available := make([dynamic]int)
    defer delete(available)
    for r := REGISTER_COUNT - 1; r >= FIRST_USER_REG; r -= 1 {
        append(&available, r)
    }

    for interval in intervals {
        new_active := make([dynamic]Live_Interval)
        for a in active {
            if a.end < interval.start {
                if reg, has := allocation[a.vreg_id]; has && reg >= FIRST_USER_REG {
                    append(&available, reg)
                }
            } else {
                append(&new_active, a)
            }
        }
        delete(active)
        active = new_active

        if len(available) > 0 {
            reg := pop(&available)
            allocation[interval.vreg_id] = reg
            append(&active, interval)
            sort_active_by_end(active)
        } else if len(active) > 0 {
            last := active[len(active) - 1]
            if last.end > interval.end {
                spilled := pop(&active)
                if reg, has := allocation[spilled.vreg_id]; has {
                    delete_key(&allocation, spilled.vreg_id)
                    allocation[interval.vreg_id] = reg
                    append(&active, interval)
                    sort_active_by_end(active)
                }
            }
        } else {
            return allocation, false
        }
    }

    return allocation, true
}

sort_active_by_end :: proc(active: [dynamic]Live_Interval) {
    for i := 1; i < len(active); i += 1 {
        cur := active[i]
        j := i - 1
        for j >= 0 && active[j].end > cur.end {
            active[j + 1] = active[j]
            j -= 1
        }
        active[j + 1] = cur
    }
}

backend_generate_code :: proc(b: ^Backend, f: ^Function) -> bool {
    stack := make([dynamic]Node_Id)
    defer delete(stack)
    append(&stack, f.body)
    head := 0

    for head < len(stack) {
        ir_cell := stack[head]
        head += 1
        current := ir_cell

        if b.node_offsets[current] != NODE_UNVISITED do continue

        for {
            b.node_offsets[current] = len(b.assembly.instructions)
            node := b.program.nodes[current]

            switch op in node.instr {
            case Op_Noop:
            case Op_Mov:
                dst := b.register_allocations[op.dst]
                src := b.register_allocations[op.src]
                if dst >= 0 && src >= 0 {
                    backend_push_instruction(b, asm_mov(u8(dst), u8(src)))
                }
            case Op_Mov_Imm:
                dst := b.register_allocations[op.dst]
                if dst >= 0 do backend_push_instruction(b, asm_mov_imm(u8(dst), op.imm))
            case Op_Mov_Kind:
                dst := b.register_allocations[op.dst]
                if dst >= 0 do backend_push_instruction(b, asm_mov_imm(u8(dst), op.kind))
            case Op_Add_Imm:
                dst := b.register_allocations[op.dst]
                if dst >= 0 do backend_push_instruction(b, asm_add_imm(u8(dst), op.imm))
            case Op_If:
                append(&stack, op.then)
                switch cond in op.condition {
                case Cond_Cmp:
                    lhs := b.register_allocations[cond.lhs]
                    rhs := b.register_allocations[cond.rhs]
                    if lhs < 0 || rhs < 0 do return false
                    tgt := u32(backend_dst_by_node(b, op.then))
                    opcode: u8
                    switch cond.op {
                    case .Eq: opcode = 8
                    case .Ne: opcode = 9
                    case .Lt: opcode = 10
                    case .Gt: opcode = 12
                    case .Le: opcode = 11
                    case .Ge: opcode = 13
                    }
                    backend_push_instruction(b, asm_jump(opcode, u8(lhs), u8(rhs), tgt))
                case Cond_End_Of_Line:
                    tgt := u32(backend_dst_by_node(b, op.then))
                    backend_push_instruction(b, asm_jump_eol(tgt))
                case Cond_Charset:
                    idx := u32(backend_visit_charset(b, cond.cs))
                    tgt := u32(backend_dst_by_node(b, op.then))
                    backend_push_instruction(b, asm_jump_charset(idx, cond.min, cond.max, tgt))
                case Cond_Prefix:
                    idx := u32(backend_visit_string(b, cond.s))
                    tgt := u32(backend_dst_by_node(b, op.then))
                    backend_push_instruction(b, asm_jump_prefix(16, idx, tgt))
                case Cond_Prefix_Insensitive:
                    idx := u32(backend_visit_string(b, cond.s))
                    tgt := u32(backend_dst_by_node(b, op.then))
                    backend_push_instruction(b, asm_jump_prefix(17, idx, tgt))
                }
            case Op_Call:
                tgt := u32(backend_dst_by_name(b, op.name))
                backend_push_instruction(b, asm_call(tgt))
            case Op_Return:
                backend_push_instruction(b, asm_return())
            case Op_Flush:
                kind := b.register_allocations[op.kind]
                if kind < 0 do return false
                backend_push_instruction(b, asm_flush(u8(kind)))
            case Op_Await_Input:
                backend_push_instruction(b, asm_await())
            }

            next := node.next
            if next == NODE_NONE do break
            current = next
            offset := b.node_offsets[current]
            if offset != NODE_UNVISITED {
                next_node := b.program.nodes[current]
                if nop, is_call := next_node.instr.(Op_Call); is_call {
                    tgt := u32(backend_dst_by_name(b, nop.name))
                    backend_push_instruction(b, asm_call(tgt))
                } else if _, is_ret := next_node.instr.(Op_Return); is_ret {
                    backend_push_instruction(b, asm_return())
                } else {
                    backend_push_instruction(b, asm_mov_imm(u8(Register.Program_Counter), u32(offset)))
                }
                break
            }
        }
    }
    return true
}

backend_push_instruction :: proc(b: ^Backend, ins: Asm_Instr) {
    if len(b.relocations) > 0 {
        reloc := &b.relocations[len(b.relocations) - 1]
        if reloc.offset == len(b.assembly.instructions) {
            if delta, ok := asm_address_offset(ins); ok {
                reloc.offset += delta
            }
        }
    }
    encode_instruction(&b.assembly.instructions, ins)
}

backend_visit_charset :: proc(b: ^Backend, charset: Charset_Id) -> int {
    if idx, has := b.charsets_seen[charset]; has do return idx
    idx := len(b.assembly.charsets)
    append(&b.assembly.charsets, b.program.charsets[charset])
    b.charsets_seen[charset] = idx
    return idx
}

backend_visit_string :: proc(b: ^Backend, string_id: String_Id) -> int {
    if idx, has := b.strings_seen[string_id]; has do return idx
    idx := len(b.assembly.strings)
    append(&b.assembly.strings, strings_clone(b.program.strings[string_id]))
    b.strings_seen[string_id] = idx
    return idx
}

backend_dst_by_node :: proc(b: ^Backend, ir: Node_Id) -> int {
    off := b.node_offsets[ir]
    if off != NODE_UNVISITED do return off
    append(&b.relocations, Relocation{
        kind = .By_Node,
        offset = len(b.assembly.instructions),
        node = ir,
    })
    return 0
}

backend_dst_by_name :: proc(b: ^Backend, name_id: String_Id) -> int {
    name := b.program.strings[name_id]
    if dst, has := b.functions_seen[name]; has do return dst
    append(&b.relocations, Relocation{
        kind = .By_Name,
        offset = len(b.assembly.instructions),
        name = name,
    })
    return 0
}

backend_process_relocations :: proc(b: ^Backend) {
    keep := make([dynamic]Relocation)
    for r in b.relocations {
        resolved := -1
        switch r.kind {
        case .By_Name:
            if v, has := b.functions_seen[r.name]; has do resolved = v
        case .By_Node:
            if b.node_offsets[r.node] != NODE_UNVISITED do resolved = b.node_offsets[r.node]
        }
        if resolved < 0 {
            append(&keep, r)
            continue
        }
        v := u32(resolved)
        if r.offset + 4 > len(b.assembly.instructions) {
            fmt.eprintln("invalid relocation offset")
            continue
        }
        b.assembly.instructions[r.offset] = u8(v & 0xff)
        b.assembly.instructions[r.offset + 1] = u8((v >> 8) & 0xff)
        b.assembly.instructions[r.offset + 2] = u8((v >> 16) & 0xff)
        b.assembly.instructions[r.offset + 3] = u8((v >> 24) & 0xff)
    }
    delete(b.relocations)
    b.relocations = keep
}

liveness_new :: proc(f: ^Function, p: ^Program) -> Liveness_Analysis {
    a: Liveness_Analysis
    a.program = p
    a.node_to_idx = make(map[Node_Id]int)

    stack := make([dynamic]Node_Id)
    defer delete(stack)
    append(&stack, f.body)

    for len(stack) > 0 {
        cell := pop(&stack)
        if _, visited := a.node_to_idx[cell]; visited do continue
        idx := len(a.nodes)
        a.node_to_idx[cell] = idx
        append(&a.nodes, cell)

        node := p.nodes[cell]
        if op_if, is_if := node.instr.(Op_If); is_if {
            if node.next != NODE_NONE do append(&stack, node.next)
            append(&stack, op_if.then)
        } else if node.next != NODE_NONE {
            append(&stack, node.next)
        }
    }

    n := len(a.nodes)
    a.successors = make([dynamic][dynamic]int, n)
    for idx in 0 ..< n {
        cell := a.nodes[idx]
        node := p.nodes[cell]
        if node.next != NODE_NONE {
            if next_idx, has := a.node_to_idx[node.next]; has {
                append(&a.successors[idx], next_idx)
            }
        }
        if op_if, is_if := node.instr.(Op_If); is_if {
            if then_idx, has := a.node_to_idx[op_if.then]; has {
                append(&a.successors[idx], then_idx)
            }
        }
    }

    reg_count := p.register_count
    a.live_in = make([][]bool, n)
    a.live_out = make([][]bool, n)
    for i in 0 ..< n {
        a.live_in[i] = make([]bool, reg_count)
        a.live_out[i] = make([]bool, reg_count)
    }
    return a
}

liveness_destroy :: proc(a: ^Liveness_Analysis) {
    for row in a.live_in do delete(row)
    for row in a.live_out do delete(row)
    delete(a.live_in)
    delete(a.live_out)
    for s in a.successors do delete(s)
    delete(a.successors)
    delete(a.nodes)
    delete(a.node_to_idx)
}

liveness_use_def :: proc(node: ^Node, use, def: []bool, reg_count: int) {
    for i in 0 ..< reg_count {
        use[i] = false
        def[i] = false
    }
    switch op in node.instr {
    case Op_Mov:
        if !reg_is_physical(op.dst) do def[op.dst] = true
        if !reg_is_physical(op.src) do use[op.src] = true
    case Op_Mov_Imm:
        if !reg_is_physical(op.dst) do def[op.dst] = true
    case Op_Mov_Kind:
        if !reg_is_physical(op.dst) do def[op.dst] = true
    case Op_Add_Imm:
        if !reg_is_physical(op.dst) do def[op.dst] = true
    case Op_If:
        if cmp, is_cmp := op.condition.(Cond_Cmp); is_cmp {
            if !reg_is_physical(cmp.lhs) do use[cmp.lhs] = true
            if !reg_is_physical(cmp.rhs) do use[cmp.rhs] = true
        }
    case Op_Flush:
        if !reg_is_physical(op.kind) do use[op.kind] = true
    case Op_Noop, Op_Call, Op_Return, Op_Await_Input:
    }
}

liveness_compute :: proc(a: ^Liveness_Analysis) {
    n := len(a.nodes)
    if n == 0 do return

    predecessors := make([dynamic][dynamic]int, n)
    defer {
        for p in predecessors do delete(p)
        delete(predecessors)
    }
    for idx in 0 ..< n {
        for succ in a.successors[idx] {
            append(&predecessors[succ], idx)
        }
    }

    worklist := make([dynamic]int)
    defer delete(worklist)
    in_worklist := make([]bool, n)
    defer delete(in_worklist)
    for i in 0 ..< n {
        append(&worklist, i)
        in_worklist[i] = true
    }

    head := 0
    reg_count := len(a.live_in[0])
    new_out := make([]bool, reg_count)
    new_in := make([]bool, reg_count)
    use_set := make([]bool, reg_count)
    def_set := make([]bool, reg_count)
    defer {
        delete(new_out)
        delete(new_in)
        delete(use_set)
        delete(def_set)
    }

    for head < len(worklist) {
        idx := worklist[head]
        head += 1
        in_worklist[idx] = false

        for i in 0 ..< reg_count do new_out[i] = false
        for succ in a.successors[idx] {
            for r in 0 ..< reg_count {
                if a.live_in[succ][r] do new_out[r] = true
            }
        }

        liveness_use_def(&a.program.nodes[a.nodes[idx]], use_set, def_set, reg_count)

        for i in 0 ..< reg_count {
            new_in[i] = use_set[i] || (new_out[i] && !def_set[i])
        }

        changed := false
        for i in 0 ..< reg_count {
            if new_in[i] != a.live_in[idx][i] {
                changed = true
                break
            }
        }
        if changed {
            copy(a.live_in[idx], new_in)
            for pred in predecessors[idx] {
                if !in_worklist[pred] {
                    append(&worklist, pred)
                    in_worklist[pred] = true
                }
            }
        }
        copy(a.live_out[idx], new_out)
    }
}

liveness_compute_intervals :: proc(a: ^Liveness_Analysis, reg_count: int) -> []Live_Interval {
    Range :: struct {
        has: bool,
        start, end: int,
    }
    ranges := make([]Range, reg_count)
    defer delete(ranges)

    for idx in 0 ..< len(a.nodes) {
        for r in 0 ..< reg_count {
            if a.live_in[idx][r] || a.live_out[idx][r] {
                if !ranges[r].has {
                    ranges[r] = Range{has = true, start = idx, end = idx}
                } else {
                    if idx < ranges[r].start do ranges[r].start = idx
                    if idx > ranges[r].end do ranges[r].end = idx
                }
            }
        }
    }

    intervals := make([dynamic]Live_Interval)
    for r in 0 ..< reg_count {
        if ranges[r].has {
            append(&intervals, Live_Interval{vreg_id = r, start = ranges[r].start, end = ranges[r].end})
        }
    }

    for i := 1; i < len(intervals); i += 1 {
        cur := intervals[i]
        j := i - 1
        for j >= 0 && (intervals[j].start > cur.start || (intervals[j].start == cur.start && intervals[j].vreg_id > cur.vreg_id)) {
            intervals[j + 1] = intervals[j]
            j -= 1
        }
        intervals[j + 1] = cur
    }
    return intervals[:]
}
