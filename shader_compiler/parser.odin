#+vet explicit-allocators
#+private package
package karl2d_shader_compiler

import "core:fmt"
import "core:strings"

MAX_TEXTURES :: 16

Parser :: struct {
	pg: ^Program,
	tokens: []Token,
	tok: int,
	stage: Stage,
	scope: [dynamic]Var_Index,
	scope_marks: [dynamic]int,
	visible_local_structs: int,
	cur_func: Func_Index,
	loop_depth: int,
	switch_depth: int,
	nesting: int,
}

Qualifiers :: struct {
	is_const: bool,
	is_uniform: bool,
	is_in: bool,
	is_out: bool,
	is_inout: bool,
	interpolation: Interpolation,
	location: i32,
}

new_stmt :: proc(pg: ^Program, s: Stmt) -> Stmt_Index {
	append(&pg.stmts, s)
	return Stmt_Index(len(pg.stmts) - 1)
}

push_scope :: proc(ps: ^Parser) {
	append(&ps.scope_marks, len(ps.scope))
}

pop_scope :: proc(ps: ^Parser) {
	pg := ps.pg
	if ps.visible_local_structs > 0 {
		depth := i32(len(ps.scope_marks))

		for &t in pg.types {
			if t.scope_depth == depth && !t.hidden {
				t.hidden = true
				ps.visible_local_structs -= 1
			}
		}
	}

	resize(&ps.scope, pop(&ps.scope_marks))
}

declare_var :: proc(ps: ^Parser, v: Var) -> Var_Index {
	pg := ps.pg
	scope_start := 0

	if len(ps.scope_marks) > 0 {
		scope_start = ps.scope_marks[len(ps.scope_marks) - 1]
	}

	for i in scope_start..<len(ps.scope) {
		if pg.vars[ps.scope[i]].name == v.name {
			compile_error(pg, v.file, v.line, "'%s' is already declared", v.name)
			return 0
		}
	}

	if is_reserved_name(v.name) {
		compile_error(pg, v.file, v.line, "'%s' cannot be used as a name, GLSL reserves it", v.name)
		return 0
	}

	append(&pg.vars, v)
	idx := Var_Index(len(pg.vars) - 1)
	append(&ps.scope, idx)
	return idx
}

parse_qualifiers :: proc(ps: ^Parser) -> Qualifiers {
	pg := ps.pg
	q := Qualifiers { location = -1 }

	for !pg.failed {
		tok := ps.tokens[ps.tok]

		#partial switch tok.kind {
		case .Kw_Const: q.is_const = true
		case .Kw_Uniform: q.is_uniform = true
		case .Kw_In: q.is_in = true
		case .Kw_Out: q.is_out = true
		case .Kw_Inout: q.is_inout = true
		case .Kw_Flat: q.interpolation = .Flat
		case .Kw_Smooth: q.interpolation = .Smooth
		case .Kw_Noperspective:
			compile_error(
				pg,
				tok.file,
				tok.line,
				"'noperspective' is not supported, because GLSL ES (web and Android) does not " +
				"have it. Remove it: when gl_Position.w is 1, as it is in 2D, it makes no " +
				"difference. With a perspective projection, multiply the value by gl_Position.w " +
				"in the vertex stage and by gl_FragCoord.w in the fragment stage",
			)
			return q
		case .Kw_Highp, .Kw_Mediump, .Kw_Lowp:

		case .Kw_Layout:
			advance(ps)
			expect(ps, .LParen, "'('")

			for !pg.failed {
				name := expect(ps, .Ident, "a layout name")

				if name.text == "std140" {
					if !accept(ps, .Comma) {
						break
					}

					continue
				}

				if name.text != "location" {
					compile_error(
						pg,
						name.file,
						name.line,
						"layout(%s) is not supported, only layout(location = N) and layout(std140)",
						name.text,
					)
					return q
				}

				expect(ps, .Assign, "'='")
				q.location = i32(parse_const_int_or_zero(ps))

				if !accept(ps, .Comma) {
					break
				}
			}

			expect(ps, .RParen, "')'")
			continue

		case:
			return q
		}

		advance(ps)
	}

	return q
}

parse_const_int_or_zero :: proc(ps: ^Parser) -> int {
	pg := ps.pg
	tok := ps.tokens[ps.tok]
	e := parse_ternary(ps)

	if pg.failed {
		return 0
	}

	ex := pg.exprs[e]

	if ex.kind != .Literal || (ex.type != T_INT && ex.type != T_UINT) || ex.ival < 0 {
		compile_error(pg, tok.file, tok.line, "Expected a constant integer")
		return 0
	}

	return int(ex.ival)
}

parse_type :: proc(ps: ^Parser) -> Type_Index {
	pg := ps.pg
	tok := ps.tokens[ps.tok]

	if tok.kind != .Ident {
		expect(ps, .Ident, "a type")
		return T_NONE
	}

	type := lookup_type(pg, tok)

	if type == T_NONE {
		if is_unsupported_type_name(tok.text) {
			compile_error(pg, tok.file, tok.line, "The type '%s' is not supported", tok.text)
		} else {
			compile_error(pg, tok.file, tok.line, "'%s' is not a known type", tok.text)
		}

		return T_NONE
	}

	advance(ps)

	if peek(ps) == .LBracket && peek_at(ps, 1) != .RBracket {
		advance(ps)
		length := parse_const_int(ps, "an array size")
		expect(ps, .RBracket, "']'")
		type = type_array(pg, type, length)
	}

	return type
}

is_unsupported_type_name :: proc(name: string) -> bool {
	switch name {
	case "double", "dvec2", "dvec3", "dvec4", "mat2x2", "mat2x3", "mat2x4", "mat3x2", "mat3x3",
	     "mat3x4", "mat4x2", "mat4x3", "mat4x4", "sampler1D", "sampler3D", "samplerCube",
	     "sampler2DArray", "sampler2DShadow", "sampler2DRect", "sampler2DMS", "isampler2D",
	     "usampler2D":
		return true
	}

	return false
}

