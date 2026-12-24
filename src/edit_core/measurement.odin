package edit_core

Measurement_Config :: struct {
    cursor: Cursor,
    tab_size: Coord,
    word_wrap_column: Coord,
    buffer: Doc,
}

measurement_config_new :: proc(buffer: Doc) -> Measurement_Config {
    return Measurement_Config{
        cursor = Cursor{},
        tab_size = 8,
        word_wrap_column = 0,
        buffer = buffer,
    }
}

measurement_with_cursor :: proc(cfg: Measurement_Config, cursor: Cursor) -> Measurement_Config {
    cfg := cfg
    cfg.cursor = cursor
    return cfg
}

measurement_with_tab_size :: proc(cfg: Measurement_Config, tab_size: Coord) -> Measurement_Config {
    cfg := cfg
    cfg.tab_size = max(tab_size, 1)
    return cfg
}

measurement_with_word_wrap_column :: proc(cfg: Measurement_Config, col: Coord) -> Measurement_Config {
    cfg := cfg
    cfg.word_wrap_column = col
    return cfg
}

measurement_cursor :: proc(cfg: ^Measurement_Config) -> Cursor {
    return cfg.cursor
}

measurement_goto_offset :: proc(cfg: ^Measurement_Config, offset: int) -> Cursor {
    return measure_forward(cfg, offset, POINT_MAX, POINT_MAX)
}

measurement_goto_logical :: proc(cfg: ^Measurement_Config, target: Point) -> Cursor {
    return measure_forward(cfg, max(int), target, POINT_MAX)
}

measurement_goto_visual :: proc(cfg: ^Measurement_Config, target: Point) -> Cursor {
    return measure_forward(cfg, max(int), POINT_MAX, target)
}

calc_target_x :: proc(target: Point, pos_y: Coord) -> Coord {
    if pos_y < target.y do return max(Coord)
    if pos_y == target.y do return target.x
    return 0
}

