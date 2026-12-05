#+vet explicit-allocators
#+private package
package karl2d_shader_compiler

import "core:math"
import "core:strings"

CONSTANTS_BLOCK_NAME :: "Karl2D_Constants"
FRAG_COORD_FLIP_NAME :: "karl2d_frag_coord_flip"

GLSL_Emitter :: struct {
	pg: ^Program,
	b: strings.Builder,
	using pos: Pos,
	synced_line: i32,
	indent: int,
	frag_coord_prologue: bool,
}

glsl_w :: proc(g: ^GLSL_Emitter, s: string) {
	strings.write_string(&g.b, s)
}

glsl_nl :: proc(g: ^GLSL_Emitter) {
	strings.write_byte(&g.b, '\n')
	g.line += 1
}

glsl_line :: proc(g: ^GLSL_Emitter, s: string) {
	glsl_w(g, s)
	glsl_nl(g)
}

glsl_indent :: proc(g: ^GLSL_Emitter) {
	for _ in 0..<g.indent {
		strings.write_byte(&g.b, '\t')
	}
}

glsl_sync_line :: proc(g: ^GLSL_Emitter, pos: Pos) {
	if pos.line <= 0 {
		return
	}

	if pos.file == g.file && pos.line == g.line {
		g.synced_line = pos.line
		return
	}

	if pos.file == g.file && pos.line == g.synced_line {
		return
	}

	g.synced_line = pos.line

	if pos.file == g.file && pos.line > g.line && pos.line - g.line <= 2 {
		for g.line < pos.line {
			glsl_nl(g)
		}

		return
	}

	glsl_w(g, "#line ")
	strings.write_int(&g.b, int(pos.line))
	glsl_w(g, " ")
	strings.write_int(&g.b, int(pos.file))
	strings.write_byte(&g.b, '\n')
	g.file = pos.file
	g.line = pos.line
}

glsl_type :: proc(g: ^GLSL_Emitter, t: Type_Index) {
	ty := g.pg.types[t]

	if ty.kind == .Array {
		glsl_w(g, g.pg.types[ty.elem].name)
		return
	}

	glsl_w(g, ty.name)
}

glsl_array_suffix :: proc(g: ^GLSL_Emitter, t: Type_Index) {
	ty := g.pg.types[t]

	if ty.kind != .Array {
		return
	}

	glsl_w(g, "[")
	strings.write_int(&g.b, int(ty.len))
	glsl_w(g, "]")
}

glsl_declarator :: proc(g: ^GLSL_Emitter, t: Type_Index, name: string) {
	glsl_type(g, t)

	if name != "" {
		glsl_w(g, " ")
		glsl_w(g, name)
	}

	glsl_array_suffix(g, t)
}

glsl_declaration_line :: proc(g: ^GLSL_Emitter, prefix: string, t: Type_Index, name: string) {
	glsl_w(g, prefix)
	glsl_declarator(g, t, name)
	glsl_line(g, ";")
}

glsl_int_mod :: proc(g: ^GLSL_Emitter, a: Expr_Index, b: Expr_Index) {
	glsl_w(g, "(")
	glsl_expr(g, a, false)
	glsl_w(g, " - (")
	glsl_expr(g, a, false)
	glsl_w(g, " / ")
	glsl_expr(g, b, false)
	glsl_w(g, ") * ")
	glsl_expr(g, b, false)
	glsl_w(g, ")")
}

glsl_float :: proc(g: ^GLSL_Emitter, value: f64) {
	if math.is_nan(value) {
		glsl_w(g, "(0.0 / 0.0)")
		return
	}

	if math.is_inf(value, 1) {
		glsl_w(g, "(1.0 / 0.0)")
		return
	}

	if math.is_inf(value, -1) {
		glsl_w(g, "(-1.0 / 0.0)")
		return
	}

	start := len(g.b.buf)
	strings.write_float(&g.b, value, 'g', -1, 32)
	has_point := false

	for ch in g.b.buf[start:] {
		if ch == '.' || ch == 'e' {
			has_point = true
			break
		}
	}

	if !has_point {
		glsl_w(g, ".0")
	}
}