is_reserved_name :: proc(name: string) -> bool {
	if len(name) >= 3 && name[:3] == "gl_" {
		return true
	}

	if len(name) >= 7 && name[:7] == "karl2d_" {
		return true
	}

	switch name {
	case CONSTANTS_BLOCK_NAME, "attribute", "varying", "centroid", "invariant", "common",
	     "partition", "active", "asm", "class", "union", "enum", "typedef", "template", "this",
	     "packed", "goto", "inline", "noinline", "volatile", "public", "static", "extern",
	     "external", "interface", "long", "short", "half", "fixed", "unsigned", "superp", "input",
	     "output", "filter", "sizeof", "cast", "namespace", "using", "sample", "patch",
	     "subroutine", "resource", "atomic_uint", "coherent", "restrict", "readonly", "writeonly",
	     "precise", "register", "double":
		return true
	}

	return false
}

parse_array_suffix :: proc(ps: ^Parser, type: Type_Index) -> (result: Type_Index, unsized: bool) {
	pg := ps.pg
	if peek(ps) != .LBracket {
		return type, false
	}

	tok := advance(ps)

	if accept(ps, .RBracket) {
		return type, true
	}

	if pg.types[type].kind == .Array {
		compile_error(pg, tok.file, tok.line, "Arrays of arrays are not supported")
		return type, false
	}

	length := parse_const_int(ps, "an array size")
	expect(ps, .RBracket, "']'")

	if peek(ps) == .LBracket {
		compile_error(pg, tok.file, tok.line, "Arrays of arrays are not supported")
		return type, false
	}

	return type_array(pg, type, length), false
}

parse_stage :: proc(pg: ^Program, tokens: []Token, stage: Stage) -> (Compile_Error, bool) {
	parser := Parser {
		pg = pg,
		tokens = tokens,
		stage = stage,
		scope = make([dynamic]Var_Index, 0, 128, pg.allocator),
		scope_marks = make([dynamic]int, 0, 32, pg.allocator),
	}

	ps := &parser

	for &t in pg.types {
		if t.kind == .Struct {
			t.hidden = true
		}
	}

	for peek(ps) != .EOF {
		tok := ps.tokens[ps.tok]

		#partial switch tok.kind {
		case .Semicolon:
			advance(ps)

		case .Kw_Precision:
			for peek(ps) != .Semicolon && peek(ps) != .EOF {
				advance(ps)
			}

		case .Kw_Struct:
			parse_struct(ps)

		case:
			parse_global(ps)
		}
	}

	return pg.error, !pg.failed
}

parse_struct :: proc(ps: ^Parser) {
	pg := ps.pg
	advance(ps)
	name := expect(ps, .Ident, "a struct name")
	expect(ps, .LBrace, "'{'")

	if pg.failed {
		return
	}

	if is_reserved_name(name.text) {
		compile_error(
			pg,
			name.file,
			name.line,
			"'%s' cannot be used as a name, GLSL reserves it",
			name.text,
		)
		return
	}

	depth := i32(len(ps.scope_marks))
	existing := lookup_type(pg, name)

	if existing != T_NONE && existing < T_FIRST_USER {
		compile_error(pg, name.file, name.line, "The type '%s' is already declared", name.text)
		return
	}

	if existing != T_NONE && pg.types[existing].scope_depth == depth {
		compile_error(pg, name.file, name.line, "The type '%s' is already declared", name.text)
		return
	}

	fields := make([dynamic]Field, 0, 8, pg.allocator)

	for peek(ps) != .RBrace && peek(ps) != .EOF {
		parse_qualifiers(ps)
		field_base := parse_type(ps)

		for !pg.failed {
			field_name := expect(ps, .Ident, "a field name")
			field_type, unsized := parse_array_suffix(ps, field_base)

			if pg.failed {
				return
			}

			if unsized || field_type == T_VOID || type_contains_sampler(pg, field_type) {
				compile_error(
					pg,
					field_name.file,
					field_name.line,
					"The field '%s' has a type that cannot be used in a struct",
					field_name.text,
				)
				return
			}

			if is_reserved_name(field_name.text) {
				compile_error(
					pg,
					field_name.file,
					field_name.line,
					"'%s' cannot be used as a name, GLSL reserves it",
					field_name.text,
				)
				return
			}

			for f in fields {
				if f.name == field_name.text {
					compile_error(
						pg,
						field_name.file,
						field_name.line,
						"The field '%s' is already declared",
						field_name.text,
					)
					return
				}
			}

			append(&fields, Field { name = field_name.text, type = field_type })

			if !accept(ps, .Comma) {
				break
			}
		}

		expect(ps, .Semicolon, "';'")
	}

	expect(ps, .RBrace, "'}'")
	expect(ps, .Semicolon, "';'")

	if pg.failed {
		return
	}

	if len(fields) == 0 {
		compile_error(pg, name.file, name.line, "The struct '%s' has no fields", name.text)
		return
	}

	type := declare_struct(ps, name, fields[:])

	if depth > 0 {
		pg.types[type].local_name = name.text
		pg.types[type].name = fmt.aprintf(
			"karl2d_local_%d_%s",
			int(type),
			name.text,
			allocator = pg.allocator,
		)
		pg.types[type].scope_depth = depth
		ps.visible_local_structs += 1
	}
}

share_type :: proc(pg: ^Program, type: Type_Index) {
	ty := pg.types[type]

	if ty.kind == .Array {
		share_type(pg, ty.elem)
		return
	}

	if ty.kind != .Struct {
		return
	}

	pg.types[type].stage = .Shared

	for f in ty.fields {
		share_type(pg, f.type)
	}
}

