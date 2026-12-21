use std::fs::File;
use std::io::{self, BufRead, Write};
use std::path::Path;

use edit::buffer::{CursorMovement, MoveLineDirection, SearchOptions, TextBuffer};
use edit::document::ReadableDocument;
use edit::helpers::{CoordType, Point};
use edit::unicode::{MeasurementConfig, Cursor};

struct TbDoc<'a>(&'a TextBuffer);

impl ReadableDocument for TbDoc<'_> {
    fn read_forward(&self, off: usize) -> &[u8] {
        self.0.read_forward(off)
    }
    fn read_backward(&self, off: usize) -> &[u8] {
        self.0.read_backward(off)
    }
}

fn hex_encode(bytes: &[u8]) -> String {
    const H: &[u8; 16] = b"0123456789abcdef";
    let mut s = String::with_capacity(bytes.len() * 2);
    for &b in bytes {
        s.push(H[(b >> 4) as usize] as char);
        s.push(H[(b & 15) as usize] as char);
    }
    s
}

fn hex_decode(s: &str) -> Vec<u8> {
    let b = s.as_bytes();
    let mut out = Vec::with_capacity(b.len() / 2);
    let mut i = 0;
    while i + 1 < b.len() {
        let hi = (b[i] as char).to_digit(16).unwrap() as u8;
        let lo = (b[i + 1] as char).to_digit(16).unwrap() as u8;
        out.push((hi << 4) | lo);
        i += 2;
    }
    out
}

fn decode_arg(s: &str) -> Vec<u8> {
    if let Some(h) = s.strip_prefix("hex:") {
        hex_decode(h)
    } else {
        s.as_bytes().to_vec()
    }
}

fn parse_flags(s: &str) -> SearchOptions {
    SearchOptions {
        match_case: s.contains('m'),
        whole_word: s.contains('w'),
        use_regex: s.contains('r'),
    }
}

fn parse_movement(s: &str) -> CursorMovement {
    match s {
        "word" => CursorMovement::Word,
        _ => CursorMovement::Grapheme,
    }
}

fn parse_dir(s: &str) -> MoveLineDirection {
    match s {
        "up" => MoveLineDirection::Up,
        _ => MoveLineDirection::Down,
    }
}

fn static_encoding(s: &str) -> Option<&'static str> {
    match s {
        "UTF-8" => Some("UTF-8"),
        "UTF-8 BOM" => Some("UTF-8 BOM"),
        "UTF-16LE" => Some("UTF-16LE"),
        "UTF-16BE" => Some("UTF-16BE"),
        "UTF-32LE" => Some("UTF-32LE"),
        "UTF-32BE" => Some("UTF-32BE"),
        "GB18030" => Some("GB18030"),
        _ => None,
    }
}

fn extract_text(buf: &TextBuffer) -> Vec<u8> {
    let mut out = Vec::new();
    let mut off = 0;
    loop {
        let chunk = buf.read_forward(off);
        if chunk.is_empty() {
            break;
        }
        out.extend_from_slice(chunk);
        off += chunk.len();
    }
    out
}

fn print_state(buf: &TextBuffer, out: &mut impl Write) {
    let text = extract_text(buf);
    let (sel_kind, sel_beg, sel_end) = match buf.selection_range() {
        Some((b, e)) => (
            "range",
            format!("{},{}:{},{}", b.logical_pos.x, b.logical_pos.y, b.offset, b.logical_pos.x),
            format!("{}:{}", e.offset, e.logical_pos.y),
        ),
        None => ("none", String::new(), String::new()),
    };
    let sel = if sel_kind == "none" {
        "none".to_string()
    } else {
        // sort anchors for direction-independent output
        match buf.selection_range() {
            Some((b, e)) => format!(
                "{}:{}:{},{}:{}:{}",
                b.offset, b.logical_pos.x, b.logical_pos.y, e.offset, e.logical_pos.x, e.logical_pos.y
            ),
            None => "none".to_string(),
        }
    };
    let _ = sel_beg;
    let _ = sel_end;
    writeln!(
        out,
        "state text_hex={} len={} cursor_offset={} cursor_logical={},{} cursor_visual={},{} logical_lines={} visual_lines={} dirty={} crlf={} encoding={} wrap={} width={} tab_size={} indent_tabs={} overtype={} margin_width={} text_width={} selection={}",
        hex_encode(&text),
        text.len(),
        buf.cursor_offset(),
        buf.cursor_logical_pos().x,
        buf.cursor_logical_pos().y,
        buf.cursor_visual_pos().x,
        buf.cursor_visual_pos().y,
        buf.logical_line_count(),
        buf.visual_line_count(),
        buf.is_dirty() as u8,
        buf.is_crlf() as u8,
        buf.encoding(),
        buf.is_word_wrap_enabled() as u8,
        buf.text_width() + buf.margin_width(),
        buf.tab_size(),
        buf.indent_with_tabs() as u8,
        buf.is_overtype() as u8,
        buf.margin_width(),
        buf.text_width(),
        sel,
    )
    .unwrap();
}