glsl_op :: proc(kind: Token_Kind) -> string {
	#partial switch kind {
	case .Plus: return "+"
	case .Minus: return "-"
	case .Star: return "*"
	case .Slash: return "/"
	case .Percent: return "%"
	case .Inc: return "++"
	case .Dec: return "--"
	case .Lt: return "<"
	case .Gt: return ">"
	case .Le: return "<="
	case .Ge: return ">="
	case .Eq_Eq: return "=="
	case .Not_Eq: return "!="
	case .And_And: return "&&"
	case .Or_Or: return "||"
	case .Xor_Xor: return "^^"
	case .Not: return "!"
	case .Amp: return "&"
	case .Pipe: return "|"
	case .Caret: return "^"
	case .Tilde: return "~"
	case .Shl: return "<<"
	case .Shr: return ">>"
	case .Assign: return "="
	case .Add_Assign: return "+="
	case .Sub_Assign: return "-="
	case .Mul_Assign: return "*="
	case .Div_Assign: return "/="
	case .Mod_Assign: return "%="
	case .And_Assign: return "&="
	case .Or_Assign: return "|="
	case .Xor_Assign: return "^="
	case .Shl_Assign: return "<<="
	case .Shr_Assign: return ">>="
	}

	return ""
}

glsl_args :: proc(g: ^GLSL_Emitter, ex: Expr) {
	glsl_w(g, "(")

	for i in 0..<ex.args_count {
		if i > 0 {
			glsl_w(g, ", ")
		}

		glsl_expr(g, g.pg.expr_args[ex.args_start + i], true)
	}

	glsl_w(g, ")")
}

glsl_expr :: proc(g: ^GLSL_Emitter, e: Expr_Index, top: bool) {
	pg := g.pg
	ex := pg.exprs[e]

	switch ex.kind {
	case .None:

	case .Literal:
		switch pg.types[ex.type].scalar {
		case .Float:
			glsl_float(g, ex.fval)

		case .Int:
			if ex.ival < 0 {
				glsl_w(g, "(")
				strings.write_i64(&g.b, ex.ival)
				glsl_w(g, ")")
			} else {
				strings.write_i64(&g.b, ex.ival)
			}

		case .Uint:
			strings.write_i64(&g.b, ex.ival)
			glsl_w(g, "u")

		case .Bool:
			glsl_w(g, ex.ival != 0 ? "true" : "false")

		case .None:
		}

	case .Var:
		if pg.vars[ex.var].builtin == .Frag_Coord {
			glsl_w(g, "karl2d_frag_coord")
		} else {
			glsl_w(g, pg.vars[ex.var].name)
		}

	case .Binary:
		if ex.op == .Percent &&
		   pg.types[ex.type].scalar == .Int &&
		   expr_is_pure(pg, ex.a) &&
		   expr_is_pure(pg, ex.b) {
			glsl_int_mod(g, ex.a, ex.b)
			break
		}

		if !top {
			glsl_w(g, "(")
		}

		glsl_expr(g, ex.a, false)
		glsl_w(g, " ")
		glsl_w(g, glsl_op(ex.op))
		glsl_w(g, " ")
		glsl_expr(g, ex.b, false)

		if !top {
			glsl_w(g, ")")
		}

	case .Unary:
		glsl_w(g, "(")

		if ex.postfix {
			glsl_expr(g, ex.a, false)
			glsl_w(g, glsl_op(ex.op))
		} else {
			glsl_w(g, glsl_op(ex.op))
			glsl_expr(g, ex.a, false)
		}

		glsl_w(g, ")")

	case .Assign:
		if !top {
			glsl_w(g, "(")
		}

		if ex.op == .Mod_Assign &&
		   pg.types[ex.type].scalar == .Int &&
		   expr_is_pure(pg, ex.a) &&
		   expr_is_pure(pg, ex.b) {
			glsl_expr(g, ex.a, false)
			glsl_w(g, " = ")
			glsl_int_mod(g, ex.a, ex.b)

			if !top {
				glsl_w(g, ")")
			}

			break
		}

		glsl_expr(g, ex.a, false)
		glsl_w(g, " ")
		glsl_w(g, glsl_op(ex.op))
		glsl_w(g, " ")
		glsl_expr(g, ex.b, true)

		if !top {
			glsl_w(g, ")")
		}

	case .Ternary:
		glsl_w(g, "(")
		glsl_expr(g, ex.a, false)
		glsl_w(g, " ? ")
		glsl_expr(g, ex.b, false)
		glsl_w(g, " : ")
		glsl_expr(g, ex.c, false)
		glsl_w(g, ")")

	case .Call:
		glsl_func_name(g, pg.funcs[ex.func].name)
		glsl_args(g, ex)

	case .Builtin_Call:
		if ex.builtin == .DFdy {
			glsl_w(g, "(dFdy")
			glsl_args(g, ex)
			glsl_w(g, " * " + FRAG_COORD_FLIP_NAME + ".x)")
		} else {
			glsl_w(g, builtin_names[ex.builtin])
			glsl_args(g, ex)
		}

	case .Construct:
		glsl_type(g, ex.type)
		glsl_array_suffix(g, ex.type)
		glsl_args(g, ex)

	case .Index:
		glsl_expr(g, ex.a, false)
		glsl_w(g, "[")
		glsl_expr(g, ex.b, true)
		glsl_w(g, "]")

	case .Field:
		glsl_expr(g, ex.a, false)
		glsl_w(g, ".")
		glsl_w(g, pg.types[pg.exprs[ex.a].type].fields[ex.field].name)

	case .Swizzle:
		glsl_expr(g, ex.a, false)
		glsl_w(g, ".")
		letters := "xyzw"

		for i in 0..<int(ex.swizzle_count) {
			strings.write_byte(&g.b, letters[ex.swizzle[i]])
		}

	case .Comma:
		glsl_w(g, "(")
		glsl_expr(g, ex.a, false)
		glsl_w(g, ", ")
		glsl_expr(g, ex.b, false)
		glsl_w(g, ")")
	}
}