declare_struct :: proc(ps: ^Parser, name: Token, fields: []Field) -> Type_Index {
	pg := ps.pg
	if len(ps.scope_marks) == 0 {
		for &t, t_idx in pg.types {
			if t.kind != .Struct {
				continue
			}

			if !t.hidden {
				continue
			}

			if t.scope_depth != 0 {
				continue
			}

			if t.name != name.text {
				continue
			}

			same := len(t.fields) == len(fields)

			if same {
				for f, f_idx in fields {
					if t.fields[f_idx].name != f.name || t.fields[f_idx].type != f.type {
						same = false
						break
					}
				}
			}

			if same {
				t.hidden = false
				t.stage = .Shared
				return Type_Index(t_idx)
			}

			if t.stage == .Shared {
				compile_error(
					pg,
					name.file,
					name.line,
					"The struct '%s' is used by a uniform, so it must have the same fields in " +
					"both shaders",
					name.text,
				)
				return T_NONE
			}
		}
	}

	offset := 0

	for &f in fields {
		field_size, field_align := type_std140_layout(pg, f.type)
		offset = (offset + field_align - 1) / field_align * field_align
		f.offset = i32(offset)
		offset += field_size
	}

	append(&pg.types, Type { kind = .Struct, name = name.text, fields = fields, stage = ps.stage })
	append(&pg.decls, Decl { kind = .Struct, index = i32(len(pg.types) - 1) })
	return Type_Index(len(pg.types) - 1)
}

parse_uniform_block :: proc(ps: ^Parser, q: Qualifiers) {
	pg := ps.pg
	block_name := ps.tokens[ps.tok]
	advance(ps)
	advance(ps)
	fields := make([dynamic]Field, 0, 8, pg.allocator)
	names := make([dynamic]Token, 0, 8, pg.allocator)

	for peek(ps) != .RBrace && peek(ps) != .EOF {
		parse_qualifiers(ps)
		member_base := parse_type(ps)

		for !pg.failed {
			member_name := expect(ps, .Ident, "a name")
			member_type, unsized := parse_array_suffix(ps, member_base)

			if pg.failed {
				return
			}

			if unsized {
				compile_error(
					pg,
					member_name.file,
					member_name.line,
					"The array '%s' needs a size",
					member_name.text,
				)
				return
			}

			if type_contains_sampler(pg, member_type) {
				compile_error(
					pg,
					member_name.file,
					member_name.line,
					"A sampler2D cannot be inside a uniform block. Declare it as 'uniform " +
					"sampler2D %s;'",
					member_name.text,
				)
				return
			}

			append(&fields, Field { name = member_name.text, type = member_type })
			append(&names, member_name)

			if !accept(ps, .Comma) {
				break
			}
		}

		expect(ps, .Semicolon, "';'")
	}

	expect(ps, .RBrace, "'}'")

	if pg.failed {
		return
	}

	if len(fields) == 0 {
		compile_error(
			pg,
			block_name.file,
			block_name.line,
			"The uniform block '%s' has no members",
			block_name.text,
		)
		return
	}

	if peek(ps) != .Ident {
		expect(ps, .Semicolon, "';'")

		for f, f_idx in fields {
			declare_global(ps, q, f.type, names[f_idx], 0)
		}

		return
	}

	instance_name := ps.tokens[ps.tok]
	advance(ps)
	expect(ps, .Semicolon, "';'")

	if pg.failed {
		return
	}

	type := lookup_type(pg, block_name)

	if type == T_NONE {
		type = declare_struct(ps, block_name, fields[:])
	}

	declare_global(ps, q, type, instance_name, 0)
}

parse_global :: proc(ps: ^Parser) {
	pg := ps.pg
	q := parse_qualifiers(ps)

	if pg.failed {
		return
	}

	first := ps.tokens[ps.tok]

	if q.is_uniform && first.kind == .Ident && peek_at(ps, 1) == .LBrace {
		parse_uniform_block(ps, q)
		return
	}

	base_type := parse_type(ps)
	name := expect(ps, .Ident, "a name")

	if pg.failed {
		return
	}

	if peek(ps) == .LParen {
		parse_function(ps, q, base_type, name)
		return
	}

	for !pg.failed {
		type, unsized := parse_array_suffix(ps, base_type)
		init: Expr_Index

		if accept(ps, .Assign) {
			init = parse_assign(ps)
		}

		if pg.failed {
			return
		}

		if unsized {
			if init == 0 || pg.types[pg.exprs[init].type].kind != .Array {
				compile_error(pg, name.file, name.line, "The array '%s' needs a size", name.text)
				return
			}

			type = pg.exprs[init].type
		}

		declare_global(ps, q, type, name, init)

		if !accept(ps, .Comma) {
			break
		}

		name = expect(ps, .Ident, "a name")
	}

	expect(ps, .Semicolon, "';'")
}

