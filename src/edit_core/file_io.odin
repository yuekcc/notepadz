package edit_core

import "core:os"
import "core:strings"
import "core:sys/windows"
import utf8 "core:unicode/utf8"

detect_bom :: proc(bytes: []u8) -> (string, bool) {
    if len(bytes) >= 4 {
        if bytes[0] == 0xFF && bytes[1] == 0xFE && bytes[2] == 0x00 && bytes[3] == 0x00 do return "UTF-32LE", true
        if bytes[0] == 0x00 && bytes[1] == 0x00 && bytes[2] == 0xFE && bytes[3] == 0xFF do return "UTF-32BE", true
        if bytes[0] == 0x84 && bytes[1] == 0x31 && bytes[2] == 0x95 && bytes[3] == 0x33 do return "GB18030", true
    }
    if len(bytes) >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF do return "UTF-8", true
    if len(bytes) >= 2 {
        if bytes[0] == 0xFF && bytes[1] == 0xFE do return "UTF-16LE", true
        if bytes[0] == 0xFE && bytes[1] == 0xFF do return "UTF-16BE", true
    }
    return "", false
}

utf8_append_rune :: proc(out: ^[dynamic]u8, r: rune) {
    buf, n := utf8.encode_rune(r)
    append(out, ..buf[:n])
}

decode_utf16 :: proc(data: []u8, little_endian: bool, out: ^[dynamic]u8) -> bool {
    if len(data) % 2 != 0 do return false
    i := 0
    // Strip a leading BOM codepoint.
    for i + 1 < len(data) {
        u := little_endian ? (u16(data[i]) | (u16(data[i + 1]) << 8)) : ((u16(data[i]) << 8) | u16(data[i + 1]))
        if i == 0 && u == 0xFEFF {
            i += 2
            continue
        }
        if i == 0 && u == 0xFFFE {
            i += 2
            continue
        }
        r: rune
        if u >= 0xD800 && u <= 0xDBFF {
            if i + 3 < len(data) {
                u2 := little_endian ? (u16(data[i + 2]) | (u16(data[i + 3]) << 8)) : ((u16(data[i + 2]) << 8) | u16(data[i + 3]))
                if u2 >= 0xDC00 && u2 <= 0xDFFF {
                    r = rune(0x10000 + ((u32(u) - 0xD800) << 10) + (u32(u2) - 0xDC00))
                    i += 4
                    utf8_append_rune(out, r)
                    continue
                }
            }
            r = 0xFFFD
        } else if u >= 0xDC00 && u <= 0xDFFF {
            r = 0xFFFD
        } else {
            r = rune(u)
        }
        i += 2
        utf8_append_rune(out, r)
    }
    return true
}

decode_utf32 :: proc(data: []u8, little_endian: bool, out: ^[dynamic]u8) -> bool {
    if len(data) % 4 != 0 do return false
    i := 0
    for i + 3 < len(data) {
        v: u32
        if little_endian {
            v = u32(data[i]) | (u32(data[i + 1]) << 8) | (u32(data[i + 2]) << 16) | (u32(data[i + 3]) << 24)
        } else {
            v = (u32(data[i]) << 24) | (u32(data[i + 1]) << 16) | (u32(data[i + 2]) << 8) | u32(data[i + 3])
        }
        if i == 0 && (v == 0xFEFF || v == 0xFFFE) {
            i += 4
            continue
        }
        r: rune = 0xFFFD
        if v <= 0x10FFFF && !(v >= 0xD800 && v <= 0xDFFF) {
            r = rune(v)
        }
        utf8_append_rune(out, r)
        i += 4
    }
    return true
}

decode_gb18030 :: proc(data: []u8, out: ^[dynamic]u8) -> bool {
    if len(data) == 0 do return true
    n := windows.MultiByteToWideChar(54936, 0, raw_data(data), i32(len(data)), nil, 0)
    if n <= 0 do return false
    wide := make([]u16, int(n))
    defer delete(wide)
    got := windows.MultiByteToWideChar(54936, 0, raw_data(data), i32(len(data)), raw_data(wide), n)
    if got <= 0 do return false
    // Strip a leading BOM codepoint.
    start := 0
    if len(wide) > 0 && wide[0] == 0xFEFF do start = 1
    for i := start; i < len(wide); i += 1 {
        u := wide[i]
        if u >= 0xD800 && u <= 0xDBFF && i + 1 < len(wide) {
            u2 := wide[i + 1]
            if u2 >= 0xDC00 && u2 <= 0xDFFF {
                r := rune(0x10000 + ((u32(u) - 0xD800) << 10) + (u32(u2) - 0xDC00))
                utf8_append_rune(out, r)
                i += 1
                continue
            }
        }
        utf8_append_rune(out, rune(u))
    }
    return true
}

