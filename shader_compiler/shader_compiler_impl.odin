#+vet explicit-allocators
#+private package
package karl2d_shader_compiler

import "base:runtime"
import "core:fmt"

Stage :: enum u8 {
	Shared,
	Vertex,
	Fragment,
}

Source_File :: struct {
	name: string,
	source: []u8,
	included: bool,
	root_filename: string,
	stage: Shader_Stage,
}

Expr_Index :: distinct i32
Stmt_Index :: distinct i32
Var_Index :: distinct i32
Func_Index :: distinct i32
Type_Index :: distinct i32

Expr_Kind :: enum u8 {
	None,
	Literal,
	Var,
	Binary,
	Unary,
	Assign,
	Ternary,
	Call,
	Builtin_Call,
	Construct,
	Index,
	Field,
	Swizzle,
	Comma,
}

Expr :: struct {
	kind: Expr_Kind,
	op: Token_Kind,
	postfix: bool,
	swizzle_count: u8,
	swizzle: [4]u8,
	builtin: Builtin,
	file: u16,
	line: i32,
	type: Type_Index,
	a: Expr_Index,
	b: Expr_Index,
	c: Expr_Index,
	args_start: i32,
	args_count: i32,
	var: Var_Index,
	func: Func_Index,
	field: i32,
	depth: u16,
	ival: i64,
	fval: f64,
}

MAX_NESTING :: 256
MAX_EXPR_DEPTH :: 1000

Stmt_Kind :: enum u8 {
	None,
	Block,
	Decl,
	Expr,
	If,
	For,
	While,
	Do_While,
	Return,
	Break,
	Continue,
	Discard,
	Switch,
	Case,
	Default,
}

Stmt :: struct {
	kind: Stmt_Kind,
	file: u16,
	line: i32,
	next: Stmt_Index,
	first: Stmt_Index,
	expr: Expr_Index,
	post: Expr_Index,
	body: Stmt_Index,
	else_body: Stmt_Index,
	var: Var_Index,
}

Var_Kind :: enum u8 {
	Local,
	Param,
	Global,
	Uniform,
	Input,
	Output,
	Builtin,
}

Param_Qualifier :: enum u8 {
	In,
	Out,
	Inout,
}

Interpolation :: enum u8 {
	Smooth,
	Flat,
}

Builtin_Var :: enum u8 {
	None,
	Position,
	Frag_Coord,
	Vertex_ID,
	Instance_ID,
	Front_Facing,
	Frag_Depth,
}

Var :: struct {
	name: string,
	type: Type_Index,
	kind: Var_Kind,
	stage: Stage,
	is_const: bool,
	has_const_value: bool,
	dynamic_index: bool,
	written: bool,
	keep_decl: bool,
	param_qualifier: Param_Qualifier,
	interpolation: Interpolation,
	builtin: Builtin_Var,
	used: bit_set[Stage],
	used_init: bit_set[Stage],
	file: u16,
	line: i32,
	location: i32,
	offset: i32,
	init: Expr_Index,
	ival: i64,
	fval: f64,
}

Func :: struct {
	name: string,
	return_type: Type_Index,
	params: []Var_Index,
	body: Stmt_Index,
	stage: Stage,
	has_body: bool,
	fragment_only: bool,
	fragment_only_file: u16,
	fragment_only_line: i32,
	fragment_only_what: string,
	used: bit_set[Stage],
	visiting: bit_set[Stage],
	file: u16,
	line: i32,
}

Decl_Kind :: enum u8 {
	Struct,
	Var,
	Func,
}

Decl :: struct {
	kind: Decl_Kind,
	index: i32,
}

Compiler :: struct {
	allocator: runtime.Allocator,
	error_allocator: runtime.Allocator,
	targets: bit_set[Target],
	options: Compile_Options,
	load_include: Load_Include_Proc,
	files: [dynamic]Source_File,
	tokens: [dynamic]Token,
	macros: [dynamic]Macro,
	tok: int,
	types: [dynamic]Type,
	exprs: [dynamic]Expr,
	expr_args: [dynamic]Expr_Index,
	stmts: [dynamic]Stmt,
	vars: [dynamic]Var,
	funcs: [dynamic]Func,
	decls: [dynamic]Decl,
	scope: [dynamic]Var_Index,
	scope_marks: [dynamic]int,
	visible_local_structs: int,
	stage: Stage,
	cur_func: Func_Index,
	loop_depth: int,
	switch_depth: int,
	nesting: int,
	uses_frag_coord_flip: bool,
	frag_coord_flip_offset: int,
	main_funcs: [Stage]Func_Index,
	uniforms: [dynamic]Var_Index,
	textures: [dynamic]Var_Index,
	inputs: [dynamic]Var_Index,
	varyings: [dynamic]Varying,
	frag_output: Var_Index,
	constants_size: int,
	failed: bool,
	error: Compile_Error,
}