declare_global :: proc(
	ps: ^Parser,
	q: Qualifiers,
	type: Type_Index,
	name: Token,
	init_expr: Expr_Index,
) {
	pg := ps.pg
	init := init_expr

	if type == T_VOID {
		compile_error(pg, name.file, name.line, "'%s' cannot be void", name.text)
		return
	}

	if init != 0 {
		init = convert_to(pg, init, type, "initial value")

		if pg.failed {
			return
		}
	}

	v := Var {
		name = name.text,
		type = type,
		stage = ps.stage,
		file = name.file,
		line = name.line,
		location = q.location,
		interpolation = q.interpolation,
		init = init,
		kind = .Global,
	}

	is_sampler := type_contains_sampler(pg, type)

	if is_sampler && (!q.is_uniform || type != T_SAMPLER_2D) {
		compile_error(
			pg,
			name.file,
			name.line,
			"A sampler2D can only be declared as 'uniform sampler2D %s;'",
			name.text,
		)
		return
	}

	if q.is_uniform {
		v.kind = .Uniform
		share_type(pg, type)
		list := is_sampler ? &pg.textures : &pg.uniforms

		if is_sampler && len(pg.textures) >= MAX_TEXTURES {
			compile_error(
				pg,
				name.file,
				name.line,
				"Too many textures, a shader can use at most %d",
				MAX_TEXTURES,
			)
			return
		}

		if init != 0 && !is_const_expr(pg, init) {
			compile_error(
				pg,
				name.file,
				name.line,
				"The default value of the uniform '%s' must be constant",
				name.text,
			)
			return
		}

		if (pg.types[type].kind == .Struct || pg.types[type].kind == .Array) &&
		   type_contains_bool(pg, type) {
			compile_error(
				pg,
				name.file,
				name.line,
				"The uniform '%s' has a bool inside a struct or array, which is not supported. " +
				"Use an int instead",
				name.text,
			)
			return
		}

		for existing in list {
			ev := pg.vars[existing]

			if ev.name != name.text {
				continue
			}

			if ev.stage == ps.stage || ev.stage == .Shared {
				break
			}

			if ev.type != type {
				compile_error(
					pg,
					name.file,
					name.line,
					"The uniform '%s' has a different type in the other stage",
					name.text,
				)
				return
			}

			pg.vars[existing].stage = .Shared
			append(&ps.scope, existing)
			return
		}

		idx := declare_var(ps, v)

		if idx != 0 {
			append(list, idx)
			append(&pg.decls, Decl { kind = .Var, index = i32(idx) })
		}

		return
	}

	if q.is_in || q.is_out {
		ty := pg.types[type]

		if ty.kind != .Scalar && ty.kind != .Vector {
			compile_error(pg, name.file, name.line, "'%s' must be a number or a vector", name.text)
			return
		}

		if ty.scalar == .Bool {
			compile_error(pg, name.file, name.line, "'%s' cannot be a bool", name.text)
			return
		}

		if init != 0 {
			compile_error(pg, name.file, name.line, "'%s' cannot have an initial value", name.text)
			return
		}

		v.kind = q.is_in ? .Input : .Output

		if ps.stage == .Vertex && q.is_in {
			if ty.scalar != .Float {
				compile_error(
					pg,
					name.file,
					name.line,
					"The vertex input '%s' must be a float or a float vector",
					name.text,
				)
				return
			}

			idx := declare_var(ps, v)

			if idx != 0 {
				append(&pg.inputs, idx)
			}

			return
		}

		if ps.stage == .Fragment && q.is_out {
			if type != T_VEC4 {
				compile_error(
					pg,
					name.file,
					name.line,
					"The fragment output '%s' must be a vec4",
					name.text,
				)
				return
			}

			if pg.frag_output != 0 {
				compile_error(pg, name.file, name.line, "Only one fragment output is supported")
				return
			}

			pg.frag_output = declare_var(ps, v)
			return
		}

		if ty.scalar != .Float {
			v.interpolation = .Flat
		}

		if ps.stage == .Vertex {
			idx := declare_var(ps, v)

			if idx != 0 {
				append(&pg.stage_links, Stage_Link { vertex_var = idx })
			}

			return
		}

		for &link in pg.stage_links {
			vv := pg.vars[link.vertex_var]

			if vv.name != name.text {
				continue
			}

			if vv.type != type {
				compile_error(
					pg,
					name.file,
					name.line,
					"'%s' is a '%s' here but a '%s' in the vertex stage",
					name.text,
					type_name(pg, type),
					type_name(pg, vv.type),
				)
				return
			}

			if vv.interpolation != v.interpolation {
				compile_error(
					pg,
					name.file,
					name.line,
					"'%s' has a different interpolation in the vertex stage",
					name.text,
				)
				return
			}

			link.fragment_var = declare_var(ps, v)
			return
		}

		compile_error(
			pg,
			name.file,
			name.line,
			"The fragment input '%s' has no matching 'out' in the vertex stage",
			name.text,
		)
		return
	}

	if init != 0 && !is_const_expr(pg, init) {
		compile_error(
			pg,
			name.file,
			name.line,
			"The initial value of '%s' must be constant. Assign it inside main instead",
			name.text,
		)
		return
	}

	if q.is_const {
		if init == 0 {
			compile_error(pg, name.file, name.line, "The constant '%s' needs a value", name.text)
			return
		}

		v.is_const = true
		set_const_value(pg, &v, init)
	}

	idx := declare_var(ps, v)

	if idx != 0 {
		append(&pg.decls, Decl { kind = .Var, index = i32(idx) })
	}
}

set_const_value :: proc(pg: ^Program, v: ^Var, init: Expr_Index) {
	ex := pg.exprs[init]

	if ex.kind != .Literal {
		return
	}

	v.has_const_value = true
	v.ival = ex.ival
	v.fval = ex.fval
}

is_const_expr :: proc(pg: ^Program, e: Expr_Index) -> bool {
	ex := pg.exprs[e]

	#partial switch ex.kind {
	case .Literal:
		return true

	case .Unary:
		return ex.op != .Inc && ex.op != .Dec && is_const_expr(pg, ex.a)

	case .Binary, .Index, .Field, .Swizzle, .Ternary:
		if !is_const_expr(pg, ex.a) {
			return false
		}

		if ex.b != 0 && !is_const_expr(pg, ex.b) {
			return false
		}

		return ex.c == 0 || is_const_expr(pg, ex.c)

	case .Construct, .Builtin_Call:
		if ex.kind == .Builtin_Call {
			#partial switch ex.builtin {
			case .Texture, .Texture_Lod, .Texture_Grad, .Texel_Fetch, .Texture_Size, .DFdx, .DFdy,
			     .Fwidth:
				return false
			}
		}

		for i in 0..<ex.args_count {
			if !is_const_expr(pg, pg.expr_args[ex.args_start + i]) {
				return false
			}
		}

		return true

	case .Var:
		v := pg.vars[ex.var]
		return v.is_const && v.kind != .Param && v.init != 0
	}

	return false
}

