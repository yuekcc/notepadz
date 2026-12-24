package edit_core

import "core:bytes"
import "core:strings"

Highlight_Kind :: enum u8 {
    Text,
    Comment,
    String,
    Number,
    Keyword,
    Type,
    Constant,
    Preproc,
    Function,
    Heading,
    Inserted,
    Deleted,
    Meta,
}

Highlight_Token :: struct {
    start: int,
    end: int,
    kind: Highlight_Kind,
}

Highlight_Mode :: enum u8 {
    CLike,
    Diff,
    GitCommit,
    GitRebase,
    Markdown,
    Xml,
    Yaml,
    Properties,
    Batch,
    Fish,
    Gas,
    Makefile,
    Plain,
}

Language_Def :: struct {
    id: string,
    mode: Highlight_Mode,
    line_comment: string,
    block_comments: bool,
    hash_preproc: bool,
    backtick: bool,
    keywords: string,
    types: string,
    constants: string,
}

LANGUAGE_DEFS := [?]Language_Def{
    {"c", .CLike, "//", true, true, false,
     "if else for while do switch case default break continue return goto typedef struct union enum static const extern volatile inline sizeof",
     "void char short int long float double bool unsigned signed size_t FILE",
     "NULL true false"},
    {"cpp", .CLike, "//", true, true, false,
     "if else for while do switch case default break continue return class public private protected namespace template typename new delete using virtual override auto constexpr nullptr this operator try catch throw",
     "void char short int long float double bool unsigned signed size_t string vector",
     "NULL nullptr true false"},
    {"csharp", .CLike, "//", true, true, false,
     "if else for foreach while do switch case default break continue return class struct interface public private protected internal namespace using new override virtual async await var",
     "int long float double bool string byte object void decimal",
     "null true false"},
    {"diff", .Diff, "", false, false, false, "", "", ""},
    {"fish", .Fish, "#", false, false, false,
     "and begin break case continue else end exit for function if in not or return set switch time while command builtin abbr alias argparse eval exec source",
     "",
     "true false"},
    {"fsharp", .CLike, "//", true, false, false,
     "let mutable if then else match with for while do done function fun type module open namespace rec return yield",
     "int int64 float string bool list option unit",
     "None Some true false"},
    {"gas", .Gas, "#", true, false, false, "", "", ""},
    {"git-commit", .GitCommit, "#", false, false, false, "", "", ""},
    {"git-rebase", .GitRebase, "#", false, false, false, "", "", ""},
    {"go", .CLike, "//", true, false, true,
     "func package import var const type struct interface map chan if else for range switch case default return break continue go defer select fallthrough goto",
     "int int64 int32 uint uint64 float64 float32 string bool byte rune error",
     "nil true false"},
    {"html", .Xml, "", false, false, false, "", "", ""},
    {"java", .CLike, "//", true, false, false,
     "if else for while do switch case default break continue return class interface public private protected static final abstract extends implements import package new try catch throw throws synchronized",
     "int long short byte char float double boolean void String Object",
     "null true false"},
    {"javascript", .CLike, "//", true, false, true,
     "if else for while do switch case default break continue return function const let var new class extends import export from async await try catch throw typeof instanceof in of this yield",
     "string number boolean any unknown never void Promise Array Record Object",
     "null undefined true false"},
    {"json", .CLike, "//", true, false, false, "", "", "true false null"},
    {"lua", .CLike, "--", true, false, false,
     "if then else elseif end for while do repeat until function local return break in and or not nil true false",
     "string number boolean table function",
     "nil true false"},
    {"makefile", .Makefile, "#", false, false, false,
     "ifeq ifneq ifdef ifndef else endif include -include sinclude define endef export unexport override",
     "",
     ""},
    {"markdown", .Markdown, "", false, false, false, "", "", ""},
    {"odin", .CLike, "//", true, true, true,
     "package import main proc struct enum union interface if else for while switch case default break continue return defer when foreign using distinct map dyn",
     "int i32 i64 u32 u64 f32 f64 bool string rune rawptr any",
     "nil true false"},
    {"powershell", .CLike, "#", true, false, true,
     "if elseif else foreach for while do switch function param begin process end try catch finally return throw",
     "string int bool array hashtable psobject",
     "$null $true $false"},
    {"properties", .Properties, "#", false, false, false, "", "", ""},
    {"python", .CLike, "#", false, false, false,
     "if elif else for while def class return import from as with try except finally raise lambda yield pass break continue in is not and or global nonlocal async await del assert",
     "int float str bool list dict tuple set bytes self",
     "None True False"},
    {"ruby", .CLike, "#", true, false, false,
     "if elsif else unless for while until do end def class module return yield begin rescue ensure raise case when in then",
     "String Integer Float Array Hash Symbol Object",
     "nil true false self"},
    {"rust", .CLike, "//", true, false, false,
     "fn let mut if else match for while loop return struct enum impl trait pub use mod crate self Self where as ref move async await const static unsafe dyn in break continue extern type",
     "i8 i16 i32 i64 i128 u8 u16 u32 u64 u128 f32 f64 usize isize bool char str String Vec Option Result Box",
     "None Some true false"},
    {"shell", .CLike, "#", false, false, true,
     "if then else elif fi for in do done while case esac function return export local echo cd sudo",
     "string int",
     "true false"},
    {"sql", .CLike, "--", true, false, false,
     "select from where and or not in is as on join inner left right full outer cross natural using group by order having limit offset union all distinct insert into values update set delete create table view index unique primary key foreign references alter add drop column rename to if exists cascade begin commit rollback case when then else end like between asc desc null",
     "integer int smallint bigint decimal numeric real float double boolean char varchar text string date time timestamp interval uuid json blob",
     "null true false"},
    {"toml", .Yaml, "#", false, false, false, "", "", "true false"},
    {"xml", .Xml, "", false, false, false, "", "", ""},
    {"yaml", .Yaml, "#", false, false, false, "", "", "true false null"},
    {"zig", .CLike, "//", true, false, false,
     "const var fn if else for while switch break continue return struct enum union pub export test comptime inline defer errdefer try catch",
     "i8 i16 i32 i64 u8 u16 u32 u64 f32 f64 bool void usize isize anytype",
     "null true false undefined"},
    {"batch", .CLike, "rem", false, false, false,
     "if else for in do goto call set echo pause exit not exist defined",
     "string",
     ""},
}

