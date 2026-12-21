#+feature global-context
package edit_core

Char_Class :: enum u8 {
    Whitespace,
    Newline,
    Separator,
    Word,
}

@(private)
WORD_CLASSIFIER: [256]Char_Class

@(init)
init_word_classifier :: proc() {
    for i in 0 ..< 256 do WORD_CLASSIFIER[i] = .Word
    WORD_CLASSIFIER[' '] = .Whitespace
    WORD_CLASSIFIER['\t'] = .Whitespace
    WORD_CLASSIFIER['\n'] = .Newline
    WORD_CLASSIFIER['\r'] = .Newline
    seps := "`~!@#$%^&*()-=+[{]}\\|;:'\",.<>/?"
    for i in 0 ..< len(seps) {
        WORD_CLASSIFIER[seps[i]] = .Separator
    }
}

@(private)
Word_Forward :: struct {
    doc: Doc,
    offset: int,
    chunk: []u8,
    chunk_off: int,
}

@(private)
wf_read :: proc(n: ^Word_Forward) {
    n.chunk = doc_read_forward(n.doc, n.offset)
    n.chunk_off = 0
}

@(private)
wf_skip_newline :: proc(n: ^Word_Forward) {
    if len(n.chunk) == 0 do return
    if n.chunk[0] == '\n' {
        n.chunk_off = 1
    } else if n.chunk[0] == '\r' {
        rest := n.chunk[1:]
        if len(rest) == 0 {
            rest = doc_read_forward(n.doc, n.offset + 1)
        }
        if len(rest) > 0 && rest[0] == '\n' {
            n.offset += 1
            n.chunk = rest
            n.chunk_off = 1
        }
    }
}

@(private)
wf_skip_class :: proc(n: ^Word_Forward, cls: Char_Class) {
    for len(n.chunk) > 0 {
        for n.chunk_off < len(n.chunk) {
            if WORD_CLASSIFIER[n.chunk[n.chunk_off]] != cls do return
            n.chunk_off += 1
        }
        n.offset += len(n.chunk)
        wf_read(n)
    }
}

@(private)
wf_peek :: proc(n: ^Word_Forward, def: Char_Class) -> Char_Class {
    if n.chunk_off < len(n.chunk) {
        return WORD_CLASSIFIER[n.chunk[n.chunk_off]]
    }
    return def
}

@(private)
wf_offset :: proc(n: ^Word_Forward) -> int {
    return n.offset + n.chunk_off
}

word_forward :: proc(doc: Doc, offset: int) -> int {
    n := Word_Forward{doc = doc, offset = offset, chunk = nil, chunk_off = 0}
    wf_read(&n)
    wf_skip_newline(&n)
    wf_skip_class(&n, .Whitespace)
    cls := wf_peek(&n, .Whitespace)
    if cls == .Separator || cls == .Word {
        n.chunk_off += 1
        after := wf_offset(&n)
        wf_skip_class(&n, cls)
        if after == wf_offset(&n) && cls == .Separator {
            wf_skip_class(&n, .Word)
        }
    }
    return wf_offset(&n)
}

@(private)
Word_Backward :: struct {
    doc: Doc,
    offset: int,
    chunk: []u8,
    chunk_off: int,
}

@(private)
wb_read :: proc(n: ^Word_Backward) {
    n.chunk = doc_read_backward(n.doc, n.offset)
    n.chunk_off = len(n.chunk)
}

@(private)
wb_skip_newline :: proc(n: ^Word_Backward) {
    if n.chunk_off > 0 && n.chunk[n.chunk_off - 1] == '\n' {
        n.chunk_off -= 1
        if n.chunk_off == 0 {
            n.offset -= len(n.chunk)
            wb_read(n)
        }
    }
    if n.chunk_off > 0 && n.chunk[n.chunk_off - 1] == '\r' {
        n.chunk_off -= 1
    }
}

@(private)
wb_skip_class :: proc(n: ^Word_Backward, cls: Char_Class) {
    for len(n.chunk) > 0 {
        for n.chunk_off > 0 {
            if WORD_CLASSIFIER[n.chunk[n.chunk_off - 1]] != cls do return
            n.chunk_off -= 1
        }
        n.offset -= len(n.chunk)
        wb_read(n)
    }
}

@(private)
wb_peek :: proc(n: ^Word_Backward, def: Char_Class) -> Char_Class {
    if n.chunk_off > 0 {
        return WORD_CLASSIFIER[n.chunk[n.chunk_off - 1]]
    }
    return def
}

@(private)
wb_offset :: proc(n: ^Word_Backward) -> int {
    return n.offset - len(n.chunk) + n.chunk_off
}

word_backward :: proc(doc: Doc, offset: int) -> int {
    n := Word_Backward{doc = doc, offset = offset, chunk = nil, chunk_off = 0}
    wb_read(&n)
    wb_skip_newline(&n)
    wb_skip_class(&n, .Whitespace)
    cls := wb_peek(&n, .Whitespace)
    if cls == .Separator || cls == .Word {
        n.chunk_off -= 1
        after := wb_offset(&n)
        wb_skip_class(&n, cls)
        if after == wb_offset(&n) && cls == .Separator {
            wb_skip_class(&n, .Word)
        }
    }
    return wb_offset(&n)
}

word_select :: proc(doc: Doc, offset: int) -> (beg: int, end: int) {
    b := offset
    e := offset
    cls := Char_Class.Newline

    chunk := doc_read_forward(doc, e)
    if len(chunk) > 0 {
        cls = WORD_CLASSIFIER[chunk[0]]
        chunk_off := 0
        if cls != .Newline {
            for {
                chunk_off += 1
                e += 1
                if chunk_off >= len(chunk) {
                    chunk = doc_read_forward(doc, e)
                    chunk_off = 0
                    if len(chunk) == 0 do break
                }
                if WORD_CLASSIFIER[chunk[chunk_off]] != cls do break
            }
        }
    }

    chunk = doc_read_backward(doc, b)
    if len(chunk) > 0 {
        chunk_off := len(chunk)
        if cls == .Newline {
            cls = WORD_CLASSIFIER[chunk[chunk_off - 1]]
        }
        if cls != .Newline {
            for {
                if WORD_CLASSIFIER[chunk[chunk_off - 1]] != cls do break
                chunk_off -= 1
                b -= 1
                if chunk_off == 0 {
                    chunk = doc_read_backward(doc, b)
                    chunk_off = len(chunk)
                    if len(chunk) == 0 do break
                }
            }
        }
    }
    return b, e
}