parse_function :: proc(ps: ^Parser, q: Qualifiers, return_type: Type_Index, name: Token) {
	pg := ps.pg
	advance(ps)
	if is_reserved_name(name.text) {
		compile_error(
			pg,
			name.file,
			name.line,
			"'%s' cannot be used as a name, GLSL reserves it",
			name.text,
		)
		return
	}

	params := make([dynamic]Var_Index, 0, 8, pg.allocator)
	push_scope(ps)

	if peek(ps) == .Ident && ps.tokens[ps.tok].text == "void" && peek_at(ps, 1) == .RParen {
		advance(ps)
	}

	for peek(ps) != .RParen && !pg.failed {
		pq := parse_qualifiers(ps)
		param_base := parse_type(ps)
		param_name := ps.tokens[ps.tok]

		if param_name.kind == .Ident {
			advance(ps)
		} else {
			param_name.text = ""
		}

		param_type, unsized := parse_array_suffix(ps, param_base)

		if pg.failed {
			break
		}

		if unsized || param_type == T_VOID {
			compile_error(
				pg,
				param_name.file,
				param_name.line,
				"The parameter '%s' has a type that cannot be used here",
				param_name.text,
			)
			break
		}

		v := Var {
			name = param_name.text,
			type = param_type,
			kind = .Param,
			stage = ps.stage,
			is_const = pq.is_const,
			file = param_name.file,
			line = param_name.line,
			location = -1,
		}

		if pq.is_inout {
			v.param_qualifier = .Inout
		} else if pq.is_out {
			v.param_qualifier = .Out
		}

		if param_type == T_SAMPLER_2D && v.param_qualifier != .In {
			compile_error(
				pg,
				param_name.file,
				param_name.line,
				"A sampler2D parameter cannot be 'out' or 'inout'",
			)
			break
		}

		idx: Var_Index

		if v.name == "" {
			append(&pg.vars, v)
			idx = Var_Index(len(pg.vars) - 1)
		} else {
			idx = declare_var(ps, v)
		}

		append(&params, idx)

		if !accept(ps, .Comma) {
			break
		}
	}

	expect(ps, .RParen, "')'")

	if pg.failed {
		return
	}

	func_idx := Func_Index(0)

	for fi in 1..<len(pg.funcs) {
		f := pg.funcs[fi]

		if f.name != name.text {
			continue
		}

		if f.stage != .Shared && f.stage != ps.stage {
			continue
		}

		if len(f.params) != len(params) {
			continue
		}

		same := true

		for p, p_idx in f.params {
			if pg.vars[p].type != pg.vars[params[p_idx]].type {
				same = false
				break
			}
		}

		if !same {
			continue
		}

		if f.has_body || f.return_type != return_type {
			compile_error(
				pg,
				name.file,
				name.line,
				"The function '%s' is already declared",
				name.text,
			)
			return
		}

		func_idx = Func_Index(fi)
		break
	}

	if func_idx == 0 {
		append(&pg.funcs, Func {
			name = name.text,
			return_type = return_type,
			stage = ps.stage,
			file = name.file,
			line = name.line,
		})

		func_idx = Func_Index(len(pg.funcs) - 1)
	}

	pg.funcs[func_idx].params = params[:]

	if name.text == "main" {
		if return_type != T_VOID || len(params) != 0 {
			compile_error(pg, name.file, name.line, "'main' must be declared as 'void main()'")
			return
		}

		pg.main_funcs[ps.stage] = func_idx
	}

	if accept(ps, .Semicolon) {
		pop_scope(ps)
		return
	}

	if peek(ps) != .LBrace {
		expect(ps, .LBrace, "'{'")
		return
	}

	pg.funcs[func_idx].has_body = true
	pg.funcs[func_idx].file = name.file
	pg.funcs[func_idx].line = name.line
	ps.cur_func = func_idx
	body := parse_block(ps, false)
	ps.cur_func = 0
	pg.funcs[func_idx].body = body
	pop_scope(ps)
	append(&pg.decls, Decl { kind = .Func, index = i32(func_idx) })
}

parse_block :: proc(ps: ^Parser, new_scope: bool) -> Stmt_Index {
	pg := ps.pg
	open := expect(ps, .LBrace, "'{'")

	if new_scope {
		push_scope(ps)
	}

	block := new_stmt(pg, Stmt { kind = .Block, file = open.file, line = open.line })
	last := Stmt_Index(0)

	for peek(ps) != .RBrace && peek(ps) != .EOF {
		s := parse_statement(ps)

		if pg.failed {
			break
		}

		if s == 0 {
			continue
		}

		if last == 0 {
			pg.stmts[block].first = s
		} else {
			pg.stmts[last].next = s
		}

		last = s

		for pg.stmts[last].next != 0 {
			last = pg.stmts[last].next
		}
	}

	expect(ps, .RBrace, "'}'")

	if new_scope {
		pop_scope(ps)
	}

	return block
}

is_declaration_start :: proc(ps: ^Parser) -> bool {
	pg := ps.pg
	tok := ps.tokens[ps.tok]

	#partial switch tok.kind {
	case .Kw_Const, .Kw_Highp, .Kw_Mediump, .Kw_Lowp:
		return true

	case .Ident:
		if lookup_type(pg, tok) == T_NONE {
			return false
		}

		next := peek_at(ps, 1)

		if next == .Ident {
			return true
		}

		if next != .LBracket {
			return false
		}

		i := 2

		for peek_at(ps, i) != .RBracket && peek_at(ps, i) != .EOF {
			i += 1
		}

		return peek_at(ps, i + 1) == .Ident
	}

	return false
}

