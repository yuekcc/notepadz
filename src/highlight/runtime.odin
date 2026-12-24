package highlight

Register :: enum u8 {
    Input_Line = 0,
    Input_Offset = 1,
    Highlight_Start = 2,
    Program_Counter = 3,
    X4 = 4,
    X5 = 5,
    X6 = 6,
    X7 = 7,
    X8 = 8,
    X9 = 9,
    X10 = 10,
    X11 = 11,
    X12 = 12,
    X13 = 13,
    X14 = 14,
    X15 = 15,
}

REGISTER_COUNT :: 16

Registers :: struct {
    regs: [REGISTER_COUNT]u32,
}

Highlight_Span :: struct {
    start: int,
    kind: Highlight_Kind,
}

Runtime_State :: struct {
    stack: []u32,
    registers: Registers,
}

Runtime :: struct {
    assembly: []u8,
    strings: []string,
    charsets: [][16]u16,
    entrypoint: u32,
    stack: [dynamic]u32,
    registers: Registers,
}

runtime_init :: proc(r: ^Runtime, entrypoint: u32) {
    r.assembly = ASSEMBLY[:]
    r.strings = STRINGS[:]
    r.charsets = CHARSETS[:]
    r.entrypoint = entrypoint
    r.stack = make([dynamic]u32)
    r.registers.regs[Register.Program_Counter] = entrypoint
}

runtime_destroy :: proc(r: ^Runtime) {
    delete(r.stack)
    r.stack = nil
}

runtime_snapshot :: proc(r: ^Runtime) -> Runtime_State {
    st := make([]u32, len(r.stack))
    copy(st, r.stack[:])
    return Runtime_State{stack = st, registers = r.registers}
}

runtime_state_destroy :: proc(st: ^Runtime_State) {
    delete(st.stack)
    st.stack = nil
}

runtime_restore :: proc(r: ^Runtime, st: ^Runtime_State) {
    clear(&r.stack)
    append(&r.stack, ..st.stack)
    r.registers = st.registers
}

save_registers :: proc(regs: ^Registers, stack: ^[dynamic]u32) {
    for i in int(Register.Program_Counter) ..< REGISTER_COUNT {
        append(stack, regs.regs[i])
    }
}

load_registers :: proc(regs: ^Registers, stack: ^[dynamic]u32) -> bool {
    count := REGISTER_COUNT - int(Register.Program_Counter)
    if len(stack) < count do return false
    start := len(stack) - count
    for i in 0 ..< count {
        regs.regs[int(Register.Program_Counter) + i] = stack[start + i]
    }
    resize(stack, start)
    return true
}

sat_add_u32 :: proc(a, b: u32) -> u32 {
    if max(u32) - a < b do return max(u32)
    return a + b
}

sat_sub_u32 :: proc(a, b: u32) -> u32 {
    if a < b do return 0
    return a - b
}

read_u32_le :: proc(bytes: []u8, off: int) -> u32 {
    return u32(bytes[off]) | (u32(bytes[off + 1]) << 8) | (u32(bytes[off + 2]) << 16) | (u32(bytes[off + 3]) << 24)
}

in_set :: proc(bitmap: ^[16]u16, byte: u8) -> bool {
    lo := byte & 0xf
    hi := byte >> 4
    return (bitmap[lo] & (u16(1) << hi)) != 0
}

charset_gobble :: proc(haystack: []u8, off: int, cs: ^[16]u16, min_v, max_v: int) -> (int, bool) {
    i := 0
    for i < max_v {
        idx := off + i
        if idx >= len(haystack) || !in_set(cs, haystack[idx]) do break
        i += 1
    }
    if i >= min_v do return off + i, true
    return 0, false
}

inlined_memcmp :: proc(haystack: []u8, off: int, needle: []u8) -> bool {
    if off < 0 || off >= len(haystack) || len(haystack) - off < len(needle) do return false
    for i in 0 ..< len(needle) {
        if haystack[off + i] != needle[i] do return false
    }
    return true
}

inlined_memicmp :: proc(haystack: []u8, off: int, needle: []u8) -> bool {
    if off < 0 || off >= len(haystack) || len(haystack) - off < len(needle) do return false
    for i in 0 ..< len(needle) {
        c := haystack[off + i]
        if c >= 'A' && c <= 'Z' do c += 32
        if c != needle[i] do return false
    }
    return true
}