glsl_decl_body :: proc(g: ^GLSL_Emitter, v: Var, init: Expr_Index) {
	if v.is_const {
		glsl_w(g, "const ")
	}

	glsl_declarator(g, v.type, v.name)

	if init != 0 {
		glsl_w(g, " = ")
		glsl_expr(g, init, true)
	}
}

glsl_body :: proc(g: ^GLSL_Emitter, s: Stmt_Index) {
	glsl_line(g, " {")
	g.indent += 1

	if g.frag_coord_prologue {
		g.frag_coord_prologue = false
		glsl_w(
			g,
			"\tkarl2d_frag_coord = vec4(gl_FragCoord.x, gl_FragCoord.y * " +
			FRAG_COORD_FLIP_NAME + ".x + " + FRAG_COORD_FLIP_NAME +
			".y, gl_FragCoord.zw);",
		)
		glsl_nl(g)
	}

	if s != 0 {
		if g.pg.stmts[s].kind == .Block {
			glsl_stmts(g, g.pg.stmts[s].first)
		} else {
			glsl_stmts(g, s)
		}
	}

	g.indent -= 1
	glsl_indent(g)
	glsl_w(g, "}")
}

glsl_stmts :: proc(g: ^GLSL_Emitter, first: Stmt_Index) {
	pg := g.pg
	s := first

	for s != 0 {
		st := pg.stmts[s]

		if st.kind == .None {
			s = st.next
			continue
		}

		glsl_sync_line(g, st.pos)
		glsl_indent(g)

		switch st.kind {
		case .None:

		case .Block:
			glsl_line(g, "{")
			g.indent += 1
			glsl_stmts(g, st.first)
			g.indent -= 1
			glsl_indent(g)
			glsl_w(g, "}")

		case .Decl:
			glsl_decl_body(g, pg.vars[st.var], st.expr)
			glsl_w(g, ";")

		case .Expr:
			glsl_expr(g, st.expr, true)
			glsl_w(g, ";")

		case .If:
			glsl_w(g, "if (")
			glsl_expr(g, st.expr, true)
			glsl_w(g, ")")
			glsl_body(g, st.body)

			if st.else_body != 0 {
				glsl_w(g, " else")
				glsl_body(g, st.else_body)
			}

		case .For:
			glsl_w(g, "for (")
			init := st.first

			for init != 0 {
				is := pg.stmts[init]

				if is.kind == .Decl {
					if init == st.first {
						glsl_decl_body(g, pg.vars[is.var], is.expr)
					} else {
						glsl_w(g, ", ")
						glsl_w(g, pg.vars[is.var].name)

						if is.expr != 0 {
							glsl_w(g, " = ")
							glsl_expr(g, is.expr, true)
						}
					}
				} else {
					glsl_expr(g, is.expr, true)
				}

				init = is.next
			}

			glsl_w(g, "; ")

			if st.expr != 0 {
				glsl_expr(g, st.expr, true)
			}

			glsl_w(g, "; ")

			if st.post != 0 {
				glsl_expr(g, st.post, true)
			}

			glsl_w(g, ")")
			glsl_body(g, st.body)

		case .While:
			glsl_w(g, "while (")
			glsl_expr(g, st.expr, true)
			glsl_w(g, ")")
			glsl_body(g, st.body)

		case .Do_While:
			glsl_w(g, "do")
			glsl_body(g, st.body)
			glsl_w(g, " while (")
			glsl_expr(g, st.expr, true)
			glsl_w(g, ");")

		case .Return:
			glsl_w(g, "return")

			if st.expr != 0 {
				glsl_w(g, " ")
				glsl_expr(g, st.expr, true)
			}

			glsl_w(g, ";")

		case .Break:
			glsl_w(g, "break;")

		case .Continue:
			glsl_w(g, "continue;")

		case .Discard:
			glsl_w(g, "discard;")

		case .Switch:
			glsl_w(g, "switch (")
			glsl_expr(g, st.expr, true)
			glsl_line(g, ") {")
			g.indent += 1
			glsl_stmts(g, st.first)
			g.indent -= 1
			glsl_indent(g)
			glsl_w(g, "}")

		case .Case:
			glsl_w(g, "case ")
			glsl_expr(g, st.expr, true)
			glsl_w(g, ":")

		case .Default:
			glsl_w(g, "default:")
		}

		glsl_nl(g)
		s = st.next
	}
}

