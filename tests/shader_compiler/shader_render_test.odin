package karl2d_shader_render_test

import k2 "../.."
import sc "../../shader_compiler"
import "base:runtime"
import "../../log"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"

SIZE :: 256

compare :: proc(dir_a: string, dir_b: string) {
	files, files_err := os.read_all_directory_by_path(dir_a, context.allocator)

	if files_err != nil {
		fmt.eprintfln("Cannot list %s", dir_a)
		os.exit(1)
	}

	slice.sort_by(files, proc(a, b: os.File_Info) -> bool { return a.name < b.name })
	worst := 0

	for f in files {
		if !strings.has_suffix(f.name, ".rgba") {
			continue
		}

		a, a_err := os.read_entire_file_from_path(f.fullpath, context.allocator)
		b, b_err := os.read_entire_file_from_path(
			fmt.tprintf("%s/%s", dir_b, f.name),
			context.allocator,
		)

		if a_err != nil || b_err != nil || len(a) != len(b) {
			fmt.printfln("%-32s MISSING", f.name)
			worst = 255
			continue
		}

		max_diff := 0
		different := 0

		for i in 0..<len(a) {
			d := abs(int(a[i]) - int(b[i]))

			if d > 2 {
				different += 1
			}

			max_diff = max(max_diff, d)
		}

		worst = max(worst, max_diff)
		fmt.printfln(
			"%-32s max diff %3d, values off by more than 2: %d",
			f.name,
			max_diff,
			different,
		)
	}

	fmt.printfln("Worst difference: %d", worst)
}

check_errors :: proc() {
	error_dir := #directory + "errors"
	files, files_err := os.read_all_directory_by_path(error_dir, context.allocator)

	if files_err != nil {
		fmt.eprintfln("Cannot list %s", error_dir)
		os.exit(1)
	}

	slice.sort_by(files, proc(a, b: os.File_Info) -> bool { return a.name < b.name })
	accepted := 0

	count := 0

	for f in files {
		if !strings.has_suffix(f.name, "_vertex.glsl") {
			continue
		}

		count += 1
		fragment_path := strings.concatenate(
			{ strings.trim_suffix(f.fullpath, "_vertex.glsl"), "_fragment.glsl" },
		)
		vertex_source, vertex_err := os.read_entire_file_from_path(f.fullpath, context.allocator)
		fragment_source, fragment_err := os.read_entire_file_from_path(
			fragment_path,
			context.allocator,
		)

		if vertex_err != nil || fragment_err != nil {
			fmt.eprintfln("Cannot read %s", f.name)
			os.exit(1)
		}

		_, errors, ok := sc.compile(
			vertex_source,
			f.fullpath,
			fragment_source,
			fragment_path,
			nil,
			{ .GLSL_330, .GLSL_ES_300, .DXBC },
		)

		if ok {
			fmt.printfln("%-44s WAS ACCEPTED", f.name)
			accepted += 1
		} else {
			for e in errors {
				fmt.printfln("%s(%d): %s", e.file, e.line, e.message)
			}
		}
	}

	fmt.printfln("%d error shaders, %d wrongly accepted", count, accepted)

	if accepted > 0 {
		os.exit(1)
	}
}

