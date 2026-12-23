package unicode_gen

import "core:encoding/xml"
import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:time"

Character_Width :: enum u32 {
	ZeroWidth,
	Narrow,
	Wide,
	Ambiguous,
}

// 顺序必须与 JOIN_RULES_GRAPHEME_CLUSTER 的索引一致。
Cluster_Break :: enum u32 {
	Other,
	CR,
	LF,
	Control,
	Extend,
	RI,
	Prepend,
	HangulL,
	HangulV,
	HangulT,
	HangulLV,
	HangulLVT,
	InCBLinker,
	InCBConsonant,
	ExtPic,
	ZWJ,
}

Cluster_Break_Ext :: enum u32 {
	ControlTab = 1,
}

// 顺序必须与 JOIN_RULES_LINE_BREAK 的索引一致。
Line_Break :: enum u32 {
	Other,
	WordJoiner,
	ZeroWidthSpace,
	Glue,
	Space,
	BreakAfter,
	BreakBefore,
	Hyphen,
	ClosePunctuation,
	CloseParenthesis_EA,
	CloseParenthesis_NotEA,
	Exclamation,
	Inseparable,
	Nonstarter,
	OpenPunctuation_EA,
	OpenPunctuation_NotEA,
	Quotation,
	InfixNumericSeparator,
	Numeric,
	PostfixNumeric,
	PrefixNumeric,
	SymbolsAllowingBreakAfter,
	Alphabetic,
	Ideographic,
	StartOfText,
}

Language :: enum {
	C,
	Rust,
	Odin,
}

Bit_Packing :: struct {
	mask_cluster_break:     u32,
	mask_cluster_break_ext: u32,
	mask_line_break:        u32,
	mask_character_width:   u32,

	shift_cluster_break:     u32,
	shift_cluster_break_ext: u32,
	shift_line_break:        u32,
	shift_character_width:   u32,
}

bit_packing_new :: proc(line_breaks: bool, extended: bool) -> Bit_Packing {
	cb_width: u32 = extended ? 5 : 4
	cb_ext_width: u32 = extended ? 1 : 0
	lb_width: u32 = line_breaks ? 5 : 0
	cw_width: u32 = 3

	return Bit_Packing{
		mask_cluster_break = (1 << cb_width) - 1,
		mask_cluster_break_ext = (1 << cb_ext_width) - 1,
		mask_line_break = (1 << lb_width) - 1,
		mask_character_width = (1 << cw_width) - 1,
		shift_cluster_break = 0,
		shift_cluster_break_ext = cb_width,
		shift_line_break = cb_width + cb_ext_width,
		shift_character_width = cb_width + cb_ext_width + lb_width,
	}
}

trie_type_new :: proc(p: Bit_Packing, cb: Cluster_Break, lb: Line_Break, cw: Character_Width) -> u32 {
	cbv := u32(cb)
	lbv := u32(lb)
	cwv := u32(cw)
	assert(cbv <= p.mask_cluster_break)
	assert(lbv <= p.mask_line_break)
	assert(cwv <= p.mask_character_width)
	return (cbv << p.shift_cluster_break) | (lbv << p.shift_line_break) | (cwv << p.shift_character_width)
}

change_cluster_break_ext :: proc(v: u32, p: Bit_Packing, cbe: Cluster_Break_Ext) -> u32 {
	mask := p.mask_cluster_break_ext
	shift := p.shift_cluster_break_ext
	cbev := u32(cbe)
	assert(cbev <= mask)
	return (v & ~(mask << shift)) | (cbev << shift)
}

change_width :: proc(v: u32, p: Bit_Packing, cw: Character_Width) -> u32 {
	mask := p.mask_character_width
	shift := p.shift_character_width
	cwv := u32(cw)
	assert(cwv <= mask)
	return (v & ~(mask << shift)) | (cwv << shift)
}

Ucd :: struct {
	description: string,
	values:      []u32,
	packing:     Bit_Packing,
}

Stage :: struct {
	values: []u32,
	index:  int,
	shift:  int,
	mask:   int,
	bits:   int,
}

Trie :: struct {
	stages:     [dynamic]Stage,
	total_size: int,
}

Output :: struct {
	arg_lang:         Language,
	arg_extended:     bool,
	arg_no_ambiguous: bool,
	arg_line_breaks:  bool,
	input_path:       string,

	ucd:          Ucd,
	trie:         Trie,
	rules_gc:     [2][16]u32,
	rules_lb:     [25]u32,
	rules_lb_len: int,
	total_size:   int,
}

Ucd_Attributes :: struct {
	general_category:       string,
	line_break:             string,
	grapheme_cluster_break: string,
	indic_conjunct_break:   string,
	extended_pictographic:  string,
	east_asian:             string,
}

