package lsh_gen

import "core:fmt"
import "core:os"
import "core:strings"

main :: proc() {
    if len(os.args) < 2 {
        fmt.eprintln("usage: lsh-gen <definitions-dir> [output-file]")
        os.exit(2)
    }
    dir := os.args[1]
    out_path := len(os.args) > 2 ? os.args[2] : ""

    entries, err := os.read_all_directory_by_path(dir, context.allocator)
    if err != nil {
        fmt.eprintln("failed to read directory:", dir)
        os.exit(1)
    }

    names := make([dynamic]string)
    for e in entries {
        if strings.has_suffix(e.name, ".lsh") do append(&names, strings.clone(e.name))
    }
    for i := 1; i < len(names); i += 1 {
        cur := names[i]
        j := i - 1
        for j >= 0 && str_cmp(names[j], cur) > 0 {
            names[j + 1] = names[j]
            j -= 1
        }
        names[j + 1] = cur
    }

    program := program_new()
    for name in names {
        path := strings.concatenate({dir, "/", name})
        data, rerr := os.read_entire_file(path, context.allocator)
        if rerr != nil {
            fmt.eprintln("failed to read file:", path)
            os.exit(1)
        }
        src := string(data)
        parser := Parser{program = &program, path = path, src = src}
        if !p_run(&parser) {
            fmt.eprintf("%s:%d:%d: %s\n", parser.err.path, parser.err.line, parser.err.column, parser.err.message)
            os.exit(1)
        }
    }

    optimize(&program)
    backend := backend_new(&program)
    assembly, ok, cerr := backend_compile(&backend)
    if !ok {
        fmt.eprintln("compile error:", cerr.message)
        os.exit(1)
    }

    output := generate_odin(assembly)
    if len(out_path) > 0 {
        werr := os.write_entire_file(out_path, output)
        if werr != nil {
            fmt.eprintln("failed to write file:", out_path)
            os.exit(1)
        }
    } else {
        fmt.print(output)
    }
}