fn wrap_column(buf: &TextBuffer) -> CoordType {
    if buf.is_word_wrap_enabled() && buf.text_width() >= 2 {
        buf.text_width()
    } else {
        0
    }
}

fn print_wrapmap(buf: &TextBuffer, out: &mut impl Write) {
    let doc = TbDoc(buf);
    let mut cfg = MeasurementConfig::new(&doc)
        .with_tab_size(buf.tab_size())
        .with_word_wrap_column(wrap_column(buf));
    let end = cfg.clone().goto_logical(Point::MAX);
    let visual_lines = end.visual_pos.y + 1;
    writeln!(out, "wrapmap visual_lines={} logical_lines={}", visual_lines, buf.logical_line_count()).unwrap();
    for y in 0..visual_lines {
        let mut c0 = MeasurementConfig::new(&doc)
            .with_tab_size(buf.tab_size())
            .with_word_wrap_column(wrap_column(buf));
        let beg = c0.goto_visual(Point { x: 0, y });
        let mut c1 = MeasurementConfig::new(&doc)
            .with_tab_size(buf.tab_size())
            .with_word_wrap_column(wrap_column(buf));
        let fin = c1.goto_visual(Point { x: CoordType::MAX, y });
        writeln!(
            out,
            "vline {} start_offset={} start_logical={},{} end_offset={} end_logical={},{} end_visual_x={}",
            y,
            beg.offset,
            beg.logical_pos.x,
            beg.logical_pos.y,
            fin.offset,
            fin.logical_pos.x,
            fin.logical_pos.y,
            fin.visual_pos.x,
        )
        .unwrap();
    }
    let _ = &mut cfg;
}

