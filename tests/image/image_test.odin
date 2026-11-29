package karl2d_image_test

import k2 "../.."
import "core:fmt"
import "core:os"
import "core:testing"

BG :: k2.Color {10, 20, 30, 255}
FILL :: k2.Color {200, 0, 0, 255}
A :: k2.Color {1, 0, 0, 255}
B :: k2.Color {2, 0, 0, 255}
C :: k2.Color {3, 0, 0, 255}
D :: k2.Color {4, 0, 0, 255}
P :: k2.Color {0, 255, 0, 255}
O :: k2.Color {}

expect_pixels :: proc(
	t: ^testing.T,
	img: k2.Image,
	expected: []k2.Color,
	loc := #caller_location,
) {
	if !testing.expectf(t, len(img.pixels) == len(expected),
		"expected %v pixels, got %v", len(expected), len(img.pixels), loc = loc) {
		return
	}

	for y in 0..<img.height {
		for x in 0..<img.width {
			got := k2.image_get_pixel(img, x, y)
			want := expected[y*img.width + x]
			testing.expectf(t, got == want,
				"pixel (%v, %v): expected %v, got %v", x, y, want, got, loc = loc)
		}
	}
}

make_source :: proc() -> k2.Image {
	src := k2.create_image(2, 2)
	k2.image_set_pixel(src, 0, 0, A)
	k2.image_set_pixel(src, 1, 0, B)
	k2.image_set_pixel(src, 0, 1, C)
	k2.image_set_pixel(src, 1, 1, D)
	return src
}

@(test)
image_fill_fills_whole_image :: proc(t: ^testing.T) {
	img := k2.create_image(3, 2)
	defer k2.destroy_image(img)
	k2.image_fill(img, BG)

	testing.expect_value(t, img.width, 3)
	testing.expect_value(t, img.height, 2)

	expect_pixels(t, img, {
		BG, BG, BG,
		BG, BG, BG,
	})
}

@(test)
create_image_is_zero :: proc(t: ^testing.T) {
	img := k2.create_image(2, 2)
	defer k2.destroy_image(img)

	expect_pixels(t, img, {
		O, O,
		O, O,
	})
}

@(test)
set_and_get_pixel :: proc(t: ^testing.T) {
	img := k2.create_image(3, 3)
	defer k2.destroy_image(img)
	k2.image_fill(img, BG)

	k2.image_set_pixel(img, 0, 0, P)
	k2.image_set_pixel(img, 2, 1, P)
	k2.image_set_pixel(img, 1, 2, P)

	expect_pixels(t, img, {
		P, BG, BG,
		BG, BG, P,
		BG, P, BG,
	})
}

@(test)
pixels_outside_are_ignored :: proc(t: ^testing.T) {
	img := k2.create_image(2, 2)
	defer k2.destroy_image(img)
	k2.image_fill(img, BG)

	k2.image_set_pixel(img, -1, 0, P)
	k2.image_set_pixel(img, 0, -1, P)
	k2.image_set_pixel(img, 2, 0, P)
	k2.image_set_pixel(img, 0, 2, P)

	expect_pixels(t, img, {
		BG, BG,
		BG, BG,
	})

	testing.expect_value(t, k2.image_get_pixel(img, -1, 0), O)
	testing.expect_value(t, k2.image_get_pixel(img, 0, -1), O)
	testing.expect_value(t, k2.image_get_pixel(img, 2, 0), O)
	testing.expect_value(t, k2.image_get_pixel(img, 0, 2), O)
}

@(test)
fill_rect_inside :: proc(t: ^testing.T) {
	img := k2.create_image(4, 3)
	defer k2.destroy_image(img)
	k2.image_fill(img, BG)

	k2.image_fill_rect(img, {1, 1, 2, 1}, FILL)

	expect_pixels(t, img, {
		BG, BG, BG, BG,
		BG, FILL, FILL, BG,
		BG, BG, BG, BG,
	})
}