language_def_for_id :: proc(id: string) -> ^Language_Def {
    for i in 0 ..< len(LANGUAGE_DEFS) {
        if LANGUAGE_DEFS[i].id == id do return &LANGUAGE_DEFS[i]
    }
    return nil
}

language_id_for_filename :: proc(name: string) -> string {
    base := name
    for i := len(base) - 1; i >= 0; i -= 1 {
        if base[i] == '/' || base[i] == '\\' {
            base = base[i + 1:]
            break
        }
    }
    if base == "COMMIT_EDITMSG" do return "git-commit"
    if base == "git-rebase-todo" do return "git-rebase"
    if base == "Makefile" || base == "GNUmakefile" || strings.has_prefix(base, "Makefile.") || strings.has_prefix(base, "GNUmakefile.") do return "makefile"
    ext := ""
    for i := len(base) - 1; i >= 0; i -= 1 {
        if base[i] == '.' {
            ext = base[i:]
            break
        }
    }
    switch ext {
    case ".c", ".h": return "c"
    case ".cpp", ".cc", ".cxx", ".hpp", ".hh": return "cpp"
    case ".cs": return "csharp"
    case ".diff", ".patch": return "diff"
    case ".desktop": return "properties"
    case ".fish": return "fish"
    case ".fs", ".fsx": return "fsharp"
    case ".go": return "go"
    case ".html", ".htm": return "html"
    case ".java": return "java"
    case ".js", ".ts", ".jsx", ".tsx": return "javascript"
    case ".json": return "json"
    case ".lua": return "lua"
    case ".md": return "markdown"
    case ".mk", ".mak", ".make": return "makefile"
    case ".odin": return "odin"
    case ".ps1": return "powershell"
    case ".conf", ".properties", ".ini", ".cfg": return "properties"
    case ".py": return "python"
    case ".rb": return "ruby"
    case ".rs": return "rust"
    case ".s": return "gas"
    case ".sh", ".bash": return "shell"
    case ".sql": return "sql"
    case ".toml": return "toml"
    case ".xml", ".svg": return "xml"
    case ".yml", ".yaml": return "yaml"
    case ".zig": return "zig"
    case ".bat", ".cmd": return "batch"
    }
    return ""
}

hl_is_ident_start :: proc(c: u8) -> bool {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_' || c >= 0x80
}

