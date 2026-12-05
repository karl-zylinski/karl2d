#+vet explicit-allocators
#+private package
package karl2d_shader_compiler

import "base:runtime"
import "core:fmt"
import "core:slice"
import "core:strings"

MAX_TEXTURES :: 16
MAX_VAR_REGISTERS :: 4096
MAX_CONSTANTS_SIZE :: 65536

Checker :: struct {
	pg: ^Program,
	ast: ^Ast,
	error_allocator: runtime.Allocator,
	stage: Stage,
	symbols: [dynamic]Symbol,
	scope_marks: [dynamic]int,
	cur_func: Func_Index,
	found_return: bool,
	loop_depth: int,
	switch_depth: int,
	owner: Ref_Node,
	refs: [dynamic]Ref,
	reached_funcs: []bit_set[Stage],
	visiting_funcs: []bit_set[Stage],
	reached_inits: []bit_set[Stage],
	errors: ^[dynamic]Compile_Error,
	failed: bool,
}

Symbol_Kind :: enum u8 {
	Var,
	Type,
	Func,
}

Symbol :: struct {
	kind: Symbol_Kind,
	name: string,
	index: i32,
}

Ref_Kind :: enum u8 {
	None,
	Func,
	Var,
}

Ref_Node :: struct {
	kind: Ref_Kind,
	index: i32,
}

Ref :: struct {
	from: Ref_Node,
	to: Ref_Node,
	file: u16,
	line: i32,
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

check :: proc(
	pg: ^Program,
	vertex_ast: ^Ast,
	fragment_ast: ^Ast,
	errors: ^[dynamic]Compile_Error,
) -> bool {
	checker := Checker {
		pg = pg,
		errors = errors,
		symbols = make([dynamic]Symbol, 0, 128, pg.allocator),
		refs = make([dynamic]Ref, 0, 64, pg.allocator),
		scope_marks = make([dynamic]int, 0, 32, pg.allocator),
	}

	ch := &checker
	check_stage(ch, vertex_ast, .Vertex)
	check_stage(ch, fragment_ast, .Fragment)

	if !ch.failed {
		check_links(ch, vertex_ast.root_file, fragment_ast.root_file)
	}

	return !ch.failed
}

check_error :: proc(ch: ^Checker, file: u16, line: i32, format: string, args: ..any) {
	ch.failed = true
	add_error(ch.errors, ch.pg.files, file, line, format, ..args)
}

check_stage :: proc(ch: ^Checker, ast: ^Ast, stage: Stage) {
	ch.ast = ast
	ch.stage = stage
	clear(&ch.symbols)
	clear(&ch.scope_marks)

	for item in ast.items {
		if len(ch.errors) >= MAX_ERRORS {
			return
		}

		switch item.kind {
		case .Struct:
			check_struct(ch, ast.structs[item.index])

		case .Uniform_Block:
			check_uniform_block(ch, ast.uniform_blocks[item.index])

		case .Var:
			check_global_var(ch, ast.vars[item.index])

		case .Func:
			check_function(ch, ast.funcs[item.index])
		}
	}
}

new_stmt :: proc(pg: ^Program, s: Stmt) -> Stmt_Index {
	append(&pg.stmts, s)
	return Stmt_Index(len(pg.stmts) - 1)
}

push_scope :: proc(ch: ^Checker) {
	append(&ch.scope_marks, len(ch.symbols))
}

pop_scope :: proc(ch: ^Checker) {
	resize(&ch.symbols, pop(&ch.scope_marks))
}

record_ref :: proc(ch: ^Checker, to: Ref_Node, file: u16, line: i32) {
	if ch.owner.kind == .None {
		return
	}

	append(&ch.refs, Ref { from = ch.owner, to = to, file = file, line = line })
}

lookup_symbol :: proc(ch: ^Checker, name: string) -> (Symbol, bool) {
	#reverse for s in ch.symbols {
		if s.name == name {
			return s, true
		}
	}

	return {}, false
}

declared_in_current_scope :: proc(ch: ^Checker, name: string, kind: Symbol_Kind) -> bool {
	scope_start := 0

	if len(ch.scope_marks) > 0 {
		scope_start = ch.scope_marks[len(ch.scope_marks) - 1]
	}

	for s in ch.symbols[scope_start:] {
		if s.name == name && (s.kind != .Func || kind != .Func) {
			return true
		}
	}

	return false
}

declare_global_symbol :: proc(ch: ^Checker, s: Symbol) {
	if len(ch.scope_marks) == 0 {
		append(&ch.symbols, s)
		return
	}

	inject_at(&ch.symbols, ch.scope_marks[0], s)

	for &mark in ch.scope_marks {
		mark += 1
	}
}

declare_var :: proc(ch: ^Checker, v: Var) -> Var_Index {
	pg := ch.pg

	if declared_in_current_scope(ch, v.name, .Var) {
		check_error(ch, v.file, v.line, "'%s' is already declared", v.name)
		return 0
	}

	if is_reserved_name(v.name) {
		check_error(ch, v.file, v.line, "'%s' cannot be used as a name, GLSL reserves it", v.name)
		return 0
	}

	is_temp := v.kind == .Local || v.kind == .Param || v.kind == .Global

	if is_temp && type_register_count(pg, v.type) > MAX_VAR_REGISTERS {
		check_error(
			ch,
			v.file,
			v.line,
			"'%s' is too big. A variable can use at most %d vec4 registers",
			v.name,
			MAX_VAR_REGISTERS,
		)
		return 0
	}

	append(&pg.vars, v)
	idx := Var_Index(len(pg.vars) - 1)
	append(&ch.symbols, Symbol { kind = .Var, name = v.name, index = i32(idx) })
	return idx
}