fn run_script(path: &Path, out: &mut impl Write) -> io::Result<()> {
    let file = File::open(path)?;
    let reader = io::BufReader::new(file);
    let mut buf = TextBuffer::new(false)?;
    buf.set_crlf(false);

    for line_res in reader.lines() {
        let line = line_res?;
        let line = line.trim_end_matches('\r');
        if line.trim().is_empty() || line.starts_with('#') {
            continue;
        }
        let parts: Vec<&str> = line.split(' ').collect();
        let cmd = parts[0];
        let mut err = false;
        match cmd {
            "new" => {
                buf = TextBuffer::new(false)?;
                buf.set_crlf(false);
            }
            "load_file" => {
                let path = parts[1];
                let enc = if parts.len() > 2 { static_encoding(parts[2]) } else { None };
                let mut f = File::open(path)?;
                match buf.read_file(&mut f, enc) {
                    Ok(()) => {}
                    Err(_) => err = true,
                }
            }
            "write_file" => {
                let mut f = File::create(parts[1])?;
                match buf.write_file(&mut f) {
                    Ok(()) => {}
                    Err(_) => err = true,
                }
            }
            "set" => {
                let k = parts[1];
                let v = parts[2];
                match k {
                    "crlf" => buf.set_crlf(v == "1"),
                    "final_newline" => buf.set_insert_final_newline(v == "1"),
                    "indent_tabs" => buf.set_indent_with_tabs(v == "1"),
                    "tab_size" => {
                        buf.set_tab_size(v.parse().unwrap());
                    }
                    "wrap" => buf.set_word_wrap(v == "1"),
                    "width" => {
                        buf.set_width(v.parse().unwrap());
                    }
                    "margin" => {
                        buf.set_margin_enabled(v == "1");
                    }
                    "overtype" => buf.set_overtype(v == "1"),
                    "encoding" => {
                        if let Some(e) = static_encoding(v) {
                            buf.set_encoding(e);
                        } else {
                            err = true;
                        }
                    }
                    _ => err = true,
                }
            }
            "normalize_newlines" => buf.normalize_newlines(parts[1] == "1"),
            "move" => match parts[1] {
                "offset" => buf.cursor_move_to_offset(parts[2].parse().unwrap()),
                "logical" => buf.cursor_move_to_logical(Point {
                    x: parts[2].parse().unwrap(),
                    y: parts[3].parse().unwrap(),
                }),
                "visual" => buf.cursor_move_to_visual(Point {
                    x: parts[2].parse().unwrap(),
                    y: parts[3].parse().unwrap(),
                }),
                "delta" => buf.cursor_move_delta(
                    parse_movement(parts[2]),
                    parts[3].parse().unwrap(),
                ),
                _ => err = true,
            },
            "select" => match parts[1] {
                "offset" => buf.selection_update_offset(parts[2].parse().unwrap()),
                "logical" => buf.selection_update_logical(Point {
                    x: parts[2].parse().unwrap(),
                    y: parts[3].parse().unwrap(),
                }),
                "visual" => buf.selection_update_visual(Point {
                    x: parts[2].parse().unwrap(),
                    y: parts[3].parse().unwrap(),
                }),
                "delta" => buf.selection_update_delta(
                    parse_movement(parts[2]),
                    parts[3].parse().unwrap(),
                ),
                "all" => buf.select_all(),
                "word" => buf.select_word(),
                "line" => buf.select_line(),
                "clear" => {
                    buf.clear_selection();
                }
                _ => err = true,
            },
            "insert" => buf.write_raw(&decode_arg(parts[1])),
            "insert_canon" => buf.write_canon(&decode_arg(parts[1])),
            "delete" => buf.delete(
                parse_movement(parts[1]),
                parts[2].parse().unwrap(),
            ),
            "backspace" => {
                let m = if parts.len() > 1 { parse_movement(parts[1]) } else { CursorMovement::Grapheme };
                buf.backspace_with_auto_unindent(m);
            }
            "indent" => buf.indent_change(parts[1].parse().unwrap()),
            "move_lines" => buf.move_selected_lines(parse_dir(parts[1])),
            "search_select" => {
                let pattern = String::from_utf8_lossy(&decode_arg(parts[1])).into_owned();
                let opts = parse_flags(parts.get(2).copied().unwrap_or(""));
                if buf.find_and_select(&pattern, opts).is_err() {
                    err = true;
                }
            }
            "search_replace" => {
                let pattern = String::from_utf8_lossy(&decode_arg(parts[1])).into_owned();
                let repl = decode_arg(parts[2]);
                let opts = parse_flags(parts.get(3).copied().unwrap_or(""));
                if buf.find_and_replace(&pattern, opts, &repl).is_err() {
                    err = true;
                }
            }
            "search_replace_all" => {
                let pattern = String::from_utf8_lossy(&decode_arg(parts[1])).into_owned();
                let repl = decode_arg(parts[2]);
                let opts = parse_flags(parts.get(3).copied().unwrap_or(""));
                if buf.find_and_replace_all(&pattern, opts, &repl).is_err() {
                    err = true;
                }
            }
            "undo" => buf.undo(),
            "redo" => buf.redo(),
            "mark_clean" => buf.mark_as_clean(),
            "mark_dirty" => buf.mark_as_dirty(),
            "state" => print_state(&buf, out),
            "wrapmap" => print_wrapmap(&buf, out),
            "dump" => {
                writeln!(out, "text {}", hex_encode(&extract_text(&buf))).unwrap();
            }
            "select_range" => {
                // not needed; kept for parity
            }
            _ => err = true,
        }
        if err {
            writeln!(out, "error {}", cmd).unwrap();
        }
    }
    Ok(())
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    if args.len() < 2 {
        eprintln!("usage: ref_driver script.txt");
        std::process::exit(2);
    }
    let mut out = io::BufWriter::new(io::stdout());
    if let Err(e) = run_script(Path::new(&args[1]), &mut out) {
        eprintln!("error: {e}");
        std::process::exit(1);
    }
    out.flush().unwrap();
}
