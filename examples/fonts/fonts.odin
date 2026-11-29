// Displays some texts and draws rectangles by measuring the size of the text. Lets you switch
// between four different fonts.
//
// You can also switch between dynamic and static font. The dynamic will always be crisp. The static
// will be pre-loaded at 50px font size with all the glyphs used.
package karl2d_fonts_example

// Fonts used:
// - https://fonts.google.com/specimen/Josefin+Slab
// - https://fonts.google.com/specimen/Merienda
// - https://fonts.google.com/specimen/Momo+Trust+Display
// - https://github.com/ACh-K/Cubic-11
// These fonts are licensed under the SIL Open Font License, Version 1.1
// - Link: https://openfontlicense.org
// - File: OFL.txt

import k2 "../.."
import "core:fmt"
import "core:slice"

Vec2 :: k2.Vec2

Font :: struct {
	name: string,
	bytes: []u8,
	font: k2.Font,
	static_font: k2.Font,
}

STATIC_FONT_SIZE :: 50
DEFAULT_TEXT :: "Hellöpe Karl2D!\nNext line goes here\nAnd one more"
CHINESE_JAPANESE_TEXT :: "\n道可道非常道。\n义、礼、说、选、权吾輩は猫である。"

fonts := [?]Font {
	{ name="<Default>" },
	{ name="Momo Trust Display", bytes=#load("MomoTrustDisplay-Regular.ttf") },
	{ name="Josefin Slab",       bytes=#load("JosefinSlab-Bold.ttf") },
	{ name="Merienda",           bytes=#load("Merienda-Bold.ttf") },

	// This one gets special treatment in the code because it supports japanese and chinese. We show
	// some text in those languages when this font is selected.
	{ name="Cubic 11",           bytes=#load("Cubic_11.ttf") },
}

current_font_idx: int
current_font_size := f32(50)
use_static_font: bool

init :: proc() {
	k2.init(1280, 720, "Karl2D: Fonts", { window_mode = .Windowed_Resizable })

	static_codepoints := make([dynamic]rune, context.temp_allocator)

	for r in ' '..='~' {
		append(&static_codepoints, r)
	}

	for r in DEFAULT_TEXT + CHINESE_JAPANESE_TEXT {
		if r != '\n' && !slice.contains(static_codepoints[:], r) {
			append(&static_codepoints, r)
		}
	}

	for &f in fonts {
		static_font_bytes := f.bytes

		if f.bytes == nil {
			f.font = k2.FONT_DEFAULT
			static_font_bytes = k2.DEFAULT_FONT_DATA
		} else {
			f.font = k2.load_dynamic_font_from_bytes(f.bytes)
		}

		f.static_font = k2.load_static_font_from_bytes(
			static_font_bytes,
			STATIC_FONT_SIZE,
			static_codepoints[:],
		)
	}
}

step :: proc() -> bool {
	if !k2.update() {
		return false
	}

	UI_LINE_HEIGHT :: 30
	ui_font_size := k2.font_size_from_line_height(UI_LINE_HEIGHT)
	screen_size := k2.get_screen_size()
	k2.clear(k2.LIGHT_BROWN)

	// FONT SELECTOR
	{
		for f, i in fonts {
			text := fmt.tprintf("%i. %s", i+1, f.name)
			pos := Vec2 { 40, 30 + f32(i)*UI_LINE_HEIGHT }
			i_key_n := k2.Keyboard_Key(i + int(k2.Keyboard_Key.N1))
			i_key_np := k2.Keyboard_Key(i + int(k2.Keyboard_Key.NP_1))

			if k2.key_went_down(i_key_n) ||k2.key_went_down(i_key_np) {
				current_font_idx = i
			}

			if i == current_font_idx {
				size := k2.measure_text(text, ui_font_size)
				k2.draw_rect_vec(pos, size, k2.LIGHT_YELLOW)
			}

			k2.draw_text(text, pos, ui_font_size, k2.BLACK)
		}
	}

	// CURRENT FONT SIZE
	{
		sign: f32
		if k2.key_is_held(.Equal) || k2.key_is_held(.NP_Add) 		{ sign = +1 }
		if k2.key_is_held(.Minus) || k2.key_is_held(.NP_Subtract)	{ sign = -1 }
		if sign != 0 {
			FONT_SIZE_CHANGE_SPEED :: 20 // in px/sec
			current_font_size += sign * FONT_SIZE_CHANGE_SPEED * k2.get_frame_time()
			current_font_size = clamp(current_font_size, 10, 100)
		}

		text := fmt.tprintf("[+/-] Font size: %.1f", current_font_size)
		pos := Vec2 { 40, 30 + (len(fonts)+1)*UI_LINE_HEIGHT }
		k2.draw_text(text, pos, ui_font_size, k2.BLACK)
	}

	// STATIC / DYNAMIC FONT TOGGLE
	{
		if k2.key_went_down(.S) {
			use_static_font = !use_static_font
		}

		text := fmt.tprintf(
			"[S] Static font (%v px): %v",
			STATIC_FONT_SIZE,
			use_static_font ? "on" : "off",
		)

		pos := Vec2 { 40, 30 + (len(fonts)+2)*UI_LINE_HEIGHT }
		k2.draw_text(text, pos, ui_font_size, k2.BLACK)
	}

	// CURRENT FONT FACE
	{
		LEFT, TOP :: 400, 30
		font := fonts[current_font_idx].font

		if use_static_font {
			font = fonts[current_font_idx].static_font
		}

		line_height := k2.measure_text("", current_font_size, font).y
		pos := Vec2 { LEFT, TOP }
		for char in ' '..='~' {
			text := string([]u8 { u8(char) })
			size := k2.measure_text(text, current_font_size, font)
			k2.draw_rect_vec(pos, size, k2.LIGHT_RED)
			k2.draw_text(text, pos, current_font_size, k2.BLACK, font)

			pos.x += line_height
			if pos.x+line_height > screen_size.x-40 {
				pos = { LEFT, pos.y+line_height }
			}
		}


		for text, i in ([?] string {
			"000,0,000",
			" 000,1,000 ",
			"  000,2,000  ",
			"   000,3,000   ",
			"    000,4,000    ",
		}) {
			pos1 := Vec2 { LEFT, pos.y + f32(i+2)*line_height }
			size := k2.measure_text(text, current_font_size, font)
			k2.draw_rect_vec(pos1, size, k2.LIGHT_RED)
			k2.draw_text(text, pos1, current_font_size, k2.BLACK, font)
		}

		add_chinese_japanese := current_font_idx == 4

		pos = { LEFT+8*current_font_size, pos.y + 2*line_height }
		text := DEFAULT_TEXT

		if add_chinese_japanese {
			text = DEFAULT_TEXT + CHINESE_JAPANESE_TEXT
		}

		size := k2.measure_text(text, current_font_size, font)
		k2.draw_rect_vec(pos, size, k2.LIGHT_RED)
		k2.draw_text(text, pos, current_font_size, k2.BLACK, font)
	}

	// HINTS
	{
		hits_text := fmt.tprintf(
			"Press 1..%i to change font\nPress +/- to change size\nPress S to toggle static font",
			len(fonts),
		)

		hits_pos := Vec2 { 40, screen_size.y-30-3*UI_LINE_HEIGHT }
		k2.draw_text(hits_text, hits_pos, ui_font_size, k2.BLACK)
	}

	k2.present()
	free_all(context.temp_allocator)
	return true
}

shutdown :: proc() {
	for f in fonts {
		if f.bytes != nil {
			k2.destroy_font(f.font)
		}

		k2.destroy_font(f.static_font)
	}
	k2.shutdown()
}

main :: proc() {
	init()
	for step() {}
	shutdown()
}
