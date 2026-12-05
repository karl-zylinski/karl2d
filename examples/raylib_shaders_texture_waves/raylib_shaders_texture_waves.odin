// Based on https://github.com/raysan5/raylib/blob/master/examples/shaders/shaders_texture_waves.c

package karl2d_raylib_shaders_texture_waves_example

import k2 "../.."

SCREEN_WIDTH :: 800
SCREEN_HEIGHT :: 450

main :: proc() {
	k2.init(SCREEN_WIDTH, SCREEN_HEIGHT, "Karl2D: texture waves (raylib [shaders] example - texture waves)")

	texture := k2.load_texture_from_file("space.png")

	shd_compiled, compile_shd_errors, compile_shd_ok := k2.compile_shader_from_bytes(
		k2.DEFAULT_VERTEX_SHADER,
		#load("wave_fragment.glsl"),
		context.temp_allocator,
	)

	if !compile_shd_ok {
		panic(k2.format_shader_compile_errors(compile_shd_errors, "Failed compiling shader"))
	}

	shader, shader_error, shader_ok := k2.load_shader(shd_compiled)

	if !shader_ok {
		panic(shader_error)
	}

	seconds_loc := shader.constant_lookup["seconds"]
	freq_x_loc := shader.constant_lookup["freqX"]
	freq_y_loc := shader.constant_lookup["freqY"]
	amp_x_loc := shader.constant_lookup["ampX"]
	amp_y_loc := shader.constant_lookup["ampY"]
	speed_x_loc := shader.constant_lookup["speedX"]
	speed_y_loc := shader.constant_lookup["speedY"]

	freq_x := f32(25)
	freq_y := f32(25)
	amp_x := f32(5)
	amp_y := f32(5)
	speed_x := f32(8)
	speed_y := f32(8)

	screen_size := [2]f32 { f32(k2.get_screen_width()),	f32(k2.get_screen_height()) }
	k2.set_shader_constant(shader, shader.constant_lookup["size"], screen_size)
	k2.set_shader_constant(shader, freq_x_loc, freq_x)
	k2.set_shader_constant(shader, freq_y_loc, freq_y)
	k2.set_shader_constant(shader, amp_x_loc, amp_x)
	k2.set_shader_constant(shader, amp_y_loc, amp_y)
	k2.set_shader_constant(shader, speed_x_loc, speed_x)
	k2.set_shader_constant(shader, speed_y_loc, speed_y)

	for k2.update() {
		k2.set_shader_constant(shader, seconds_loc, f32(k2.get_time()))
		k2.set_shader(shader)

		k2.draw_texture(texture, {0, 0})
		k2.draw_texture(texture, {f32(k2.get_texture_width(texture)), 0})

		k2.set_shader(nil)
		k2.present()

		free_all(context.temp_allocator)
	}

	k2.destroy_shader(shader)
	k2.destroy_texture(texture)

	k2.shutdown()
}