runtime_parse_next_line :: proc(r: ^Runtime, line: []u8, out: ^[dynamic]Highlight_Span) {
    clear(out)
    r.registers.regs[0] = r.registers.regs[0] + 1
    r.registers.regs[1] = 0
    r.registers.regs[2] = 0

    last := Highlight_Span{start = 0, kind = .Other}

    loop: for {
        pc := int(r.registers.regs[Register.Program_Counter])
        op := r.assembly[pc]
        switch op {
        case 0: // Mov
            b := r.assembly[pc + 1]
            dst := int(b & 0xf)
            src := int(b >> 4)
            r.registers.regs[Register.Program_Counter] += 2
            r.registers.regs[dst] = r.registers.regs[src]
        case 1: // Add
            b := r.assembly[pc + 1]
            dst := int(b & 0xf)
            src := int(b >> 4)
            r.registers.regs[Register.Program_Counter] += 2
            r.registers.regs[dst] = sat_add_u32(r.registers.regs[dst], r.registers.regs[src])
        case 2: // Sub
            b := r.assembly[pc + 1]
            dst := int(b & 0xf)
            src := int(b >> 4)
            r.registers.regs[Register.Program_Counter] += 2
            r.registers.regs[dst] = sat_sub_u32(r.registers.regs[dst], r.registers.regs[src])
        case 3: // MovImm
            dst := int(r.assembly[pc + 1] & 0xf)
            imm := read_u32_le(r.assembly, pc + 2)
            r.registers.regs[Register.Program_Counter] += 6
            r.registers.regs[dst] = imm
        case 4: // AddImm
            dst := int(r.assembly[pc + 1] & 0xf)
            imm := read_u32_le(r.assembly, pc + 2)
            r.registers.regs[Register.Program_Counter] += 6
            r.registers.regs[dst] = sat_add_u32(r.registers.regs[dst], imm)
        case 5: // SubImm
            dst := int(r.assembly[pc + 1] & 0xf)
            imm := read_u32_le(r.assembly, pc + 2)
            r.registers.regs[Register.Program_Counter] += 6
            r.registers.regs[dst] = sat_sub_u32(r.registers.regs[dst], imm)
        case 6: // Call
            tgt := read_u32_le(r.assembly, pc + 1)
            r.registers.regs[Register.Program_Counter] += 5
            save_registers(&r.registers, &r.stack)
            r.registers.regs[Register.Program_Counter] = tgt
        case 7: // Return
            r.registers.regs[Register.Program_Counter] += 1
            if !load_registers(&r.registers, &r.stack) {
                line_no := r.registers.regs[Register.Input_Line]
                r.registers = Registers{}
                r.registers.regs[Register.Input_Line] = line_no
                r.registers.regs[Register.Program_Counter] = r.entrypoint
                break loop
            }
        case 8, 9, 10, 11, 12, 13: // JumpEQ..JumpGE
            b := r.assembly[pc + 1]
            lhs := int(b & 0xf)
            rhs := int(b >> 4)
            tgt := read_u32_le(r.assembly, pc + 2)
            r.registers.regs[Register.Program_Counter] += 6
            l := r.registers.regs[lhs]
            rv := r.registers.regs[rhs]
            cond := false
            switch op {
            case 8: cond = l == rv
            case 9: cond = l != rv
            case 10: cond = l < rv
            case 11: cond = l <= rv
            case 12: cond = l > rv
            case 13: cond = l >= rv
            }
            if cond do r.registers.regs[Register.Program_Counter] = tgt
        case 14: // JumpIfEndOfLine
            tgt := read_u32_le(r.assembly, pc + 1)
            r.registers.regs[Register.Program_Counter] += 5
            if u64(r.registers.regs[Register.Input_Offset]) >= u64(len(line)) {
                r.registers.regs[Register.Program_Counter] = tgt
            }
        case 15: // JumpIfMatchCharset
            idx := read_u32_le(r.assembly, pc + 1)
            min_v := read_u32_le(r.assembly, pc + 5)
            max_v := read_u32_le(r.assembly, pc + 9)
            tgt := read_u32_le(r.assembly, pc + 13)
            r.registers.regs[Register.Program_Counter] += 17
            off := int(r.registers.regs[Register.Input_Offset])
            if new_off, ok := charset_gobble(line, off, &r.charsets[idx], int(min_v), int(max_v)); ok {
                r.registers.regs[Register.Input_Offset] = u32(new_off)
                r.registers.regs[Register.Program_Counter] = tgt
            }
        case 16: // JumpIfMatchPrefix
            idx := read_u32_le(r.assembly, pc + 1)
            tgt := read_u32_le(r.assembly, pc + 5)
            r.registers.regs[Register.Program_Counter] += 9
            off := int(r.registers.regs[Register.Input_Offset])
            s := r.strings[idx]
            if inlined_memcmp(line, off, transmute([]u8)s) {
                r.registers.regs[Register.Input_Offset] = u32(off + len(s))
                r.registers.regs[Register.Program_Counter] = tgt
            }
        case 17: // JumpIfMatchPrefixInsensitive
            idx := read_u32_le(r.assembly, pc + 1)
            tgt := read_u32_le(r.assembly, pc + 5)
            r.registers.regs[Register.Program_Counter] += 9
            off := int(r.registers.regs[Register.Input_Offset])
            s := r.strings[idx]
            if inlined_memicmp(line, off, transmute([]u8)s) {
                r.registers.regs[Register.Input_Offset] = u32(off + len(s))
                r.registers.regs[Register.Program_Counter] = tgt
            }
        case 18: // FlushHighlight
            kind_reg := int(r.assembly[pc + 1] & 0xf)
            r.registers.regs[Register.Program_Counter] += 2
            kind := Highlight_Kind(r.registers.regs[kind_reg])
            start := min(int(r.registers.regs[Register.Highlight_Start]), len(line))
            if last.start == start || last.kind == kind {
                last.kind = kind
            } else {
                append(out, last)
                last = Highlight_Span{start = start, kind = kind}
            }
            r.registers.regs[Register.Highlight_Start] = r.registers.regs[Register.Input_Offset]
        case 19: // AwaitInput
            r.registers.regs[Register.Program_Counter] += 1
            if int(r.registers.regs[Register.Input_Offset]) >= len(line) do break loop
        case:
            break loop
        }
    }

    needs_sentinel := last.start < len(line)
    append(out, last)
    if needs_sentinel {
        append(out, Highlight_Span{start = len(line), kind = .Other})
    }
}