@(test)
fill_rect_is_clipped :: proc(t: ^testing.T) {
	img := k2.create_image(4, 3)
	defer k2.destroy_image(img)
	k2.image_fill(img, BG)

	k2.image_fill_rect(img, {-2, -1, 4, 2}, FILL)
	k2.image_fill_rect(img, {3, 2, 10, 10}, FILL)

	expect_pixels(t, img, {
		FILL, FILL, BG, BG,
		BG, BG, BG, BG,
		BG, BG, BG, FILL,
	})
}

@(test)
fill_rect_outside_does_nothing :: proc(t: ^testing.T) {
	img := k2.create_image(2, 2)
	defer k2.destroy_image(img)
	k2.image_fill(img, BG)

	k2.image_fill_rect(img, {-5, 0, 5, 2}, FILL)
	k2.image_fill_rect(img, {2, 0, 3, 2}, FILL)
	k2.image_fill_rect(img, {0, 0, 0, 2}, FILL)

	expect_pixels(t, img, {
		BG, BG,
		BG, BG,
	})
}

@(test)
blit_inside :: proc(t: ^testing.T) {
	dst := k2.create_image(4, 3)
	defer k2.destroy_image(dst)
	k2.image_fill(dst, BG)
	src := make_source()
	defer k2.destroy_image(src)

	k2.image_blit(dst, {1, 1}, src)

	expect_pixels(t, dst, {
		BG, BG, BG, BG,
		BG, A, B, BG,
		BG, C, D, BG,
	})
}

@(test)
blit_clipped_top_left :: proc(t: ^testing.T) {
	dst := k2.create_image(3, 3)
	defer k2.destroy_image(dst)
	k2.image_fill(dst, BG)
	src := make_source()
	defer k2.destroy_image(src)

	k2.image_blit(dst, {-1, -1}, src)

	expect_pixels(t, dst, {
		D, BG, BG,
		BG, BG, BG,
		BG, BG, BG,
	})
}

@(test)
blit_clipped_bottom_right :: proc(t: ^testing.T) {
	dst := k2.create_image(3, 3)
	defer k2.destroy_image(dst)
	k2.image_fill(dst, BG)
	src := make_source()
	defer k2.destroy_image(src)

	k2.image_blit(dst, {2, 2}, src)

	expect_pixels(t, dst, {
		BG, BG, BG,
		BG, BG, BG,
		BG, BG, A,
	})
}

@(test)
blit_outside_does_nothing :: proc(t: ^testing.T) {
	dst := k2.create_image(2, 2)
	defer k2.destroy_image(dst)
	k2.image_fill(dst, BG)
	src := make_source()
	defer k2.destroy_image(src)

	k2.image_blit(dst, {2, 0}, src)
	k2.image_blit(dst, {0, -2}, src)

	expect_pixels(t, dst, {
		BG, BG,
		BG, BG,
	})
}

@(test)
blit_rect_copies_part_of_source :: proc(t: ^testing.T) {
	dst := k2.create_image(3, 2)
	defer k2.destroy_image(dst)
	k2.image_fill(dst, BG)
	src := make_source()
	defer k2.destroy_image(src)

	k2.image_blit_rect(dst, {0, 0}, src, {1, 0, 1, 2})
	k2.image_blit_rect(dst, {1, 1}, src, {0, 1, 2, 1})

	expect_pixels(t, dst, {
		B, BG, BG,
		D, C, D,
	})
}

@(test)
blit_rect_outside_source_is_clipped :: proc(t: ^testing.T) {
	dst := k2.create_image(3, 3)
	defer k2.destroy_image(dst)
	k2.image_fill(dst, BG)
	src := make_source()
	defer k2.destroy_image(src)

	k2.image_blit_rect(dst, {1, 1}, src, {-1, -1, 3, 3})

	expect_pixels(t, dst, {
		BG, BG, BG,
		BG, BG, BG,
		BG, BG, A,
	})
}

@(test)
blit_fit_same_size_copies :: proc(t: ^testing.T) {
	dst := k2.create_image(3, 3)
	defer k2.destroy_image(dst)
	k2.image_fill(dst, BG)
	src := make_source()
	defer k2.destroy_image(src)

	k2.image_blit_fit(dst, {1, 0, 2, 2}, src, {0, 0, 2, 2})

	expect_pixels(t, dst, {
		BG, A, B,
		BG, C, D,
		BG, BG, BG,
	})
}