HELP :: `Usage: grapheme-table-gen [options...] <ucd.nounihan.grouped.xml>
  -h, --help            Prints help information
  --lang=<c|rust|odin>  Output language (default: c)
  --extended            Expose a start-of-text property for kick-starting the segmentation
                        Expose tab and linefeed as grapheme cluster properties
  --no-ambiguous        Treat all ambiguous characters as narrow
  --line-breaks         Store and expose line break information

Download ucd.nounihan.grouped.xml at:
  https://www.unicode.org/Public/UCD/latest/ucdxml/ucd.nounihan.grouped.zip
`

args_string :: proc(out: ^Output) -> string {
	b := strings.builder_make()
	switch out.arg_lang {
	case .C:
		strings.write_string(&b, "--lang=c")
	case .Rust:
		strings.write_string(&b, "--lang=rust")
	case .Odin:
		strings.write_string(&b, "--lang=odin")
	}
	if out.arg_extended {
		strings.write_string(&b, " --extended")
	}
	if out.arg_no_ambiguous {
		strings.write_string(&b, " --no-ambiguous")
	}
	if out.arg_line_breaks {
		strings.write_string(&b, " --line-breaks")
	}
	return strings.to_string(b)
}

find_child_element :: proc(doc: ^xml.Document, parent: xml.Element_ID, ident: string) -> (xml.Element_ID, bool) {
	el := doc.elements[parent]
	for v in el.value {
		switch child in v {
		case string:
			continue
		case xml.Element_ID:
			c := doc.elements[child]
			if c.kind == .Element && c.ident == ident {
				return child, true
			}
		}
	}
	return 0, false
}

element_text :: proc(doc: ^xml.Document, id: xml.Element_ID) -> string {
	for v in doc.elements[id].value {
		switch s in v {
		case string:
			return s
		case xml.Element_ID:
		}
	}
	return ""
}

attr_or :: proc(doc: ^xml.Document, id: xml.Element_ID, key: string, fallback: string) -> string {
	val, found := xml.find_attribute_val_by_key(doc, id, key)
	if found {
		return val
	}
	return fallback
}

extract_attributes :: proc(doc: ^xml.Document, id: xml.Element_ID, default: Ucd_Attributes) -> Ucd_Attributes {
	return Ucd_Attributes{
		general_category = attr_or(doc, id, "gc", default.general_category),
		line_break = attr_or(doc, id, "lb", default.line_break),
		grapheme_cluster_break = attr_or(doc, id, "GCB", default.grapheme_cluster_break),
		indic_conjunct_break = attr_or(doc, id, "InCB", default.indic_conjunct_break),
		extended_pictographic = attr_or(doc, id, "ExtPict", default.extended_pictographic),
		east_asian = attr_or(doc, id, "ea", default.east_asian),
	}
}

parse_hex :: proc(s: string) -> int {
	v, ok := strconv.parse_uint(s, 16)
	assert(ok)
	return int(v)
}