lookup_type :: proc(ch: ^Checker, tok: Token) -> (Type_Index, bool) {
	if known_names[tok.known].type != T_NONE {
		return known_names[tok.known].type, true
	}

	s, found := lookup_symbol(ch, tok.text)

	if found && s.kind == .Type {
		return Type_Index(s.index), true
	}

	return T_NONE, false
}

declare_invalid :: proc(ch: ^Checker, kind: Symbol_Kind, name: string) {
	append(&ch.symbols, Symbol { kind = kind, name = name })
}

check_qualifiers :: proc(ch: ^Checker, aq: Ast_Qualifiers) -> Qualifiers {
	q := Qualifiers {
		is_const = aq.is_const,
		is_uniform = aq.is_uniform,
		is_in = aq.is_in,
		is_out = aq.is_out,
		is_inout = aq.is_inout,
		interpolation = aq.interpolation,
		location = -1,
	}

	if aq.location == 0 {
		return q
	}

	tok := ast_expr_start(ch.ast, aq.location)
	e := check_expr(ch, aq.location).expr

	if e == 0 {
		return q
	}

	ex := ch.pg.exprs[e]

	if ex.kind != .Literal || (ex.type != T_INT && ex.type != T_UINT) || ex.ival < 0 ||
	   ex.ival > i64(max(i32)) {
		check_error(ch, tok.file, tok.line, "Expected a constant integer")
		return q
	}

	q.location = i32(ex.ival)
	return q
}

check_type :: proc(ch: ^Checker, t: Ast_Type) -> Type_Index {
	pg := ch.pg
	tok := t.name
	type, is_type := lookup_type(ch, tok)

	if !is_type {
		if is_unsupported_type_name(tok.text) {
			check_error(ch, tok.file, tok.line, "The type '%s' is not supported", tok.text)
		} else {
			check_error(ch, tok.file, tok.line, "'%s' is not a known type", tok.text)
		}

		return T_NONE
	}

	if type == T_NONE {
		return T_NONE
	}

	if t.size != 0 {
		length := check_const_int(ch, t.size, "an array size")

		if length == 0 {
			return T_NONE
		}

		type = type_array(pg, type, length)
	}

	return type
}

UNSUPPORTED_TYPE_NAMES :: []string {
	"double", "dvec2", "dvec3", "dvec4", "mat2x2", "mat2x3", "mat2x4", "mat3x2", "mat3x3",
	"mat3x4", "mat4x2", "mat4x3", "mat4x4", "sampler1D", "sampler3D", "samplerCube",
	"sampler2DArray", "sampler2DShadow", "sampler2DRect", "sampler2DMS", "isampler2D",
	"usampler2D",
}

RESERVED_WORDS :: []string {
	CONSTANTS_BLOCK_NAME, "attribute", "varying", "centroid", "invariant", "common",
	"partition", "active", "asm", "class", "union", "enum", "typedef", "template", "this",
	"packed", "goto", "inline", "noinline", "volatile", "public", "static", "extern",
	"external", "interface", "long", "short", "half", "fixed", "unsigned", "superp", "input",
	"output", "filter", "sizeof", "cast", "namespace", "using", "sample", "patch",
	"subroutine", "resource", "atomic_uint", "coherent", "restrict", "readonly", "writeonly",
	"precise", "register",
}

reserved_names: [256]string

reserved_name_slot :: proc "contextless" (name: string) -> u32 {
	hash := u32(2166136261)

	for i in 0..<len(name) {
		hash = name_hash_step(hash, name[i])
	}

	slot := hash % 256

	for reserved_names[slot] != "" && reserved_names[slot] != name {
		slot = (slot + 1) % 256
	}

	return slot
}

@(init)
init_reserved_names :: proc "contextless" () {
	for name in UNSUPPORTED_TYPE_NAMES {
		reserved_names[reserved_name_slot(name)] = name
	}

	for name in RESERVED_WORDS {
		reserved_names[reserved_name_slot(name)] = name
	}

	for t in BUILTIN_TYPES {
		reserved_names[reserved_name_slot(t.name)] = t.name
	}
}