@(test)
blit_fit_scales_up :: proc(t: ^testing.T) {
	dst := k2.create_image(4, 4)
	defer k2.destroy_image(dst)
	k2.image_fill(dst, BG)
	src := make_source()
	defer k2.destroy_image(src)

	k2.image_blit_fit(dst, {0, 0, 4, 4}, src, {0, 0, 2, 2})

	expect_pixels(t, dst, {
		A, A, B, B,
		A, A, B, B,
		C, C, D, D,
		C, C, D, D,
	})
}

@(test)
blit_fit_scales_unevenly :: proc(t: ^testing.T) {
	dst := k2.create_image(4, 3)
	defer k2.destroy_image(dst)
	k2.image_fill(dst, BG)
	src := make_source()
	defer k2.destroy_image(src)

	k2.image_blit_fit(dst, {0, 0, 4, 1}, src, {0, 1, 2, 1})
	k2.image_blit_fit(dst, {0, 1, 1, 2}, src, {1, 0, 1, 2})

	expect_pixels(t, dst, {
		C, C, D, D,
		B, BG, BG, BG,
		D, BG, BG, BG,
	})
}

@(test)
blit_fit_scales_down :: proc(t: ^testing.T) {
	src := k2.create_image(4, 4)
	defer k2.destroy_image(src)
	k2.image_fill(src, BG)
	k2.image_fill_rect(src, {0, 0, 2, 2}, A)
	k2.image_fill_rect(src, {2, 0, 2, 2}, B)
	k2.image_fill_rect(src, {0, 2, 2, 2}, C)
	k2.image_fill_rect(src, {2, 2, 2, 2}, D)

	dst := k2.create_image(2, 2)
	defer k2.destroy_image(dst)
	k2.image_fill(dst, BG)

	k2.image_blit_fit(dst, {0, 0, 2, 2}, src, {0, 0, 4, 4})

	expect_pixels(t, dst, {
		A, B,
		C, D,
	})
}

@(test)
blit_fit_is_clipped :: proc(t: ^testing.T) {
	dst := k2.create_image(3, 3)
	defer k2.destroy_image(dst)
	k2.image_fill(dst, BG)
	src := make_source()
	defer k2.destroy_image(src)

	k2.image_blit_fit(dst, {-2, -2, 4, 4}, src, {0, 0, 2, 2})
	k2.image_blit_fit(dst, {2, 2, 4, 4}, src, {0, 0, 2, 2})

	expect_pixels(t, dst, {
		D, D, BG,
		D, D, BG,
		BG, BG, A,
	})
}

@(test)
blit_fit_source_outside_is_skipped :: proc(t: ^testing.T) {
	dst := k2.create_image(4, 2)
	defer k2.destroy_image(dst)
	k2.image_fill(dst, BG)
	src := make_source()
	defer k2.destroy_image(src)

	k2.image_blit_fit(dst, {0, 0, 4, 2}, src, {-1, 0, 4, 2})

	expect_pixels(t, dst, {
		BG, A, B, BG,
		BG, C, D, BG,
	})
}

@(test)
blit_fit_empty_rect_does_nothing :: proc(t: ^testing.T) {
	dst := k2.create_image(2, 2)
	defer k2.destroy_image(dst)
	k2.image_fill(dst, BG)
	src := make_source()
	defer k2.destroy_image(src)

	k2.image_blit_fit(dst, {0, 0, 0, 2}, src, {0, 0, 2, 2})
	k2.image_blit_fit(dst, {0, 0, 2, -1}, src, {0, 0, 2, 2})

	expect_pixels(t, dst, {
		BG, BG,
		BG, BG,
	})
}

make_save_source :: proc() -> k2.Image {
	img := k2.create_image(3, 2)
	k2.image_set_pixel(img, 0, 0, {255, 0, 0, 255})
	k2.image_set_pixel(img, 1, 0, {0, 255, 0, 255})
	k2.image_set_pixel(img, 2, 0, {0, 0, 255, 255})
	k2.image_set_pixel(img, 0, 1, {10, 20, 30, 128})
	k2.image_set_pixel(img, 1, 1, {255, 255, 255, 0})
	k2.image_set_pixel(img, 2, 1, {200, 100, 50, 255})
	return img
}

