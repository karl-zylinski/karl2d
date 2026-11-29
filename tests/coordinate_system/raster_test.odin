package karl2d_coordinate_system_test

import k2 "../.."
import "core:fmt"
import "core:math"
import "core:testing"

SUBPIXELS :: 256

Snapped_Tri :: [3][2]i64

Coverage :: struct {
	x0, y0: int,
	w, h: int,
	covered: []bool,
	ties: int,
}

raster_variant: int
raster_pos: k2.Vec2

capture_screen_triangles :: proc(camera: k2.Camera, draw: proc()) -> [dynamic]Snapped_Tri {
	setup()
	clear(&captured_vertices)

	k2.set_camera(camera)
	draw()
	k2.draw_current_batch()
	view_projection := state.proj_matrix * state.view_matrix
	k2.set_camera(nil)

	tris := make([dynamic]Snapped_Tri, context.temp_allocator)

	for i := 0; i + 2 < len(captured_vertices); i += 3 {
		tri: Snapped_Tri

		for j in 0..<3 {
			p := captured_vertices[i + j].pos
			ndc := view_projection * k2.Vec4 { p.x, p.y, 0, 1 }
			x := f64(ndc.x + 1) * 0.5 * SURFACE_W
			y := f64(1 - ndc.y) * 0.5 * SURFACE_H
			tri[j] = { i64(math.round(x * SUBPIXELS)), i64(math.round(y * SUBPIXELS)) }
		}

		append(&tris, tri)
	}

	return tris
}

edge_value :: proc(a, b: [2]i64, p: [2]i64) -> i64 {
	return (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x)
}

rasterize :: proc(tris: []Snapped_Tri) -> Coverage {
	min_x, min_y := max(i64), max(i64)
	max_x, max_y := min(i64), min(i64)

	for tri in tris {
		for p in tri {
			min_x = min(min_x, p.x)
			min_y = min(min_y, p.y)
			max_x = max(max_x, p.x)
			max_y = max(max_y, p.y)
		}
	}

	cov: Coverage

	if len(tris) == 0 {
		return cov
	}

	cov.x0 = int(min_x / SUBPIXELS) - 1
	cov.y0 = int(min_y / SUBPIXELS) - 1
	cov.w = int(max_x / SUBPIXELS) - cov.x0 + 2
	cov.h = int(max_y / SUBPIXELS) - cov.y0 + 2
	cov.covered = make([]bool, cov.w * cov.h, context.temp_allocator)

	for tri, tri_index in tris {
		area := edge_value(tri[0], tri[1], tri[2])

		if area == 0 {
			continue
		}

		shared: [3]bool

		for k in 0..<3 {
			a := tri[k]
			b := tri[(k + 1) % 3]

			for other, other_index in tris {
				if other_index == tri_index {
					continue
				}

				for m in 0..<3 {
					c := other[m]
					d := other[(m + 1) % 3]

					if (a == c && b == d) || (a == d && b == c) {
						shared[k] = true
					}
				}
			}
		}

		for py in 0..<cov.h {
			for px in 0..<cov.w {
				center := [2]i64 {
					i64(cov.x0 + px) * SUBPIXELS + SUBPIXELS / 2,
					i64(cov.y0 + py) * SUBPIXELS + SUBPIXELS / 2,
				}

				e0 := edge_value(tri[0], tri[1], center)
				e1 := edge_value(tri[1], tri[2], center)
				e2 := edge_value(tri[2], tri[0], center)

				if area < 0 {
					e0 = -e0
					e1 = -e1
					e2 = -e2
				}

				if e0 < 0 || e1 < 0 || e2 < 0 {
					continue
				}

				on_outer_edge :=
					(e0 == 0 && !shared[0]) ||
					(e1 == 0 && !shared[1]) ||
					(e2 == 0 && !shared[2])

				if on_outer_edge {
					cov.ties += 1
					continue
				}

				if e0 == 0 || e1 == 0 || e2 == 0 {
					continue
				}

				cov.covered[py * cov.w + px] = true
			}
		}
	}

	return cov
}

is_covered :: proc(cov: Coverage, x, y: int) -> bool {
	lx := x - cov.x0
	ly := y - cov.y0

	if lx < 0 || ly < 0 || lx >= cov.w || ly >= cov.h {
		return false
	}

	return cov.covered[ly * cov.w + lx]
}

draw_raster_variant :: proc() {
	p := raster_pos

	switch raster_variant {
	case 0:
		k2.draw_line(p, p + {18, 0}, 1, k2.WHITE)
	case 1:
		k2.draw_line(p, p + {0, 18}, 1, k2.WHITE)
	case 2:
		k2.draw_line(p, p + {0, 18}, 2, k2.WHITE)
	case 3:
		k2.draw_line(p, p + {18, 0}, 3, k2.WHITE)
	case 4:
		k2.draw_line(p, p + {18, 18}, 1, k2.WHITE)
	case 5:
		k2.draw_rect({p.x, p.y, 10, 7}, k2.WHITE)
	case 6:
		k2.draw_rect_outline({p.x, p.y, 10, 7}, 1, k2.WHITE, .Center)
	case 7:
		k2.draw_rect_outline({p.x, p.y, 10, 7}, 2, k2.WHITE, .Outside)
	case 8:
		k2.draw_triangle({p, p + {18, 0}, p + {0, 18}}, k2.WHITE)
	case 9:
		k2.draw_triangle({p, p + {18, 18}, p + {0, 18}}, k2.WHITE)
	case 10:
		k2.draw_triangle({p, p + {6, 18}, p + {0, 18}}, k2.WHITE)
	case 11:
		k2.draw_circle(p, 10, k2.WHITE)
	case 12:
		k2.draw_circle_outline(p, 10, 1, k2.WHITE, .Center)
	case 13:
		k2.draw_texture(the_texture, p)
	}
}

