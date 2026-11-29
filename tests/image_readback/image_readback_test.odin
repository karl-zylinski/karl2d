package karl2d_image_readback_test

import k2 "../.."
import "../../log"
import "core:os"

BG :: k2.Color {10, 20, 30, 255}
RT_BG :: k2.Color {0, 0, 255, 255}
RED :: k2.Color {255, 0, 0, 255}
GREEN :: k2.Color {0, 255, 0, 255}

failures: int

expect_pixel :: proc(what: string, img: k2.Image, x: int, y: int, want: k2.Color) {
	got := k2.image_get_pixel(img, x, y)

	if got != want {
		log.errorf("READBACK FAIL %v (%v, %v): expected %v, got %v", what, x, y, want, got)
		failures += 1
	}
}

main :: proc() {
	k2.init(64, 32, "Image readback test")
	rt := k2.create_render_texture(16, 8)
	narrow_rt := k2.create_render_texture(3, 2)

	for _ in 0..<3 {
		k2.update()
		k2.set_render_texture(rt)
		k2.clear(RT_BG)
		k2.draw_rect({0, 0, 4, 4}, RED)
		k2.draw_rect({12, 4, 4, 4}, GREEN)
		k2.set_render_texture(narrow_rt)
		k2.clear(RT_BG)
		k2.draw_rect({0, 0, 1, 1}, RED)
		k2.draw_rect({2, 1, 1, 1}, GREEN)
		k2.set_render_texture(nil)

		w := f32(k2.get_screen_width())
		h := f32(k2.get_screen_height())
		k2.clear(BG)
		k2.draw_rect({0, 0, 4, 4}, RED)
		k2.draw_rect({w - 4, h - 4, 4, 4}, GREEN)

		screen, screen_ok := k2.load_image_from_screen()
		rt_img, rt_ok := k2.load_image_from_render_texture(rt)
		narrow_img, narrow_ok := k2.load_image_from_render_texture(narrow_rt)
		k2.present()

		if !screen_ok || !rt_ok || !narrow_ok {
			log.errorf(
				"READBACK FAIL loading: screen %v, render texture %v, narrow render texture %v",
				screen_ok,
				rt_ok,
				narrow_ok,
			)
			failures += 1
			continue
		}

		if narrow_img.width != 3 || narrow_img.height != 2 {
			log.errorf(
				"READBACK FAIL narrow render texture size %v x %v",
				narrow_img.width,
				narrow_img.height,
			)
			failures += 1
		} else {
			expect_pixel("narrow render texture", narrow_img, 0, 0, RED)
			expect_pixel("narrow render texture", narrow_img, 1, 0, RT_BG)
			expect_pixel("narrow render texture", narrow_img, 2, 0, RT_BG)
			expect_pixel("narrow render texture", narrow_img, 0, 1, RT_BG)
			expect_pixel("narrow render texture", narrow_img, 1, 1, RT_BG)
			expect_pixel("narrow render texture", narrow_img, 2, 1, GREEN)
		}

		expect_pixel("screen", screen, 0, 0, RED)
		expect_pixel("screen", screen, screen.width - 1, screen.height - 1, GREEN)
		expect_pixel("screen", screen, screen.width - 1, 0, BG)
		expect_pixel("screen", screen, 0, screen.height - 1, BG)

		if rt_img.width != 16 || rt_img.height != 8 {
			log.errorf("READBACK FAIL render texture size %v x %v", rt_img.width, rt_img.height)
			failures += 1
		} else {
			expect_pixel("render texture", rt_img, 0, 0, RED)
			expect_pixel("render texture", rt_img, 3, 3, RED)
			expect_pixel("render texture", rt_img, 15, 7, GREEN)
			expect_pixel("render texture", rt_img, 12, 4, GREEN)
			expect_pixel("render texture", rt_img, 15, 0, RT_BG)
			expect_pixel("render texture", rt_img, 0, 7, RT_BG)
		}

		k2.destroy_image(screen)
		k2.destroy_image(rt_img)
		k2.destroy_image(narrow_img)
	}

	_, bad_mip_ok := k2.load_image_from_render_texture(rt, mip_level = 1)

	if bad_mip_ok {
		log.error("READBACK FAIL out of range mip level was accepted")
		failures += 1
	}

	k2.destroy_render_texture(rt)
	k2.destroy_render_texture(narrow_rt)
	k2.shutdown()
	log.infof("READBACK DONE %v failures", failures)

	when ODIN_PLATFORM_SUBTARGET != .Android {
		if failures > 0 {
			os.exit(1)
		}
	}
}
