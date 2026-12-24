package lsh_gen

import "core:fmt"
import "core:strings"

kind_camel :: proc(id: string) -> string {
    b := strings.builder_make()
    cap_next := true
    for i in 0 ..< len(id) {
        c := id[i]
        if c == '.' {
            cap_next = true
        } else if cap_next {
            cap_next = false
            strings.write_byte(&b, ascii_upper(c))
        } else {
            strings.write_byte(&b, c)
        }
    }
    return strings.to_string(b)
}

gen_write_quoted :: proc(b: ^strings.Builder, s: string) {
    strings.write_byte(b, '"')
    for i in 0 ..< len(s) {
        c := s[i]
        switch c {
        case '"':
            strings.write_string(b, `\"`)
        case '\\':
            strings.write_string(b, `\\`)
        case '\n':
            strings.write_string(b, `\n`)
        case '\r':
            strings.write_string(b, `\r`)
        case '\t':
            strings.write_string(b, `\t`)
        case:
            if c < 0x20 {
                strings.write_string(b, fmt.tprintf(`\x%02x`, c))
            } else {
                strings.write_byte(b, c)
            }
        }
    }
    strings.write_byte(b, '"')
}

generate_odin :: proc(assembly: Assembly) -> string {
    b := strings.builder_make()
    strings.write_string(&b, "// 该文件由 tools/lsh-gen 从 third_party/lsh/definitions 生成，请勿手工修改。\n")
    strings.write_string(&b, "package highlight\n\n")

    strings.write_string(&b, "Highlight_Kind :: enum u8 {\n")
    for hk in assembly.highlight_kinds {
        name := kind_camel(hk.identifier)
        strings.write_string(&b, fmt.tprintf("    %s = %d, // %s\n", name, hk.value, hk.identifier))
    }
    strings.write_string(&b, "}\n")
    strings.write_string(&b, fmt.tprintf("\nHIGHLIGHT_KIND_COUNT :: %d\n", len(assembly.highlight_kinds)))

    strings.write_string(&b, "\nLanguage :: struct {\n    id: string,\n    name: string,\n    entrypoint: u32,\n}\n\n")
    strings.write_string(&b, "LANGUAGES := [")
    strings.write_int(&b, len(assembly.entrypoints))
    strings.write_string(&b, "]Language{\n")
    for ep in assembly.entrypoints {
        id := make([]u8, len(ep.name))
        for i in 0 ..< len(ep.name) {
            c := ep.name[i]
            id[i] = c == '_' ? '-' : c
        }
        strings.write_string(&b, "    Language{id = ")
        gen_write_quoted(&b, string(id))
        strings.write_string(&b, ", name = ")
        gen_write_quoted(&b, ep.display_name)
        strings.write_string(&b, ", entrypoint = ")
        strings.write_int(&b, int(ep.address))
        strings.write_string(&b, "},\n")
    }
    strings.write_string(&b, "}\n")

    assoc_count := 0
    for ep in assembly.entrypoints do assoc_count += len(ep.paths)
    strings.write_string(&b, "\nFile_Association :: struct {\n    pattern: string,\n    language: int,\n}\n\n")
    strings.write_string(&b, "FILE_ASSOCIATIONS := [")
    strings.write_int(&b, assoc_count)
    strings.write_string(&b, "]File_Association{\n")
    for ep, idx in assembly.entrypoints {
        for path in ep.paths {
            strings.write_string(&b, "    File_Association{pattern = ")
            gen_write_quoted(&b, path)
            strings.write_string(&b, ", language = ")
            strings.write_int(&b, idx)
            strings.write_string(&b, "},\n")
        }
    }
    strings.write_string(&b, "}\n")

    total_len := len(assembly.instructions) + MAX_ENCODED_SIZE
    strings.write_string(&b, "\nASSEMBLY := [")
    strings.write_int(&b, total_len)
    strings.write_string(&b, "]u8{\n")
    for i := 0; i < len(assembly.instructions); i += 16 {
        strings.write_string(&b, "    ")
        end := min(i + 16, len(assembly.instructions))
        for j in i ..< end {
            strings.write_string(&b, fmt.tprintf("0x%02x, ", assembly.instructions[j]))
        }
        strings.write_byte(&b, '\n')
    }
    for _ in 0 ..< MAX_ENCODED_SIZE {
        strings.write_string(&b, "    0xff,\n")
    }
    strings.write_string(&b, "}\n")

    strings.write_string(&b, "\nCHARSETS := [")
    strings.write_int(&b, len(assembly.charsets))
    strings.write_string(&b, "][16]u16{\n")
    for &cs in assembly.charsets {
        arr := charset_serialize(&cs)
        strings.write_string(&b, "    {")
        for v, i in arr {
            if i != 0 do strings.write_string(&b, ", ")
            strings.write_string(&b, fmt.tprintf("0x%04x", v))
        }
        strings.write_string(&b, "},\n")
    }
    strings.write_string(&b, "}\n")

    strings.write_string(&b, "\nSTRINGS := [")
    strings.write_int(&b, len(assembly.strings))
    strings.write_string(&b, "]string{\n")
    for s in assembly.strings {
        strings.write_string(&b, "    ")
        gen_write_quoted(&b, s)
        strings.write_string(&b, ",\n")
    }
    strings.write_string(&b, "}\n")

    return strings.to_string(b)
}