RASTER_VARIANT_COUNT :: 14

@(test)
no_pixel_center_lies_on_an_edge :: proc(t: ^testing.T) {
	cameras := [?]k2.Camera {
		{ zoom = 1 },
		{ zoom = 2 },
		{ zoom = 1.5, target = { 0.25, 0.5 } },
	}

	positions := [?]k2.Vec2 { { 20, 30 }, { 20.5, 30.5 }, { 20, 30.5 } }

	for flip in FLIPS {
		for camera in cameras {
			cam := camera
			cam.flip_y = flip

			for pos in positions {
				for variant in 0..<RASTER_VARIANT_COUNT {
					raster_variant = variant
					raster_pos = pos
					tris := capture_screen_triangles(cam, draw_raster_variant)
					cov := rasterize(tris[:])

					testing.expectf(t, cov.ties == 0,
						"flip_y=%v zoom=%v target=%v variant %v at %v: %v pixel centers on an edge",
						flip, cam.zoom, cam.target, variant, pos, cov.ties,
					)

					free_all(context.temp_allocator)
				}
			}
		}
	}
}

line_start: k2.Vec2
line_end: k2.Vec2

draw_one_pixel_line :: proc() {
	k2.draw_line(line_start, line_end, 1, k2.WHITE)
}

@(test)
one_pixel_lines_cover_their_pixel_row_and_column :: proc(t: ^testing.T) {
	for flip in FLIPS {
		flip_y = flip
		cam := k2.Camera { zoom = 1, flip_y = flip }

		line_start = screen_pos(2, 2)
		line_end = screen_pos(2, 20)
		vertical := rasterize(capture_screen_triangles(cam, draw_one_pixel_line)[:])

		line_start = screen_pos(2, 2)
		line_end = screen_pos(20, 2)
		horizontal := rasterize(capture_screen_triangles(cam, draw_one_pixel_line)[:])

		line_start = screen_pos(0, 0)
		line_end = screen_pos(0, 18)
		at_origin := rasterize(capture_screen_triangles(cam, draw_one_pixel_line)[:])

		for i in 0..<18 {
			vertical_ok := is_covered(vertical, 2, 2 + i) && !is_covered(vertical, 1, 2 + i)
			horizontal_ok := is_covered(horizontal, 2 + i, 2) && !is_covered(horizontal, 2 + i, 1)

			testing.expectf(t, vertical_ok,
				"flip_y=%v: vertical line should cover column 2 at row %v", flip, 2 + i,
			)

			testing.expectf(t, horizontal_ok,
				"flip_y=%v: horizontal line should cover row 2 at column %v", flip, 2 + i,
			)

			testing.expectf(t, is_covered(at_origin, 0, i),
				"flip_y=%v: line at x=0 should cover column 0 at row %v", flip, i,
			)
		}

		free_all(context.temp_allocator)
	}
}

@(test)
outline_fits_around_texture_at_fractional_camera_positions :: proc(t: ^testing.T) {
	zooms := [?]f32 { 1, 1.5, 2 }
	STEPS :: 8

	for flip in FLIPS {
		for zoom in zooms {
			for iy in 0..<STEPS {
				for ix in 0..<STEPS {
					cam := k2.Camera {
						zoom = zoom,
						flip_y = flip,
						target = { f32(ix) / STEPS, f32(iy) / STEPS },
					}

					sprite := rasterize(capture_screen_triangles(cam, proc() {
						k2.draw_texture(the_texture, { 10, 10 })
					})[:])

					outline := rasterize(capture_screen_triangles(cam, proc() {
						k2.draw_rect_outline({ 10, 10, 64, 32 }, 1, k2.WHITE, .Outside)
					})[:])

					gap := 0
					overlap := 0

					for py in 1..<outline.h - 1 {
						for px in 1..<outline.w - 1 {
							x := outline.x0 + px
							y := outline.y0 + py
							in_outline := is_covered(outline, x, y)
							in_sprite := is_covered(sprite, x, y)

							if in_outline && in_sprite {
								overlap += 1
							}

							if !in_outline && !in_sprite && inside_outline_hole(outline, x, y) {
								gap += 1
							}
						}
					}

					testing.expect(t, gap == 0 && overlap == 0, fmt.tprintf(
						"flip_y=%v zoom=%v target=%v: %v gap and %v overlap pixels",
						flip, zoom, cam.target, gap, overlap,
					))

					free_all(context.temp_allocator)
				}
			}
		}
	}
}

inside_outline_hole :: proc(outline: Coverage, x, y: int) -> bool {
	left := false
	right := false
	up := false
	down := false

	for i in 1..<outline.w {
		if is_covered(outline, x - i, y) {
			left = true
		}

		if is_covered(outline, x + i, y) {
			right = true
		}
	}

	for i in 1..<outline.h {
		if is_covered(outline, x, y - i) {
			up = true
		}

		if is_covered(outline, x, y + i) {
			down = true
		}
	}

	return left && right && up && down
}
