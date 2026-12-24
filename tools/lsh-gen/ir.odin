package lsh_gen

import "core:strings"

Node_Id :: int
Reg_Id :: int
Charset_Id :: int
String_Id :: int

NODE_NONE :: -1

Compile_Error :: struct {
    path: string,
    line: int,
    column: int,
    message: string,
}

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
FIRST_USER_REG :: 4

Comparison_Op :: enum u8 {
    Eq,
    Ne,
    Lt,
    Gt,
    Le,
    Ge,
}

Cond_Cmp :: struct {
    lhs, rhs: Reg_Id,
    op: Comparison_Op,
}

Cond_End_Of_Line :: struct {}

Cond_Charset :: struct {
    cs: Charset_Id,
    min, max: u32,
}

Cond_Prefix :: struct {
    s: String_Id,
}

Cond_Prefix_Insensitive :: struct {
    s: String_Id,
}

Condition :: union {
    Cond_Cmp,
    Cond_End_Of_Line,
    Cond_Charset,
    Cond_Prefix,
    Cond_Prefix_Insensitive,
}

Op_Noop :: struct {}

Op_Mov :: struct {
    dst, src: Reg_Id,
}

Op_Mov_Imm :: struct {
    dst: Reg_Id,
    imm: u32,
}

Op_Mov_Kind :: struct {
    dst: Reg_Id,
    kind: u32,
}

Op_Add_Imm :: struct {
    dst: Reg_Id,
    imm: u32,
}

Op_If :: struct {
    condition: Condition,
    then: Node_Id,
}

Op_Call :: struct {
    name: String_Id,
}

Op_Return :: struct {}

Op_Flush :: struct {
    kind: Reg_Id,
}

Op_Await_Input :: struct {}

Op :: union {
    Op_Noop,
    Op_Mov,
    Op_Mov_Imm,
    Op_Mov_Kind,
    Op_Add_Imm,
    Op_If,
    Op_Call,
    Op_Return,
    Op_Flush,
    Op_Await_Input,
}

Node :: struct {
    next: Node_Id,
    instr: Op,
}

Function_Attributes :: struct {
    display_name: string,
    paths: [dynamic]string,
}

Function :: struct {
    name: string,
    attributes: Function_Attributes,
    body: Node_Id,
    public: bool,
}

Highlight_Kind_Info :: struct {
    identifier: string,
    value: u32,
}

Fragment :: struct {
    first: Node_Id,
    last: Node_Id,
}

Program :: struct {
    nodes: [dynamic]Node,
    register_count: int,
    functions: [dynamic]Function,
    charsets: [dynamic]Charset,
    strings: [dynamic]string,
    highlight_kinds: [dynamic]Highlight_Kind_Info,
}

program_new :: proc() -> Program {
    p: Program
    p.register_count = REGISTER_COUNT
    append(&p.highlight_kinds, Highlight_Kind_Info{identifier = "other", value = 0})
    return p
}

alloc_ir :: proc(p: ^Program, node: Node) -> Node_Id {
    id := len(p.nodes)
    append(&p.nodes, node)
    return id
}

alloc_iri :: proc(p: ^Program, instr: Op) -> Node_Id {
    return alloc_ir(p, Node{next = NODE_NONE, instr = instr})
}

alloc_noop :: proc(p: ^Program) -> Node_Id {
    return alloc_iri(p, Op_Noop{})
}

get_reg :: proc(reg: Register) -> Reg_Id {
    return Reg_Id(reg)
}

reg_is_physical :: proc(reg: Reg_Id) -> bool {
    return reg < REGISTER_COUNT
}

alloc_vreg :: proc(p: ^Program) -> Reg_Id {
    reg := p.register_count
    p.register_count += 1
    return reg
}

str_cmp :: proc(a, b: string) -> int {
    n := min(len(a), len(b))
    for i in 0 ..< n {
        if a[i] < b[i] do return -1
        if a[i] > b[i] do return 1
    }
    if len(a) < len(b) do return -1
    if len(a) > len(b) do return 1
    return 0
}