encode_utf16 :: proc(utf8: []u8, little_endian: bool, out: ^[dynamic]u8) {
    it := Utf8_Chars{source = utf8, offset = 0}
    for {
        r, ok := utf8_chars_next(&it)
        if !ok do break
        u := u32(r)
        if u <= 0xFFFF {
            if u >= 0xD800 && u <= 0xDFFF do u = 0xFFFD
            if little_endian {
                append(out, u8(u & 0xFF), u8((u >> 8) & 0xFF))
            } else {
                append(out, u8((u >> 8) & 0xFF), u8(u & 0xFF))
            }
        } else {
            v := u - 0x10000
            hi := u16(0xD800 + (v >> 10))
            lo := u16(0xDC00 + (v & 0x3FF))
            if little_endian {
                append(out, u8(hi & 0xFF), u8(hi >> 8), u8(lo & 0xFF), u8(lo >> 8))
            } else {
                append(out, u8(hi >> 8), u8(hi & 0xFF), u8(lo >> 8), u8(lo & 0xFF))
            }
        }
    }
}

encode_utf32 :: proc(utf8: []u8, little_endian: bool, out: ^[dynamic]u8) {
    it := Utf8_Chars{source = utf8, offset = 0}
    for {
        r, ok := utf8_chars_next(&it)
        if !ok do break
        u := u32(r)
        if little_endian {
            append(out, u8(u & 0xFF), u8((u >> 8) & 0xFF), u8((u >> 16) & 0xFF), u8((u >> 24) & 0xFF))
        } else {
            append(out, u8((u >> 24) & 0xFF), u8((u >> 16) & 0xFF), u8((u >> 8) & 0xFF), u8(u & 0xFF))
        }
    }
}

encode_gb18030 :: proc(utf8: []u8, out: ^[dynamic]u8) -> bool {
    n := windows.MultiByteToWideChar(windows.CP_UTF8, 0, raw_data(utf8), i32(len(utf8)), nil, 0)
    if n <= 0 do return len(utf8) == 0
    wide := make([]u16, int(n))
    defer delete(wide)
    if windows.MultiByteToWideChar(windows.CP_UTF8, 0, raw_data(utf8), i32(len(utf8)), raw_data(wide), n) <= 0 {
        return false
    }
    need := windows.WideCharToMultiByte(54936, 0, cast(cstring16)raw_data(wide), n, nil, 0, nil, nil)
    if need <= 0 do return false
    tmp := make([]u8, int(need))
    defer delete(tmp)
    if windows.WideCharToMultiByte(54936, 0, cast(cstring16)raw_data(wide), n, cast(windows.LPSTR)raw_data(tmp), need, nil, nil) <= 0 {
        return false
    }
    append(out, ..tmp)
    return true
}

text_buffer_read_file_bytes :: proc(b: ^Text_Buffer, data: []u8, explicit_encoding: string, has_explicit: bool) -> bool {
    enc: string
    if has_explicit {
        enc = explicit_encoding
    } else {
        bom, found := detect_bom(data)
        enc = found ? bom : "UTF-8"
    }
    b.encoding = enc
    gap_buffer_clear(&b.buffer)

    if enc == "UTF-8" || enc == "UTF-8 BOM" {
        payload := data
        if len(payload) >= 3 && payload[0] == 0xEF && payload[1] == 0xBB && payload[2] == 0xBF {
            payload = payload[3:]
            b.encoding = "UTF-8 BOM"
        }
        gap_buffer_replace(&b.buffer, 0, 0, payload)
    } else {
        decoded := make([dynamic]u8)
        defer delete(decoded)
        ok := false
        switch enc {
        case "UTF-16LE": ok = decode_utf16(data, true, &decoded)
        case "UTF-16BE": ok = decode_utf16(data, false, &decoded)
        case "UTF-32LE": ok = decode_utf32(data, true, &decoded)
        case "UTF-32BE": ok = decode_utf32(data, false, &decoded)
        case "GB18030": ok = decode_gb18030(data, &decoded)
        case: ok = false
        }
        if !ok do return false
        // Strip a leading UTF-8 BOM produced by a converted BOM codepoint.
        payload := decoded[:]
        if len(payload) >= 3 && payload[0] == 0xEF && payload[1] == 0xBB && payload[2] == 0xBF {
            payload = payload[3:]
        }
        gap_buffer_replace(&b.buffer, 0, 0, payload)
    }

    chunk := text_buffer_flatten(b, context.allocator)
    defer delete(chunk)

    offset := 0
    lines: Coord = 0
    crlf_count: Coord = 0
    tab_indentations := 0
    space_indentations := 0
    space_indentation_sizes: [7]int
    for {
        if offset < len(chunk) && chunk[offset] == '\t' {
            tab_indentations += 1
        } else {
            si := 0
            i := offset
            for i < len(chunk) && i < offset + 9 {
                if chunk[i] == ' ' {
                    si += 1
                    i += 1
                } else {
                    break
                }
            }
            if si >= 2 && si <= 8 {
                space_indentations += 1
                space_indentation_sizes[si - 2] += 1
                if si & 4 != 0 do space_indentation_sizes[0] += 1
                if si == 6 || si == 8 do space_indentation_sizes[si / 2 - 2] += 1
            }
        }
        offset, lines = lines_fwd_simple(chunk, offset, lines, lines + 1)
        if offset >= 2 && chunk[offset - 2] == '\r' && chunk[offset - 1] == '\n' {
            crlf_count += 1
        }
        if offset >= len(chunk) || lines >= 1000 do break
    }

    newlines_are_crlf := false
    if lines == 0 {
        when ODIN_OS == .Windows {
            newlines_are_crlf = true
        }
    } else {
        newlines_are_crlf = crlf_count > lines / 2
    }
    newline_format: Newline_Format = newlines_are_crlf ? .CrLf : .Lf
    indent_with_tabs := tab_indentations > space_indentations
    tab_size: Coord = 4
    if !indent_with_tabs {
        max_count := 1
        for i in 0 ..< 7 {
            if space_indentation_sizes[i] >= max_count {
                max_count = space_indentation_sizes[i]
                tab_size = Coord(i + 2)
            }
        }
    }

    if offset < len(chunk) {
        _, lines = lines_fwd_simple(chunk, offset, lines, 9223372036854775807)
    }
    final_newline := len(chunk) > 0 && chunk[len(chunk) - 1] == '\n'

    b.stats.logical_lines = lines + 1
    b.stats.visual_lines = b.stats.logical_lines
    b.newline_format = newline_format
    b.insert_final_newline = final_newline
    b.indent_with_tabs = indent_with_tabs
    b.tab_size = tab_size

    recalc_after_content_swap(b)
    return true
}