extract_values_from_ucd :: proc(doc: ^xml.Document, out: ^Output) -> (ucd: Ucd, ok: bool) {
	packing := bit_packing_new(out.arg_line_breaks, out.arg_extended)
	ambiguous_value := Character_Width.Narrow if out.arg_no_ambiguous else Character_Width.Ambiguous

	values := make([]u32, 1114112)
	default_value := trie_type_new(packing, .Other, .Other, .Narrow)
	for i in 0..<len(values) {
		values[i] = default_value
	}

	description_id, description_ok := find_child_element(doc, 0, "description")
	if !description_ok {
		fmt.eprintln("missing ucd description")
		return {}, false
	}
	repertoire_id, repertoire_ok := find_child_element(doc, 0, "repertoire")
	if !repertoire_ok {
		fmt.eprintln("missing ucd repertoire")
		return {}, false
	}
	description := element_text(doc, description_id)

	default_attributes := Ucd_Attributes{}

	for gv in doc.elements[repertoire_id].value {
		switch group_id in gv {
		case string:
			continue
		case xml.Element_ID:
			group := doc.elements[group_id]
			if group.kind != .Element {
				continue
			}
			group_attributes := extract_attributes(doc, group_id, default_attributes)

			for cv in group.value {
				switch char_id in cv {
				case string:
					continue
				case xml.Element_ID:
					char_el := doc.elements[char_id]
					if char_el.kind != .Element {
						continue
					}
					attrs := extract_attributes(doc, char_id, group_attributes)

					cp_val, has_cp := xml.find_attribute_val_by_key(doc, char_id, "cp")
					first, last: int
					if has_cp {
						first = parse_hex(cp_val)
						last = first
					} else {
						first_str := attr_or(doc, char_id, "first-cp", "0")
						last_str := attr_or(doc, char_id, "last-cp", "0")
						first = parse_hex(first_str)
						last = parse_hex(last_str)
					}

					cb: Cluster_Break
					switch attrs.grapheme_cluster_break {
					case "XX":
						cb = .Other
					case "CR":
						cb = .CR
					case "LF":
						cb = .LF
					case "CN":
						cb = .Control
					case "EX", "SM":
						cb = .Extend
					case "PP":
						cb = .Prepend
					case "ZWJ":
						cb = .ZWJ
					case "RI":
						cb = .RI
					case "L":
						cb = .HangulL
					case "V":
						cb = .HangulV
					case "T":
						cb = .HangulT
					case "LV":
						cb = .HangulLV
					case "LVT":
						cb = .HangulLVT
					case:
						fmt.eprintf("Unrecognized GCB=%s for U+%04X to U+%04X\n", attrs.grapheme_cluster_break, first, last)
						return {}, false
					}

					if attrs.extended_pictographic == "Y" {
						if cb != .Other {
							fmt.eprintf("Unexpected GCB=%s with ExtPict=Y for U+%04X to U+%04X\n", attrs.grapheme_cluster_break, first, last)
							return {}, false
						}
						cb = .ExtPic
					}

					if attrs.indic_conjunct_break != "None" && attrs.indic_conjunct_break != "Extend" {
						if cb != .Other && cb != .Extend {
							fmt.eprintf("Unexpected GCB=%s with InCB=%s for U+%04X to U+%04X\n", attrs.grapheme_cluster_break, attrs.indic_conjunct_break, first, last)
							return {}, false
						}
						switch attrs.indic_conjunct_break {
						case "Linker":
							cb = .InCBLinker
						case "Consonant":
							cb = .InCBConsonant
						case:
							fmt.eprintf("Unrecognized InCB=%s for U+%04X to U+%04X\n", attrs.indic_conjunct_break, first, last)
							return {}, false
						}
					}

					cw: Character_Width
					switch attrs.east_asian {
					case "N", "Na", "H":
						cw = .Narrow
					case "F", "W":
						cw = .Wide
					case "A":
						cw = ambiguous_value
					case:
						fmt.eprintf("Unrecognized ea=%s for U+%04X to U+%04X\n", attrs.east_asian, first, last)
						return {}, false
					}

					switch attrs.general_category {
					case "Cf":
						if cb == .Control {
							cb = .Extend
							cw = .ZeroWidth
						} else {
							cw = .ZeroWidth
						}
					case "Me", "Mn":
						cw = .ZeroWidth
					}

					lb: Line_Break = .Other
					if out.arg_line_breaks {
						lb_ea := attrs.east_asian == "F" || attrs.east_asian == "W" || attrs.east_asian == "H"
						switch attrs.line_break {
						case "WJ":
							lb = .WordJoiner
						case "ZW":
							lb = .ZeroWidthSpace
						case "GL":
							lb = .Glue
						case "SP":
							lb = .Space
						case "BA":
							lb = .BreakAfter
						case "BB":
							lb = .BreakBefore
						case "HY":
							lb = .Hyphen
						case "CL":
							lb = .ClosePunctuation
						case "CP":
							lb = .CloseParenthesis_EA if lb_ea else .CloseParenthesis_NotEA
						case "EX":
							lb = .Exclamation
						case "IN":
							lb = .Inseparable
						case "NS":
							lb = .Nonstarter
						case "OP":
							lb = .OpenPunctuation_EA if lb_ea else .OpenPunctuation_NotEA
						case "QU":
							lb = .Quotation
						case "IS":
							lb = .InfixNumericSeparator
						case "NU":
							lb = .Numeric
						case "PO":
							lb = .PostfixNumeric
						case "PR":
							lb = .PrefixNumeric
						case "SY":
							lb = .SymbolsAllowingBreakAfter
						case "AL", "HL":
							lb = .Alphabetic
						case "ID", "EB", "EM":
							lb = .Ideographic
						case:
							lb = .Other
						}
					}

					fill := trie_type_new(packing, cb, lb, cw)
					for cp in first..=last {
						values[cp] = fill
					}
				}
			}
		}
	}

	if out.arg_extended {
		values['\t'] = change_cluster_break_ext(values['\t'], packing, .ControlTab)
	}

	values[0x00AD] = change_width(values[0x00AD], packing, .Narrow)

	narrow_other := trie_type_new(packing, .Other, .Other, .Narrow)
	for cp in 0x2500..=0x259F {
		values[cp] = narrow_other
	}

	values[0xFE0F] = change_width(values[0xFE0F], packing, .Wide)

	return Ucd{description = description, values = values, packing = packing}, true
}

hash_chunk :: proc(chunk: []u32) -> u64 {
	h := u64(14695981039346656037)
	for v in chunk {
		h = (h ~ u64(v)) * 1099511628211
	}
	return h
}

chunks_equal :: proc(a, b: []u32) -> bool {
	if len(a) != len(b) {
		return false
	}
	for i in 0..<len(a) {
		if a[i] != b[i] {
			return false
		}
	}
	return true
}