run_on_device :: proc() {
	load_include :: proc(
		filename: string,
		included_from: string,
		root_filename: string,
		stage: k2.Shader_Stage,
		allocator: runtime.Allocator,
	) -> ([]u8, bool) {
		return k2.read_entire_file(fmt.tprintf("shaders/%s", filename), allocator)
	}

	files := #load_directory("shaders")
	k2.init(SIZE, SIZE, "Shader render test")
	texels: [8 * 8 * 4]u8

	for y in 0..<8 {
		for x in 0..<8 {
			i := (y * 8 + x) * 4
			texels[i + 0] = u8(x * 36)
			texels[i + 1] = u8(y * 36)
			texels[i + 2] = (x + y) % 2 == 0 ? 255 : 32
			texels[i + 3] = 255
		}
	}

	tex := k2.load_texture_from_bytes_raw(texels[:], 8, 8, .RGBA_8_Norm)
	k2.set_texture_sampler(
		tex,
		k2.Texture_Sampler { scale_up_filter = .Point, scale_down_filter = .Point },
	)
	render_texture := k2.create_render_texture(SIZE, SIZE)
	failures := 0
	count := 0

	for f in files {
		if !strings.has_suffix(f.name, "_vertex.glsl") {
			continue
		}

		fragment_name := strings.concatenate(
			{ strings.trim_suffix(f.name, "_vertex.glsl"), "_fragment.glsl" },
			context.temp_allocator,
		)
		fragment_source: []u8

		for other in files {
			if other.name == fragment_name {
				fragment_source = other.data
			}
		}

		k2.update()
		count += 1
		compiled, compile_errors, compiled_ok := k2.compile_shader_from_bytes(
			f.data,
			fragment_source,
			context.temp_allocator,
			load_include = load_include,
		)
		shd, shd_err, shd_ok := k2.load_shader(compiled)

		if !compiled_ok || !shd_ok {
			log.errorf(
				"SHADERTEST %s FAILED TO LOAD\n%s%s",
				f.name,
				k2.format_shader_compile_errors(compile_errors, ""),
				shd_err,
			)
			failures += 1
			continue
		}

		k2.set_render_texture(render_texture)
		k2.clear(k2.BLACK)
		k2.set_shader(shd)

		if loc, loc_ok := shd.constant_lookup["time"]; loc_ok {
			k2.set_shader_constant(shd, loc, f32(1.25))
		}

		if loc, loc_ok := shd.constant_lookup["resolution"]; loc_ok {
			k2.set_shader_constant(shd, loc, k2.Vec2 { SIZE, SIZE })
		}

		k2.draw_texture_ex(tex, { 0, 0, 8, 8 }, { 0, 0, SIZE, SIZE }, {}, 0)
		k2.set_shader(nil)
		k2.set_render_texture(nil)
		k2.clear(k2.BLACK)
		k2.draw_texture(render_texture.texture, { 0, 0 })
		screen, read_ok := k2.load_image_from_screen(context.temp_allocator)
		k2.present()
		k2.destroy_shader(shd)

		if !read_ok {
			log.errorf("SHADERTEST %s FAILED TO READ SCREEN", f.name)
			failures += 1
			free_all(context.temp_allocator)
			continue
		}

		pixels := slice.reinterpret([]u8, screen.pixels)
		width := screen.width
		bad := 0
		bad_cells: bit_set[0..<16]

		for y in 0..<SIZE {
			for x in 0..<SIZE {
				i := (y * width + x) * 4

				if pixels[i] != 0 || pixels[i + 1] != 255 || pixels[i + 2] != 0 {
					bad += 1
					bad_cells += { y / 64 * 4 + x / 64 }
				}
			}
		}

		middle := (SIZE / 2 * width + SIZE / 2) * 4

		if !strings.has_prefix(f.name, "check_") {
			log.infof(
				"SHADERTEST %s rendered, read %v, middle pixel %v",
				f.name,
				read_ok,
				pixels[middle:middle + 4],
			)
		} else if bad == 0 && read_ok {
			log.infof("SHADERTEST %s ok", f.name)
		} else {
			log.errorf(
				"SHADERTEST %s %d PIXELS FAILED in cells %v, read %v",
				f.name,
				bad,
				bad_cells,
				read_ok,
			)
			failures += 1
		}

		free_all(context.temp_allocator)
	}

	log.infof(
		"SHADERTEST DONE %d shaders, %d failures, screen %dx%d",
		count,
		failures,
		k2.get_screen_width(),
		k2.get_screen_height(),
	)

	for k2.update() {
		k2.clear(failures == 0 ? k2.GREEN : k2.RED)
		k2.present()
	}

	k2.shutdown()
}

