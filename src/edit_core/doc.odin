package edit_core

Read_Fn :: #type proc(ctx: rawptr, off: int) -> []u8

Doc :: struct {
    ctx: rawptr,
    forward: Read_Fn,
    backward: Read_Fn,
}

Slice_Doc :: struct {
    data: []u8,
}

slice_read_forward :: proc(ctx: rawptr, off: int) -> []u8 {
    d := cast(^Slice_Doc)ctx
    o := off
    if o > len(d.data) do o = len(d.data)
    return d.data[o:]
}

slice_read_backward :: proc(ctx: rawptr, off: int) -> []u8 {
    d := cast(^Slice_Doc)ctx
    o := off
    if o > len(d.data) do o = len(d.data)
    return d.data[:o]
}

doc_from_slice :: proc(d: ^Slice_Doc) -> Doc {
    return Doc{ctx = rawptr(d), forward = slice_read_forward, backward = slice_read_backward}
}

Chunked_Doc :: struct {
    chunks: [][]u8,
}

chunked_read_forward :: proc(ctx: rawptr, off: int) -> []u8 {
    d := cast(^Chunked_Doc)ctx
    o := off
    for chunk in d.chunks {
        if o < len(chunk) {
            return chunk[o:]
        }
        o -= len(chunk)
    }
    return nil
}

chunked_read_backward :: proc(ctx: rawptr, off: int) -> []u8 {
    d := cast(^Chunked_Doc)ctx
    o := off
    i := len(d.chunks)
    for i > 0 {
        i -= 1
        chunk := d.chunks[i]
        if o < len(chunk) {
            return chunk[:len(chunk) - o]
        }
        o -= len(chunk)
    }
    return nil
}

doc_from_chunked :: proc(d: ^Chunked_Doc) -> Doc {
    return Doc{ctx = rawptr(d), forward = chunked_read_forward, backward = chunked_read_backward}
}

doc_read_forward :: proc(doc: Doc, off: int) -> []u8 {
    return doc.forward(doc.ctx, off)
}

doc_read_backward :: proc(doc: Doc, off: int) -> []u8 {
    return doc.backward(doc.ctx, off)
}