hl_is_ident_char :: proc(c: u8) -> bool {
    return hl_is_ident_start(c) || (c >= '0' && c <= '9')
}

hl_is_digit :: proc(c: u8) -> bool {
    return c >= '0' && c <= '9'
}

hl_is_space :: proc(c: u8) -> bool {
    return c == ' ' || c == '\t' || c == '\r'
}

hl_word_in_list :: proc(word: []u8, list: string) -> bool {
    if len(list) == 0 || len(word) == 0 do return false
    rest := list
    for item in strings.split_by_byte_iterator(&rest, ' ') {
        if item == string(word) do return true
    }
    return false
}

hl_add :: proc(out: ^[dynamic]Highlight_Token, start, end: int, kind: Highlight_Kind) {
    if end > start {
        append(out, Highlight_Token{start, end, kind})
    }
}

hl_scan_quoted :: proc(line: []u8, i: int, quote: u8) -> int {
    j := i + 1
    for j < len(line) {
        if line[j] == '\\' && j + 1 < len(line) {
            j += 2
            continue
        }
        if line[j] == quote {
            j += 1
            break
        }
        j += 1
    }
    return j
}

hl_scan_number :: proc(line: []u8, i: int) -> int {
    j := i + 1
    for j < len(line) {
        c := line[j]
        if hl_is_ident_char(c) || c == '.' {
            j += 1
        } else {
            break
        }
    }
    return j
}

hl_ident_run :: proc(line: []u8, i: int) -> int {
    j := i
    for j < len(line) && (hl_is_ident_char(line[j]) || line[j] == '-' || line[j] == '.') do j += 1
    return j
}

hl_scan_fish :: proc(def: ^Language_Def, line: []u8, out: ^[dynamic]Highlight_Token) {
    i := 0
    for i < len(line) {
        c := line[i]
        if c == '#' && (i == 0 || hl_is_space(line[i - 1]) || line[i - 1] == ';' || line[i - 1] == '|' || line[i - 1] == '&' || line[i - 1] == '(') {
            hl_add(out, i, len(line), .Comment)
            break
        }
        if c == '\'' || c == '"' {
            j := hl_scan_quoted(line, i, c)
            hl_add(out, i, j, .String)
            i = j
            continue
        }
        if c == '\\' && i + 1 < len(line) {
            i += 2
            continue
        }
        if c == '$' {
            j := i
            for j < len(line) && line[j] == '$' do j += 1
            k := j
            for k < len(line) && hl_is_ident_char(line[k]) do k += 1
            if k > j {
                if k < len(line) && line[k] == '[' {
                    e := k + 1
                    for e < len(line) && line[e] != ']' do e += 1
                    if e < len(line) do k = e + 1
                }
                hl_add(out, i, k, .Constant)
                i = k
                continue
            }
        }
        if hl_is_digit(c) && (i == 0 || !hl_is_ident_char(line[i - 1])) {
            j := hl_scan_number(line, i)
            hl_add(out, i, j, .Number)
            i = j
            continue
        }
        if hl_is_ident_start(c) {
            j := i + 1
            for j < len(line) && hl_is_ident_char(line[j]) do j += 1
            word := line[i:j]
            if hl_word_in_list(word, def.constants) {
                hl_add(out, i, j, .Constant)
            } else if hl_word_in_list(word, def.keywords) {
                hl_add(out, i, j, .Keyword)
                if string(word) == "function" {
                    k := j
                    for k < len(line) && hl_is_space(line[k]) do k += 1
                    n := hl_ident_run(line, k)
                    if n > k do hl_add(out, k, n, .Function)
                }
            } else if j < len(line) && line[j] == '(' {
                hl_add(out, i, j, .Function)
            }
            i = j
            continue
        }
        i += 1
    }
}