is_unsupported_type_name :: proc(name: string) -> bool {
	for n in UNSUPPORTED_TYPE_NAMES {
		if n == name {
			return true
		}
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

	return reserved_names[reserved_name_slot(name)] != ""
}

check_array_suffix :: proc(
	ch: ^Checker,
	type: Type_Index,
	suffix: Ast_Array_Suffix,
) -> (result: Type_Index, unsized: bool) {
	pg := ch.pg

	if !suffix.present || type == T_NONE {
		return type, false
	}

	if suffix.unsized {
		return type, true
	}

	if pg.types[type].kind == .Array {
		check_error(ch, suffix.tok.file, suffix.tok.line, "Arrays of arrays are not supported")
		return T_NONE, false
	}

	length := check_const_int(ch, suffix.size, "an array size")

	if length == 0 {
		return T_NONE, false
	}

	return type_array(pg, type, length), false
}

check_struct :: proc(ch: ^Checker, s: Ast_Struct) {
	pg := ch.pg
	name := s.name
	is_builtin_type := known_names[name.known].type != T_NONE

	if is_builtin_type || declared_in_current_scope(ch, name.text, .Type) {
		check_error(ch, name.file, name.line, "The type '%s' is already declared", name.text)
		return
	}

	if is_reserved_name(name.text) {
		check_error(
			ch,
			name.file,
			name.line,
			"'%s' cannot be used as a name, GLSL reserves it",
			name.text,
		)
		declare_invalid(ch, .Type, name.text)
		return
	}

	fields := make([dynamic]Field, 0, 8, pg.allocator)

	for i in 0..<s.fields_count {
		field := ch.ast.vars[s.fields_start + i]
		field_name := field.name
		field_base := check_type(ch, field.type)
		field_type, unsized := check_array_suffix(ch, field_base, field.suffix)

		if field_type == T_NONE {
			declare_invalid(ch, .Type, name.text)
			return
		}

		if unsized || field_type == T_VOID || type_contains_sampler(pg, field_type) {
			check_error(
				ch,
				field_name.file,
				field_name.line,
				"The field '%s' has a type that cannot be used in a struct",
				field_name.text,
			)
			declare_invalid(ch, .Type, name.text)
			return
		}

		if is_reserved_name(field_name.text) {
			check_error(
				ch,
				field_name.file,
				field_name.line,
				"'%s' cannot be used as a name, GLSL reserves it",
				field_name.text,
			)
			declare_invalid(ch, .Type, name.text)
			return
		}

		for f in fields {
			if f.name == field_name.text {
				check_error(
					ch,
					field_name.file,
					field_name.line,
					"The field '%s' is already declared",
					field_name.text,
				)
				declare_invalid(ch, .Type, name.text)
				return
			}
		}

		append(&fields, Field { name = field_name.text, type = field_type })
	}

	if len(fields) == 0 {
		check_error(ch, name.file, name.line, "The struct '%s' has no fields", name.text)
		declare_invalid(ch, .Type, name.text)
		return
	}

	type := declare_struct(ch, name, fields[:])
	append(&ch.symbols, Symbol { kind = .Type, name = name.text, index = i32(type) })

	if type == T_NONE {
		return
	}

	if len(ch.scope_marks) > 0 {
		pg.types[type].local_name = name.text
		pg.types[type].name = fmt.aprintf(
			"karl2d_local_%d_%s",
			int(type),
			name.text,
			allocator = pg.allocator,
		)
	}
}

share_type :: proc(pg: ^Program, type: Type_Index) -> bool {
	ty := pg.types[type]

	if ty.kind == .Array {
		return share_type(pg, ty.elem)
	}

	if ty.kind != .Struct {
		return true
	}

	for t, t_idx in pg.types {
		if t.kind == .Struct && t.local_name == "" && t.name == ty.name && t_idx != int(type) {
			return false
		}
	}

	pg.types[type].stage = .Shared

	for f in ty.fields {
		if !share_type(pg, f.type) {
			return false
		}
	}

	return true
}

declare_struct :: proc(ch: ^Checker, name: Token, fields: []Field) -> Type_Index {
	pg := ch.pg

	if len(ch.scope_marks) == 0 {
		for &t, t_idx in pg.types {
			if t.kind != .Struct {
				continue
			}

			if t.stage == ch.stage {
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
				t.stage = .Shared
				return Type_Index(t_idx)
			}

			if t.stage == .Shared {
				check_error(
					ch,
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

	append(&pg.types, Type { kind = .Struct, name = name.text, fields = fields, stage = ch.stage })
	append(&pg.decls, Decl { kind = .Struct, index = i32(len(pg.types) - 1) })
	return Type_Index(len(pg.types) - 1)
}

check_uniform_block :: proc(ch: ^Checker, b: Ast_Uniform_Block) {
	pg := ch.pg
	q := check_qualifiers(ch, b.q)
	fields := make([dynamic]Field, 0, 8, pg.allocator)
	names := make([dynamic]Token, 0, 8, pg.allocator)

	for i in 0..<b.members_count {
		member := ch.ast.vars[b.members_start + i]
		member_name := member.name
		member_base := check_type(ch, member.type)
		member_type, unsized := check_array_suffix(ch, member_base, member.suffix)

		if member_type == T_NONE {
			declare_invalid_uniform_block(ch, b)
			return
		}

		if unsized {
			check_error(
				ch,
				member_name.file,
				member_name.line,
				"The array '%s' needs a size",
				member_name.text,
			)
			declare_invalid_uniform_block(ch, b)
			return
		}

		if type_contains_sampler(pg, member_type) {
			check_error(
				ch,
				member_name.file,
				member_name.line,
				"A sampler2D cannot be inside a uniform block. Declare it as 'uniform " +
				"sampler2D %s;'",
				member_name.text,
			)
			declare_invalid_uniform_block(ch, b)
			return
		}

		if b.has_instance {
			member_ok := true

			if member_type == T_VOID {
				check_error(
					ch,
					member_name.file,
					member_name.line,
					"'%s' cannot be void",
					member_name.text,
				)
				member_ok = false
			} else if is_reserved_name(member_name.text) {
				check_error(
					ch,
					member_name.file,
					member_name.line,
					"'%s' cannot be used as a name, GLSL reserves it",
					member_name.text,
				)
				member_ok = false
			}

			for f in fields {
				if f.name == member_name.text {
					check_error(
						ch,
						member_name.file,
						member_name.line,
						"The member '%s' is already declared",
						member_name.text,
					)
					member_ok = false
					break
				}
			}

			if !member_ok {
				declare_invalid_uniform_block(ch, b)
				return
			}
		}

		append(&fields, Field { name = member_name.text, type = member_type })
		append(&names, member_name)
	}

	if len(fields) == 0 {
		check_error(
			ch,
			b.name.file,
			b.name.line,
			"The uniform block '%s' has no members",
			b.name.text,
		)
		declare_invalid_uniform_block(ch, b)
		return
	}

	if !b.has_instance {
		for f, f_idx in fields {
			if declare_global(ch, q, f.type, names[f_idx], {}) == 0 {
				declare_invalid(ch, .Var, names[f_idx].text)
			}
		}

		return
	}

	_, is_type := lookup_type(ch, b.name)

	if is_type {
		check_error(
			ch,
			b.name.file,
			b.name.line,
			"The type '%s' is already declared",
			b.name.text,
		)
		declare_invalid(ch, .Var, b.instance.text)
		return
	}

	type := declare_struct(ch, b.name, fields[:])
	append(&ch.symbols, Symbol { kind = .Type, name = b.name.text, index = i32(type) })

	if type == T_NONE || declare_global(ch, q, type, b.instance, {}) == 0 {
		declare_invalid(ch, .Var, b.instance.text)
	}
}

declare_invalid_uniform_block :: proc(ch: ^Checker, b: Ast_Uniform_Block) {
	if b.has_instance {
		declare_invalid(ch, .Var, b.instance.text)
		return
	}

	for i in 0..<b.members_count {
		declare_invalid(ch, .Var, ch.ast.vars[b.members_start + i].name.text)
	}
}

check_global_var :: proc(ch: ^Checker, v: Ast_Var) {
	pg := ch.pg
	q := check_qualifiers(ch, v.q)
	base_type := check_type(ch, v.type)
	type, unsized := check_array_suffix(ch, base_type, v.suffix)
	init: Operand
	refs_start := len(ch.refs)

	if type == T_NONE {
		declare_invalid(ch, .Var, v.name.text)
		return
	}

	if v.init != 0 {
		ch.owner = { .Var, 0 }
		init = check_expr(ch, v.init)
		ch.owner = {}
	}

	if v.init != 0 && init.mode == .Invalid {
		declare_invalid(ch, .Var, v.name.text)
		return
	}

	if unsized {
		if init.expr == 0 || pg.types[pg.exprs[init.expr].type].kind != .Array {
			check_error(ch, v.name.file, v.name.line, "The array '%s' needs a size", v.name.text)
			declare_invalid(ch, .Var, v.name.text)
			return
		}

		type = pg.exprs[init.expr].type
	}

	declared := declare_global(ch, q, type, v.name, init)

	if declared == 0 {
		declare_invalid(ch, .Var, v.name.text)
	}

	for &r in ch.refs[refs_start:] {
		r.from.index = i32(declared)
	}
}

declare_global :: proc(
	ch: ^Checker,
	q: Qualifiers,
	type: Type_Index,
	name: Token,
	init_operand: Operand,
) -> Var_Index {
	pg := ch.pg
	init := init_operand.expr

	if type == T_VOID {
		check_error(ch, name.file, name.line, "'%s' cannot be void", name.text)
		return 0
	}

	if known_names[name.known].builtin != .None {
		check_error(
			ch,
			name.file,
			name.line,
			"'%s' is a built-in function, so it cannot be the name of a global variable",
			name.text,
		)
		return 0
	}

	if init != 0 {
		init = convert_to(ch, init, type, "initial value")

		if init == 0 {
			return 0
		}
	}

	v := Var {
		name = name.text,
		type = type,
		stage = ch.stage,
		file = name.file,
		line = name.line,
		location = q.location,
		interpolation = q.interpolation,
		init = init,
		kind = .Global,
	}

	is_sampler := type_contains_sampler(pg, type)

	if is_sampler && (!q.is_uniform || type != T_SAMPLER_2D) {
		check_error(
			ch,
			name.file,
			name.line,
			"A sampler2D can only be declared as 'uniform sampler2D %s;'",
			name.text,
		)
		return 0
	}

	if q.is_uniform {
		v.kind = .Uniform
		list := is_sampler ? &pg.textures : &pg.uniforms

		if !share_type(pg, type) {
			check_error(
				ch,
				name.file,
				name.line,
				"The uniform '%s' uses a struct that has other fields in the other shader. A " +
				"struct used by a uniform must have the same fields in both shaders",
				name.text,
			)
			return 0
		}

		if init != 0 && init_operand.mode != .Constant {
			check_error(
				ch,
				name.file,
				name.line,
				"The default value of the uniform '%s' must be constant",
				name.text,
			)
			return 0
		}

		if init != 0 && !is_sampler {
			size, _ := type_std140_layout(pg, type)

			if !const_default_bytes(pg, v, make([]u8, size, pg.allocator)) {
				check_error(
					ch,
					name.file,
					name.line,
					"The default value of '%s' is too complex. Only numbers, vectors, " +
					"matrices and arrays of those are supported",
					name.text,
				)
				return 0
			}
		}

		if (pg.types[type].kind == .Struct || pg.types[type].kind == .Array) &&
		   type_contains_bool(pg, type) {
			check_error(
				ch,
				name.file,
				name.line,
				"The uniform '%s' has a bool inside a struct or array, which is not supported. " +
				"Use an int instead",
				name.text,
			)
			return 0
		}

		for existing in list {
			ev := pg.vars[existing]

			if ev.name != name.text {
				continue
			}

			if ev.stage == ch.stage || ev.stage == .Shared {
				break
			}

			if ev.type != type {
				check_error(
					ch,
					name.file,
					name.line,
					"The uniform '%s' has a different type in the other stage",
					name.text,
				)
				return 0
			}

			pg.vars[existing].stage = .Shared
			append(&ch.symbols, Symbol { kind = .Var, name = ev.name, index = i32(existing) })
			return existing
		}

		if is_sampler && len(pg.textures) >= MAX_TEXTURES {
			check_error(
				ch,
				name.file,
				name.line,
				"Too many textures, a shader can use at most %d",
				MAX_TEXTURES,
			)
			return 0
		}

		idx := declare_var(ch, v)

		if idx != 0 {
			append(list, idx)
			append(&pg.decls, Decl { kind = .Var, index = i32(idx) })
		}

		return idx
	}

	if q.is_in || q.is_out {
		ty := pg.types[type]

		if ty.kind != .Scalar && ty.kind != .Vector {
			check_error(ch, name.file, name.line, "'%s' must be a number or a vector", name.text)
			return 0
		}

		if ty.scalar == .Bool {
			check_error(ch, name.file, name.line, "'%s' cannot be a bool", name.text)
			return 0
		}

		if init != 0 {
			check_error(ch, name.file, name.line, "'%s' cannot have an initial value", name.text)
			return 0
		}

		v.kind = q.is_in ? .Input : .Output

		if ch.stage == .Vertex && q.is_in {
			if ty.scalar != .Float {
				check_error(
					ch,
					name.file,
					name.line,
					"The vertex input '%s' must be a float or a float vector",
					name.text,
				)
				return 0
			}

			idx := declare_var(ch, v)

			if idx != 0 {
				append(&pg.inputs, idx)
			}

			return idx
		}

		if ch.stage == .Fragment && q.is_out {
			if type != T_VEC4 {
				check_error(
					ch,
					name.file,
					name.line,
					"The fragment output '%s' must be a vec4",
					name.text,
				)
				return 0
			}

			if pg.frag_output != 0 {
				check_error(ch, name.file, name.line, "Only one fragment output is supported")
				return 0
			}

			pg.frag_output = declare_var(ch, v)
			return pg.frag_output
		}

		if ty.scalar != .Float {
			v.interpolation = .Flat
		}

		if ch.stage == .Vertex {
			idx := declare_var(ch, v)

			if idx != 0 {
				append(&pg.stage_links, Stage_Link { vertex_var = idx })
			}

			return idx
		}

		for &link in pg.stage_links {
			vv := pg.vars[link.vertex_var]

			if vv.name != name.text {
				continue
			}

			if vv.type != type {
				check_error(
					ch,
					name.file,
					name.line,
					"'%s' is a '%s' here but a '%s' in the vertex stage",
					name.text,
					type_name(pg, type),
					type_name(pg, vv.type),
				)
				return 0
			}

			if vv.interpolation != v.interpolation {
				check_error(
					ch,
					name.file,
					name.line,
					"'%s' has a different interpolation in the vertex stage",
					name.text,
				)
				return 0
			}

			link.fragment_var = declare_var(ch, v)
			return link.fragment_var
		}

		check_error(
			ch,
			name.file,
			name.line,
			"The fragment input '%s' has no matching 'out' in the vertex stage",
			name.text,
		)
		return 0
	}

	if init != 0 && init_operand.mode != .Constant {
		check_error(
			ch,
			name.file,
			name.line,
			"The initial value of '%s' must be constant. Assign it inside main instead",
			name.text,
		)
		return 0
	}

	if q.is_const {
		if init == 0 {
			check_error(ch, name.file, name.line, "The constant '%s' needs a value", name.text)
			return 0
		}

		v.is_const = true
		set_const_value(pg, &v, init)
	}

	idx := declare_var(ch, v)

	if idx != 0 {
		append(&pg.decls, Decl { kind = .Var, index = i32(idx) })
	}

	return idx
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

check_function :: proc(ch: ^Checker, f: Ast_Func) {
	pg := ch.pg
	return_type := check_type(ch, f.return_type)
	name := f.name
	signature_ok := return_type != T_NONE

	if is_reserved_name(name.text) {
		check_error(
			ch,
			name.file,
			name.line,
			"'%s' cannot be used as a name, GLSL reserves it",
			name.text,
		)
		declare_invalid(ch, .Func, name.text)
		return
	}

	if declared_in_current_scope(ch, name.text, .Func) {
		check_error(ch, name.file, name.line, "'%s' is already declared", name.text)
		return
	}

	params := make([dynamic]Var_Index, 0, 8, pg.allocator)
	push_scope(ch)

	for i in 0..<f.params_count {
		param := ch.ast.vars[f.params_start + i]
		pq := param.q
		param_name := param.name
		param_base := check_type(ch, param.type)
		param_type, unsized := check_array_suffix(ch, param_base, param.suffix)

		if param_type == T_NONE {
			signature_ok = false
			continue
		}

		if unsized || param_type == T_VOID {
			check_error(
				ch,
				param_name.file,
				param_name.line,
				"The parameter '%s' has a type that cannot be used here",
				param_name.text,
			)
			signature_ok = false
			continue
		}

		v := Var {
			name = param_name.text,
			type = param_type,
			kind = .Param,
			stage = ch.stage,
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
			check_error(
				ch,
				param_name.file,
				param_name.line,
				"A sampler2D parameter cannot be 'out' or 'inout'",
			)
			signature_ok = false
			continue
		}

		idx: Var_Index

		if v.name == "" {
			append(&pg.vars, v)
			idx = Var_Index(len(pg.vars) - 1)
		} else {
			idx = declare_var(ch, v)
		}

		if idx == 0 {
			signature_ok = false
			continue
		}

		append(&params, idx)
	}

	if !signature_ok {
		pop_scope(ch)
		declare_invalid(ch, .Func, name.text)
		return
	}

	func_idx := Func_Index(0)

	for s in ch.symbols {
		if s.kind != .Func || s.name != name.text || s.index == 0 {
			continue
		}

		fi := Func_Index(s.index)
		existing := pg.funcs[fi]

		if len(existing.params) != len(params) {
			continue
		}

		same := true

		for p, p_idx in existing.params {
			if pg.vars[p].type != pg.vars[params[p_idx]].type {
				same = false
				break
			}
		}

		if !same {
			continue
		}

		if (existing.has_body && f.has_body) || existing.return_type != return_type {
			check_error(
				ch,
				name.file,
				name.line,
				"The function '%s' is already declared",
				name.text,
			)
			pop_scope(ch)
			return
		}

		for p, p_idx in existing.params {
			if pg.vars[p].param_qualifier != pg.vars[params[p_idx]].param_qualifier {
				same = false
				break
			}
		}

		if !same {
			check_error(
				ch,
				name.file,
				name.line,
				"The function '%s' is already declared with other 'out' or 'inout' parameters",
				name.text,
			)
			pop_scope(ch)
			return
		}

		if existing.has_body {
			pop_scope(ch)
			return
		}

		func_idx = fi
		break
	}

	if func_idx == 0 {
		append(&pg.funcs, Func {
			name = name.text,
			return_type = return_type,
			file = name.file,
			line = name.line,
		})

		func_idx = Func_Index(len(pg.funcs) - 1)
		declare_global_symbol(ch, Symbol { kind = .Func, name = name.text, index = i32(func_idx) })
	}

	pg.funcs[func_idx].params = params[:]

	if name.text == "main" {
		if return_type != T_VOID || len(params) != 0 {
			check_error(ch, name.file, name.line, "'main' must be declared as 'void main()'")
		} else {
			pg.main_funcs[ch.stage] = func_idx
		}
	}

	if !f.has_body {
		pop_scope(ch)
		return
	}

	pg.funcs[func_idx].has_body = true
	pg.funcs[func_idx].file = name.file
	pg.funcs[func_idx].line = name.line
	ch.cur_func = func_idx
	ch.found_return = false
	ch.owner = { .Func, i32(func_idx) }
	body := check_block(ch, f.body, false)
	ch.owner = {}
	ch.cur_func = 0

	if return_type != T_VOID && !ch.found_return {
		check_error(
			ch,
			name.file,
			name.line,
			"The function '%s' never returns a value",
			name.text,
		)
	}
	pg.funcs[func_idx].body = body
	pop_scope(ch)
	append(&pg.decls, Decl { kind = .Func, index = i32(func_idx) })
}

check_stmt_list :: proc(ch: ^Checker, first: Ast_Stmt_Index) -> Stmt_Index {
	pg := ch.pg
	result := Stmt_Index(0)
	last := Stmt_Index(0)

	for s := first; s != 0; s = ch.ast.stmts[s].next {
		if len(ch.errors) >= MAX_ERRORS {
			break
		}

		checked := check_stmt(ch, s)

		if checked == 0 {
			continue
		}

		if last == 0 {
			result = checked
		} else {
			pg.stmts[last].next = checked
		}

		last = checked
	}

	return result
}

check_block :: proc(ch: ^Checker, s: Ast_Stmt_Index, new_scope: bool) -> Stmt_Index {
	pg := ch.pg
	st := ch.ast.stmts[s]

	if new_scope {
		push_scope(ch)
	}

	block := new_stmt(pg, Stmt { kind = .Block, file = st.tok.file, line = st.tok.line })
	first := check_stmt_list(ch, st.first)
	pg.stmts[block].first = first

	if new_scope {
		pop_scope(ch)
	}

	return block
}

check_local_var :: proc(ch: ^Checker, s: Ast_Stmt) -> Stmt_Index {
	pg := ch.pg
	av := ch.ast.vars[s.index]
	name := av.name
	base_type := check_type(ch, av.type)
	type, unsized := check_array_suffix(ch, base_type, av.suffix)
	init: Expr_Index
	init_mode: Operand_Mode

	if type == T_NONE {
		declare_invalid(ch, .Var, name.text)
		return 0
	}

	if av.init != 0 {
		init_operand := check_expr(ch, av.init)
		init = init_operand.expr
		init_mode = init_operand.mode
	}

	if av.init != 0 && init == 0 {
		declare_invalid(ch, .Var, name.text)
		return 0
	}

	if unsized {
		if init == 0 || pg.types[pg.exprs[init].type].kind != .Array {
			check_error(ch, name.file, name.line, "The array '%s' needs a size", name.text)
			declare_invalid(ch, .Var, name.text)
			return 0
		}

		type = pg.exprs[init].type
	}

	if type == T_VOID || type_contains_sampler(pg, type) {
		check_error(
			ch,
			name.file,
			name.line,
			"'%s' has a type that cannot be used for a variable",
			name.text,
		)
		declare_invalid(ch, .Var, name.text)
		return 0
	}

	if init != 0 {
		init = convert_to(ch, init, type, "initial value")

		if init == 0 {
			declare_invalid(ch, .Var, name.text)
			return 0
		}
	}

	v := Var {
		name = name.text,
		type = type,
		kind = .Local,
		stage = ch.stage,
		is_const = av.q.is_const,
		file = name.file,
		line = name.line,
		location = -1,
		init = init,
	}

	if av.q.is_const {
		if init == 0 {
			check_error(ch, name.file, name.line, "The constant '%s' needs a value", name.text)
			declare_invalid(ch, .Var, name.text)
			return 0
		}

		if init_mode != .Constant {
			check_error(
				ch,
				name.file,
				name.line,
				"The value of the constant '%s' is not constant. Remove 'const' or use only " +
				"constants in the value",
				name.text,
			)
			declare_invalid(ch, .Var, name.text)
			return 0
		}

		set_const_value(pg, &v, init)
	}

	idx := declare_var(ch, v)

	if idx == 0 {
		declare_invalid(ch, .Var, name.text)
		return 0
	}

	return new_stmt(
		pg,
		Stmt { kind = .Decl, var = idx, expr = init, file = name.file, line = name.line },
	)
}

check_condition :: proc(ch: ^Checker, e: Ast_Expr_Index, what: string) -> Expr_Index {
	pg := ch.pg
	tok := ast_expr_start(ch.ast, e)
	cond := check_expr(ch, e).expr

	if cond == 0 {
		return 0
	}

	if pg.exprs[cond].type != T_BOOL {
		check_error(
			ch,
			tok.file,
			tok.line,
			"The condition of %s must be a bool but its type is '%s'",
			what,
			type_name(pg, pg.exprs[cond].type),
		)
		return 0
	}

	return cond
}

check_stmt :: proc(ch: ^Checker, s: Ast_Stmt_Index) -> Stmt_Index {
	pg := ch.pg

	if s == 0 {
		return 0
	}

	st := ch.ast.stmts[s]
	tok := st.tok

	switch st.kind {
	case .None:
		return 0

	case .Block:
		return check_block(ch, s, st.new_scope)

	case .Var:
		return check_local_var(ch, st)

	case .Struct:
		check_struct(ch, ch.ast.structs[st.index])
		return 0

	case .Expr:
		e := check_expr(ch, st.expr).expr
		return new_stmt(pg, Stmt { kind = .Expr, expr = e, file = tok.file, line = tok.line })

	case .If:
		cond := check_condition(ch, st.expr, "'if'")
		push_scope(ch)
		body := check_stmt(ch, st.body)
		pop_scope(ch)
		else_body: Stmt_Index

		if st.else_body != 0 {
			push_scope(ch)
			else_body = check_stmt(ch, st.else_body)
			pop_scope(ch)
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

	case .For:
		push_scope(ch)
		init := check_stmt_list(ch, st.first)
		cond: Expr_Index

		if st.expr != 0 {
			cond = check_condition(ch, st.expr, "'for'")
		}

		post: Expr_Index

		if st.post != 0 {
			post = check_expr(ch, st.post).expr
		}

		ch.loop_depth += 1
		body := check_stmt(ch, st.body)
		ch.loop_depth -= 1
		pop_scope(ch)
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

	case .While:
		cond := check_condition(ch, st.expr, "'while'")
		push_scope(ch)
		ch.loop_depth += 1
		body := check_stmt(ch, st.body)
		ch.loop_depth -= 1
		pop_scope(ch)
		return new_stmt(
			pg,
			Stmt { kind = .While, expr = cond, body = body, file = tok.file, line = tok.line },
		)

	case .Do_While:
		push_scope(ch)
		ch.loop_depth += 1
		body := check_stmt(ch, st.body)
		ch.loop_depth -= 1
		pop_scope(ch)
		cond := check_condition(ch, st.expr, "'while'")
		return new_stmt(
			pg,
			Stmt { kind = .Do_While, expr = cond, body = body, file = tok.file, line = tok.line },
		)

	case .Return:
		value: Expr_Index
		return_type := pg.funcs[ch.cur_func].return_type
		ch.found_return = true

		if st.expr != 0 {
			value = check_expr(ch, st.expr).expr

			if value == 0 {
				return 0
			}

			if return_type == T_VOID {
				check_error(ch, tok.file, tok.line, "This function returns nothing")
				return 0
			}

			value = convert_to(ch, value, return_type, "returned value")
		} else if return_type != T_VOID {
			check_error(
				ch,
				tok.file,
				tok.line,
				"This function must return a '%s'",
				type_name(pg, return_type),
			)
			return 0
		}

		return new_stmt(pg, Stmt { kind = .Return, expr = value, file = tok.file, line = tok.line })

	case .Break, .Continue:
		if ch.loop_depth == 0 && (st.kind == .Continue || ch.switch_depth == 0) {
			check_error(ch, tok.file, tok.line, "'%s' can only be used inside a loop", tok.text)
			return 0
		}

		return new_stmt(
			pg,
			Stmt {
				kind = st.kind == .Break ? .Break : .Continue,
				file = tok.file,
				line = tok.line,
			},
		)

	case .Discard:
		mark_fragment_only(ch, tok)
		return new_stmt(pg, Stmt { kind = .Discard, file = tok.file, line = tok.line })

	case .Switch:
		return check_switch(ch, st)

	case .Case, .Default:
		return 0
	}

	return 0
}

check_switch :: proc(ch: ^Checker, st: Ast_Stmt) -> Stmt_Index {
	pg := ch.pg
	tok := st.tok
	selector := check_expr(ch, st.expr).expr
	selector_type := pg.exprs[selector].type
	selector_ok := selector != 0

	if selector_ok && selector_type != T_INT && selector_type != T_UINT {
		check_error(
			ch,
			tok.file,
			tok.line,
			"A switch needs an int but got '%s'",
			type_name(pg, selector_type),
		)
		selector_ok = false
	}

	push_scope(ch)
	ch.switch_depth += 1
	first := Stmt_Index(0)
	last := Stmt_Index(0)
	values := make([dynamic]i64, 0, 8, pg.allocator)

	for c := st.first; c != 0; c = ch.ast.stmts[c].next {
		label := ch.ast.stmts[c]
		s: Stmt_Index

		if label.kind == .Case {
			value := check_expr(ch, label.expr).expr

			if value == 0 || !selector_ok {
				continue
			}

			if pg.exprs[value].kind != .Literal ||
			   !can_convert(pg, pg.exprs[value].type, selector_type) {
				check_error(
					ch,
					label.tok.file,
					label.tok.line,
					"A case needs a constant of the same type as the switch",
				)
				continue
			}

			for v in values {
				if u32(v) == u32(pg.exprs[value].ival) {
					check_error(ch, label.tok.file, label.tok.line, "The case %d appears twice", v)
				}
			}

			append(&values, pg.exprs[value].ival)
			s = new_stmt(
				pg,
				Stmt {
					kind = .Case,
					expr = make_cast(pg, value, selector_type),
					file = label.tok.file,
					line = label.tok.line,
				},
			)
		} else if label.kind == .Default {
			s = new_stmt(pg, Stmt { kind = .Default, file = label.tok.file, line = label.tok.line })
		} else {
			s = check_stmt(ch, c)
		}

		if s == 0 {
			continue
		}

		if first == 0 {
			first = s
		} else {
			pg.stmts[last].next = s
		}

		last = s
	}

	ch.switch_depth -= 1
	pop_scope(ch)

	if !selector_ok {
		return 0
	}

	return new_stmt(
		pg,
		Stmt { kind = .Switch, expr = selector, first = first, file = tok.file, line = tok.line },
	)
}

mark_fragment_only :: proc(ch: ^Checker, tok: Token) {
	if ch.cur_func == 0 {
		return
	}

	f := &ch.pg.funcs[ch.cur_func]

	if f.fragment_only {
		return
	}

	f.fragment_only = true
	f.fragment_only_file = tok.file
	f.fragment_only_line = tok.line
	f.fragment_only_what = tok.text
}

ref_node_less :: proc(a: Ref_Node, b: Ref_Node) -> bool {
	if a.kind != b.kind {
		return a.kind < b.kind
	}

	return a.index < b.index
}

check_reachable_refs :: proc(ch: ^Checker, from: Ref_Node, stage: Stage) {
	lo := 0
	hi := len(ch.refs)

	for lo < hi {
		mid := (lo + hi) / 2

		if ref_node_less(ch.refs[mid].from, from) {
			lo = mid + 1
		} else {
			hi = mid
		}
	}

	for r in ch.refs[lo:] {
		if r.from != from {
			break
		}

		switch r.to.kind {
		case .None:

		case .Func:
			check_reachable_func(ch, Func_Index(r.to.index), stage, r.file, r.line)

		case .Var:
			check_reachable_var(ch, Var_Index(r.to.index), stage, r.file, r.line)
		}
	}
}

check_reachable_var :: proc(ch: ^Checker, vi: Var_Index, stage: Stage, file: u16, line: i32) {
	v := ch.pg.vars[vi]

	if v.kind == .Builtin {
		vertex_only := v.builtin == .Position ||
		               v.builtin == .Vertex_ID ||
		               v.builtin == .Instance_ID

		if vertex_only != (stage == .Vertex) {
			check_error(ch, file, line, "'%s' cannot be used in this stage", v.name)
		}

		return
	}

	if stage in ch.reached_inits[vi] {
		return
	}

	ch.reached_inits[vi] += { stage }
	check_reachable_refs(ch, { .Var, i32(vi) }, stage)
}

check_reachable_func :: proc(ch: ^Checker, fi: Func_Index, stage: Stage, file: u16, line: i32) {
	pg := ch.pg
	f := pg.funcs[fi]

	if stage in ch.visiting_funcs[fi] {
		check_error(
			ch,
			file,
			line,
			"'%s' ends up calling itself, recursion is not allowed",
			f.name,
		)
		return
	}

	if stage in ch.reached_funcs[fi] {
		return
	}

	if !f.has_body {
		check_error(ch, file, line, "The function '%s' is declared but has no body", f.name)
		return
	}

	if f.fragment_only && stage == .Vertex {
		check_error(
			ch,
			f.fragment_only_file,
			f.fragment_only_line,
			"'%s' only works in the fragment stage, but the function '%s' is used by the vertex " +
			"stage",
			f.fragment_only_what,
			f.name,
		)
		return
	}

	ch.reached_funcs[fi] += { stage }
	ch.visiting_funcs[fi] += { stage }
	check_reachable_refs(ch, { .Func, i32(fi) }, stage)
	ch.visiting_funcs[fi] -= { stage }
}

check_links :: proc(ch: ^Checker, vertex_root_file: u16, fragment_root_file: u16) {
	pg := ch.pg
	ch.reached_funcs = make([]bit_set[Stage], len(pg.funcs), pg.allocator)
	ch.visiting_funcs = make([]bit_set[Stage], len(pg.funcs), pg.allocator)
	ch.reached_inits = make([]bit_set[Stage], len(pg.vars), pg.allocator)

	slice.stable_sort_by(ch.refs[:], proc(a: Ref, b: Ref) -> bool {
		return ref_node_less(a.from, b.from)
	})

	for stage in ([2]Stage { .Vertex, .Fragment }) {
		if pg.main_funcs[stage] == 0 {
			check_error(
				ch,
				stage == .Vertex ? vertex_root_file : fragment_root_file,
				1,
				"The %s shader has no 'void main()'",
				stage == .Vertex ? "vertex" : "fragment",
			)
			continue
		}

		check_reachable_func(ch, pg.main_funcs[stage], stage, 0, 0)
	}

	if pg.frag_output == 0 {
		check_error(
			ch,
			fragment_root_file,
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
				check_error(
					ch,
					v.file,
					v.line,
					"'%s' is also the name of a uniform. Uniforms are shared by the vertex " +
					"and fragment shader, rename one of them",
					v.name,
				)
				return
			}
		}

		for t in pg.types {
			if t.kind == .Struct && t.local_name == "" && t.name == uniform.name {
				check_error(
					ch,
					uniform.file,
					uniform.line,
					"'%s' is also the name of a struct. Uniforms are shared by the vertex " +
					"and fragment shader, rename one of them",
					uniform.name,
				)
				return
			}
		}

		for f in pg.funcs {
			if f.name == uniform.name {
				check_error(
					ch,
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

		if offset > MAX_CONSTANTS_SIZE {
			check_error(
				ch,
				pg.vars[u].file,
				pg.vars[u].line,
				"The uniforms are too big. All uniforms together can use at most %d bytes",
				MAX_CONSTANTS_SIZE,
			)
			return
		}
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
			check_error(
				ch,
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
			check_error(
				ch,
				v.file,
				v.line,
				"The name of the input '%s' ends in too many digits",
				v.name,
			)
			return
		}

		if len(semantic_name) >= 3 && strings.equal_fold(semantic_name[:3], "sv_") {
			check_error(ch, v.file, v.line, "Input names can't start with 'SV_'")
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

			check_error(
				ch,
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
			check_error(ch, pg.vars[i].file, pg.vars[i].line, "Too many vertex inputs")
			return
		}

		pg.vars[i].location = i32(next_location)
		used_locations += { next_location }
	}
}
