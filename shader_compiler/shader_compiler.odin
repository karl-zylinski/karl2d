/* API for Karl2D's shader compiler. This compiler takes GLSL 330 and outputs DXBC, GLSL, GLSL ES
and SPIR-V.

The compiler has no dependencies and does not implement any features that Karl2D does not use. It is
therefore very fast at compiling. The runtime performance of the shaders is similar to those
outputted by other compilers.

The added feature to GLSL 330 is an `#include` directive. */
#+vet explicit-allocators
package karl2d_shader_compiler

import "base:runtime"

// A target is a shading language, bytecode or some kind of IR. It's the stuff a renderer API such
// as D3D11, OpenGL etc can read.
Target :: enum u8 {
	// GL backend
	GLSL_330,

	// WebGL and GL backend in ES mode
	GLSL_ES_300,

	// Not used by any Karl2D backend right now. But could be used for Vulkan, modern DX or GL
	SPIRV,

	// D3D11
	DXBC,
}

Shader_Stage :: enum u8 {
	Vertex,
	Fragment,
}

// When an #include is hit, this is run. It should return the contents of the included file.
//
// `filename` is the file it wants to load. It's the resolved filename, which means: If you are
// compiling `a/b.glsl` and that shader includes `c/d.glsl` which in turn includes `e.glsl` then
// `filename == "a/c/e.glsl"`, `included_from == "a/c/d.glsl"` and `root_filename == "a/b.glsl"`
//
// `stage` can also be used to identify the shader, if you just need to know if the vertex or
// fragment stage.
//
// Use `allocator` to allocate the returned data.
Load_Include_Proc :: proc(
	filename: string,
	included_from: string,
	root_filename: string,
	stage: Shader_Stage,
	allocator: runtime.Allocator,
) -> (data: []u8, ok: bool)

Compile_Options :: struct {
	no_optimization: bool,
	debug_info: bool,
}

// A compiled shader is a binary blob that contains all the info about the shader and the bytecode
// or source code (GLSL is passed as source code).
Compiled_Shader :: distinct []u8

// `shader_info_of` returns this struct. It's a view into `Compiled_Shader` where you can look at
// the data it contains.
Shader_Info :: struct {
	// A shader can be compiled for multiple targets
	targets: bit_set[Target],

	// The compiled or transpiled code that can be fed into the rendering API
	code: [Target]Target_Code,

	// While Target_Code contains code for each stage (vertex and fragment). The constants and
	// inputs etc below are shared for the whole _program_, which is the linked combo of the vertex
	// and fragment programs.

	// How big the constant buffer is (there is only one big, shared buffer).
	//
	// Technical note: If `uses_frag_coord_flip` is true, then a Vec2 for the
	// `frag_coord_flip_offset` is included, which may make the constants larger than expected.
	constants_size: int,

	// How many inputs, stuff like vertex positions, uvs, colors etc
	num_inputs: int,

	// How many constants there are in the shader program
	num_constants: int,

	// How many textures are there. For DXBC we always have sampler per texture, to match GLSL etc
	num_textures: int,

	// These are for renderers that have a flipped frag coord space, i.e. the fragment coords start
	// in bottom left instead of top left. Top left is therefore considered "not flipped".
	uses_frag_coord_flip: bool,
	frag_coord_flip_offset: int,

	// The fields above are fetched from / views into this data.
	compiled: Compiled_Shader,
}

Compile_Error :: struct {
	message: string,
	file: string,
	line: int,
}

// The compiler output. This may be bytecode (DXBC) or source GLSL / GLSL ES
Target_Code :: struct {
	vertex: []u8,
	fragment: []u8,
}

Input_Type :: enum u8 {
	F32,
	Vec2,
	Vec3,
	Vec4,
}

// An input such as a position, color, uv or something custom
Input_Info :: struct {
	name: string,
	type: Input_Type,
	location: int,
}

// A constant such as a model-view-projection matrix etc
Constant_Info :: struct {
	name: string,
	offset: int,
	size: int,
	default_value: []u8,
	rows: int,
	columns: int,
	array_len: int,
	array_stride: int,
}

// A texture slot. In DXBC each texture has a dedicated sampler.
Texture_Info :: struct {
	name: string,
	used_in_vertex_shader: bool,
}

// Compile a vertex + fragment shader by reading them from a buffer of bytes (for example, a read
// file). Returns `true` in the third return value on success. On failure, the `[]Compile_Error`
// return value contains a list of errors.
//
// `targets` specifies which output formats to use.
//
// The shaders can #include other files. Provide a `load_include` procedure to be run when an
// `#include` is hit. `load_include` will be passed `vertex_filename` or `fragment_filename` as
// `root_filename`. Use the information provided to `load_include` to locate the included file's
// data. This can be done by either loading it from disk or fetching it from some previously loaded
// memory.
//
// `vertex_filename` and `fragment_filename` are also used for debug information, in for example
// `Compile_Error` or in the shader's native debug info.
//
// `temp_allocator` is used for all intermediate data. Nothing allocated with it is freed by the
// compiler, so it should be an arena that you free after the call.
compile :: proc(
	vertex_source: []u8,
	vertex_filename: string,
	fragment_source: []u8,
	fragment_filename: string,
	load_include: Load_Include_Proc,
	targets: bit_set[Target],
	options := Compile_Options {},
	allocator := context.allocator,
	temp_allocator := context.temp_allocator,
	error_allocator := context.temp_allocator,
) -> (Compiled_Shader, []Compile_Error, bool) {
	return _compile(
		vertex_source,
		vertex_filename,
		fragment_source,
		fragment_filename,
		load_include,
		targets,
		options,
		allocator,
		temp_allocator,
		error_allocator,
	)
}

// Fetch reflection info about a compiled shader, so you know what it actually contains
shader_info_of :: proc(compiled: Compiled_Shader) -> (si: Shader_Info, ok: bool) {
	return _shader_info_of(compiled)
}

// Get the reflection info about one of the inputs in the shader. The `index` should be in range
// 0 to Shader_Info.num_inputs
input_info_of :: proc(si: Shader_Info, index: int) -> Input_Info {
	return _input_info_of(si, index)
}

// The reflection info about one of the constants in the shader. The `index` should be in the range
// 0 to Shader_Info.num_constants
constant_info_of :: proc(si: Shader_Info, index: int) -> Constant_Info {
	return _constant_info_of(si, index)
}

// The reflection info about one of the textures in the shader. The `index` should be in the range
// 0 to Shader_Info.num_textures. For DXBC each texture has a sampler on the same index
texture_info_of :: proc(si: Shader_Info, index: int) -> Texture_Info {
	return _texture_info_of(si, index)
}