hl_scan_make_tokens :: proc(line: []u8, start: int, out: ^[dynamic]Highlight_Token) {
    i := start
    for i < len(line) {
        c := line[i]
        if c == '\\' && i + 1 < len(line) {
            i += 2
            continue
        }
        if c == '#' {
            hl_add(out, i, len(line), .Comment)
            break
        }
        if c == '$' && i + 1 < len(line) {
            n := line[i + 1]
            if n == '(' || n == '{' {
                close := n == '(' ? u8(')') : u8('}')
                j := i + 2
                depth := 1
                for j < len(line) {
                    if line[j] == n {
                        depth += 1
                    } else if line[j] == close {
                        depth -= 1
                        if depth == 0 {
                            j += 1
                            break
                        }
                    }
                    j += 1
                }
                hl_add(out, i, j, .Constant)
                i = j
                continue
            }
            j := i + 1
            if j < len(line) && line[j] == '$' do j += 1
            if j < len(line) {
                hl_add(out, i, j + 1, .Constant)
                i = j + 1
                continue
            }
        }
        if c == '"' || c == '\'' {
            j := hl_scan_quoted(line, i, c)
            hl_add(out, i, j, .String)
            i = j
            continue
        }
        i += 1
    }
}

hl_scan_makefile :: proc(line: []u8, in_block: ^bool, out: ^[dynamic]Highlight_Token) {
    if len(line) > 0 && line[0] == '\t' {
        shell := language_def_for_id("shell")
        if shell != nil {
            hl_scan_clike(shell, line, in_block, out)
            return
        }
    }
    stripped := bytes.trim_left(line, transmute([]u8)string(" \t"))
    indent := len(line) - len(stripped)
    if len(stripped) == 0 do return
    if stripped[0] == '#' {
        hl_add(out, indent, len(line), .Comment)
        return
    }
    word_end := hl_ident_run(stripped, 0)
    word := stripped[:word_end]
    if hl_word_in_list(word, "ifeq ifneq ifdef ifndef else endif") {
        hl_add(out, indent, indent + word_end, .Keyword)
        hl_scan_make_tokens(line, indent + word_end, out)
        return
    }
    if hl_word_in_list(word, "include -include sinclude define endef export unexport override") {
        hl_add(out, indent, indent + word_end, .Preproc)
        hl_scan_make_tokens(line, indent + word_end, out)
        return
    }

    sep := -1
    sep_is_assign := false
    i := indent
    for i < len(line) {
        c := line[i]
        if c == '\\' && i + 1 < len(line) {
            i += 2
            continue
        }
        if c == '#' do break
        if c == '=' {
            sep = i
            sep_is_assign = true
            break
        }
        if c == ':' {
            sep = i
            sep_is_assign = i + 1 < len(line) && line[i + 1] == '='
            break
        }
        i += 1
    }
    if sep >= 0 {
        left_end := sep
        for left_end > indent && hl_is_space(line[left_end - 1]) do left_end -= 1
        if sep_is_assign {
            hl_add(out, indent, left_end, .Constant)
            op_start := sep
            for op_start > indent && (line[op_start - 1] == ':' || line[op_start - 1] == '+' || line[op_start - 1] == '?' || line[op_start - 1] == '!') do op_start -= 1
            hl_add(out, op_start, sep + 1, .Keyword)
            hl_scan_make_tokens(line, sep + 1, out)
        } else {
            hl_add(out, indent, left_end, .Function)
            hl_add(out, sep, sep + 1, .Keyword)
            hl_scan_make_tokens(line, sep + 1, out)
        }
        return
    }
    hl_scan_make_tokens(line, indent, out)
}