GLSL_FUNCTION_NAMES :: []string {
	"radians", "degrees", "sin", "cos", "tan", "asin", "acos", "atan", "sinh", "cosh",
	"tanh", "asinh", "acosh", "atanh", "pow", "exp", "log", "exp2", "log2", "sqrt",
	"inversesqrt", "abs", "sign", "floor", "trunc", "round", "roundEven", "ceil", "fract",
	"mod", "modf", "min", "max", "clamp", "mix", "step", "smoothstep", "isnan", "isinf",
	"floatBitsToInt", "floatBitsToUint", "intBitsToFloat", "uintBitsToFloat",
	"packSnorm2x16", "unpackSnorm2x16", "packUnorm2x16", "unpackUnorm2x16",
	"packHalf2x16", "unpackHalf2x16", "length", "distance", "dot", "cross", "normalize",
	"faceforward", "reflect", "refract", "matrixCompMult", "outerProduct", "transpose",
	"determinant", "inverse", "lessThan", "lessThanEqual", "greaterThan",
	"greaterThanEqual", "equal", "notEqual", "any", "all", "not", "textureSize",
	"texture", "textureProj", "textureLod", "textureOffset", "texelFetch",
	"texelFetchOffset", "textureProjOffset", "textureLodOffset", "textureProjLod",
	"textureProjLodOffset", "textureGrad", "textureGradOffset", "textureProjGrad",
	"textureProjGradOffset", "dFdx", "dFdy", "fwidth", "noise1", "noise2", "noise3",
	"noise4", "EmitVertex", "EndPrimitive", "ftransform",
}

glsl_function_names: Name_Table

@(init)
init_glsl_function_names :: proc "contextless" () {
	for name in GLSL_FUNCTION_NAMES {
		name_table_add(&glsl_function_names, name)
	}
}

glsl_func_name :: proc(g: ^GLSL_Emitter, name: string) {
	if name_table_has(&glsl_function_names, name) {
		glsl_w(g, "karl2d_user_")
	}

	glsl_w(g, name)
}

glsl_signature :: proc(g: ^GLSL_Emitter, f: Func) {
	pg := g.pg
	glsl_type(g, f.return_type)
	glsl_array_suffix(g, f.return_type)
	glsl_w(g, " ")
	glsl_func_name(g, f.name)
	glsl_w(g, "(")

	for p, p_idx in f.params {
		if p_idx > 0 {
			glsl_w(g, ", ")
		}

		v := pg.vars[p]

		if v.is_const {
			glsl_w(g, "const ")
		}

		switch v.param_qualifier {
		case .In:
		case .Out: glsl_w(g, "out ")
		case .Inout: glsl_w(g, "inout ")
		}

		glsl_declarator(g, v.type, v.name)
	}

	glsl_w(g, ")")
}

