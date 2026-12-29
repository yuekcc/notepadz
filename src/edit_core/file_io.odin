package edit_core

import "core:bytes"
import "core:fmt"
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

copy_editor_load_settings :: proc(dst, src: ^Text_Buffer) {
    dst.width = src.width
    dst.margin_enabled = src.margin_enabled
    dst.word_wrap_enabled = src.word_wrap_enabled
    dst.word_wrap_column = 0
    dst.tab_size = src.tab_size
    dst.indent_with_tabs = src.indent_with_tabs
    dst.auto_indent = src.auto_indent
    dst.trim_auto_whitespace = src.trim_auto_whitespace
}

text_buffer_read_file_bytes :: proc(b: ^Text_Buffer, data: []u8, explicit_encoding: string, has_explicit: bool) -> bool {
    tmp, ok := text_buffer_new(false)
    if !ok do return false
    committed := false
    defer {
        if !committed do text_buffer_destroy(&tmp)
    }
    copy_editor_load_settings(&tmp, b)

    if !read_bytes_into_buffer(&tmp, data, explicit_encoding, has_explicit) do return false
    finalize_loaded_text_buffer(&tmp)

    old := b^
    b^ = tmp
    tmp = old
    committed = true
    text_buffer_destroy(&tmp)
    return true
}

read_bytes_into_buffer :: proc(b: ^Text_Buffer, data: []u8, explicit_encoding: string, has_explicit: bool) -> bool {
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
        if !gap_buffer_replace(&b.buffer, 0, 0, payload) do return false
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
        if !gap_buffer_replace(&b.buffer, 0, 0, payload) do return false
    }
    return true
}