main :: proc() {
	when ODIN_PLATFORM_SUBTARGET == .Android {
		run_on_device()
		return
	}

	if len(os.args) == 4 && os.args[1] == "compare" {
		compare(os.args[2], os.args[3])
		return
	}

	if len(os.args) == 2 && os.args[1] == "errors" {
		check_errors()
		return
	}

	if len(os.args) != 2 {
		fmt.eprintln("Usage: shader_render_test output_folder")
		fmt.eprintln("       shader_render_test compare folder_a folder_b")
		os.exit(1)
	}

	out_dir := os.args[1]
	os.make_directory_all(out_dir)
	shader_dir := #directory + "shaders"
	files, files_err := os.read_all_directory_by_path(shader_dir, context.allocator)

	if files_err != nil {
		fmt.eprintfln("Cannot list %s", shader_dir)
		os.exit(1)
	}

	slice.sort_by(files, proc(a, b: os.File_Info) -> bool { return a.name < b.name })
	k2.init(
		SIZE,
		SIZE,
		"Shader render test",
		{ disable_auto_scale_hint = true, disable_vsync = true },
	)
	texels: [8 * 8 * 4]u8

	for y in 0..<8 {
		for x in 0..<8 {
			i := (y * 8 + x) * 4
			texels[i + 0] = u8(x * 36)
			texels[i + 1] = u8(y * 36)
			texels[i + 2] = (x + y) % 2 == 0 ? 255 : 32
			texels[i + 3] = 255
		}
	}

	tex := k2.load_texture_from_bytes_raw(texels[:], 8, 8, .RGBA_8_Norm)
	k2.set_texture_sampler(
		tex,
		k2.Texture_Sampler { scale_up_filter = .Point, scale_down_filter = .Point },
	)
	failures := 0
	count := 0

	for f in files {
		if !strings.has_suffix(f.name, "_vertex.glsl") {
			continue
		}

		k2.update()
		count += 1
		fragment_path := strings.concatenate(
			{ strings.trim_suffix(f.fullpath, "_vertex.glsl"), "_fragment.glsl" },
			context.temp_allocator,
		)
		compiled, compile_errors, compiled_ok := k2.compile_shader_from_files(
			f.fullpath,
			fragment_path,
			context.temp_allocator,
		)
		shd, shd_err, shd_ok := k2.load_shader(compiled)

		if !compiled_ok || !shd_ok {
			fmt.printfln("%-32s FAILED TO LOAD", f.name)
			fmt.println(k2.format_shader_compile_errors(compile_errors, ""))
			fmt.println(shd_err)
			failures += 1
			continue
		}

		k2.clear(k2.BLACK)
		k2.set_shader(shd)

		if loc, loc_ok := shd.constant_lookup["time"]; loc_ok {
			k2.set_shader_constant(shd, loc, f32(1.25))
		}

		if loc, loc_ok := shd.constant_lookup["resolution"]; loc_ok {
			k2.set_shader_constant(shd, loc, k2.Vec2 { SIZE, SIZE })
		}

		k2.draw_texture_ex(tex, { 0, 0, 8, 8 }, { 0, 0, SIZE, SIZE }, {}, 0)

		screen, read_ok := k2.load_image_from_screen(context.temp_allocator)

		if !read_ok {
			fmt.eprintln("Cannot read the screen")
			os.exit(1)
		}

		pixels := slice.reinterpret([]u8, screen.pixels)
		k2.present()
		k2.set_shader(nil)
		k2.destroy_shader(shd)
		name := strings.trim_suffix(f.name, "_vertex.glsl")

		if os.write_entire_file(fmt.tprintf("%s/%s.rgba", out_dir, name), pixels) != nil {
			fmt.eprintfln("Cannot write to %s", out_dir)
			os.exit(1)
		}

		if !strings.has_prefix(f.name, "check_") {
			fmt.printfln("%-32s rendered", f.name)
			continue
		}

		bad := 0

		for i := 0; i < len(pixels); i += 4 {
			if pixels[i] != 0 || pixels[i + 1] != 255 || pixels[i + 2] != 0 {
				bad += 1
			}
		}

		if bad == 0 {
			fmt.printfln("%-32s ok", f.name)
		} else {
			fmt.printfln("%-32s %d PIXELS FAILED", f.name, bad)
			failures += 1
		}
	}

	k2.shutdown()
	fmt.printfln("%d shaders, %d failures", count, failures)

	if failures > 0 {
		os.exit(1)
	}
}