glsl_interpolation :: proc(g: ^GLSL_Emitter, v: Var) {
	switch v.interpolation {
	case .Smooth:
	case .Flat: glsl_w(g, "flat ")
	}
}

emit_glsl :: proc(pg: ^Program, stage: Shader_Stage, es: bool) -> []u8 {
	g := GLSL_Emitter {
		pg = pg,
		line = 1,
	}

	strings.builder_init(&g.b, 0, 4096, pg.temp_allocator)

	if es {
		glsl_line(&g, "#version 300 es")
		glsl_line(&g, "precision highp float;")
		glsl_line(&g, "precision highp int;")
		glsl_line(&g, "precision highp sampler2D;")
	} else {
		glsl_line(&g, "#version 330")
	}

	for d in pg.decls {
		if d.kind != .Struct {
			continue
		}

		ty := pg.types[d.index]

		if stage not_in ty.stages {
			continue
		}

		glsl_w(&g, "struct ")
		glsl_w(&g, ty.name)
		glsl_line(&g, " {")

		for f in ty.fields {
			glsl_declaration_line(&g, "\t", f.type, f.name)
		}

		glsl_line(&g, "};")
	}

	if len(pg.uniforms) > 0 || pg.uses_frag_coord_flip {
		glsl_w(&g, "layout(std140) uniform ")
		glsl_w(&g, CONSTANTS_BLOCK_NAME)
		glsl_line(&g, " {")

		for u in pg.uniforms {
			v := pg.vars[u]
			glsl_declaration_line(&g, "\t", v.type, v.name)
		}

		if pg.uses_frag_coord_flip {
			glsl_w(&g, "	vec2 " + FRAG_COORD_FLIP_NAME + ";")
			glsl_nl(&g)
		}

		glsl_line(&g, "};")
	}

	for t in pg.textures {
		v := pg.vars[t]

		if stage not_in v.used {
			continue
		}

		glsl_w(&g, "uniform sampler2D ")
		glsl_w(&g, v.name)
		glsl_line(&g, ";")
	}

	if stage == .Vertex {
		for i in pg.inputs {
			v := pg.vars[i]
			glsl_w(&g, "layout(location = ")
			strings.write_int(&g.b, int(v.location))
			glsl_declaration_line(&g, ") in ", v.type, v.name)
		}

		for link in pg.stage_links {
			v := pg.vars[link.vertex_var]
			glsl_interpolation(&g, v)
			glsl_declaration_line(&g, "out ", v.type, v.name)
		}
	} else {
		for link in pg.stage_links {
			if link.fragment_var == 0 {
				continue
			}

			v := pg.vars[link.fragment_var]
			glsl_interpolation(&g, v)
			glsl_declaration_line(&g, "in ", v.type, v.name)
		}

		out := pg.vars[pg.frag_output]
		glsl_w(&g, "out vec4 ")
		glsl_w(&g, out.name)
		glsl_line(&g, ";")

		if pg.uses_frag_coord_flip {
			glsl_line(&g, "vec4 karl2d_frag_coord;")
		}
	}

	for d in pg.decls {
		if d.kind != .Func {
			continue
		}

		f := pg.funcs[d.index]

		if stage not_in f.used || f.name == "main" {
			continue
		}

		glsl_signature(&g, f)
		glsl_line(&g, ";")
	}

	for d in pg.decls {
		switch d.kind {
		case .Struct:

		case .Var:
			v := pg.vars[d.index]

			if v.kind != .Global || stage not_in v.used {
				continue
			}

			glsl_sync_line(&g, v.pos)
			glsl_decl_body(&g, v, v.init)
			glsl_line(&g, ";")

		case .Func:
			f := pg.funcs[d.index]

			if stage not_in f.used {
				continue
			}

			glsl_sync_line(&g, f.pos)
			g.frag_coord_prologue = pg.uses_frag_coord_flip && stage == .Fragment && Func_Index(
				d.index,
			) == pg.main_funcs[stage]
			glsl_signature(&g, f)
			glsl_body(&g, f.body)
			glsl_nl(&g)
		}
	}

	return g.b.buf[:]
}