parse_local_decl :: proc(ps: ^Parser) -> Stmt_Index {
	pg := ps.pg
	q := parse_qualifiers(ps)
	base_type := parse_type(ps)
	first := Stmt_Index(0)
	last := Stmt_Index(0)

	for !pg.failed {
		name := expect(ps, .Ident, "a name")
		type, unsized := parse_array_suffix(ps, base_type)
		init: Expr_Index

		if accept(ps, .Assign) {
			init = parse_assign(ps)
		}

		if pg.failed {
			return 0
		}

		if unsized {
			if init == 0 || pg.types[pg.exprs[init].type].kind != .Array {
				compile_error(pg, name.file, name.line, "The array '%s' needs a size", name.text)
				return 0
			}

			type = pg.exprs[init].type
		}

		if type == T_VOID || type_contains_sampler(pg, type) {
			compile_error(
				pg,
				name.file,
				name.line,
				"'%s' has a type that cannot be used for a variable",
				name.text,
			)
			return 0
		}

		if init != 0 {
			init = convert_to(pg, init, type, "initial value")
		}

		v := Var {
			name = name.text,
			type = type,
			kind = .Local,
			stage = ps.stage,
			is_const = q.is_const,
			file = name.file,
			line = name.line,
			location = -1,
			init = init,
		}

		if q.is_const {
			if init == 0 {
				compile_error(pg, name.file, name.line, "The constant '%s' needs a value", name.text)
				return 0
			}

			if !is_const_expr(pg, init) {
				compile_error(
					pg,
					name.file,
					name.line,
					"The value of the constant '%s' is not constant. Remove 'const' or use only " +
					"constants in the value",
					name.text,
				)
				return 0
			}

			set_const_value(pg, &v, init)
		}

		idx := declare_var(ps, v)
		s := new_stmt(
			pg,
			Stmt { kind = .Decl, var = idx, expr = init, file = name.file, line = name.line },
		)

		if first == 0 {
			first = s
		} else {
			pg.stmts[last].next = s
		}

		last = s

		if !accept(ps, .Comma) {
			break
		}
	}

	return first
}

parse_condition :: proc(ps: ^Parser, what: string) -> Expr_Index {
	pg := ps.pg
	tok := ps.tokens[ps.tok]
	e := parse_expr(ps)

	if pg.failed {
		return 0
	}

	if pg.exprs[e].type != T_BOOL {
		compile_error(
			pg,
			tok.file,
			tok.line,
			"The condition of %s must be a bool but its type is '%s'",
			what,
			type_name(pg, pg.exprs[e].type),
		)
		return 0
	}

	return e
}

