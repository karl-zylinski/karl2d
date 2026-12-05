#+vet explicit-allocators
#+build !js
package karl2d_shader_compiler

import "base:runtime"
import "core:fmt"
import "core:os"
import "core:strings"

load_include_from_disk :: proc(
	filename: string,
	included_from: string,
	root_filename: string,
	stage: Shader_Stage,
	allocator: runtime.Allocator,
) -> (data: []u8, ok: bool) {
	file_data, err := os.read_entire_file_from_path(filename, allocator)
	return file_data, err == nil
}

main :: proc() {
	vertex_input: string
	fragment_input: string
	output: string
	dump_dir: string
	targets: bit_set[Target]
	no_optimization := false
	debug_info := false

	for arg in os.args[1:] {
		if strings.has_prefix(arg, "-out:") {
			output = arg[5:]
		} else if strings.has_prefix(arg, "-dump:") {
			dump_dir = arg[6:]
		} else if arg == "-glsl" {
			targets += { .GLSL_330 }
		} else if arg == "-glsl-es" {
			targets += { .GLSL_ES_300 }
		} else if arg == "-spirv" {
			targets += { .SPIRV }
		} else if arg == "-dxbc" {
			targets += { .DXBC }
		} else if arg == "-no-opt" {
			no_optimization = true
		} else if arg == "-debug" {
			debug_info = true
		} else if strings.has_prefix(arg, "-") {
			fmt.eprintfln("Unknown option %s", arg)
			os.exit(1)
		} else if vertex_input == "" {
			vertex_input = arg
		} else if fragment_input == "" {
			fragment_input = arg
		} else {
			fmt.eprintfln("Unexpected argument %s", arg)
			os.exit(1)
		}
	}

	show_usage := false

	if fragment_input == "" {
		show_usage = true
	}

	if output == "" {
		show_usage = true
	}

	if show_usage {
		fmt.eprintln(
			"Usage: shader_compiler vertex.glsl fragment.glsl -out:shader.k2shader [-glsl] " +
			"[-glsl-es] [-dxbc] [-spirv] [-no-opt] [-debug] [-dump:folder]\n",
		)
		fmt.eprintln(
			"Input shaders should be roughly GLSL version 330, minus the features that Karl2D " +
			"don't support.\nglsl, glsl-es and dxbc are compiled when no target is chosen.",
		)
		os.exit(1)
	}

	if targets == {} {
		targets = { .GLSL_330, .GLSL_ES_300, .DXBC }
	}

	options := Compile_Options {
		no_optimization = no_optimization,
		debug_info = debug_info,
	}

	vertex_source, vertex_read_err := os.read_entire_file_from_path(
		vertex_input,
		context.allocator,
	)

	if vertex_read_err != nil {
		fmt.eprintfln("Cannot read %s", vertex_input)
		os.exit(1)
	}

	fragment_source, fragment_read_err := os.read_entire_file_from_path(
		fragment_input,
		context.allocator,
	)

	if fragment_read_err != nil {
		fmt.eprintfln("Cannot read %s", fragment_input)
		os.exit(1)
	}

	compiled, errors, ok := compile(
		vertex_source,
		vertex_input,
		fragment_source,
		fragment_input,
		load_include_from_disk,
		targets,
		options,
		context.allocator,
		context.temp_allocator,
		context.temp_allocator,
	)

	if !ok {
		for e in errors {
			fmt.eprintfln("%s(%d): %s", e.file, e.line, e.message)
		}

		os.exit(1)
	}

	if os.write_entire_file(output, ([]u8)(compiled)) != nil {
		fmt.eprintfln("Cannot write %s", output)
		os.exit(1)
	}

	if dump_dir == "" {
		return
	}

	names := [Target][2]string {
		.GLSL_330 = { "vertex.glsl", "fragment.glsl" },
		.GLSL_ES_300 = { "vertex.es.glsl", "fragment.es.glsl" },
		.SPIRV = { "vertex.spv", "fragment.spv" },
		.DXBC = { "vertex.dxbc", "fragment.dxbc" },
	}

	os.make_directory(dump_dir)
	si, _ := shader_info_of(compiled)

	for target in Target {
		if target not_in si.targets {
			continue
		}

		vertex_err := os.write_entire_file(
			fmt.tprintf("%s/%s", dump_dir, names[target][0]),
			si.code[target].vertex,
		)
		fragment_err := os.write_entire_file(
			fmt.tprintf("%s/%s", dump_dir, names[target][1]),
			si.code[target].fragment,
		)

		if vertex_err != nil || fragment_err != nil {
			fmt.eprintfln("Cannot write to %s", dump_dir)
			os.exit(1)
		}
	}
}