recalc_after_content_swap :: proc(b: ^Text_Buffer) {
    clear_history_stack(&b.undo_stack)
    clear_history_stack(&b.redo_stack)
    text_buffer_undo_barrier(b)
    b.cursor = Cursor{}
    b.newline_norm_has = false
    b.highlight_damage_y = 0
    b.highlight_damage_has = true
    text_buffer_set_selection_none(b)
    text_buffer_mark_as_clean(b)
    text_buffer_reflow(b)
}

text_buffer_write_file_bytes :: proc(b: ^Text_Buffer) -> ([]u8, bool) {
    utf8 := strings.has_prefix(b.encoding, "UTF-8")
    bom := b.encoding == "UTF-8 BOM" ||
        strings.has_prefix(b.encoding, "UTF-16") ||
        strings.has_prefix(b.encoding, "UTF-32") ||
        b.encoding == "GB18030"

    text := text_buffer_flatten(b, context.allocator)
    defer delete(text)

    normalized := make([dynamic]u8)
    defer delete(normalized)

    if b.newline_norm_has {
        pending_cr := false
        off := 0
        for {
            next := off
            for next < len(text) && text[next] != '\n' do next += 1
            hit := next < len(text)
            line := text[off:next]
            pending_cr = !hit && len(line) > 0 && line[len(line) - 1] == '\r'
            line = strip_newline(line)
            append(&normalized, ..line)
            if hit {
                append(&normalized, ..newline_format_str(b.newline_normalization))
                off = next + 1
            } else {
                break
            }
        }
        if pending_cr do append(&normalized, '\r')
    } else {
        append(&normalized, ..text)
    }

    utf8_payload := make([dynamic]u8, context.allocator)
    defer delete(utf8_payload)
    if bom do append(&utf8_payload, 0xEF, 0xBB, 0xBF)
    append(&utf8_payload, ..normalized[:])

    out := make([dynamic]u8)
    if utf8 {
        append(&out, ..utf8_payload[:])
    } else {
        switch b.encoding {
        case "UTF-16LE": encode_utf16(utf8_payload[:], true, &out)
        case "UTF-16BE": encode_utf16(utf8_payload[:], false, &out)
        case "UTF-32LE": encode_utf32(utf8_payload[:], true, &out)
        case "UTF-32BE": encode_utf32(utf8_payload[:], false, &out)
        case "GB18030":
            if !encode_gb18030(utf8_payload[:], &out) {
                delete(out)
                return nil, false
            }
        case:
            delete(out)
            return nil, false
        }
    }
    text_buffer_mark_as_clean(b)
    return out[:], true
}

text_buffer_read_file_path :: proc(b: ^Text_Buffer, path: string, explicit_encoding: string, has_explicit: bool) -> bool {
    data, err := os.read_entire_file(path, context.temp_allocator)
    if err != nil do return false
    return text_buffer_read_file_bytes(b, data, explicit_encoding, has_explicit)
}

text_buffer_write_file_path :: proc(b: ^Text_Buffer, path: string) -> bool {
    data, ok := text_buffer_write_file_bytes(b)
    if !ok do return false
    defer delete(data)
    err := os.write_entire_file(path, data)
    return err == nil
}
