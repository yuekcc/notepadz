package main

import "core:fmt"
import "core:os"
import "core:strings"
import "core:time"
import ec "../edit_core"

main :: proc() {
    names := []string{
        "COMMIT_EDITMSG", "batch.bat", "c.c", "cpp.cpp", "csharp.cs", "diff.diff", "fsharp.fsx",
        "git-rebase-todo", "go.go", "html.html", "java.java", "javascript.js", "json.json", "lua.lua",
        "markdown.md", "odin.odin", "powershell.ps1", "properties.conf", "python.py", "ruby.rb",
        "rust.rs", "shellscript.sh", "sql.sql", "toml.toml", "xml.xml", "yaml.yml", "zig.zig",
    }
    covered := 0
    total_bytes := 0
    total_lines := 0
    total_ms := 0.0
    for name in names {
        path := strings.concatenate({"Z:/playground/edit/assets/highlighting-tests/", name}, context.temp_allocator)
        data, err := os.read_entire_file(path, context.allocator)
        if err != nil {
            fmt.printfln("MISSING %s", name)
            continue
        }
        lang := ec.language_id_for_filename(name)
        lines := 1
        for b in data {
            if b == '\n' do lines += 1
        }
        spans := 0
        ms := 0.0
        for it in 0 ..< 20 {
            t0 := time.tick_now()
            in_block := false
            count := 0
            off := 0
            for off <= len(data) {
                if off == len(data) && len(data) > 0 && data[len(data) - 1] == '\n' do break
                end := off
                for end < len(data) && data[end] != '\n' do end += 1
                line := data[off:end]
                tokens := make([dynamic]ec.Highlight_Token, context.temp_allocator)
                ec.tokenize_line(lang, line, &in_block, &tokens)
                for t in tokens {
                    if t.kind != .Text do count += t.end - t.start
                }
                if end >= len(data) do break
                off = end + 1
            }
            if it == 0 {
                ms = time.duration_milliseconds(time.tick_diff(t0, time.tick_now()))
                spans = count
            }
        }
        ok := spans > 0
        if ok do covered += 1
        total_bytes += len(data)
        total_lines += lines
        total_ms += ms
        fmt.printfln("%s %s lang=%s bytes=%d lines=%d covered_bytes=%d ms=%.4f per80=%.4f",
            ok ? "OK" : "MISS", name, len(lang) > 0 ? lang : "-", len(data), lines, spans, ms, ms * 80.0 / f64(lines))
        delete(data)
    }
    fmt.printfln("TOTAL files=%d covered=%d bytes=%d lines=%d ms=%.4f per80=%.4f",
        len(names), covered, total_bytes, total_lines, total_ms, total_ms * 80.0 / f64(total_lines))
}
