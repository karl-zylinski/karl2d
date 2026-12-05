package karl2d_multitexture_example

import k2 "../.."
import "core:mem"
import "core:fmt"

_ :: fmt
_ :: mem

main :: proc() {
	init()
	for step() {}
	shutdown()
}

shd: k2.Shader
tex1: k2.Texture
tex2: k2.Texture

init :: proc() {
	k2.init(1080, 1080, "Karl2D Multitexture Example")

	shd_compiled, compile_shd_errors, compile_shd_ok := k2.compile_shader_from_bytes(
		k2.DEFAULT_VERTEX_SHADER,
		#load("multitexture_shader_fragment.glsl"),
		context.temp_allocator,
	)

	if !compile_shd_ok {
		panic(k2.format_shader_compile_errors(compile_shd_errors, "Failed compiling shader"))
	}
	
	shd_error: k2.Load_Shader_Error
	shd_ok: bool
	shd, shd_error, shd_ok = k2.load_shader(shd_compiled)

	if !shd_ok {
		panic(shd_error)
	}
	
	tex1 = k2.load_texture_from_bytes(#load("../basics/sixten.jpg"))
	tex2 = k2.load_texture_from_bytes(#load("../snake/food.png"))

	k2.set_shader_texture(shd, shd.texture_lookup["tex2"], tex2)
}

step :: proc() -> bool {
	if !k2.update() {
		return false
	}

	k2.set_shader(shd)
	k2.clear(k2.BLUE)

	k2.draw_rect({10, 10, 60, 60}, k2.GREEN)
	k2.draw_rect({20, 20, 40, 40}, k2.BLACK)
	k2.draw_circle({120, 40}, 30, k2.BLACK)
	k2.draw_circle({120, 40}, 20, k2.GREEN)
	k2.draw_texture_fit(tex1, k2.get_texture_rect(tex1), {10, 200, 900, 500})

	k2.present()
	free_all(context.temp_allocator)
	return true
}

shutdown :: proc() {
	k2.destroy_texture(tex1)
	k2.destroy_texture(tex2)
	k2.destroy_shader(shd)
	k2.shutdown()
}