find_existing :: proc(haystack: []u32, needle: []u32) -> (int, bool) {
	if len(needle) > len(haystack) {
		return 0, false
	}
	limit := len(haystack) - len(needle)
	for i in 0..=limit {
		if chunks_equal(haystack[i:i + len(needle)], needle) {
			return i, true
		}
	}
	return 0, false
}

measure_overlap :: proc(prev: []u32, next: []u32) -> int {
	n := min(len(prev), len(next))
	for i := n - 1; i >= 0; i -= 1 {
		if chunks_equal(prev[len(prev) - i:], next[:i]) {
			return i
		}
	}
	return 0
}

destroy_trie :: proc(t: ^Trie) {
	for s in t.stages {
		delete(s.values)
	}
	delete(t.stages)
}

build_trie :: proc(values: []u32, shifts: []int) -> Trie {
	uncompressed := values
	cumulative_shift := 0
	raw_stages := make([dynamic]Stage, 0, len(shifts) + 1)

	for shift, si in shifts {
		chunk_size := 1 << uint(shift)
		compressed := make([dynamic]u32, 0, 4096)
		offsets := make([dynamic]u32, 0, len(uncompressed) / chunk_size + 1)
		cache := make(map[u64][dynamic]u32)

		off := 0
		for off < len(uncompressed) {
			end := min(off + chunk_size, len(uncompressed))
			chunk := uncompressed[off:end]
			offset: u32

			if si == 0 && off < 0x80 {
				append(&compressed, ..chunk)
				offset = u32(len(compressed) - len(chunk))
			} else {
				h := hash_chunk(chunk)
				found := false
				if list, exists := cache[h]; exists {
					for cached in list {
						start := int(cached)
						if start + len(chunk) <= len(compressed) && chunks_equal(compressed[start:start + len(chunk)], chunk) {
							offset = cached
							found = true
							break
						}
					}
				}
				if !found {
					if existing, has := find_existing(compressed[:], chunk); has {
						offset = u32(existing)
					} else {
						overlap := measure_overlap(compressed[:], chunk)
						append(&compressed, ..chunk[overlap:])
						offset = u32(len(compressed) - len(chunk))
					}
					list := cache[h]
					append(&list, offset)
					cache[h] = list
				}
			}

			append(&offsets, offset)
			off = end
		}

		for _, list in cache {
			delete(list)
		}
		delete(cache)

		append(&raw_stages, Stage{
			values = compressed[:],
			index = len(shifts) - len(raw_stages),
			shift = cumulative_shift,
			mask = chunk_size - 1,
		})

		uncompressed = offsets[:]
		cumulative_shift += shift
	}

	append(&raw_stages, Stage{
		values = uncompressed,
		index = 0,
		shift = cumulative_shift,
		mask = max(int),
	})

	// 反转
	for i := 0; i < len(raw_stages) / 2; i += 1 {
		j := len(raw_stages) - 1 - i
		raw_stages[i], raw_stages[j] = raw_stages[j], raw_stages[i]
	}

	total_size := 0
	for &stage in raw_stages {
		max_val: u32 = 0
		for v in stage.values {
			if v > max_val {
				max_val = v
			}
		}
		if max_val < 0x100 {
			stage.bits = 8
		} else if max_val < 0x10000 {
			stage.bits = 16
		} else {
			stage.bits = 32
		}
		total_size += (stage.bits / 8) * len(stage.values)
	}

	return Trie{stages = raw_stages, total_size = total_size}
}

build_best_trie :: proc(values: []u32) -> Trie {
	min_shift := 2
	max_shift := 8
	stages_count := 4
	depth := stages_count - 1
	delta := max_shift - min_shift + 1

	total := 1
	for _ in 0..<depth {
		total *= delta
	}

	shifts: [3]int
	best_shifts: [3]int
	best_size := max(int)

	for i in 0..<total {
		idx := i
		for d in 0..<depth {
			shifts[d] = min_shift + (idx % delta)
			idx /= delta
		}
		t := build_trie(values, shifts[:])
		if t.total_size < best_size {
			best_size = t.total_size
			copy(best_shifts[:], shifts[:])
		}
		dt := t
		destroy_trie(&dt)
	}

	return build_trie(values, best_shifts[:])
}

prepare_rules_row :: proc(row: []i32, bit_width: int, non_joiner_value: i32) -> u32 {
	acc: u32 = 0
	for value, trail in row {
		v := non_joiner_value if value < 0 else value
		acc |= u32(v) << uint(trail * bit_width)
	}
	return acc
}

write_hex_digits :: proc(b: ^strings.Builder, value: u32, digits: int) {
	for i := digits - 1; i >= 0; i -= 1 {
		d := (value >> uint(i * 4)) & 0xf
		strings.write_byte(b, d < 10 ? '0' + u8(d) : 'a' + u8(d - 10))
	}
}

