package edit_core

import "core:mem"

Coord :: i64

Point :: struct {
    x: Coord,
    y: Coord,
}

POINT_MIN :: Point{-9223372036854775807 - 1, -9223372036854775807 - 1}
POINT_MAX :: Point{9223372036854775807, 9223372036854775807}

Cursor :: struct {
    offset: int,
    logical_pos: Point,
    visual_pos: Point,
    column: Coord,
    wrap_opp: bool,
}

Cursor_Movement :: enum {
    Grapheme,
    Word,
}

Move_Line_Direction :: enum {
    Up,
    Down,
}

point_lt :: proc(a, b: Point) -> bool {
    if a.y != b.y do return a.y < b.y
    return a.x < b.x
}

point_le :: proc(a, b: Point) -> bool {
    return point_lt(a, b) || a == b
}

point_ge :: proc(a, b: Point) -> bool {
    return !point_lt(a, b)
}

point_minmax :: proc(a, b: Point) -> (Point, Point) {
    if point_lt(b, a) do return b, a
    return a, b
}

coord_minmax :: proc(a, b: Coord) -> (Coord, Coord) {
    if b < a do return b, a
    return a, b
}