parse_statement :: proc(ps: ^Parser) -> Stmt_Index {
	pg := ps.pg
	ps.nesting += 1
	defer ps.nesting -= 1

	if ps.nesting > MAX_NESTING {
		compile_error(
			pg,
			ps.tokens[ps.tok].file,
			ps.tokens[ps.tok].line,
			"The code is nested too deeply, the limit is %d levels",
			MAX_NESTING,
		)
		ps.tok = len(ps.tokens) - 1
		return 0
	}

	tok := ps.tokens[ps.tok]

	#partial switch tok.kind {
	case .Semicolon:
		advance(ps)
		return 0

	case .LBrace:
		return parse_block(ps, true)

	case .Kw_If:
		advance(ps)
		expect(ps, .LParen, "'('")
		cond := parse_condition(ps, "'if'")
		expect(ps, .RParen, "')'")
		push_scope(ps)
		body := parse_statement(ps)
		pop_scope(ps)
		else_body: Stmt_Index

		if accept(ps, .Kw_Else) {
			push_scope(ps)
			else_body = parse_statement(ps)
			pop_scope(ps)
		}

		return new_stmt(
			pg,
			Stmt {
				kind = .If,
				expr = cond,
				body = body,
				else_body = else_body,
				file = tok.file,
				line = tok.line,
			},
		)

	case .Kw_For:
		advance(ps)
		expect(ps, .LParen, "'('")
		push_scope(ps)
		init: Stmt_Index

		if !accept(ps, .Semicolon) {
			if is_declaration_start(ps) {
				init = parse_local_decl(ps)
			} else {
				init_tok := ps.tokens[ps.tok]
				init = new_stmt(
					pg,
					Stmt {
						kind = .Expr,
						expr = parse_expr(ps),
						file = init_tok.file,
						line = init_tok.line,
					},
				)
			}

			expect(ps, .Semicolon, "';'")
		}

		cond: Expr_Index

		if peek(ps) != .Semicolon {
			cond = parse_condition(ps, "'for'")
		}

		expect(ps, .Semicolon, "';'")
		post: Expr_Index

		if peek(ps) != .RParen {
			post = parse_expr(ps)
		}

		expect(ps, .RParen, "')'")
		ps.loop_depth += 1
		body := peek(ps) == .LBrace ? parse_block(ps, false) : parse_statement(ps)
		ps.loop_depth -= 1
		pop_scope(ps)
		return new_stmt(
			pg,
			Stmt {
				kind = .For,
				first = init,
				expr = cond,
				post = post,
				body = body,
				file = tok.file,
				line = tok.line,
			},
		)

	case .Kw_While:
		advance(ps)
		expect(ps, .LParen, "'('")
		cond := parse_condition(ps, "'while'")
		expect(ps, .RParen, "')'")
		push_scope(ps)
		ps.loop_depth += 1
		body := parse_statement(ps)
		ps.loop_depth -= 1
		pop_scope(ps)
		return new_stmt(
			pg,
			Stmt { kind = .While, expr = cond, body = body, file = tok.file, line = tok.line },
		)

	case .Kw_Do:
		advance(ps)
		push_scope(ps)
		ps.loop_depth += 1
		body := parse_statement(ps)
		ps.loop_depth -= 1
		pop_scope(ps)
		expect(ps, .Kw_While, "'while'")
		expect(ps, .LParen, "'('")
		cond := parse_condition(ps, "'while'")
		expect(ps, .RParen, "')'")
		expect(ps, .Semicolon, "';'")
		return new_stmt(
			pg,
			Stmt { kind = .Do_While, expr = cond, body = body, file = tok.file, line = tok.line },
		)

	case .Kw_Return:
		advance(ps)
		value: Expr_Index
		return_type := pg.funcs[ps.cur_func].return_type

		if peek(ps) != .Semicolon {
			value = parse_expr(ps)

			if pg.failed {
				return 0
			}

			if return_type == T_VOID {
				compile_error(pg, tok.file, tok.line, "This function returns nothing")
				return 0
			}

			value = convert_to(pg, value, return_type, "returned value")
		} else if return_type != T_VOID {
			compile_error(
				pg,
				tok.file,
				tok.line,
				"This function must return a '%s'",
				type_name(pg, return_type),
			)
			return 0
		}

		expect(ps, .Semicolon, "';'")
		return new_stmt(pg, Stmt { kind = .Return, expr = value, file = tok.file, line = tok.line })

	case .Kw_Break, .Kw_Continue:
		advance(ps)

		if ps.loop_depth == 0 && (tok.kind == .Kw_Continue || ps.switch_depth == 0) {
			compile_error(pg, tok.file, tok.line, "'%s' can only be used inside a loop", tok.text)
			return 0
		}

		expect(ps, .Semicolon, "';'")
		return new_stmt(
			pg,
			Stmt {
				kind = tok.kind == .Kw_Break ? .Break : .Continue,
				file = tok.file,
				line = tok.line,
			},
		)

	case .Kw_Discard:
		advance(ps)
		expect(ps, .Semicolon, "';'")
		mark_fragment_only(ps, tok)
		return new_stmt(pg, Stmt { kind = .Discard, file = tok.file, line = tok.line })

	case .Kw_Switch:
		advance(ps)
		expect(ps, .LParen, "'('")
		selector := parse_expr(ps)
		expect(ps, .RParen, "')'")
		expect(ps, .LBrace, "'{'")

		if pg.failed {
			return 0
		}

		selector_type := pg.exprs[selector].type

		if selector_type != T_INT && selector_type != T_UINT {
			compile_error(
				pg,
				tok.file,
				tok.line,
				"A switch needs an int but got '%s'",
				type_name(pg, selector_type),
			)
			return 0
		}

		push_scope(ps)
		ps.switch_depth += 1
		first := Stmt_Index(0)
		last := Stmt_Index(0)
		values := make([dynamic]i64, 0, 8, pg.allocator)
		has_default := false

		for peek(ps) != .RBrace && peek(ps) != .EOF && !pg.failed {
			label := ps.tokens[ps.tok]
			s: Stmt_Index

			if label.kind == .Kw_Case {
				advance(ps)
				value := parse_ternary(ps)
				expect(ps, .Colon, "':'")

				if pg.failed {
					break
				}

				if pg.exprs[value].kind != .Literal ||
				   !can_convert(pg, pg.exprs[value].type, selector_type) {
					compile_error(
						pg,
						label.file,
						label.line,
						"A case needs a constant of the same type as the switch",
					)
					break
				}

				for v in values {
					if v == pg.exprs[value].ival {
						compile_error(pg, label.file, label.line, "The case %d appears twice", v)
					}
				}

				append(&values, pg.exprs[value].ival)
				s = new_stmt(
					pg,
					Stmt {
						kind = .Case,
						expr = make_cast(pg, value, selector_type),
						file = label.file,
						line = label.line,
					},
				)
			} else if label.kind == .Kw_Default {
				advance(ps)
				expect(ps, .Colon, "':'")

				if has_default {
					compile_error(pg, label.file, label.line, "The switch already has a default")
				}

				has_default = true
				s = new_stmt(pg, Stmt { kind = .Default, file = label.file, line = label.line })
			} else {
				if first == 0 {
					compile_error(
						pg,
						label.file,
						label.line,
						"A switch must start with 'case' or 'default'",
					)
					break
				}

				s = parse_statement(ps)
			}

			if pg.failed || s == 0 {
				continue
			}

			if first == 0 {
				first = s
			} else {
				pg.stmts[last].next = s
			}

			last = s

			for pg.stmts[last].next != 0 {
				last = pg.stmts[last].next
			}
		}

		close := expect(ps, .RBrace, "'}'")
		ps.switch_depth -= 1
		pop_scope(ps)

		if pg.failed {
			return 0
		}

		if last != 0 && (pg.stmts[last].kind == .Case || pg.stmts[last].kind == .Default) {
			compile_error(
				pg,
				close.file,
				close.line,
				"The last case of the switch has no statements. Add a 'break;'",
			)
			return 0
		}

		return new_stmt(
			pg,
			Stmt {
				kind = .Switch,
				expr = selector,
				first = first,
				file = tok.file,
				line = tok.line,
			},
		)

	case .Kw_Case, .Kw_Default:
		compile_error(pg, tok.file, tok.line, "'%s' can only be used inside a switch", tok.text)
		return 0

	case .Kw_Struct:
		parse_struct(ps)
		return 0
	}

	if is_declaration_start(ps) {
		s := parse_local_decl(ps)
		expect(ps, .Semicolon, "';'")
		return s
	}

	e := parse_expr(ps)
	expect(ps, .Semicolon, "';'")
	return new_stmt(pg, Stmt { kind = .Expr, expr = e, file = tok.file, line = tok.line })
}

mark_fragment_only :: proc(ps: ^Parser, tok: Token) {
	pg := ps.pg
	if ps.cur_func == 0 {
		return
	}

	f := &pg.funcs[ps.cur_func]

	if f.fragment_only {
		return
	}

	f.fragment_only = true
	f.fragment_only_file = tok.file
	f.fragment_only_line = tok.line
	f.fragment_only_what = tok.text
}

