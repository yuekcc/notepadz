use std::fs;
use std::path::Path;
use std::time::Instant;

use edit::arena::{self, scratch_arena};
use edit::lsh;

fn main() {
    arena::init(64 * 1024 * 1024).unwrap();
    let dir = Path::new("Z:/playground/edit/assets/highlighting-tests");
    let mut files: Vec<_> = fs::read_dir(dir).unwrap().map(|e| e.unwrap().path()).collect();
    files.sort();
    let mut recognized = 0;
    let mut total_bytes = 0usize;
    let mut total_lines = 0usize;
    let mut total_ms = 0.0f64;
    let mut total_spans = 0usize;
    let iters = 20;
    for path in &files {
        let name = path.file_name().unwrap().to_string_lossy().to_string();
        let bytes = fs::read(path).unwrap();
        let lang = lsh::process_file_associations(lsh::FILE_ASSOCIATIONS, path);
        let Some(lang) = lang else {
            println!("MISS {} id=-", name);
            continue;
        };
        recognized += 1;
        let lines = bytes.iter().filter(|&&b| b == b'\n').count() as u64 + 1;
        let mut spans_total = 0usize;
        let mut ms = 0.0;
        for it in 0..iters {
            let t0 = Instant::now();
            let slice: &[u8] = bytes.as_slice();
            let mut h = lsh::Highlighter::new(&slice, lang);
            let mut spans = 0usize;
            loop {
                let scratch = scratch_arena(None);
                let res = h.parse_next_line(&scratch);
                if res.is_empty() {
                    // parse_next_line returns empty for empty lines too; detect EOF by checking offset? We'll stop after line count.
                }
                spans += res.len();
                // stop when logical_pos_y reaches number of lines
                if h.logical_pos_y() >= lines as isize {
                    break;
                }
            }
            if it == 0 {
                spans_total = spans;
                ms = t0.elapsed().as_secs_f64() * 1000.0;
            }
        }
        total_bytes += bytes.len();
        total_lines += lines as usize;
        total_ms += ms;
        total_spans += spans_total;
        println!(
            "OK {} lang={} bytes={} lines={} spans={} ms={:.3} per80={:.3}",
            name,
            lang.id,
            bytes.len(),
            lines,
            spans_total,
            ms,
            ms * 80.0 / lines as f64
        );
    }
    println!(
        "TOTAL files={} recognized={} bytes={} lines={} spans={} ms={:.3} per80={:.3}",
        files.len(),
        recognized,
        total_bytes,
        total_lines,
        total_spans,
        total_ms,
        total_ms * 80.0 / total_lines as f64
    );
}
