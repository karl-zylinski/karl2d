#+vet explicit-allocators
#+private package
package karl2d_shader_compiler

import "base:runtime"
import "core:fmt"

// Packed so that `Token` stays small, which gives some performance benefit.
Pos :: struct #packed {
	file: u16,
	line: i32,
}

Source_File :: struct {
	name: string,
	source: []u8,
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
	using pos: Pos,
	type: Type_Index,
	a: Expr_Index,
	b: Expr_Index,
	c: Expr_Index,
	args_start: i32,
	args_count: i32,
	var: Var_Index,
	func: Func_Index,
	field: i32,
	ival: i64,
	fval: f64,
}

MAX_NESTING :: 128
MAX_EXPR_DEPTH :: 96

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
	using pos: Pos,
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
	stages: bit_set[Shader_Stage],
	is_const: bool,
	dynamic_index: bool,
	written: bool,
	keep_decl: bool,
	param_qualifier: Param_Qualifier,
	interpolation: Interpolation,
	builtin: Builtin_Var,
	used: bit_set[Shader_Stage],
	used_init: bit_set[Shader_Stage],
	using pos: Pos,
	location: i32,
	offset: i32,
	init: Expr_Index,
}

Func :: struct {
	name: string,
	return_type: Type_Index,
	params: []Var_Index,
	body: Stmt_Index,
	has_body: bool,
	used: bit_set[Shader_Stage],
	using pos: Pos,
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

Program :: struct {
	temp_allocator: runtime.Allocator,
	files: []Source_File,
	types: [dynamic]Type,
	exprs: [dynamic]Expr,
	expr_args: [dynamic]Expr_Index,
	stmts: [dynamic]Stmt,
	vars: [dynamic]Var,
	funcs: [dynamic]Func,
	decls: [dynamic]Decl,
	uses_frag_coord_flip: bool,
	frag_coord_flip_offset: int,
	main_funcs: [Shader_Stage]Func_Index,
	builtin_vars: [Builtin_Var]Var_Index,
	uniforms: [dynamic]Var_Index,
	textures: [dynamic]Var_Index,
	inputs: [dynamic]Var_Index,
	stage_links: [dynamic]Stage_Link,
	frag_output: Var_Index,
	constants_size: int,
}

// The link between an output of the vertex stage and the input of a fragment stage (a "varying" in
// old GLSL terms)
Stage_Link :: struct {
	vertex_var: Var_Index,
	fragment_var: Var_Index,
}

MAX_ERRORS :: 36

add_error :: proc(
	errors: ^[dynamic]Compile_Error,
	files: []Source_File,
	pos: Pos,
	format: string,
	args: ..any,
) {
	if len(errors) >= MAX_ERRORS {
		return
	}

	append(errors, Compile_Error {
		message = fmt.aprintf(format, ..args, allocator = errors.allocator),
		file = fmt.aprint(files[pos.file].name, allocator = errors.allocator),
		line = int(pos.line),
	})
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
) -> (Compiled_Shader, []Compile_Error, bool) {
	errors := make([dynamic]Compile_Error, error_allocator)

	if targets == {} {
		append(&errors, Compile_Error { message = "No targets to compile for" })
		return nil, errors[:], false
	}

	files := make([dynamic]Source_File, temp_allocator)

	vertex_tokens, vertex_lex_ok := lex(
		&files,
		vertex_source,
		vertex_filename,
		.Vertex,
		load_include,
		temp_allocator,
		&errors,
	)

	fragment_tokens, fragment_lex_ok := lex(
		&files,
		fragment_source,
		fragment_filename,
		.Fragment,
		load_include,
		temp_allocator,
		&errors,
	)

	if !vertex_lex_ok || !fragment_lex_ok {
		return nil, errors[:], false
	}

	vertex_ast, vertex_parse_ok := parse(vertex_tokens, files[:], temp_allocator, &errors)
	fragment_ast, fragment_parse_ok := parse(fragment_tokens, files[:], temp_allocator, &errors)

	if !vertex_parse_ok || !fragment_parse_ok {
		return nil, errors[:], false
	}

	token_count := len(vertex_tokens) + len(fragment_tokens)

	pg := Program {
		temp_allocator = temp_allocator,
		files = files[:],
		types = make([dynamic]Type, temp_allocator),
		exprs = make([dynamic]Expr, 1, token_count * 3 / 4 + 64, temp_allocator),
		expr_args = make([dynamic]Expr_Index, 0, token_count / 2 + 32, temp_allocator),
		stmts = make([dynamic]Stmt, 1, token_count / 5 + 32, temp_allocator),
		vars = make([dynamic]Var, 1, token_count / 8 + 32, temp_allocator),
		funcs = make([dynamic]Func, 1, token_count / 24 + 16, temp_allocator),
		decls = make([dynamic]Decl, 0, token_count / 16 + 16, temp_allocator),
		uniforms = make([dynamic]Var_Index, 0, token_count / 48 + 16, temp_allocator),
		textures = make([dynamic]Var_Index, temp_allocator),
		inputs = make([dynamic]Var_Index, temp_allocator),
		stage_links = make([dynamic]Stage_Link, temp_allocator),
	}

	append(&pg.types, Type {})

	for t in BUILTIN_TYPES {
		append(&pg.types, t)
	}

	if !check(&pg, &vertex_ast, &fragment_ast, &errors) {
		return nil, errors[:], false
	}

	if !options.no_optimization {
		optimize_program(&pg)
	}

	mark_used_func(&pg, pg.main_funcs[.Vertex], .Vertex)
	mark_used_func(&pg, pg.main_funcs[.Fragment], .Fragment)

	code: [Target]Target_Code

	for target in targets {
		switch target {
		case .GLSL_330:
			code[target].vertex = emit_glsl(&pg, .Vertex, false)
			code[target].fragment = emit_glsl(&pg, .Fragment, false)

		case .GLSL_ES_300:
			code[target].vertex = emit_glsl(&pg, .Vertex, true)
			code[target].fragment = emit_glsl(&pg, .Fragment, true)

		case .DXBC:
			code[target].vertex = emit_dxbc(&pg, .Vertex, options)
			code[target].fragment = emit_dxbc(&pg, .Fragment, options)

		case .SPIRV:
			code[target].vertex = emit_spirv(&pg, .Vertex)
			code[target].fragment = emit_spirv(&pg, .Fragment)
		}
	}

	bytes := serialize_compiled_shader(&pg, code, targets, allocator)
	return Compiled_Shader(bytes), nil, true
}

mark_used_expr :: proc(pg: ^Program, e: Expr_Index, stage: Shader_Stage) {
	if e == 0 {
		return
	}

	ex := pg.exprs[e]

	if ex.kind == .Var {
		pg.vars[ex.var].used += { stage }
		v := pg.vars[ex.var]

		if v.kind == .Global && v.init != 0 && stage not_in v.used_init {
			pg.vars[ex.var].used_init += { stage }
			mark_used_expr(pg, v.init, stage)
		}

		return
	}

	if ex.kind == .Call {
		mark_used_func(pg, ex.func, stage)
	}

	if ex.kind == .Index &&
	   pg.exprs[ex.b].kind != .Literal &&
	   pg.types[pg.exprs[ex.a].type].kind != .Vector {
		root := pg.exprs[expr_root(pg, ex.a)]

		if root.kind == .Var {
			pg.vars[root.var].dynamic_index = true
		}
	}

	mark_used_expr(pg, ex.a, stage)
	mark_used_expr(pg, ex.b, stage)
	mark_used_expr(pg, ex.c, stage)

	for i in 0..<ex.args_count {
		mark_used_expr(pg, pg.expr_args[ex.args_start + i], stage)
	}
}

mark_used_stmt :: proc(pg: ^Program, first: Stmt_Index, stage: Shader_Stage) {
	s := first

	for s != 0 {
		st := pg.stmts[s]
		mark_used_expr(pg, st.expr, stage)
		mark_used_expr(pg, st.post, stage)
		mark_used_stmt(pg, st.first, stage)
		mark_used_stmt(pg, st.body, stage)
		mark_used_stmt(pg, st.else_body, stage)
		s = st.next
	}
}

mark_used_func :: proc(pg: ^Program, fi: Func_Index, stage: Shader_Stage) {
	if stage in pg.funcs[fi].used {
		return
	}

	pg.funcs[fi].used += { stage }
	mark_used_stmt(pg, pg.funcs[fi].body, stage)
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