mark_expr :: proc(pg: ^Program, e: Expr_Index, stage: Stage) {
	if e == 0 {
		return
	}

	ex := pg.exprs[e]

	if ex.kind == .Var {
		pg.vars[ex.var].used += { stage }
		v := pg.vars[ex.var]

		if v.kind == .Builtin {
			vertex_only := v.builtin == .Position ||
			               v.builtin == .Vertex_ID ||
			               v.builtin == .Instance_ID

			if vertex_only != (stage == .Vertex) {
				compile_error(pg, ex.file, ex.line, "'%s' cannot be used in this stage", v.name)
			}
		}

		if v.kind == .Global && v.init != 0 && stage not_in v.used_init {
			pg.vars[ex.var].used_init += { stage }
			mark_expr(pg, v.init, stage)
		}

		return
	}

	if ex.kind == .Call {
		mark_func(pg, ex.func, stage, ex.file, ex.line)
	}

	mark_expr(pg, ex.a, stage)
	mark_expr(pg, ex.b, stage)
	mark_expr(pg, ex.c, stage)

	for i in 0..<ex.args_count {
		mark_expr(pg, pg.expr_args[ex.args_start + i], stage)
	}
}

mark_stmt :: proc(pg: ^Program, first: Stmt_Index, stage: Stage) {
	s := first

	for s != 0 && !pg.failed {
		st := pg.stmts[s]
		mark_expr(pg, st.expr, stage)
		mark_expr(pg, st.post, stage)
		mark_stmt(pg, st.first, stage)
		mark_stmt(pg, st.body, stage)
		mark_stmt(pg, st.else_body, stage)
		s = st.next
	}
}

mark_func :: proc(pg: ^Program, fi: Func_Index, stage: Stage, file: u16, line: i32) {
	f := pg.funcs[fi]

	if stage in f.visiting {
		compile_error(
			pg,
			file,
			line,
			"'%s' ends up calling itself, recursion is not allowed",
			f.name,
		)
		return
	}

	if stage in f.used {
		return
	}

	if !f.has_body {
		compile_error(pg, file, line, "The function '%s' is declared but has no body", f.name)
		return
	}

	if f.fragment_only && stage == .Vertex {
		compile_error(
			pg,
			f.fragment_only_file,
			f.fragment_only_line,
			"'%s' only works in the fragment stage, but the function '%s' is used by the vertex " +
			"stage",
			f.fragment_only_what,
			f.name,
		)
		return
	}

	pg.funcs[fi].used += { stage }
	pg.funcs[fi].visiting += { stage }
	mark_stmt(pg, f.body, stage)
	pg.funcs[fi].visiting -= { stage }
}

finish_program :: proc(pg: ^Program) {
	for stage in ([2]Stage { .Vertex, .Fragment }) {
		if pg.main_funcs[stage] == 0 {
			compile_error(
				pg,
				stage == .Vertex ? 0 : 1,
				1,
				"The %s shader has no 'void main()'",
				stage == .Vertex ? "vertex" : "fragment",
			)
			return
		}

		mark_func(pg, pg.main_funcs[stage], stage, 0, 0)

		if pg.failed {
			return
		}
	}

	if pg.frag_output == 0 {
		compile_error(
			pg,
			1,
			1,
			"The fragment shader has no output. Declare one such as 'out vec4 final_color;'",
		)
		return
	}

	for u in pg.uniforms {
		uniform := pg.vars[u]

		for v in pg.vars {
			if v.kind != .Global && v.kind != .Input && v.kind != .Output {
				continue
			}

			if v.name == uniform.name {
				compile_error(
					pg,
					v.file,
					v.line,
					"'%s' is also the name of a uniform. Uniforms are shared by the vertex " +
					"and fragment shader, rename one of them",
					v.name,
				)
				return
			}
		}

		for f in pg.funcs {
			if f.name == uniform.name {
				compile_error(
					pg,
					f.file,
					f.line,
					"'%s' is also the name of a uniform. Uniforms are shared by the vertex " +
					"and fragment shader, rename one of them",
					f.name,
				)
				return
			}
		}
	}

	offset := 0

	for u in pg.uniforms {
		size, align := type_std140_layout(pg, pg.vars[u].type)
		offset = (offset + align - 1) / align * align
		pg.vars[u].offset = i32(offset)
		offset += size
	}

	if pg.uses_frag_coord_flip {
		offset = (offset + 7) / 8 * 8
		pg.frag_coord_flip_offset = offset
		offset += 8
	}

	pg.constants_size = (offset + 15) / 16 * 16
	used_locations: bit_set[0..<32]

	for i in pg.inputs {
		v := pg.vars[i]

		if v.location == -1 {
			continue
		}

		if v.location >= 32 || int(v.location) in used_locations {
			compile_error(
				pg,
				v.file,
				v.line,
				"The location of '%s' is already used or too large",
				v.name,
			)
			return
		}

		used_locations += { int(v.location) }
	}

	for i, i_idx in pg.inputs {
		v := pg.vars[i]
		semantic_name, semantic_index := dxbc_input_semantic(v.name)

		if len(v.name) - len(semantic_name) > 9 {
			compile_error(
				pg,
				v.file,
				v.line,
				"The name of the input '%s' ends in too many digits",
				v.name,
			)
			return
		}

		if len(semantic_name) >= 3 && strings.equal_fold(semantic_name[:3], "sv_") {
			compile_error(pg, v.file, v.line, "Input names can't start with 'SV_'")
			return
		}

		for other in pg.inputs[:i_idx] {
			other_name, other_index := dxbc_input_semantic(pg.vars[other].name)

			if other_index != semantic_index {
				continue
			}

			if !strings.equal_fold(other_name, semantic_name) {
				continue
			}

			compile_error(
				pg,
				v.file,
				v.line,
				"The input '%s' is too similar to the input '%s'. Input names must differ by " +
				"more than letter case, and a name without a trailing number counts as " +
				"ending in 0",
				v.name,
				pg.vars[other].name,
			)
			return
		}
	}

	next_location := 0

	for i in pg.inputs {
		if pg.vars[i].location != -1 {
			continue
		}

		for (next_location in used_locations) {
			next_location += 1
		}

		if next_location >= 32 {
			compile_error(pg, pg.vars[i].file, pg.vars[i].line, "Too many vertex inputs")
			return
		}

		pg.vars[i].location = i32(next_location)
		used_locations += { next_location }
	}
}