write_binary_digits :: proc(b: ^strings.Builder, value: u32) {
	for i := 31; i >= 0; i -= 1 {
		strings.write_byte(b, '0' + u8((value >> uint(i)) & 1))
	}
}

write_stage_values :: proc(b: ^strings.Builder, stage: ^Stage) {
	width := 16
	if stage.index != 0 {
		width = stage.mask + 1
	}
	digits := stage.bits / 4
	for value, j in stage.values {
		if j % width == 0 {
			strings.write_string(b, "\n   ")
		}
		strings.write_string(b, " 0x")
		write_hex_digits(b, value, digits)
		strings.write_byte(b, ',')
	}
}

write_header :: proc(b: ^strings.Builder, out: ^Output) {
	ts, ts_ok := time.time_to_rfc3339(time.now(), 0, false)
	assert(ts_ok)
	args := args_string(out)
	fmt.sbprintf(b, "// BEGIN: Generated by grapheme-table-gen on %s, from %s, with %s, %d bytes\n", ts, out.ucd.description, args, out.total_size)
}

generate_c :: proc(out: ^Output) -> string {
	b := strings.builder_make()

	write_header(&b, out)
	strings.write_string(&b, "// clang-format off\n")

	for &stage in out.trie.stages {
		fmt.sbprintf(&b, "static const uint%d_t s_stage%d[] = {{", stage.bits, stage.index)
		write_stage_values(&b, &stage)
		strings.write_string(&b, "\n};\n")
	}

	fmt.sbprintf(&b, "static const uint32_t s_grapheme_cluster_join_rules[%d][%d] = {{\n", len(out.rules_gc), len(out.rules_gc[0]))
	for table in out.rules_gc {
		strings.write_string(&b, "    {\n")
		for r in table {
			strings.write_string(&b, "        0b")
			write_binary_digits(&b, r)
			strings.write_string(&b, ",\n")
		}
		strings.write_string(&b, "    },\n")
	}
	strings.write_string(&b, "};\n")

	if out.arg_line_breaks {
		fmt.sbprintf(&b, "static const uint32_t s_line_break_join_rules[%d] = {{\n", out.rules_lb_len)
		for i in 0..<out.rules_lb_len {
			strings.write_string(&b, "    0b")
			write_binary_digits(&b, out.rules_lb[i])
			strings.write_string(&b, ",\n")
		}
		strings.write_string(&b, "};\n")
	}

	last := len(out.trie.stages) - 1
	strings.write_string(&b, "inline int ucd_grapheme_cluster_lookup(const uint32_t cp)\n{\n    if (cp < 0x80) {\n")
	fmt.sbprintf(&b, "        return s_stage%d[cp];\n    }}\n", last)
	for &stage in out.trie.stages {
		if stage.index == 0 {
			fmt.sbprintf(&b, "    const uint%d_t s0 = s_stage0[cp >> %d];\n", stage.bits, stage.shift)
		} else {
			fmt.sbprintf(&b, "    const uint%d_t s%d = s_stage%d[s%d + ((cp >> %d) & %d)];\n", stage.bits, stage.index, stage.index, stage.index - 1, stage.shift, stage.mask)
		}
	}
	fmt.sbprintf(&b, "        return s%d;\n}}\n", last)

	fmt.sbprintf(&b, "inline int ucd_grapheme_cluster_joins(const int state, const int lead, const int trail)\n{{\n    const int l = lead & %d;\n    const int t = trail & %d;\n    return (s_grapheme_cluster_join_rules[state][l] >> (t * 2)) & 3;\n}}\n", out.ucd.packing.mask_cluster_break, out.ucd.packing.mask_cluster_break)
	strings.write_string(&b, "inline bool ucd_grapheme_cluster_joins_done(const int state)\n{\n    return state == 3;\n}\n")

	if out.arg_no_ambiguous {
		fmt.sbprintf(&b, "inline int ucd_grapheme_cluster_character_width(const int val)\n{{\n    return val >> %d;\n}}\n", out.ucd.packing.shift_character_width)
	} else {
		fmt.sbprintf(&b, "inline int ucd_grapheme_cluster_character_width(const int val, int ambiguous_width)\n{{\n    int w = val >> %d;\n    if (w == 3) {{\n        w = ambiguous_width;\n    }}\n    return w;\n}}\n", out.ucd.packing.shift_character_width)
	}

	if out.arg_line_breaks {
		fmt.sbprintf(&b, "inline bool ucd_line_break_joins(const int lead, const int trail)\n{{\n    const int l = (lead >> %d) & %d;\n    const int t = (trail >> %d) & %d;\n    return (s_line_break_join_rules[l] >> t) & 1;\n}}\n", out.ucd.packing.shift_line_break, out.ucd.packing.mask_line_break, out.ucd.packing.shift_line_break, out.ucd.packing.mask_line_break)
	}

	if out.arg_extended {
		sot := trie_type_new(out.ucd.packing, .Control, .StartOfText, .ZeroWidth)
		tab := out.ucd.values['\t']
		lf := out.ucd.values['\n']
		fmt.sbprintf(&b, "inline int ucd_start_of_text_properties()\n{{\n    return 0x%x;\n}}\ninline int ucd_tab_properties()\n{{\n    return 0x%x;\n}}\ninline int ucd_linefeed_properties()\n{{\n    return 0x%x;\n}}\n", sot, tab, lf)
	}

	strings.write_string(&b, "// clang-format on\n// END: Generated by grapheme-table-gen\n")
	return strings.to_string(b)
}