hl_scan_gas :: proc(line: []u8, in_block: ^bool, out: ^[dynamic]Highlight_Token) {
    i := 0
    if in_block^ {
        found := false
        for i + 1 < len(line) {
            if line[i] == '*' && line[i + 1] == '/' {
                i += 2
                found = true
                break
            }
            i += 1
        }
        if !found do i = len(line)
        hl_add(out, 0, i, .Comment)
        if found do in_block^ = false
    }

    statement_start := true
    for i < len(line) {
        c := line[i]
        if c == ' ' || c == '\t' {
            i += 1
            continue
        }
        if c == '/' && i + 1 < len(line) && line[i + 1] == '*' {
            start := i
            i += 2
            found := false
            for i + 1 < len(line) {
                if line[i] == '*' && line[i + 1] == '/' {
                    i += 2
                    found = true
                    break
                }
                i += 1
            }
            if !found {
                i = len(line)
                in_block^ = true
            }
            hl_add(out, start, i, .Comment)
            continue
        }
        if c == '/' && i + 1 < len(line) && line[i + 1] == '/' {
            hl_add(out, i, len(line), .Comment)
            break
        }
        if c == ';' {
            i += 1
            statement_start = true
            continue
        }
        if c == '#' {
            j := i + 1
            for j < len(line) && (line[j] == ' ' || line[j] == '\t') do j += 1
            w_end := j
            for w_end < len(line) && hl_is_ident_char(line[w_end]) do w_end += 1
            if hl_word_in_list(line[j:w_end], "define elif else endif error ifdef ifndef if include line pragma undef warning") {
                hl_add(out, i, w_end, .Preproc)
                i = w_end
                statement_start = false
                continue
            }
            next := i + 1 < len(line) ? line[i + 1] : u8(0)
            if hl_is_digit(next) || next == '-' || next == '$' {
                i += 1
                continue
            }
            hl_add(out, i, len(line), .Comment)
            break
        }
        if c == '@' && (i + 1 >= len(line) || hl_is_space(line[i + 1])) {
            hl_add(out, i, len(line), .Comment)
            break
        }
        if c == '"' || c == '\'' {
            j := hl_scan_quoted(line, i, c)
            hl_add(out, i, j, .String)
            i = j
            statement_start = false
            continue
        }
        if c == '%' {
            j := i + 1
            if j < len(line) && line[j] == '%' do j += 1
            k := j
            for k < len(line) && hl_is_ident_char(line[k]) do k += 1
            if k > j {
                hl_add(out, i, k, .Type)
                i = k
                statement_start = false
                continue
            }
        }
        if c == '.' && i + 1 < len(line) && hl_is_ident_start(line[i + 1]) {
            j := i + 2
            for j < len(line) && (hl_is_ident_char(line[j]) || line[j] == '.') do j += 1
            hl_add(out, i, j, .Preproc)
            i = j
            statement_start = false
            continue
        }
        if hl_is_digit(c) || ((c == '$' || c == '-') && i + 1 < len(line) && hl_is_digit(line[i + 1])) {
            start := i
            if c == '$' || c == '-' do i += 1
            if i + 1 < len(line) && line[i] == '0' && (line[i + 1] == 'x' || line[i + 1] == 'X' || line[i + 1] == 'b' || line[i + 1] == 'B') {
                i += 2
                for i < len(line) && hl_is_ident_char(line[i]) do i += 1
            } else {
                for i < len(line) && (hl_is_ident_char(line[i]) || line[i] == '.') do i += 1
            }
            hl_add(out, start, i, .Number)
            statement_start = false
            continue
        }
        if hl_is_ident_start(c) {
            j := i + 1
            for j < len(line) && hl_is_ident_char(line[j]) do j += 1
            word := line[i:j]
            k := j
            for k < len(line) && (line[k] == ' ' || line[k] == '\t') do k += 1
            if k < len(line) && line[k] == ':' {
                hl_add(out, i, j, .Function)
            } else if hl_word_in_list(word, "eax ebx ecx edx esi edi ebp esp rax rbx rcx rdx rsi rdi rbp rsp r8 r9 r10 r11 r12 r13 r14 r15 ax bx cx dx al bl cl dl ah bh ch dh si di bp sp lr pc r0 r1 r2 r3 r4 r5 r6 r7 r8 r9 r10 r11 r12 r13 r14 r15 x0 x1 x2 x3 x4 x5 x6 x7 x8 x9 x10 x11 x12 x13 x14 x15 w0 w1 w2 w3 w4 w5 w6 w7 w8 w9 xzr wzr zero") {
                hl_add(out, i, j, .Type)
            } else if hl_word_in_list(word, "byte word dword qword ptr offset") {
                hl_add(out, i, j, .Type)
            } else if statement_start {
                hl_add(out, i, j, .Keyword)
            } else if k < len(line) && line[k] == '(' {
                hl_add(out, i, j, .Function)
            }
            i = j
            statement_start = false
            continue
        }
        i += 1
        statement_start = false
    }
}