intern_charset :: proc(p: ^Program, charset: ^Charset) -> Charset_Id {
    for i in 0 ..< len(p.charsets) {
        if charset_eq(p.charsets[i], charset^) do return i
    }
    id := len(p.charsets)
    append(&p.charsets, charset^)
    return id
}

intern_string :: proc(p: ^Program, value: string) -> String_Id {
    for i in 0 ..< len(p.strings) {
        if p.strings[i] == value do return i
    }
    id := len(p.strings)
    append(&p.strings, strings.clone(value))
    return id
}

intern_highlight_kind :: proc(p: ^Program, identifier: string) -> u32 {
    idx := 0
    for idx < len(p.highlight_kinds) {
        cmp := str_cmp(p.highlight_kinds[idx].identifier, identifier)
        if cmp == 0 do return p.highlight_kinds[idx].value
        if cmp > 0 do break
        idx += 1
    }
    value := u32(len(p.highlight_kinds))
    append(&p.highlight_kinds, Highlight_Kind_Info{identifier = strings.clone(identifier), value = value})
    for i := len(p.highlight_kinds) - 1; i > idx; i -= 1 {
        p.highlight_kinds[i] = p.highlight_kinds[i - 1]
    }
    p.highlight_kinds[idx] = Highlight_Kind_Info{identifier = strings.clone(identifier), value = value}
    return value
}

Graph_Walker :: struct {
    current: Node_Id,
    has_current: bool,
    queue: [dynamic]Node_Id,
    head: int,
    visited: []bool,
    follow_then: bool,
}

visit_nodes_from :: proc(p: ^Program, root: Node_Id) -> Graph_Walker {
    w := Graph_Walker{
        current = NODE_NONE,
        queue = make([dynamic]Node_Id),
        visited = make([]bool, len(p.nodes)),
        follow_then = true,
    }
    append(&w.queue, root)
    return w
}

graph_walker_destroy :: proc(w: ^Graph_Walker) {
    delete(w.queue)
    delete(w.visited)
}

walker_next :: proc(w: ^Graph_Walker, p: ^Program) -> (Node_Id, bool) {
    if w.has_current {
        node := p.nodes[w.current]
        if cond, is_if := node.instr.(Op_If); is_if && w.follow_then {
            append(&w.queue, cond.then)
        }
        if node.next != NODE_NONE {
            append(&w.queue, node.next)
        }
        w.has_current = false
    }

    for w.head < len(w.queue) {
        id := w.queue[w.head]
        w.head += 1
        if !w.visited[id] {
            w.visited[id] = true
            w.current = id
            w.has_current = true
            return id, true
        }
    }
    return NODE_NONE, false
}

collect_interesting_charset :: proc(p: ^Program, loop_body: Node_Id) -> Charset {
    charset := charset_no()
    w := visit_nodes_from(p, loop_body)
    defer graph_walker_destroy(&w)
    w.follow_then = false

    for {
        id, ok := walker_next(&w, p)
        if !ok do break
        node := p.nodes[id]
        if op_if, is_if := node.instr.(Op_If); is_if {
            switch cond in op_if.condition {
            case Cond_Cmp:
            case Cond_End_Of_Line:
            case Cond_Charset:
                charset_merge(&charset, &p.charsets[cond.cs])
            case Cond_Prefix:
                s := p.strings[cond.s]
                if len(s) > 0 {
                    b := s[0]
                    charset_set(&charset, b, true)
                }
            case Cond_Prefix_Insensitive:
                s := p.strings[cond.s]
                if len(s) > 0 {
                    b := s[0]
                    charset_set(&charset, b, true)
                    charset_set(&charset, ascii_upper(b), true)
                    charset_set(&charset, ascii_lower(b), true)
                }
            }
        }
    }
    return charset
}

ascii_upper :: proc(b: u8) -> u8 {
    if b >= 'a' && b <= 'z' do return b - 32
    return b
}

ascii_lower :: proc(b: u8) -> u8 {
    if b >= 'A' && b <= 'Z' do return b + 32
    return b
}