generate_rust :: proc(out: ^Output) -> string {
	b := strings.builder_make()

	write_header(&b, out)

	for &stage in out.trie.stages {
		fmt.sbprintf(&b, "#[rustfmt::skip]\nconst STAGE%d: [u%d; %d] = [", stage.index, stage.bits, len(stage.values))
		write_stage_values(&b, &stage)
		strings.write_string(&b, "\n];\n")
	}

	fmt.sbprintf(&b, "#[rustfmt::skip]\nconst GRAPHEME_JOIN_RULES: [[u32; %d]; %d] = [\n", len(out.rules_gc[0]), len(out.rules_gc))
	for table in out.rules_gc {
		strings.write_string(&b, "    [\n")
		for r in table {
			strings.write_string(&b, "        0b")
			write_binary_digits(&b, r)
			strings.write_string(&b, ",\n")
		}
		strings.write_string(&b, "    ],\n")
	}
	strings.write_string(&b, "];\n")

	if out.arg_line_breaks {
		fmt.sbprintf(&b, "#[rustfmt::skip]\nconst LINE_BREAK_JOIN_RULES: [u32; %d] = [\n", out.rules_lb_len)
		for i in 0..<out.rules_lb_len {
			strings.write_string(&b, "    0b")
			write_binary_digits(&b, out.rules_lb[i])
			strings.write_string(&b, ",\n")
		}
		strings.write_string(&b, "];\n")
	}

	last := len(out.trie.stages) - 1
	strings.write_string(&b, "#[inline(always)]\npub fn ucd_grapheme_cluster_lookup(cp: char) -> usize {\n    unsafe {\n        let cp = cp as usize;\n        if cp < 0x80 {\n")
	fmt.sbprintf(&b, "            return STAGE%d[cp] as usize;\n        }}\n", last)
	for &stage in out.trie.stages {
		if stage.index == 0 {
			fmt.sbprintf(&b, "        let s = *STAGE%d.get_unchecked(cp >> %d) as usize;\n", stage.index, stage.shift)
		} else if stage.index != last {
			fmt.sbprintf(&b, "        let s = *STAGE%d.get_unchecked(s + ((cp >> %d) & %d)) as usize;\n", stage.index, stage.shift, stage.mask)
		} else {
			fmt.sbprintf(&b, "        *STAGE%d.get_unchecked(s + (cp & %d)) as usize\n", stage.index, stage.mask)
		}
	}
	strings.write_string(&b, "    }\n}\n")

	fmt.sbprintf(&b, "#[inline(always)]\npub fn ucd_grapheme_cluster_joins(state: u32, lead: usize, trail: usize) -> u32 {{\n    unsafe {{\n        let l = lead & %d;\n        let t = trail & %d;\n        let s = GRAPHEME_JOIN_RULES.get_unchecked(state as usize);\n        (s[l] >> (t * 2)) & 3\n    }}\n}}\n", out.ucd.packing.mask_cluster_break, out.ucd.packing.mask_cluster_break)
	strings.write_string(&b, "#[inline(always)]\npub fn ucd_grapheme_cluster_joins_done(state: u32) -> bool {\n    state == 3\n}\n")

	if out.arg_no_ambiguous {
		fmt.sbprintf(&b, "#[inline(always)]\npub fn ucd_grapheme_cluster_character_width(val: usize) -> usize {{\n    val >> %d\n}}\n", out.ucd.packing.shift_character_width)
	} else {
		fmt.sbprintf(&b, "#[inline(always)]\npub fn ucd_grapheme_cluster_character_width(val: usize, ambiguous_width: usize) -> usize {{\n    let mut w = val >> %d;\n    if w > 2 {{\n        cold_path();\n        w = ambiguous_width;\n    }}\n    w\n}}\n", out.ucd.packing.shift_character_width)
	}

	if out.arg_line_breaks {
		fmt.sbprintf(&b, "#[inline(always)]\npub fn ucd_line_break_joins(lead: usize, trail: usize) -> bool {{\n    unsafe {{\n        let l = (lead >> %d) & %d;\n        let t = (trail >> %d) & %d;\n        let s = *LINE_BREAK_JOIN_RULES.get_unchecked(l);\n        ((s >> t) & 1) != 0\n    }}\n}}\n", out.ucd.packing.shift_line_break, out.ucd.packing.mask_line_break, out.ucd.packing.shift_line_break, out.ucd.packing.mask_line_break)
	}

	if out.arg_extended {
		sot := trie_type_new(out.ucd.packing, .Control, .StartOfText, .ZeroWidth)
		tab := out.ucd.values['\t']
		lf := out.ucd.values['\n']
		fmt.sbprintf(&b, "#[inline(always)]\npub fn ucd_start_of_text_properties() -> usize {{\n    0x%x\n}}\n#[inline(always)]\npub fn ucd_tab_properties() -> usize {{\n    0x%x\n}}\n#[inline(always)]\npub fn ucd_linefeed_properties() -> usize {{\n    0x%x\n}}\n", sot, tab, lf)
	}

	if !out.arg_no_ambiguous {
		strings.write_string(&b, "#[cold]\n#[inline(always)]\nfn cold_path() {}\n")
	}

	strings.write_string(&b, "// END: Generated by grapheme-table-gen\n")
	return strings.to_string(b)
}