// Port of Rust's MeasurementConfig::measure_forward. It walks grapheme clusters
// forward and updates logical, visual and column positions with word wrapping.
measure_forward :: proc(cfg: ^Measurement_Config, offset_target: int, logical_target, visual_target: Point) -> Cursor {
    if cfg.cursor.offset >= offset_target ||
       point_ge(cfg.cursor.logical_pos, logical_target) ||
       point_ge(cfg.cursor.visual_pos, visual_target) {
        return cfg.cursor
    }

    offset := cfg.cursor.offset
    logical_pos_x := cfg.cursor.logical_pos.x
    logical_pos_y := cfg.cursor.logical_pos.y
    visual_pos_x := cfg.cursor.visual_pos.x
    visual_pos_y := cfg.cursor.visual_pos.y
    column := cfg.cursor.column

    logical_target_x := calc_target_x(logical_target, logical_pos_y)
    visual_target_x := calc_target_x(visual_target, visual_pos_y)

    wrap_opp := cfg.cursor.wrap_opp
    wrap_opp_offset := offset
    wrap_opp_logical_pos_x := logical_pos_x
    wrap_opp_visual_pos_x := visual_pos_x
    wrap_opp_column := column

    chunk_iter := utf8_chars_new(nil, 0)
    chunk_range_start := offset
    chunk_range_end := offset
    props_next_cluster := ucd_start_of_text_properties()

    for {
        if offset >= offset_target ||
           logical_pos_x >= logical_target_x ||
           visual_pos_x >= visual_target_x {
            break
        }

        props_current_cluster := props_next_cluster
        props_last_char := 0
        offset_next_cluster := 0
        state: u32 = 0
        width: Coord = 0

        for {
            if !utf8_chars_has_next(&chunk_iter) {
                chunk_iter = utf8_chars_new(doc_read_forward(cfg.buffer, chunk_range_end), 0)
                chunk_range_start = chunk_range_end
                chunk_range_end = chunk_range_end + utf8_chars_len(&chunk_iter)
            }

            props_last_char = props_next_cluster
            offset_next_cluster = chunk_range_start + utf8_chars_offset(&chunk_iter)
            width += Coord(ucd_grapheme_cluster_character_width(props_next_cluster, AMBIGUOUS_WIDTH))

            ch, ok := utf8_chars_next(&chunk_iter)
            if !ok do break

            props_next_cluster = ucd_grapheme_cluster_lookup(ch)
            state = ucd_grapheme_cluster_joins(state, props_last_char, props_next_cluster)
            if ucd_grapheme_cluster_joins_done(state) do break
        }

        if offset_next_cluster == offset {
            if utf8_chars_is_empty(&chunk_iter) do break
            continue
        }

        if width > 2 do width = 2

        if props_last_char == ucd_tab_properties() {
            width = cfg.tab_size - (column % cfg.tab_size)
        }

        if props_last_char == ucd_linefeed_properties() {
            wrap_opp = false
            if logical_pos_y >= logical_target.y || visual_pos_y >= visual_target.y {
                break
            }
            offset = offset_next_cluster
            logical_pos_x = 0
            logical_pos_y += 1
            visual_pos_x = 0
            visual_pos_y += 1
            column = 0
            logical_target_x = calc_target_x(logical_target, logical_pos_y)
            visual_target_x = calc_target_x(visual_target, visual_pos_y)
            continue
        }

        if visual_pos_x + width > visual_target_x {
            break
        }

        if cfg.word_wrap_column > 0 && visual_pos_x + width > cfg.word_wrap_column {
            if !wrap_opp {
                wrap_opp_offset = offset
                wrap_opp_logical_pos_x = logical_pos_x
                wrap_opp_visual_pos_x = visual_pos_x
                wrap_opp_column = column
                visual_pos_x = 0
            } else {
                visual_pos_x -= wrap_opp_visual_pos_x
            }

            wrap_opp = false
            visual_pos_y += 1
            visual_target_x = calc_target_x(visual_target, visual_pos_y)

            if visual_pos_x == visual_target_x {
                break
            }

            if visual_pos_x > visual_target_x {
                offset = wrap_opp_offset
                logical_pos_x = wrap_opp_logical_pos_x
                visual_pos_x = 0
                column = wrap_opp_column
                utf8_chars_seek(&chunk_iter, utf8_chars_len(&chunk_iter))
                chunk_range_start = offset
                chunk_range_end = offset
                props_next_cluster = ucd_start_of_text_properties()
                continue
            }
        }

        offset = offset_next_cluster
        logical_pos_x += 1
        visual_pos_x += width
        column += width

        if cfg.word_wrap_column > 0 && !ucd_line_break_joins(props_current_cluster, props_next_cluster) {
            wrap_opp = true
            wrap_opp_offset = offset
            wrap_opp_logical_pos_x = logical_pos_x
            wrap_opp_visual_pos_x = visual_pos_x
            wrap_opp_column = column
        }
    }

    if cfg.word_wrap_column > 0 {
        if !wrap_opp {
            // Force-wrap already handled above.
        } else if wrap_opp_logical_pos_x != logical_pos_x && visual_pos_y <= visual_target.y {
            // 从 offset 重新开始迭代：上面的循环可能已经消费了该位置的字符簇（例如视觉目标落在宽字符中间）
            chunk_iter = utf8_chars_new(doc_read_forward(cfg.buffer, offset), 0)
            chunk_range_start = offset
            chunk_range_end = offset + utf8_chars_len(&chunk_iter)
            props_next_cluster = ucd_start_of_text_properties()
            offset_lookahead := offset
            visual_pos_x_lookahead := visual_pos_x
            for {
                props_current_cluster := props_next_cluster
                props_last_char := 0
                offset_next_cluster := 0
                state: u32 = 0
                width: Coord = 0

                for {
                    if !utf8_chars_has_next(&chunk_iter) {
                        chunk_iter = utf8_chars_new(doc_read_forward(cfg.buffer, chunk_range_end), 0)
                        chunk_range_start = chunk_range_end
                        chunk_range_end = chunk_range_end + utf8_chars_len(&chunk_iter)
                    }

                    props_last_char = props_next_cluster
                    offset_next_cluster = chunk_range_start + utf8_chars_offset(&chunk_iter)
                    width += Coord(ucd_grapheme_cluster_character_width(props_next_cluster, AMBIGUOUS_WIDTH))

                    ch, ok := utf8_chars_next(&chunk_iter)
                    if !ok do break

                    props_next_cluster = ucd_grapheme_cluster_lookup(ch)
                    state = ucd_grapheme_cluster_joins(state, props_last_char, props_next_cluster)
                    if ucd_grapheme_cluster_joins_done(state) do break
                }

                if offset_next_cluster == offset_lookahead {
                    if utf8_chars_is_empty(&chunk_iter) do break
                    continue
                }

                if width > 2 do width = 2

                if props_last_char == ucd_tab_properties() {
                    width = cfg.tab_size - (column % cfg.tab_size)
                }

                if props_last_char == ucd_linefeed_properties() {
                    break
                }

                visual_pos_x_lookahead += width

                if visual_pos_x_lookahead > cfg.word_wrap_column {
                    visual_pos_x -= wrap_opp_visual_pos_x
                    visual_pos_y += 1
                    wrap_opp = false
                    break
                } else if !ucd_line_break_joins(props_current_cluster, props_next_cluster) {
                    break
                }

                offset_lookahead = offset_next_cluster
            }
        }

        if visual_pos_y > visual_target.y {
            offset = wrap_opp_offset
            logical_pos_x = wrap_opp_logical_pos_x
            visual_pos_x = wrap_opp_visual_pos_x
            visual_pos_y = visual_target.y
            column = wrap_opp_column
            wrap_opp = true
        }
    }

    cfg.cursor.offset = offset
    cfg.cursor.logical_pos = Point{logical_pos_x, logical_pos_y}
    cfg.cursor.visual_pos = Point{visual_pos_x, visual_pos_y}
    cfg.cursor.column = column
    cfg.cursor.wrap_opp = wrap_opp
    return cfg.cursor
}