Varying :: struct {
	vertex_var: Var_Index,
	fragment_var: Var_Index,
}

compile_error :: proc(c: ^Compiler, file: u16, line: i32, format: string, args: ..any) {
	if c.failed {
		return
	}

	c.failed = true
	name := ""

	if int(file) < len(c.files) {
		name = c.files[file].name
	}

	c.error = {
		message = fmt.aprintf(format, ..args, allocator = c.error_allocator),
		file = fmt.aprint(name, allocator = c.error_allocator),
		line = int(line),
	}

	if len(c.tokens) > 0 {
		c.tok = len(c.tokens) - 1
	}
}

_compile :: proc(
	vertex_source: []u8,
	vertex_filename: string,
	fragment_source: []u8,
	fragment_filename: string,
	load_include: Load_Include_Proc,
	targets: bit_set[Target],
	options: Compile_Options,
	allocator: runtime.Allocator,
	temp_allocator: runtime.Allocator,
	error_allocator: runtime.Allocator,
) -> (Compiled_Shader, Compile_Error, bool) {
	if targets == {} {
		return nil, { message = "No targets to compile for" }, false
	}

	c := new(Compiler, temp_allocator)
	c.allocator = temp_allocator
	c.error_allocator = error_allocator
	c.targets = targets
	c.options = options
	c.load_include = load_include

	source_len := len(vertex_source) + len(fragment_source)
	c.files = make([dynamic]Source_File, 0, 8, c.allocator)
	c.macros = make([dynamic]Macro, 0, 16, c.allocator)
	c.tokens = make([dynamic]Token, 0, source_len / 2 + 16, c.allocator)
	append(
		&c.files,
		Source_File {
			name = vertex_filename,
			source = vertex_source,
			included = true,
			root_filename = vertex_filename,
			stage = .Vertex,
		},
	)
	append(
		&c.files,
		Source_File {
			name = fragment_filename,
			source = fragment_source,
			root_filename = fragment_filename,
			stage = .Fragment,
		},
	)
	append(&c.tokens, Token { kind = .Stage_Vertex, file = 0, line = 1 })
	lex_file(c, 0)
	clear(&c.macros)

	for &f in c.files {
		f.included = false
	}

	c.files[1].included = true
	append(&c.tokens, Token { kind = .Stage_Fragment, file = 1, line = 1 })

	if !c.failed {
		lex_file(c, 1)
	}

	last_line := i32(1)

	for ch in fragment_source {
		if ch == '\n' {
			last_line += 1
		}
	}

	append(&c.tokens, Token { kind = .EOF, file = 1, line = last_line })
	token_count := len(c.tokens)
	c.types = make([dynamic]Type, 0, 64, c.allocator)
	c.exprs = make([dynamic]Expr, 1, token_count * 3 / 4 + 64, c.allocator)
	c.expr_args = make([dynamic]Expr_Index, 0, token_count / 2 + 32, c.allocator)
	c.stmts = make([dynamic]Stmt, 1, token_count / 5 + 32, c.allocator)
	c.vars = make([dynamic]Var, 1, token_count / 8 + 32, c.allocator)
	c.funcs = make([dynamic]Func, 1, token_count / 24 + 16, c.allocator)
	c.decls = make([dynamic]Decl, 0, token_count / 16 + 16, c.allocator)
	c.scope = make([dynamic]Var_Index, 0, 128, c.allocator)
	c.scope_marks = make([dynamic]int, 0, 32, c.allocator)
	c.uniforms = make([dynamic]Var_Index, 0, token_count / 48 + 16, c.allocator)
	c.textures = make([dynamic]Var_Index, 0, MAX_TEXTURES, c.allocator)
	c.inputs = make([dynamic]Var_Index, 0, 8, c.allocator)
	c.varyings = make([dynamic]Varying, 0, 16, c.allocator)
	init_types(c)

	if !c.failed {
		parse_program(c)
	}

	if !c.failed && !c.options.no_optimization {
		optimize_program(c)
	}

	if !c.failed {
		finish_program(c)
	}

	if c.failed {
		return nil, c.error, false
	}

	code: [Target]Target_Code

	if .GLSL_330 in c.targets {
		code[.GLSL_330].vertex = emit_glsl(c, .Vertex, false)
		code[.GLSL_330].fragment = emit_glsl(c, .Fragment, false)
	}

	if .GLSL_ES_300 in c.targets {
		code[.GLSL_ES_300].vertex = emit_glsl(c, .Vertex, true)
		code[.GLSL_ES_300].fragment = emit_glsl(c, .Fragment, true)
	}

	if .DXBC in c.targets {
		code[.DXBC].vertex = emit_dxbc(c, .Vertex)
		code[.DXBC].fragment = emit_dxbc(c, .Fragment)
	}

	if .SPIRV in c.targets {
		code[.SPIRV].vertex = emit_spirv(c, .Vertex)
		code[.SPIRV].fragment = emit_spirv(c, .Fragment)
	}

	if c.failed {
		return nil, c.error, false
	}

	bytes := serialize_compiled_shader(c, code, allocator)

	if c.failed {
		return nil, c.error, false
	}

	return Compiled_Shader(bytes), {}, true
}