generate_odin :: proc(out: ^Output) -> string {
	b := strings.builder_make()

	write_header(&b, out)
	strings.write_string(&b, "package edit_core\n\n")

	for &stage in out.trie.stages {
		ty := "u8"
		switch stage.bits {
		case 8:
			ty = "u8"
		case 16:
			ty = "u16"
		case 32:
			ty = "u32"
		case:
			assert(false)
		}
		fmt.sbprintf(&b, "@(private)\nSTAGE%d := [%d]%s {{\n", stage.index, len(stage.values), ty)
		write_stage_values(&b, &stage)
		strings.write_string(&b, "\n}\n")
	}

	fmt.sbprintf(&b, "@(private)\nGRAPHEME_JOIN_RULES := [%d][%d]u32 {{\n", len(out.rules_gc), len(out.rules_gc[0]))
	for table in out.rules_gc {
		strings.write_string(&b, "    {\n")
		for r in table {
			strings.write_string(&b, "        0b")
			write_binary_digits(&b, r)
			strings.write_string(&b, ",\n")
		}
		strings.write_string(&b, "    },\n")
	}
	strings.write_string(&b, "}\n")

	if out.arg_line_breaks {
		fmt.sbprintf(&b, "@(private)\nLINE_BREAK_JOIN_RULES := [%d]u32 {{\n", out.rules_lb_len)
		for i in 0..<out.rules_lb_len {
			strings.write_string(&b, "    0b")
			write_binary_digits(&b, out.rules_lb[i])
			strings.write_string(&b, ",\n")
		}
		strings.write_string(&b, "}\n")
	}

	last := len(out.trie.stages) - 1
	strings.write_string(&b, "ucd_grapheme_cluster_lookup :: proc(cp: rune) -> int {\n    n := int(cp)\n    if n < 0x80 {\n")
	fmt.sbprintf(&b, "        return int(STAGE%d[n])\n    }}\n", last)
	for &stage in out.trie.stages {
		if stage.index == 0 {
			fmt.sbprintf(&b, "    s := int(STAGE%d[n >> %d])\n", stage.index, stage.shift)
		} else if stage.index != last {
			fmt.sbprintf(&b, "    s = int(STAGE%d[s + ((n >> %d) & %d)])\n", stage.index, stage.shift, stage.mask)
		} else {
			fmt.sbprintf(&b, "    return int(STAGE%d[s + (n & %d)])\n", stage.index, stage.mask)
		}
	}
	strings.write_string(&b, "}\n\n")

	fmt.sbprintf(&b, "ucd_grapheme_cluster_joins :: proc(state: u32, lead: int, trail: int) -> u32 {{\n    l := lead & %d\n    t := trail & %d\n    s := GRAPHEME_JOIN_RULES[state]\n    return (s[l] >> uint(t * 2)) & 3\n}}\n\nucd_grapheme_cluster_joins_done :: proc(state: u32) -> bool {{\n    return state == 3\n}}\n\n", out.ucd.packing.mask_cluster_break, out.ucd.packing.mask_cluster_break)

	if out.arg_no_ambiguous {
		fmt.sbprintf(&b, "ucd_grapheme_cluster_character_width :: proc(val: int) -> int {{\n    return val >> %d\n}}\n\n", out.ucd.packing.shift_character_width)
	} else {
		fmt.sbprintf(&b, "ucd_grapheme_cluster_character_width :: proc(val: int, ambiguous_width: int) -> int {{\n    w := val >> %d\n    if w > 2 {{\n        return ambiguous_width\n    }}\n    return w\n}}\n\n", out.ucd.packing.shift_character_width)
	}

	if out.arg_line_breaks {
		fmt.sbprintf(&b, "ucd_line_break_joins :: proc(lead: int, trail: int) -> bool {{\n    l := (lead >> %d) & %d\n    t := (trail >> %d) & %d\n    s := LINE_BREAK_JOIN_RULES[l]\n    return ((s >> uint(t)) & 1) != 0\n}}\n\n", out.ucd.packing.shift_line_break, out.ucd.packing.mask_line_break, out.ucd.packing.shift_line_break, out.ucd.packing.mask_line_break)
	}

	if out.arg_extended {
		sot := trie_type_new(out.ucd.packing, .Control, .StartOfText, .ZeroWidth)
		tab := out.ucd.values['\t']
		lf := out.ucd.values['\n']
		fmt.sbprintf(&b, "ucd_start_of_text_properties :: proc() -> int {{\n    return 0x%x\n}}\nucd_tab_properties :: proc() -> int {{\n    return 0x%x\n}}\nucd_linefeed_properties :: proc() -> int {{\n    return 0x%x\n}}\n\n", sot, tab, lf)
	}

	strings.write_string(&b, "// END: Generated by grapheme-table-gen\n")
	return strings.to_string(b)
}