expect_round_trip :: proc(t: ^testing.T, format: k2.Image_File_Format, keeps_alpha := true) {
	src := make_save_source()
	defer k2.destroy_image(src)
	expected := make([]k2.Color, len(src.pixels), context.temp_allocator)

	for p, i in src.pixels {
		expected[i] = keeps_alpha ? p : {p.r, p.g, p.b, 255}
	}

	data, data_ok := k2.save_image_to_bytes(src, format)
	defer delete(data)

	if !testing.expectf(t, data_ok, "saving as %v failed", format) {
		return
	}

	loaded, loaded_ok := k2.load_image_from_bytes(data)
	defer k2.destroy_image(loaded)

	if !testing.expectf(t, loaded_ok, "loading saved %v failed", format) {
		return
	}

	testing.expect_value(t, loaded.width, src.width)
	testing.expect_value(t, loaded.height, src.height)
	expect_pixels(t, loaded, expected)
}

@(test)
save_png_round_trip :: proc(t: ^testing.T) {
	expect_round_trip(t, .PNG)
}

@(test)
save_qoi_round_trip :: proc(t: ^testing.T) {
	expect_round_trip(t, .QOI)
}

@(test)
save_tga_round_trip :: proc(t: ^testing.T) {
	expect_round_trip(t, .TGA)
}

@(test)
save_bmp_round_trip :: proc(t: ^testing.T) {
	expect_round_trip(t, .BMP, keeps_alpha = false)
}

@(test)
save_jpeg_loads_back :: proc(t: ^testing.T) {
	src := k2.create_image(16, 16)
	defer k2.destroy_image(src)
	k2.image_fill(src, {200, 100, 50, 255})

	data, data_ok := k2.save_image_to_bytes(src, .JPEG)
	defer delete(data)

	if !testing.expect(t, data_ok, "saving as JPEG failed") {
		return
	}

	loaded, loaded_ok := k2.load_image_from_bytes(data)
	defer k2.destroy_image(loaded)

	if !testing.expect(t, loaded_ok, "loading saved JPEG failed") {
		return
	}

	testing.expect_value(t, loaded.width, 16)
	testing.expect_value(t, loaded.height, 16)
	got := k2.image_get_pixel(loaded, 8, 8)

	for c, i in got.rgb {
		testing.expectf(t, abs(int(c) - int(src.pixels[0][i])) <= 4,
			"channel %v: expected about %v, got %v", i, src.pixels[0][i], c)
	}
}

@(test)
save_to_file_round_trip :: proc(t: ^testing.T) {
	dir, dir_err := os.temp_directory(context.temp_allocator)

	if !testing.expect_value(t, dir_err, nil) {
		return
	}

	src := make_save_source()
	defer k2.destroy_image(src)

	for format in ([]k2.Image_File_Format{.PNG, .QOI, .TGA}) {
		name := fmt.tprintf("k2_image_test_%v", format)
		path, _ := os.join_path({dir, name}, context.temp_allocator)
		defer os.remove(path)

		if !testing.expectf(t, k2.save_image_to_file(src, path, format), "saving %v failed", path) {
			continue
		}

		loaded, loaded_ok := k2.load_image_from_file(path)
		defer k2.destroy_image(loaded)

		if testing.expectf(t, loaded_ok, "loading %v failed", path) {
			expect_pixels(t, loaded, src.pixels)
		}
	}
}

@(test)
all_procs_together :: proc(t: ^testing.T) {
	img := k2.create_image(5, 4)
	defer k2.destroy_image(img)
	k2.image_fill(img, BG)
	src := make_source()
	defer k2.destroy_image(src)

	k2.image_fill_rect(img, {0, 0, 5, 1}, FILL)
	k2.image_blit(img, {3, 2}, src)
	k2.image_blit_rect(img, {0, 3}, src, {0, 1, 2, 1})
	k2.image_set_pixel(img, 2, 1, P)

	expect_pixels(t, img, {
		FILL, FILL, FILL, FILL, FILL,
		BG, BG, P, BG, BG,
		BG, BG, BG, A, B,
		C, D, BG, C, D,
	})
}