_shader_info_of :: proc(compiled: Compiled_Shader) -> (si: Shader_Info, ok: bool) {
	bytes := ([]u8)(compiled)

	if len(bytes) < HEADER_SIZE + len(Target) * TARGET_ENTRY_SIZE {
		return
	}

	if get_u32(bytes, 0) != COMPILED_SHADER_MAGIC {
		return
	}

	if get_u32(bytes, 4) != COMPILED_SHADER_VERSION {
		return
	}

	si.compiled = compiled
	targets_mask := get_u32(bytes, 8)
	si.constants_size = int(get_u32(bytes, 12))
	si.num_inputs = int(get_u32(bytes, 16))
	si.num_constants = int(get_u32(bytes, 20))
	si.num_textures = int(get_u32(bytes, 24))
	frag_coord_flip_offset := get_u32(bytes, 28)

	if frag_coord_flip_offset != max(u32) {
		si.uses_frag_coord_flip = true
		si.frag_coord_flip_offset = int(frag_coord_flip_offset)
	}

	at := HEADER_SIZE

	for target in Target {
		if targets_mask & (1 << u32(target)) != 0 {
			si.targets += { target }
		}

		si.code[target].vertex = get_blob(bytes, at) or_return
		si.code[target].fragment = get_blob(bytes, at + 8) or_return
		at += TARGET_ENTRY_SIZE
	}

	tables_end := at + si.num_inputs * INPUT_ENTRY_SIZE + si.num_constants * CONSTANT_ENTRY_SIZE
	tables_end += si.num_textures * TEXTURE_ENTRY_SIZE

	if tables_end > len(bytes) {
		return {}, false
	}

	for i in 0..<si.num_inputs {
		get_blob(bytes, at + i * INPUT_ENTRY_SIZE) or_return
	}

	at += si.num_inputs * INPUT_ENTRY_SIZE

	for i in 0..<si.num_constants {
		get_blob(bytes, at + i * CONSTANT_ENTRY_SIZE) or_return
		get_blob(bytes, at + i * CONSTANT_ENTRY_SIZE + 16) or_return
	}

	at += si.num_constants * CONSTANT_ENTRY_SIZE

	for i in 0..<si.num_textures {
		get_blob(bytes, at + i * TEXTURE_ENTRY_SIZE) or_return
	}

	return si, true
}

_input_info_of :: proc(si: Shader_Info, index: int) -> Input_Info {
	bytes := ([]u8)(si.compiled)
	at := TABLES_OFFSET + index * INPUT_ENTRY_SIZE
	name, _ := get_blob(bytes, at)

	return {
		name = string(name),
		type = Input_Type(get_u32(bytes, at + 8)),
		location = int(get_u32(bytes, at + 12)),
	}
}

_constant_info_of :: proc(si: Shader_Info, index: int) -> Constant_Info {
	bytes := ([]u8)(si.compiled)
	at := TABLES_OFFSET + si.num_inputs * INPUT_ENTRY_SIZE + index * CONSTANT_ENTRY_SIZE
	name, _ := get_blob(bytes, at)
	default_value, _ := get_blob(bytes, at + 16)

	return {
		name = string(name),
		offset = int(get_u32(bytes, at + 8)),
		size = int(get_u32(bytes, at + 12)),
		default_value = default_value,
		rows = int(get_u32(bytes, at + 24)),
		columns = int(get_u32(bytes, at + 28)),
		array_len = int(get_u32(bytes, at + 32)),
		array_stride = int(get_u32(bytes, at + 36)),
	}
}

_texture_info_of :: proc(si: Shader_Info, index: int) -> Texture_Info {
	bytes := ([]u8)(si.compiled)
	at := TABLES_OFFSET + si.num_inputs * INPUT_ENTRY_SIZE
	at += si.num_constants * CONSTANT_ENTRY_SIZE
	at += index * TEXTURE_ENTRY_SIZE
	name, _ := get_blob(bytes, at)

	return {
		name = string(name),
		used_in_vertex_shader = get_u32(bytes, at + 8) != 0,
	}
}