tokenize_line :: proc(lang_id: string, line: []u8, in_block: ^bool, out: ^[dynamic]Highlight_Token) {
    def := language_def_for_id(lang_id)
    if def == nil || def.mode == .Plain do return

    switch def.mode {
    case .Diff:
        if len(line) == 0 do return
        if len(line) >= 3 && (line[0] == 'd' || line[0] == '-' || line[0] == '+') {
            hl_add(out, 0, len(line), .Meta)
        } else if line[0] == '+' {
            hl_add(out, 0, len(line), .Inserted)
        } else if line[0] == '-' {
            hl_add(out, 0, len(line), .Deleted)
        } else if line[0] == '@' {
            hl_add(out, 0, len(line), .Keyword)
        }
        return
    case .GitCommit:
        if len(line) > 0 && line[0] == '#' {
            hl_add(out, 0, len(line), .Comment)
        } else if len(line) > 0 && line[0] != ' ' && line[0] != '\t' {
            hl_add(out, 0, len(line), .Heading)
        }
        return
    case .GitRebase:
        if len(line) > 0 && line[0] == '#' {
            hl_add(out, 0, len(line), .Comment)
        } else {
            for i := 0; i < len(line); i += 1 {
                if hl_is_ident_start(line[i]) {
                    j := i + 1
                    for j < len(line) && hl_is_ident_char(line[j]) do j += 1
                    if hl_word_in_list(line[i:j], "pick reword edit squash fixup drop exec break label reset merge") {
                        hl_add(out, i, j, .Keyword)
                    }
                    i = j - 1
                }
            }
        }
        return
    case .Markdown:
        if len(line) > 0 && line[0] == '#' {
            hl_add(out, 0, len(line), .Heading)
        } else if len(line) > 2 && line[0] == '`' && line[1] == '`' && line[2] == '`' {
            hl_add(out, 0, len(line), .String)
        } else if len(line) > 0 && (line[0] == '-' || line[0] == '*' || line[0] == '+') {
            hl_add(out, 0, 1, .Keyword)
        } else {
            // inline code
            i := 0
            for i < len(line) {
                if line[i] == '`' {
                    j := i + 1
                    for j < len(line) && line[j] != '`' do j += 1
                    if j < len(line) do j += 1
                    hl_add(out, i, j, .String)
                    i = j
                } else {
                    i += 1
                }
            }
        }
        return
    case .Xml:
        i := 0
        if in_block^ {
            found := false
            for i + 2 < len(line) {
                if line[i] == '-' && line[i + 1] == '-' && line[i + 2] == '>' {
                    i += 3
                    found = true
                    break
                }
                i += 1
            }
            if !found {
                if len(line) > 0 do hl_add(out, 0, len(line), .Comment)
                return
            }
            hl_add(out, 0, i, .Comment)
        }
        for i < len(line) {
            if i + 3 < len(line) && line[i] == '<' && line[i + 1] == '!' && line[i + 2] == '-' && line[i + 3] == '-' {
                j := i + 4
                found := false
                for j + 2 < len(line) {
                    if line[j] == '-' && line[j + 1] == '-' && line[j + 2] == '>' {
                        j += 3
                        found = true
                        break
                    }
                    j += 1
                }
                if !found {
                    j = len(line)
                    in_block^ = true
                }
                hl_add(out, i, j, .Comment)
                i = j
            } else if line[i] == '<' {
                j := i + 1
                for j < len(line) && line[j] != '>' do j += 1
                if j < len(line) do j += 1
                hl_add(out, i, j, .Keyword)
                i = j
            } else if line[i] == '"' || line[i] == '\'' {
                j := hl_scan_quoted(line, i, line[i])
                hl_add(out, i, j, .String)
                i = j
            } else {
                i += 1
            }
        }
        return
    case .Yaml, .Properties:
        if len(line) == 0 do return
        if def.mode == .Properties {
            stripped := bytes.trim_space(line)
            if len(stripped) >= 2 && stripped[0] == '[' && stripped[len(stripped) - 1] == ']' {
                hl_add(out, 0, len(line), .Meta)
                return
            }
        }
        // comment
        i := 0
        for i < len(line) {
            if line[i] == def.line_comment[0] {
                hl_add(out, i, len(line), .Comment)
                break
            }
            i += 1
        }
        // key before ':' or '='
        k := 0
        for k < len(line) && (line[k] == ' ' || line[k] == '\t') do k += 1
        key_start := k
        for k < len(line) && (hl_is_ident_char(line[k]) || line[k] == '-' || line[k] == '.') do k += 1
        if k < len(line) && line[k] == '[' {
            e := k + 1
            for e < len(line) && line[e] != ']' do e += 1
            if e < len(line) do k = e + 1
        }
        key_end := k
        for k < len(line) && (line[k] == ' ' || line[k] == '\t') do k += 1
        if key_end > key_start && k < len(line) && (line[k] == ':' || line[k] == '=') {
            hl_add(out, key_start, key_end, .Keyword)
        }
        // strings and numbers in the remainder
        j := 0
        for j < len(line) {
            if line[j] == '"' || line[j] == '\'' {
                e := hl_scan_quoted(line, j, line[j])
                hl_add(out, j, e, .String)
                j = e
            } else if hl_is_digit(line[j]) && (j == 0 || line[j - 1] == ' ' || line[j - 1] == ':' || line[j - 1] == '=') {
                e := hl_scan_number(line, j)
                hl_add(out, j, e, .Number)
                j = e
            } else {
                j += 1
            }
        }
        return
    case .Fish:
        hl_scan_fish(def, line, out)
        return
    case .Gas:
        hl_scan_gas(line, in_block, out)
        return
    case .Makefile:
        hl_scan_makefile(line, in_block, out)
        return
    case .Batch:
        stripped := bytes.trim_left(line, transmute([]u8)string(" \t"))
        if len(stripped) >= 3 && (stripped[0] == 'r' || stripped[0] == 'R') && (stripped[1] == 'e' || stripped[1] == 'E') && (stripped[2] == 'm' || stripped[2] == 'M') {
            hl_add(out, 0, len(line), .Comment)
            return
        }
        if len(line) > 0 && line[0] == ':' {
            hl_add(out, 0, len(line), .Keyword)
            return
        }
    case .CLike, .Plain:
    }

    hl_scan_clike(def, line, in_block, out)
}