finalize_loaded_text_buffer :: proc(b: ^Text_Buffer) {
    line_index_rebuild_all(b)
    flat: []u8
    defer delete(flat)
    chunk := text_buffer_read_forward(b, 0)
    if len(chunk) < b.buffer.text_length {
        flat = text_buffer_flatten(b, context.allocator)
        chunk = flat
    }

    offset := 0
    sample_lines: Coord = 0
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
        offset, sample_lines = lines_fwd_simple(chunk, offset, sample_lines, sample_lines + 1)
        if offset >= 2 && chunk[offset - 2] == '\r' && chunk[offset - 1] == '\n' {
            crlf_count += 1
        }
        if offset >= len(chunk) || sample_lines >= 1000 do break
    }

    newlines_are_crlf := false
    if sample_lines == 0 {
        when ODIN_OS == .Windows {
            newlines_are_crlf = true
        }
    } else {
        newlines_are_crlf = crlf_count > sample_lines / 2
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

    tail := text_buffer_read_backward(b, b.buffer.text_length)
    final_newline := len(tail) > 0 && tail[len(tail) - 1] == '\n'

    b.stats.visual_lines = b.stats.logical_lines
    b.newline_format = newline_format
    b.insert_final_newline = final_newline
    b.indent_with_tabs = indent_with_tabs
    b.tab_size = tab_size

    recalc_after_content_swap(b)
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

FILE_IO_CHUNK :: 4 * 1024 * 1024

File_Read_Progress :: #type proc(ctx: rawptr, done, total: u64) -> bool

text_buffer_read_file_path :: proc(b: ^Text_Buffer, path: string, explicit_encoding: string, has_explicit: bool) -> bool {
    return text_buffer_read_file_path_cb(b, path, explicit_encoding, has_explicit, nil, nil)
}

read_u16_unit :: proc(data: []u8, little_endian: bool) -> u16 {
    if little_endian do return u16(data[0]) | (u16(data[1]) << 8)
    return (u16(data[0]) << 8) | u16(data[1])
}

gb18030_safe_prefix_len :: proc(data: []u8) -> int {
    i := 0
    for i < len(data) {
        b0 := data[i]
        if b0 < 0x80 {
            i += 1
            continue
        }
        if b0 >= 0x81 && b0 <= 0xFE {
            if i + 1 >= len(data) do break
            b1 := data[i + 1]
            if b1 >= 0x30 && b1 <= 0x39 {
                if i + 4 > len(data) do break
                i += 4
            } else {
                i += 2
            }
            continue
        }
        i += 1
    }
    return i
}

text_buffer_read_file_path_cb :: proc(b: ^Text_Buffer, path: string, explicit_encoding: string, has_explicit: bool, cb_ctx: rawptr, on_progress: File_Read_Progress) -> bool {
    f, err := os.open(path, os.O_RDONLY)
    if err != nil do return false
    defer os.close(f)

    size64, size_err := os.file_size(f)
    total: u64 = 0
    if size_err == nil && size64 > 0 do total = u64(size64)

    tmp, ok := text_buffer_new(false)
    if !ok do return false
    committed := false
    defer {
        if !committed do text_buffer_destroy(&tmp)
    }
    copy_editor_load_settings(&tmp, b)

    if total > 0 && total < u64(max(int) - 65536) {
        _ = gap_buffer_try_reserve(&tmp.buffer, int(total) + 65536)
    }

    raw := make([]u8, FILE_IO_CHUNK + 16, context.allocator)
    defer delete(raw)
    decoded := make([dynamic]u8, context.allocator)
    defer delete(decoded)

    carry_buf: [16]u8
    carry_len := 0
    enc := ""
    first_chunk := true
    first_data := true
    file_pos: u64 = 0

    for {
        if carry_len > 0 do copy(raw[:carry_len], carry_buf[:carry_len])
        n, rerr := os.read(f, raw[carry_len:len(raw)])
        if rerr != nil && rerr != .EOF do return false
        avail := carry_len + n
        eof := rerr == .EOF || n == 0
        file_pos += u64(n)

        if first_chunk {
            first_chunk = false
            if has_explicit {
                enc = explicit_encoding
            } else {
                bom_enc, found := detect_bom(raw[:avail])
                enc = found ? bom_enc : "UTF-8"
            }
            tmp.encoding = enc
            switch enc {
            case "UTF-8", "UTF-8 BOM", "UTF-16LE", "UTF-16BE", "UTF-32LE", "UTF-32BE", "GB18030":
            case:
                return false
            }
        }

        usable := avail
        next_carry := 0
        if !eof {
            switch enc {
            case "UTF-16LE", "UTF-16BE":
                usable = avail - (avail % 2)
                if usable >= 2 {
                    u := read_u16_unit(raw[usable - 2:usable], enc == "UTF-16LE")
                    if u >= 0xD800 && u <= 0xDBFF do usable -= 2
                }
            case "UTF-32LE", "UTF-32BE":
                usable = avail - (avail % 4)
            case "GB18030":
                usable = gb18030_safe_prefix_len(raw[:avail])
            }
            next_carry = avail - usable
            if next_carry > 0 {
                if next_carry > len(carry_buf) do return false
                copy(carry_buf[:next_carry], raw[usable:avail])
            }
        }

        clear(&decoded)
        if enc == "UTF-8" || enc == "UTF-8 BOM" {
            payload := raw[:usable]
            if first_data {
                first_data = false
                if len(payload) >= 3 && payload[0] == 0xEF && payload[1] == 0xBB && payload[2] == 0xBF {
                    payload = payload[3:]
                    tmp.encoding = "UTF-8 BOM"
                }
            }
            if len(payload) > 0 {
                tl := tmp.buffer.text_length
                if !gap_buffer_replace(&tmp.buffer, tl, tl, payload) do return false
            }
        } else {
            dec_ok := false
            switch enc {
            case "UTF-16LE": dec_ok = decode_utf16(raw[:usable], true, &decoded)
            case "UTF-16BE": dec_ok = decode_utf16(raw[:usable], false, &decoded)
            case "UTF-32LE": dec_ok = decode_utf32(raw[:usable], true, &decoded)
            case "UTF-32BE": dec_ok = decode_utf32(raw[:usable], false, &decoded)
            case "GB18030": dec_ok = decode_gb18030(raw[:usable], &decoded)
            }
            if !dec_ok do return false
            payload := decoded[:]
            if first_data {
                first_data = false
                if len(payload) >= 3 && payload[0] == 0xEF && payload[1] == 0xBB && payload[2] == 0xBF {
                    payload = payload[3:]
                }
            }
            if len(payload) > 0 {
                tl := tmp.buffer.text_length
                if !gap_buffer_replace(&tmp.buffer, tl, tl, payload) do return false
            }
        }

        carry_len = next_carry
        if on_progress != nil {
            done := file_pos
            total_arg := total
            if total_arg == 0 do total_arg = file_pos
            if !on_progress(cb_ctx, done, total_arg) do return false
        }
        if eof do break
    }

    finalize_loaded_text_buffer(&tmp)

    old := b^
    b^ = tmp
    tmp = old
    committed = true
    text_buffer_destroy(&tmp)
    return true
}

save_write_all :: proc(f: ^os.File, data: []u8) -> bool {
    off := 0
    for off < len(data) {
        n, err := os.write(f, data[off:])
        if err != nil || n <= 0 do return false
        off += n
    }
    return true
}

utf8_complete_prefix_len :: proc(s: []u8) -> int {
    n := len(s)
    if n == 0 do return 0
    i := n - 1
    cont := 0
    for i >= 0 && s[i] >= 0x80 && s[i] < 0xC0 && cont < 3 {
        cont += 1
        i -= 1
    }
    if i >= 0 && s[i] >= 0xC0 {
        expected := 2
        if s[i] >= 0xF0 {
            expected = 4
        } else if s[i] >= 0xE0 {
            expected = 3
        }
        if cont + 1 < expected do return i
    }
    return n
}

SAVE_IO_CHUNK :: 1024 * 1024

write_normalized_stream :: proc(b: ^Text_Buffer, f: ^os.File) -> bool {
    enc := b.encoding
    utf8_target := strings.has_prefix(enc, "UTF-8")
    bom := enc == "UTF-8 BOM" ||
        strings.has_prefix(enc, "UTF-16") ||
        strings.has_prefix(enc, "UTF-32") ||
        enc == "GB18030"
    need_norm := b.newline_norm_has
    bom_bytes := []u8{0xEF, 0xBB, 0xBF}

    text_len := b.buffer.text_length
    if utf8_target && !need_norm {
        if bom {
            if !save_write_all(f, bom_bytes) do return false
        }
        off := 0
        for off < text_len {
            s := text_buffer_read_forward(b, off)
            if len(s) == 0 do break
            if !save_write_all(f, s) do return false
            off += len(s)
        }
        return true
    }

    if !utf8_target {
        switch enc {
        case "UTF-16LE", "UTF-16BE", "UTF-32LE", "UTF-32BE", "GB18030":
        case:
            return false
        }
    }

    norm := make([dynamic]u8, context.allocator)
    defer delete(norm)
    in_buf := make([dynamic]u8, context.allocator)
    defer delete(in_buf)
    enc_out := make([dynamic]u8, context.allocator)
    defer delete(enc_out)

    if text_len == 0 {
        if bom {
            if utf8_target {
                if !save_write_all(f, bom_bytes) do return false
            } else {
                append(&in_buf, ..bom_bytes)
                enc_ok := true
                switch enc {
                case "UTF-16LE": encode_utf16(in_buf[:], true, &enc_out)
                case "UTF-16BE": encode_utf16(in_buf[:], false, &enc_out)
                case "UTF-32LE": encode_utf32(in_buf[:], true, &enc_out)
                case "UTF-32BE": encode_utf32(in_buf[:], false, &enc_out)
                case "GB18030": enc_ok = encode_gb18030(in_buf[:], &enc_out)
                }
                if !enc_ok do return false
                if len(enc_out) > 0 && !save_write_all(f, enc_out[:]) do return false
            }
        }
        return true
    }

    nl_str := newline_format_str(b.newline_normalization)
    pending_cr := false
    u8_carry: [8]u8
    u8_carry_len := 0
    first_out := true

    doc_off := 0
    for doc_off < text_len {
        chunk := text_buffer_read_forward(b, doc_off)
        if len(chunk) == 0 do break
        n := min(len(chunk), text_len - doc_off)
        slice := chunk[:n]
        pos := 0
        for pos < len(slice) {
            m := min(SAVE_IO_CHUNK, len(slice) - pos)
            part := slice[pos:pos + m]
            pos += m
            is_last := (doc_off + pos) >= text_len

            utf8_bytes := part
            if need_norm {
                clear(&norm)
                p := part
                if pending_cr {
                    pending_cr = false
                    if len(p) > 0 && p[0] == '\n' {
                        append(&norm, ..nl_str)
                        p = p[1:]
                    } else {
                        append(&norm, '\r')
                    }
                }
                head_end := 0
                if last_nl := bytes.last_index_byte(p, '\n'); last_nl >= 0 do head_end = last_nl + 1
                body := p[:head_end]
                tail := p[head_end:]

                cur := 0
                for cur < len(body) {
                    idx := bytes.index_byte(body[cur:], '\n')
                    if idx < 0 {
                        append(&norm, ..body[cur:])
                        break
                    }
                    nl_pos := cur + idx
                    seg_end := nl_pos
                    if seg_end > cur && body[seg_end - 1] == '\r' do seg_end -= 1
                    append(&norm, ..body[cur:seg_end])
                    append(&norm, ..nl_str)
                    cur = nl_pos + 1
                }

                if is_last {
                    append(&norm, ..tail)
                } else if len(tail) > 0 && tail[len(tail) - 1] == '\r' {
                    append(&norm, ..tail[:len(tail) - 1])
                    pending_cr = true
                } else {
                    append(&norm, ..tail)
                }
                utf8_bytes = norm[:]
            }

            if utf8_target {
                if first_out && bom {
                    if !save_write_all(f, bom_bytes) do return false
                }
                first_out = false
                if len(utf8_bytes) > 0 && !save_write_all(f, utf8_bytes) do return false
            } else {
                clear(&in_buf)
                if first_out && bom do append(&in_buf, ..bom_bytes)
                first_out = false
                if u8_carry_len > 0 do append(&in_buf, ..u8_carry[:u8_carry_len])
                append(&in_buf, ..utf8_bytes)

                safe_len := len(in_buf)
                if !is_last do safe_len = utf8_complete_prefix_len(in_buf[:])
                u8_carry_len = len(in_buf) - safe_len
                if u8_carry_len > 0 do copy(u8_carry[:u8_carry_len], in_buf[safe_len:])

                clear(&enc_out)
                enc_ok := true
                switch enc {
                case "UTF-16LE": encode_utf16(in_buf[:safe_len], true, &enc_out)
                case "UTF-16BE": encode_utf16(in_buf[:safe_len], false, &enc_out)
                case "UTF-32LE": encode_utf32(in_buf[:safe_len], true, &enc_out)
                case "UTF-32BE": encode_utf32(in_buf[:safe_len], false, &enc_out)
                case "GB18030": enc_ok = encode_gb18030(in_buf[:safe_len], &enc_out)
                }
                if !enc_ok do return false
                if len(enc_out) > 0 && !save_write_all(f, enc_out[:]) do return false
            }
        }
        doc_off += n
    }
    return true
}

text_buffer_write_file_path :: proc(b: ^Text_Buffer, path: string) -> bool {
    tmp_path := strings.concatenate({path, fmt.tprintf(".notepadz-%d.tmp", os.get_pid())}, context.allocator)
    defer delete(tmp_path)

    f, err := os.open(tmp_path, os.O_WRONLY | os.O_CREATE | os.O_TRUNC)
    if err != nil do return false
    ok := write_normalized_stream(b, f)
    cerr := os.close(f)
    if cerr != nil do ok = false
    if !ok {
        _ = os.remove(tmp_path)
        return false
    }

    when ODIN_OS == .Windows {
        src_w := windows.utf8_to_utf16_alloc(tmp_path, context.temp_allocator)
        dst_w := windows.utf8_to_utf16_alloc(path, context.temp_allocator)
        if src_w == nil || dst_w == nil {
            _ = os.remove(tmp_path)
            return false
        }
        if !windows.MoveFileExW(cast(windows.LPCWSTR)raw_data(src_w), cast(windows.LPCWSTR)raw_data(dst_w), windows.MOVEFILE_REPLACE_EXISTING) {
            _ = os.remove(tmp_path)
            return false
        }
    } else {
        if err := os.rename(tmp_path, path); err != nil {
            _ = os.remove(tmp_path)
            return false
        }
    }

    text_buffer_mark_as_clean(b)
    return true
}