main :: proc() {
	out: Output

	for i := 1; i < len(os.args); i += 1 {
		a := os.args[i]
		if a == "-h" || a == "--help" {
			fmt.eprint(HELP)
			return
		} else if strings.has_prefix(a, "--lang=") {
			val := a[len("--lang="):]
			switch val {
			case "c":
				out.arg_lang = .C
			case "rust":
				out.arg_lang = .Rust
			case "odin":
				out.arg_lang = .Odin
			case:
				fmt.eprintf("invalid language: \"%s\"\n", val)
				os.exit(1)
			}
		} else if a == "--lang" {
			if i + 1 >= len(os.args) {
				fmt.eprintln("missing value for --lang")
				os.exit(1)
			}
			i += 1
			val := os.args[i]
			switch val {
			case "c":
				out.arg_lang = .C
			case "rust":
				out.arg_lang = .Rust
			case "odin":
				out.arg_lang = .Odin
			case:
				fmt.eprintf("invalid language: \"%s\"\n", val)
				os.exit(1)
			}
		} else if a == "--extended" {
			out.arg_extended = true
		} else if a == "--no-ambiguous" {
			out.arg_no_ambiguous = true
		} else if a == "--line-breaks" {
			out.arg_line_breaks = true
		} else if strings.has_prefix(a, "-") {
			fmt.eprintf("unrecognized arguments: \"%s\"\n", a)
			os.exit(1)
		} else {
			out.input_path = a
		}
	}

	if out.input_path == "" {
		fmt.eprintln("missing input file")
		os.exit(1)
	}

	data, read_err := os.read_entire_file(out.input_path, context.allocator)
	if read_err != nil {
		fmt.eprintf("failed to read %s: %v\n", out.input_path, read_err)
		os.exit(1)
	}

	doc, xml_err := xml.parse(data)
	if xml_err != .None {
		fmt.eprintf("XML parse error: %v\n", xml_err)
		os.exit(1)
	}

	ucd, ucd_ok := extract_values_from_ucd(doc, &out)
	if !ucd_ok {
		os.exit(1)
	}
	out.ucd = ucd

	out.trie = build_best_trie(out.ucd.values)

	for state in 0..<2 {
		for lead in 0..<16 {
			out.rules_gc[state][lead] = prepare_rules_row(JOIN_RULES_GRAPHEME_CLUSTER[state][lead][:], 2, 3)
		}
	}

	out.rules_lb_len = 25 if out.arg_extended else 24
	for i in 0..<out.rules_lb_len {
		out.rules_lb[i] = prepare_rules_row(JOIN_RULES_LINE_BREAK[i][:], 1, 0)
	}

	out.total_size = out.trie.total_size + len(out.rules_gc) * len(out.rules_gc[0]) * 4
	if out.arg_line_breaks {
		out.total_size += out.rules_lb_len * 4
	}

	for cp in 0..<len(out.ucd.values) {
		actual: u32 = 0
		for &stage in out.trie.stages {
			actual = stage.values[int(actual) + ((cp >> uint(stage.shift)) & stage.mask)]
		}
		if actual != out.ucd.values[cp] {
			fmt.eprintf("trie sanity check failed for U+%04X\n", cp)
			os.exit(1)
		}
	}
	last_stage := &out.trie.stages[len(out.trie.stages) - 1]
	for cp in 0..<0x80 {
		if last_stage.values[cp] != out.ucd.values[cp] {
			fmt.eprintf("trie sanity check failed for direct ASCII mapping of U+%04X\n", cp)
			os.exit(1)
		}
	}

	text: string
	switch out.arg_lang {
	case .C:
		text = generate_c(&out)
	case .Rust:
		text = generate_rust(&out)
	case .Odin:
		text = generate_odin(&out)
	}

	os.write_string(os.stdout, text)
}