hl_scan_clike :: proc(def: ^Language_Def, line: []u8, in_block: ^bool, out: ^[dynamic]Highlight_Token) {
    if def.line_comment != "" && bytes.has_prefix(line, transmute([]u8)def.line_comment) {
        hl_add(out, 0, len(line), .Comment)
        return
    }

    i := 0
    if in_block^ {
        start := 0
        found := false
        for i + 1 < len(line) {
            if line[i] == '*' && line[i + 1] == '/' {
                i += 2
                found = true
                break
            }
            i += 1
        }
        if !found do i = len(line)
        hl_add(out, start, i, .Comment)
        if found do in_block^ = false
    }

    for i < len(line) {
        c := line[i]
        if def.block_comments && c == '/' && i + 1 < len(line) && line[i + 1] == '*' {
            start := i
            i += 2
            found := false
            for i + 1 < len(line) {
                if line[i] == '*' && line[i + 1] == '/' {
                    i += 2
                    found = true
                    break
                }
                i += 1
            }
            if !found {
                i = len(line)
                in_block^ = true
            }
            hl_add(out, start, i, .Comment)
            continue
        }
        if def.line_comment != "" && bytes.has_prefix(line[i:], transmute([]u8)def.line_comment) {
            hl_add(out, i, len(line), .Comment)
            break
        }
        if def.hash_preproc && c == '#' {
            j := i + 1
            for j < len(line) && hl_is_ident_char(line[j]) do j += 1
            hl_add(out, i, j, .Preproc)
            i = j
            continue
        }
        if c == '"' || c == '\'' || (c == '`' && def.backtick) {
            j := hl_scan_quoted(line, i, c)
            hl_add(out, i, j, .String)
            i = j
            continue
        }
        if hl_is_digit(c) {
            j := hl_scan_number(line, i)
            hl_add(out, i, j, .Number)
            i = j
            continue
        }
        if hl_is_ident_start(c) {
            j := i + 1
            for j < len(line) && hl_is_ident_char(line[j]) do j += 1
            word := line[i:j]
            if hl_word_in_list(word, def.constants) {
                hl_add(out, i, j, .Constant)
            } else if hl_word_in_list(word, def.keywords) {
                hl_add(out, i, j, .Keyword)
            } else if hl_word_in_list(word, def.types) {
                hl_add(out, i, j, .Type)
            } else if j < len(line) && line[j] == '(' {
                hl_add(out, i, j, .Function)
            } else if def.mode == .CLike && c >= 'A' && c <= 'Z' && len(word) > 1 {
                hl_add(out, i, j, .Type)
            }
            i = j
            continue
        }
        i += 1
    }
}

// Returns number of bytes covered by non-text highlights on a line.
highlight_line_bytes :: proc(lang_id: string, line: []u8, in_block: ^bool) -> int {
    tokens := make([dynamic]Highlight_Token, context.temp_allocator)
    tokenize_line(lang_id, line, in_block, &tokens)
    n := 0
    for t in tokens {
        if t.kind != .Text do n += t.end - t.start
    }
    return n
}
