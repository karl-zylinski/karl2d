#+vet explicit-allocators
#+private package
package karl2d_shader_compiler

import "core:strings"

Operand_Mode :: enum u8 {
	Invalid,
	Value,
	Variable,
	Swizzle_Variable,
	Constant,
}

Operand :: struct {
	expr: Expr_Index,
	mode: Operand_Mode,
}

is_assignable :: proc(mode: Operand_Mode) -> bool {
	return mode == .Variable || mode == .Swizzle_Variable
}

new_expr :: proc(pg: ^Program, e: Expr) -> Expr_Index {
	e := e
	depth := max(pg.exprs[e.a].depth, pg.exprs[e.b].depth, pg.exprs[e.c].depth)

	for i in 0..<e.args_count {
		depth = max(depth, pg.exprs[pg.expr_args[e.args_start + i]].depth)
	}

	e.depth = depth + 1
	append(&pg.exprs, e)
	return Expr_Index(len(pg.exprs) - 1)
}

new_literal :: proc(
	pg: ^Program,
	type: Type_Index,
	ival: i64,
	fval: f64,
	file: u16,
	line: i32,
) -> Expr_Index {
	return new_expr(pg, Expr {
		kind = .Literal,
		type = type,
		ival = ival,
		fval = fval,
		file = file,
		line = line,
	})
}

scalar_rank :: proc(s: Scalar) -> int {
	switch s {
	case .None: return 0
	case .Bool: return 0
	case .Int: return 1
	case .Uint: return 2
	case .Float: return 3
	}

	return 0
}

retype :: proc(pg: ^Program, t: Type_Index, scalar: Scalar) -> Type_Index {
	ty := pg.types[t]

	if ty.kind == .Scalar || ty.kind == .Vector {
		return type_vec(scalar, int(ty.size))
	}

	return t
}

fold_cast :: proc(pg: ^Program, e: Expr_Index, to: Scalar) -> (ival: i64, fval: f64) {
	ex := pg.exprs[e]
	from := pg.types[ex.type].scalar

	switch to {
	case .Float:
		if from == .Float {
			return 0, f64(f32(ex.fval))
		}

		return 0, f64(f32(ex.ival))

	case .Int:
		if from == .Float {
			return i64(i32(ex.fval)), 0
		}

		return i64(i32(ex.ival)), 0

	case .Uint:
		if from == .Float {
			return i64(u32(ex.fval)), 0
		}

		return i64(u32(ex.ival)), 0

	case .Bool:
		if from == .Float {
			return ex.fval != 0 ? 1 : 0, 0
		}

		return ex.ival != 0 ? 1 : 0, 0

	case .None:
	}

	return 0, 0
}

make_cast :: proc(pg: ^Program, e: Expr_Index, to: Type_Index) -> Expr_Index {
	ex := pg.exprs[e]

	if ex.type == to {
		return e
	}

	to_type := pg.types[to]

	if ex.kind == .Literal && to_type.kind == .Scalar {
		ival, fval := fold_cast(pg, e, to_type.scalar)
		return new_literal(pg, to, ival, fval, ex.file, ex.line)
	}

	args_start := i32(len(pg.expr_args))
	append(&pg.expr_args, e)

	return new_expr(pg, Expr {
		kind = .Construct,
		type = to,
		args_start = args_start,
		args_count = 1,
		file = ex.file,
		line = ex.line,
	})
}

can_convert :: proc(pg: ^Program, from: Type_Index, to: Type_Index) -> bool {
	if from == to {
		return true
	}

	ft := pg.types[from]
	tt := pg.types[to]

	if ft.kind != tt.kind {
		return false
	}

	if ft.kind != .Scalar && ft.kind != .Vector {
		return false
	}

	if ft.size != tt.size {
		return false
	}

	if ft.scalar == .Bool || tt.scalar == .Bool {
		return false
	}

	return scalar_rank(ft.scalar) < scalar_rank(tt.scalar)
}

convert_to :: proc(ch: ^Checker, e: Expr_Index, to: Type_Index, what: string) -> Expr_Index {
	pg := ch.pg

	if e == 0 {
		return 0
	}

	ex := pg.exprs[e]

	if ex.type == to {
		return e
	}

	if !can_convert(pg, ex.type, to) {
		check_error(
			ch,
			ex.file,
			ex.line,
			"Cannot convert %s from '%s' to '%s'",
			what,
			type_name(pg, ex.type),
			type_name(pg, to),
		)
		return 0
	}

	return make_cast(pg, e, to)
}

Binary_Types :: struct {
	a: Type_Index,
	b: Type_Index,
	result: Type_Index,
}

binary_types :: proc(
	pg: ^Program,
	op: Token_Kind,
	ta: Type_Index,
	tb: Type_Index,
) -> (res: Binary_Types, ok: bool) {
	a := pg.types[ta]
	b := pg.types[tb]

	#partial switch op {
	case .Plus, .Minus, .Star, .Slash:
		if !type_is_numeric(pg, ta) {
			return
		}

		if !type_is_numeric(pg, tb) {
			return
		}

		common := scalar_rank(a.scalar) > scalar_rank(b.scalar) ? a.scalar : b.scalar
		res.a = retype(pg, ta, common)
		res.b = retype(pg, tb, common)

		if a.kind == .Scalar {
			res.result = res.b
			return res, true
		}

		if b.kind == .Scalar {
			res.result = res.a
			return res, true
		}

		if a.size != b.size {
			return
		}

		if a.kind == b.kind {
			res.result = res.a
			return res, true
		}

		if op != .Star {
			return
		}

		res.result = a.kind == .Vector ? res.a : res.b
		return res, true

	case .Percent, .Amp, .Pipe, .Caret:
		if !type_is_scalar_or_vector(pg, ta) || !type_is_scalar_or_vector(pg, tb) {
			return
		}

		if a.scalar != .Int && a.scalar != .Uint {
			return
		}

		if b.scalar != .Int && b.scalar != .Uint {
			return
		}

		common := scalar_rank(a.scalar) > scalar_rank(b.scalar) ? a.scalar : b.scalar
		res.a = retype(pg, ta, common)
		res.b = retype(pg, tb, common)

		if a.kind == .Scalar {
			res.result = res.b
			return res, true
		}

		if b.kind == .Scalar {
			res.result = res.a
			return res, true
		}

		if a.size != b.size {
			return
		}

		res.result = res.a
		return res, true

	case .Shl, .Shr:
		if !type_is_scalar_or_vector(pg, ta) || !type_is_scalar_or_vector(pg, tb) {
			return
		}

		if a.scalar != .Int && a.scalar != .Uint {
			return
		}

		if b.scalar != .Int && b.scalar != .Uint {
			return
		}

		if b.kind == .Vector && a.size != b.size {
			return
		}

		return { ta, tb, ta }, true

	case .Lt, .Gt, .Le, .Ge:
		if a.kind != .Scalar || b.kind != .Scalar {
			return
		}

		if a.scalar == .Bool || b.scalar == .Bool {
			return
		}

		common := scalar_rank(a.scalar) > scalar_rank(b.scalar) ? a.scalar : b.scalar
		return { type_vec(common, 1), type_vec(common, 1), T_BOOL }, true

	case .Eq_Eq, .Not_Eq:
		if type_contains_sampler(pg, ta) || a.kind == .Void {
			return
		}

		if ta == tb {
			return { ta, tb, T_BOOL }, true
		}

		if can_convert(pg, ta, tb) {
			return { tb, tb, T_BOOL }, true
		}

		if can_convert(pg, tb, ta) {
			return { ta, ta, T_BOOL }, true
		}

		return

	case .And_And, .Or_Or, .Xor_Xor:
		if ta != T_BOOL || tb != T_BOOL {
			return
		}

		return { T_BOOL, T_BOOL, T_BOOL }, true
	}

	return
}

fold_binary :: proc(
	pg: ^Program,
	op: Token_Kind,
	a: Expr_Index,
	b: Expr_Index,
	result_type: Type_Index,
) -> (e: Expr_Index, ok: bool) {
	ea := pg.exprs[a]
	eb := pg.exprs[b]

	if ea.kind != .Literal || eb.kind != .Literal {
		return
	}

	operand := pg.types[ea.type]

	if operand.kind != .Scalar || pg.types[eb.type].kind != .Scalar {
		return
	}

	ival: i64
	fval: f64

	switch operand.scalar {
	case .Float:
		x := f32(ea.fval)
		y := f32(eb.fval)

		#partial switch op {
		case .Plus: fval = f64(x + y)
		case .Minus: fval = f64(x - y)
		case .Star: fval = f64(x * y)
		case .Slash:
			if y == 0 {
				return
			}

			fval = f64(x / y)

		case .Lt: ival = x < y ? 1 : 0
		case .Gt: ival = x > y ? 1 : 0
		case .Le: ival = x <= y ? 1 : 0
		case .Ge: ival = x >= y ? 1 : 0
		case .Eq_Eq: ival = x == y ? 1 : 0
		case .Not_Eq: ival = x != y ? 1 : 0
		case: return
		}

	case .Int:
		x := i32(ea.ival)
		y := i32(eb.ival)

		#partial switch op {
		case .Plus: ival = i64(x + y)
		case .Minus: ival = i64(x - y)
		case .Star: ival = i64(x * y)
		case .Slash:
			if y == 0 || (y == -1 && x == min(i32)) {
				return
			}

			ival = i64(x / y)

		case .Percent:
			if y == 0 || (y == -1 && x == min(i32)) {
				return
			}

			ival = i64(x % y)

		case .Amp: ival = i64(x & y)
		case .Pipe: ival = i64(x | y)
		case .Caret: ival = i64(x ~ y)
		case .Shl: ival = i64(x << u32(y & 31))
		case .Shr: ival = i64(x >> u32(y & 31))
		case .Lt: ival = x < y ? 1 : 0
		case .Gt: ival = x > y ? 1 : 0
		case .Le: ival = x <= y ? 1 : 0
		case .Ge: ival = x >= y ? 1 : 0
		case .Eq_Eq: ival = x == y ? 1 : 0
		case .Not_Eq: ival = x != y ? 1 : 0
		case: return
		}

	case .Uint:
		x := u32(ea.ival)
		y := u32(eb.ival)

		#partial switch op {
		case .Plus: ival = i64(x + y)
		case .Minus: ival = i64(x - y)
		case .Star: ival = i64(x * y)
		case .Slash:
			if y == 0 {
				return
			}

			ival = i64(x / y)

		case .Percent:
			if y == 0 {
				return
			}

			ival = i64(x % y)

		case .Amp: ival = i64(x & y)
		case .Pipe: ival = i64(x | y)
		case .Caret: ival = i64(x ~ y)
		case .Shl: ival = i64(x << (y & 31))
		case .Shr: ival = i64(x >> (y & 31))
		case .Lt: ival = x < y ? 1 : 0
		case .Gt: ival = x > y ? 1 : 0
		case .Le: ival = x <= y ? 1 : 0
		case .Ge: ival = x >= y ? 1 : 0
		case .Eq_Eq: ival = x == y ? 1 : 0
		case .Not_Eq: ival = x != y ? 1 : 0
		case: return
		}

	case .Bool:
		x := ea.ival != 0
		y := eb.ival != 0

		#partial switch op {
		case .And_And: ival = x && y ? 1 : 0
		case .Or_Or: ival = x || y ? 1 : 0
		case .Xor_Xor: ival = x != y ? 1 : 0
		case .Eq_Eq: ival = x == y ? 1 : 0
		case .Not_Eq: ival = x != y ? 1 : 0
		case: return
		}

	case .None:
		return
	}

	return new_literal(pg, result_type, ival, fval, ea.file, ea.line), true
}

check_binary :: proc(ch: ^Checker, op_tok: Token, a: Operand, b: Operand) -> Operand {
	pg := ch.pg

	if a.mode == .Invalid || b.mode == .Invalid {
		return {}
	}

	ta := pg.exprs[a.expr].type
	tb := pg.exprs[b.expr].type
	types, types_ok := binary_types(pg, op_tok.kind, ta, tb)

	if !types_ok {
		check_error(
			ch,
			op_tok.file,
			op_tok.line,
			"Operator '%s' cannot be used with '%s' and '%s'",
			op_tok.text,
			type_name(pg, ta),
			type_name(pg, tb),
		)
		return {}
	}

	ca := make_cast(pg, a.expr, types.a)
	cb := make_cast(pg, b.expr, types.b)
	folded, folded_ok := fold_binary(pg, op_tok.kind, ca, cb, types.result)

	if folded_ok {
		return { folded, .Constant }
	}

	e := new_expr(pg, Expr {
		kind = .Binary,
		op = op_tok.kind,
		type = types.result,
		a = ca,
		b = cb,
		file = op_tok.file,
		line = op_tok.line,
	})

	return { e, a.mode == .Constant && b.mode == .Constant ? .Constant : .Value }
}

expr_root :: proc(pg: ^Program, e: Expr_Index) -> Expr_Index {
	root := e

	for {
		ex := pg.exprs[root]

		if ex.kind != .Index && ex.kind != .Field && ex.kind != .Swizzle {
			return root
		}

		root = ex.a
	}
}

mark_written :: proc(pg: ^Program, e: Expr_Index) {
	root := pg.exprs[expr_root(pg, e)]

	if root.kind == .Var {
		pg.vars[root.var].written = true
	}
}

mark_dynamic_index :: proc(pg: ^Program, e: Expr_Index) {
	root := pg.exprs[expr_root(pg, e)]

	if root.kind == .Var {
		pg.vars[root.var].dynamic_index = true
	}
}

expr_is_pure :: proc(pg: ^Program, e: Expr_Index) -> bool {
	if e == 0 {
		return true
	}

	ex := pg.exprs[e]

	if ex.kind == .Assign || ex.kind == .Call {
		return false
	}

	if ex.kind == .Unary && (ex.op == .Inc || ex.op == .Dec) {
		return false
	}

	if !expr_is_pure(pg, ex.a) || !expr_is_pure(pg, ex.b) || !expr_is_pure(pg, ex.c) {
		return false
	}

	for i in 0..<ex.args_count {
		if !expr_is_pure(pg, pg.expr_args[ex.args_start + i]) {
			return false
		}
	}

	return true
}

compound_op :: proc(kind: Token_Kind) -> Token_Kind {
	#partial switch kind {
	case .Add_Assign: return .Plus
	case .Sub_Assign: return .Minus
	case .Mul_Assign: return .Star
	case .Div_Assign: return .Slash
	case .Mod_Assign: return .Percent
	case .And_Assign: return .Amp
	case .Or_Assign: return .Pipe
	case .Xor_Assign: return .Caret
	case .Shl_Assign: return .Shl
	case .Shr_Assign: return .Shr
	}

	return .EOF
}

check_assign :: proc(ch: ^Checker, op_tok: Token, lhs: Operand, rhs: Operand) -> Operand {
	pg := ch.pg

	if lhs.mode == .Invalid || rhs.mode == .Invalid {
		return {}
	}

	if !is_assignable(lhs.mode) {
		check_error(
			ch,
			op_tok.file,
			op_tok.line,
			"The left side of '%s' cannot be assigned to",
			op_tok.text,
		)
		return {}
	}

	lhs_type := pg.exprs[lhs.expr].type

	if type_contains_sampler(pg, lhs_type) {
		check_error(ch, op_tok.file, op_tok.line, "A sampler2D cannot be assigned to")
		return {}
	}

	mark_written(pg, lhs.expr)
	value := rhs.expr

	if op_tok.kind == .Assign {
		value = convert_to(ch, rhs.expr, lhs_type, "assigned value")
	} else {
		rhs_type := pg.exprs[rhs.expr].type
		types, types_ok := binary_types(pg, compound_op(op_tok.kind), lhs_type, rhs_type)

		if !types_ok || types.a != lhs_type || types.result != lhs_type {
			check_error(
				ch,
				op_tok.file,
				op_tok.line,
				"Operator '%s' cannot be used with '%s' and '%s'",
				op_tok.text,
				type_name(pg, lhs_type),
				type_name(pg, rhs_type),
			)
			return {}
		}

		value = make_cast(pg, rhs.expr, types.b)
	}

	if value == 0 {
		return {}
	}

	e := new_expr(pg, Expr {
		kind = .Assign,
		op = op_tok.kind,
		type = lhs_type,
		a = lhs.expr,
		b = value,
		file = op_tok.file,
		line = op_tok.line,
	})

	return { e, .Value }
}

check_expr :: proc(ch: ^Checker, e: Ast_Expr_Index) -> Operand {
	pg := ch.pg
	ex := ch.ast.exprs[e]
	tok := ex.tok
	result: Operand

	switch ex.kind {
	case .None:
		return {}

	case .Int_Literal:
		result = { new_literal(pg, T_INT, ex.ival, 0, tok.file, tok.line), .Constant }

	case .Uint_Literal:
		result = { new_literal(pg, T_UINT, ex.ival, 0, tok.file, tok.line), .Constant }

	case .Float_Literal:
		result = { new_literal(pg, T_FLOAT, 0, ex.fval, tok.file, tok.line), .Constant }

	case .Bool_Literal:
		result = { new_literal(pg, T_BOOL, ex.ival, 0, tok.file, tok.line), .Constant }

	case .Name:
		result = check_name(ch, tok)

	case .Call:
		result = check_call(ch, ex)

	case .Array_Construct:
		result = check_array_construct(ch, ex)

	case .Unary:
		result = check_unary(ch, ex)

	case .Postfix:
		result = check_postfix(ch, ex)

	case .Binary:
		a := check_expr(ch, ex.a)
		b := check_expr(ch, ex.b)
		result = check_binary(ch, tok, a, b)

	case .Assign:
		lhs := check_expr(ch, ex.a)
		rhs := check_expr(ch, ex.b)
		result = check_assign(ch, tok, lhs, rhs)

	case .Ternary:
		result = check_ternary(ch, ex)

	case .Comma:
		a := check_expr(ch, ex.a)
		b := check_expr(ch, ex.b)

		if a.mode == .Invalid || b.mode == .Invalid {
			return {}
		}

		comma := new_expr(pg, Expr {
			kind = .Comma,
			type = pg.exprs[b.expr].type,
			a = a.expr,
			b = b.expr,
			file = tok.file,
			line = tok.line,
		})

		result = { comma, .Value }

	case .Index:
		result = check_index(ch, ex)

	case .Field:
		result = check_field(ch, ex)

	case .Length:
		result = check_length(ch, ex)
	}

	if result.mode == .Invalid {
		return {}
	}

	if pg.exprs[result.expr].depth > MAX_EXPR_DEPTH {
		check_error(
			ch,
			pg.exprs[result.expr].file,
			pg.exprs[result.expr].line,
			"The expression is too long. Split it into several statements",
		)
		return {}
	}

	return result
}

check_ternary :: proc(ch: ^Checker, ex: Ast_Expr) -> Operand {
	pg := ch.pg
	tok := ex.tok
	cond := check_expr(ch, ex.a)
	a_op := check_expr(ch, ex.b)
	b_op := check_expr(ch, ex.c)

	if cond.mode == .Invalid || a_op.mode == .Invalid || b_op.mode == .Invalid {
		return {}
	}

	if pg.exprs[cond.expr].type != T_BOOL {
		check_error(ch, tok.file, tok.line, "The condition of '?' must be a bool")
		return {}
	}

	a := a_op.expr
	b := b_op.expr
	ta := pg.exprs[a].type
	tb := pg.exprs[b].type

	if can_convert(pg, ta, tb) {
		a = make_cast(pg, a, tb)
	} else if can_convert(pg, tb, ta) {
		b = make_cast(pg, b, ta)
	} else {
		check_error(
			ch,
			tok.file,
			tok.line,
			"The two results of '?' have different types: '%s' and '%s'",
			type_name(pg, ta),
			type_name(pg, tb),
		)
		return {}
	}

	e := new_expr(pg, Expr {
		kind = .Ternary,
		type = pg.exprs[a].type,
		a = cond.expr,
		b = a,
		c = b,
		file = tok.file,
		line = tok.line,
	})

	all_constant := cond.mode == .Constant && a_op.mode == .Constant && b_op.mode == .Constant
	return { e, all_constant ? .Constant : .Value }
}

check_unary :: proc(ch: ^Checker, ex: Ast_Expr) -> Operand {
	pg := ch.pg
	tok := ex.tok
	k := tok.kind
	operand := check_expr(ch, ex.a)

	if operand.mode == .Invalid {
		return {}
	}

	a := operand.expr
	ea := pg.exprs[a]
	ty := pg.types[ea.type]

	mode := operand.mode == .Constant ? Operand_Mode.Constant : Operand_Mode.Value

	#partial switch k {
	case .Plus, .Minus:
		if !type_is_numeric(pg, ea.type) {
			check_error(
				ch,
				tok.file,
				tok.line,
				"Operator '%s' cannot be used with '%s'",
				tok.text,
				type_name(pg, ea.type),
			)
			return {}
		}

		if k == .Plus {
			return { operand.expr, operand.mode == .Constant ? .Constant : .Value }
		}

		if ea.kind == .Literal {
			if ty.scalar == .Float {
				return { new_literal(pg, ea.type, 0, -ea.fval, tok.file, tok.line), .Constant }
			}

			if ty.scalar == .Int {
				negated := new_literal(pg, ea.type, i64(-i32(ea.ival)), 0, tok.file, tok.line)
				return { negated, .Constant }
			}
		}

	case .Not:
		if ea.type != T_BOOL {
			check_error(
				ch,
				tok.file,
				tok.line,
				"Operator '!' needs a bool but got '%s'",
				type_name(pg, ea.type),
			)
			return {}
		}

		if ea.kind == .Literal {
			inverted := new_literal(pg, T_BOOL, ea.ival != 0 ? 0 : 1, 0, tok.file, tok.line)
			return { inverted, .Constant }
		}

	case .Tilde:
		if !type_is_scalar_or_vector(pg, ea.type) || (ty.scalar != .Int && ty.scalar != .Uint) {
			check_error(
				ch,
				tok.file,
				tok.line,
				"Operator '~' needs an integer but got '%s'",
				type_name(pg, ea.type),
			)
			return {}
		}

	case .Inc, .Dec:
		if !type_is_numeric(pg, ea.type) || !is_assignable(operand.mode) {
			check_error(ch, tok.file, tok.line, "Operator '%s' needs a numeric variable", tok.text)
			return {}
		}

		mark_written(pg, a)
		mode = .Value
	}

	e := new_expr(pg, Expr {
		kind = .Unary,
		op = k,
		type = ea.type,
		a = a,
		file = tok.file,
		line = tok.line,
	})

	return { e, mode }
}

check_postfix :: proc(ch: ^Checker, ex: Ast_Expr) -> Operand {
	pg := ch.pg
	tok := ex.tok
	operand := check_expr(ch, ex.a)

	if operand.mode == .Invalid {
		return {}
	}

	if !type_is_numeric(pg, pg.exprs[operand.expr].type) || !is_assignable(operand.mode) {
		check_error(ch, tok.file, tok.line, "Operator '%s' needs a numeric variable", tok.text)
		return {}
	}

	mark_written(pg, operand.expr)

	e := new_expr(pg, Expr {
		kind = .Unary,
		op = tok.kind,
		postfix = true,
		type = pg.exprs[operand.expr].type,
		a = operand.expr,
		file = tok.file,
		line = tok.line,
	})

	return { e, .Value }
}

swizzle_index :: proc(ch: u8) -> (index: u8, set: u8, ok: bool) {
	switch ch {
	case 'x': return 0, 0, true
	case 'y': return 1, 0, true
	case 'z': return 2, 0, true
	case 'w': return 3, 0, true
	case 'r': return 0, 1, true
	case 'g': return 1, 1, true
	case 'b': return 2, 1, true
	case 'a': return 3, 1, true
	case 's': return 0, 2, true
	case 't': return 1, 2, true
	case 'p': return 2, 2, true
	case 'q': return 3, 2, true
	}

	return 0, 0, false
}

check_index :: proc(ch: ^Checker, ex: Ast_Expr) -> Operand {
	pg := ch.pg
	tok := ex.tok
	base_op := check_expr(ch, ex.a)
	idx_op := check_expr(ch, ex.b)

	if base_op.mode == .Invalid || idx_op.mode == .Invalid {
		return {}
	}

	e := base_op.expr
	idx := idx_op.expr
	idx_type := pg.exprs[idx].type

	if idx_type != T_INT && idx_type != T_UINT {
		check_error(
			ch,
			tok.file,
			tok.line,
			"An index must be an int but got '%s'",
			type_name(pg, idx_type),
		)
		return {}
	}

	base := pg.types[pg.exprs[e].type]
	result: Type_Index
	limit: int

	#partial switch base.kind {
	case .Array:
		result = base.elem
		limit = int(base.len)

	case .Vector:
		result = type_vec(base.scalar, 1)
		limit = int(base.size)

	case .Matrix:
		result = type_vec(.Float, int(base.size))
		limit = int(base.size)

	case:
		check_error(
			ch,
			tok.file,
			tok.line,
			"'%s' cannot be indexed",
			type_name(pg, pg.exprs[e].type),
		)
		return {}
	}

	idx_expr := pg.exprs[idx]

	if idx_expr.kind == .Literal && (idx_expr.ival < 0 || int(idx_expr.ival) >= limit) {
		check_error(
			ch,
			tok.file,
			tok.line,
			"Index %d is out of range, the size is %d",
			idx_expr.ival,
			limit,
		)
		return {}
	}

	root := pg.exprs[expr_root(pg, e)]

	if idx_expr.kind != .Literal &&
	   ch.stage == .Fragment &&
	   root.kind == .Var &&
	   pg.vars[root.var].kind == .Output {
		check_error(
			ch,
			tok.file,
			tok.line,
			"The fragment output can only be indexed with a constant",
		)
		return {}
	}

	if idx_expr.kind != .Literal && base.kind != .Vector {
		mark_dynamic_index(pg, e)
	}

	index := new_expr(pg, Expr {
		kind = .Index,
		type = result,
		a = e,
		b = idx,
		file = tok.file,
		line = tok.line,
	})

	mode := Operand_Mode.Value

	if base_op.mode == .Variable {
		mode = .Variable
	} else if base_op.mode == .Constant && idx_op.mode == .Constant {
		mode = .Constant
	}

	return { index, mode }
}

check_length :: proc(ch: ^Checker, ex: Ast_Expr) -> Operand {
	pg := ch.pg
	name := ex.tok
	operand := check_expr(ch, ex.a)

	if operand.mode == .Invalid {
		return {}
	}

	base_type := pg.exprs[operand.expr].type
	base := pg.types[base_type]

	if base.kind != .Array && base.kind != .Vector && base.kind != .Matrix {
		check_error(
			ch,
			name.file,
			name.line,
			"'%s' has no field called '%s'",
			type_name(pg, base_type),
			name.text,
		)
		return {}
	}

	length := new_literal(
		pg,
		T_INT,
		base.kind == .Array ? i64(base.len) : i64(base.size),
		0,
		name.file,
		name.line,
	)

	return { length, .Constant }
}

check_field :: proc(ch: ^Checker, ex: Ast_Expr) -> Operand {
	pg := ch.pg
	name := ex.tok
	operand := check_expr(ch, ex.a)

	if operand.mode == .Invalid {
		return {}
	}

	e := operand.expr
	base_type := pg.exprs[e].type
	base := pg.types[base_type]

	if base.kind == .Struct {
		field := -1

		for f, f_idx in base.fields {
			if f.name == name.text {
				field = f_idx
				break
			}
		}

		if field == -1 {
			check_error(
				ch,
				name.file,
				name.line,
				"'%s' has no field called '%s'",
				base.name,
				name.text,
			)
			return {}
		}

		field_expr := new_expr(pg, Expr {
			kind = .Field,
			type = base.fields[field].type,
			a = e,
			field = i32(field),
			file = name.file,
			line = name.line,
		})

		mode := Operand_Mode.Value

		if operand.mode == .Variable || operand.mode == .Constant {
			mode = operand.mode
		}

		return { field_expr, mode }
	}

	if base.kind != .Vector || len(name.text) > 4 {
		check_error(
			ch,
			name.file,
			name.line,
			"'%s' has no field called '%s'",
			type_name(pg, base_type),
			name.text,
		)
		return {}
	}

	sw := Expr {
		kind = .Swizzle,
		a = e,
		swizzle_count = u8(len(name.text)),
		type = type_vec(base.scalar, len(name.text)),
		file = name.file,
		line = name.line,
	}

	first_set: u8

	for i in 0..<len(name.text) {
		index, set, sw_ok := swizzle_index(name.text[i])

		if i == 0 {
			first_set = set
		}

		if !sw_ok || set != first_set || index >= base.size {
			check_error(
				ch,
				name.file,
				name.line,
				"'%s' is not a valid swizzle of '%s'",
				name.text,
				base.name,
			)
			return {}
		}

		sw.swizzle[i] = index
	}

	repeats := false

	for i in 0..<len(name.text) {
		for j in 0..<i {
			if sw.swizzle[i] == sw.swizzle[j] {
				repeats = true
			}
		}
	}

	mode := Operand_Mode.Value

	if is_assignable(operand.mode) && !repeats {
		mode = .Swizzle_Variable
	} else if operand.mode == .Constant {
		mode = .Constant
	}

	return { new_expr(pg, sw), mode }
}

check_args :: proc(
	ch: ^Checker,
	ex: Ast_Expr,
	args: ^[MAX_CALL_ARGS]Expr_Index,
	modes: ^[MAX_CALL_ARGS]Operand_Mode,
) -> (count: int, all_constant: bool, all_valid: bool) {
	all_constant = true
	all_valid = true

	for i in 0..<ex.args_count {
		arg := check_expr(ch, ch.ast.expr_args[ex.args_start + i])
		args[i] = arg.expr
		modes[i] = arg.mode

		if arg.mode != .Constant {
			all_constant = false
		}

		if arg.mode == .Invalid {
			all_valid = false
		}
	}

	return int(ex.args_count), all_constant, all_valid
}

check_sampler_args :: proc(ch: ^Checker, args: []Expr_Index) -> bool {
	pg := ch.pg

	for a in args {
		arg := pg.exprs[a]

		if arg.type == T_SAMPLER_2D && arg.kind != .Var {
			check_error(ch, arg.file, arg.line, "A sampler2D must be passed by its name")
			return false
		}
	}

	return true
}

store_args :: proc(pg: ^Program, args: []Expr_Index) -> (start: i32, count: i32) {
	start = i32(len(pg.expr_args))
	append(&pg.expr_args, ..args)
	return start, i32(len(args))
}

check_name :: proc(ch: ^Checker, tok: Token) -> Operand {
	pg := ch.pg

	if _, is_type := lookup_type(ch, tok); is_type {
		check_error(ch, tok.file, tok.line, "Expected '(' after the type '%s'", tok.text)
		return {}
	}

	s, found := lookup_symbol(ch, tok.text)
	v: Var_Index

	if found && s.index == 0 {
		return {}
	}

	if found && s.kind == .Func {
		check_error(ch, tok.file, tok.line, "'%s' is a function, so it needs '(...)'", tok.text)
		return {}
	}

	if found {
		v = Var_Index(s.index)
	} else {
		v = lookup_builtin_var(ch, tok)
	}

	if v == 0 {
		if is_unsupported_type_name(tok.text) {
			check_error(ch, tok.file, tok.line, "The type '%s' is not supported", tok.text)
			return {}
		}

		check_error(ch, tok.file, tok.line, "'%s' is not declared", tok.text)
		return {}
	}

	var := pg.vars[v]

	if var.has_const_value {
		return { new_literal(pg, var.type, var.ival, var.fval, tok.file, tok.line), .Constant }
	}

	e := new_expr(pg, Expr {
		kind = .Var,
		type = var.type,
		var = v,
		file = tok.file,
		line = tok.line,
	})

	if var.kind == .Builtin || (var.kind == .Global && var.init != 0) {
		record_ref(ch, { .Var, i32(v) }, tok.file, tok.line)
	}

	mode := Operand_Mode.Value

	if var.is_const {
		if var.kind != .Param && var.init != 0 {
			mode = .Constant
		}
	} else {
		#partial switch var.kind {
		case .Local, .Param, .Global, .Output:
			mode = .Variable

		case .Builtin:
			if var.builtin == .Position || var.builtin == .Frag_Depth {
				mode = .Variable
			}
		}
	}

	return { e, mode }
}

lookup_builtin_var :: proc(ch: ^Checker, tok: Token) -> Var_Index {
	pg := ch.pg
	builtin := known_names[tok.known].builtin_var
	type: Type_Index

	switch builtin {
	case .None:
		return 0

	case .Position, .Frag_Coord:
		type = T_VEC4

	case .Vertex_ID, .Instance_ID:
		type = T_INT

	case .Front_Facing:
		type = T_BOOL

	case .Frag_Depth:
		type = T_FLOAT
	}

	if builtin == .Frag_Coord {
		pg.uses_frag_coord_flip = true
	}

	for i in 1..<len(pg.vars) {
		if pg.vars[i].kind == .Builtin && pg.vars[i].builtin == builtin {
			return Var_Index(i)
		}
	}

	append(&pg.vars, Var {
		name = tok.text,
		type = type,
		kind = .Builtin,
		builtin = builtin,
		location = -1,
	})

	return Var_Index(len(pg.vars) - 1)
}

check_array_construct :: proc(ch: ^Checker, ex: Ast_Expr) -> Operand {
	pg := ch.pg
	tok := ex.tok
	base_type, is_type := lookup_type(ch, tok)

	if !is_type {
		if is_unsupported_type_name(tok.text) {
			check_error(ch, tok.file, tok.line, "The type '%s' is not supported", tok.text)
		} else {
			check_error(ch, tok.file, tok.line, "'%s' is not a known type", tok.text)
		}

		return {}
	}

	if base_type == T_NONE {
		return {}
	}

	type := base_type

	if !ex.unsized {
		length := check_const_int(ch, ex.a, "an array size")

		if length == 0 {
			return {}
		}

		type = type_array(pg, base_type, length)
	}

	args: [MAX_CALL_ARGS]Expr_Index
	modes: [MAX_CALL_ARGS]Operand_Mode
	count, all_constant, all_valid := check_args(ch, ex, &args, &modes)

	if !all_valid {
		return {}
	}

	if ex.unsized {
		type = type_array(pg, base_type, count)
	}

	return check_construct(ch, tok, type, args[:count], all_constant)
}

check_construct :: proc(
	ch: ^Checker,
	tok: Token,
	type: Type_Index,
	args: []Expr_Index,
	all_constant: bool,
) -> Operand {
	pg := ch.pg
	ty := pg.types[type]
	count := len(args)
	mode := all_constant ? Operand_Mode.Constant : Operand_Mode.Value

	if count == 0 {
		check_error(ch, tok.file, tok.line, "'%s(...)' needs at least one value", tok.text)
		return {}
	}

	switch ty.kind {
	case .Scalar:
		if count != 1 {
			check_error(ch, tok.file, tok.line, "'%s(...)' takes exactly one value", tok.text)
			return {}
		}

		arg_type := pg.types[pg.exprs[args[0]].type]

		if arg_type.kind == .Vector {
			args[0] = new_expr(pg, Expr {
				kind = .Swizzle,
				a = args[0],
				swizzle_count = 1,
				type = type_vec(arg_type.scalar, 1),
				file = tok.file,
				line = tok.line,
			})
		} else if arg_type.kind != .Scalar {
			check_error(
				ch,
				tok.file,
				tok.line,
				"Cannot make a '%s' from a '%s'",
				tok.text,
				type_name(pg, pg.exprs[args[0]].type),
			)
			return {}
		}

		return { make_cast(pg, args[0], type), mode }

	case .Vector:
		total := 0

		for i in 0..<count {
			arg_type_idx := pg.exprs[args[i]].type
			arg_type := pg.types[arg_type_idx]

			if arg_type.kind != .Scalar && arg_type.kind != .Vector && arg_type.kind != .Matrix {
				check_error(
					ch,
					tok.file,
					tok.line,
					"Cannot use a '%s' to make a '%s'",
					type_name(pg, arg_type_idx),
					tok.text,
				)
				return {}
			}

			if total >= int(ty.size) {
				check_error(ch, tok.file, tok.line, "Too many values for '%s'", tok.text)
				return {}
			}

			total += type_component_count(pg, arg_type_idx)

			if arg_type.kind == .Matrix && ty.scalar != .Float {
				check_error(
					ch,
					tok.file,
					tok.line,
					"Cannot use a '%s' to make a '%s'",
					type_name(pg, arg_type_idx),
					tok.text,
				)
				return {}
			}

			args[i] = make_cast(pg, args[i], retype(pg, arg_type_idx, ty.scalar))
		}

		if total < int(ty.size) && !(count == 1 && total == 1) {
			check_error(ch, tok.file, tok.line, "Too few values for '%s'", tok.text)
			return {}
		}

	case .Matrix:
		first := pg.types[pg.exprs[args[0]].type]

		if count == 1 && first.kind == .Matrix {
			break
		}

		total := 0

		for i in 0..<count {
			arg_type_idx := pg.exprs[args[i]].type
			arg_type := pg.types[arg_type_idx]

			if arg_type.kind != .Scalar && arg_type.kind != .Vector {
				check_error(
					ch,
					tok.file,
					tok.line,
					"Cannot use a '%s' to make a '%s'",
					type_name(pg, arg_type_idx),
					tok.text,
				)
				return {}
			}

			total += int(arg_type.size)
			args[i] = make_cast(pg, args[i], retype(pg, arg_type_idx, .Float))
		}

		if total != int(ty.size) * int(ty.size) && !(count == 1 && total == 1) {
			check_error(
				ch,
				tok.file,
				tok.line,
				"'%s' needs %d values but got %d",
				tok.text,
				int(ty.size) * int(ty.size),
				total,
			)
			return {}
		}

	case .Struct:
		if count != len(ty.fields) {
			check_error(
				ch,
				tok.file,
				tok.line,
				"'%s' has %d fields but got %d values",
				tok.text,
				len(ty.fields),
				count,
			)
			return {}
		}

		for i in 0..<count {
			args[i] = convert_to(ch, args[i], ty.fields[i].type, "field value")
		}

	case .Array:
		if count != int(ty.len) {
			check_error(
				ch,
				tok.file,
				tok.line,
				"The array has %d elements but got %d values",
				ty.len,
				count,
			)
			return {}
		}

		for i in 0..<count {
			args[i] = convert_to(ch, args[i], ty.elem, "array element")
		}

	case .None, .Void, .Sampler_2D:
		check_error(ch, tok.file, tok.line, "'%s' cannot be constructed", tok.text)
		return {}
	}

	for a in args {
		if a == 0 {
			return {}
		}
	}

	args_start, args_count := store_args(pg, args)

	e := new_expr(pg, Expr {
		kind = .Construct,
		type = type,
		args_start = args_start,
		args_count = args_count,
		file = tok.file,
		line = tok.line,
	})

	return { e, mode }
}

check_call :: proc(ch: ^Checker, ex: Ast_Expr) -> Operand {
	pg := ch.pg
	tok := ex.tok
	type, is_type := lookup_type(ch, tok)
	args: [MAX_CALL_ARGS]Expr_Index
	modes: [MAX_CALL_ARGS]Operand_Mode

	if is_type {
		count, all_constant, all_valid := check_args(ch, ex, &args, &modes)

		if !all_valid || type == T_NONE {
			return {}
		}

		return check_construct(ch, tok, type, args[:count], all_constant)
	}

	s, found := lookup_symbol(ch, tok.text)

	if found && s.index == 0 {
		check_args(ch, ex, &args, &modes)
		return {}
	}

	is_var := found && s.kind == .Var

	if !found && known_names[tok.known].builtin_var != .None {
		is_var = true
	}

	if is_var {
		check_error(
			ch,
			tok.file,
			tok.line,
			"'%s' is a variable here, so it cannot be called. A variable with the same " +
			"name as a function hides the function",
			tok.text,
		)
		return {}
	}

	count, all_constant, all_valid := check_args(ch, ex, &args, &modes)

	if !all_valid {
		return {}
	}

	if !check_sampler_args(ch, args[:count]) {
		return {}
	}

	found_name := false
	has_invalid_overload := false
	match := Func_Index(0)

	for pass in 0..<2 {
		for fs in ch.symbols {
			if fs.kind != .Func || fs.name != tok.text {
				continue
			}

			if fs.index == 0 {
				has_invalid_overload = true
				continue
			}

			fi := Func_Index(fs.index)
			f := pg.funcs[fi]
			found_name = true

			if len(f.params) != count {
				continue
			}

			params_ok := true

			for p, p_idx in f.params {
				param := pg.vars[p]
				arg_type := pg.exprs[args[p_idx]].type

				if arg_type == param.type {
					continue
				}

				if pass == 1 &&
				   param.param_qualifier == .In &&
				   can_convert(pg, arg_type, param.type) {
					continue
				}

				params_ok = false
				break
			}

			if params_ok {
				match = Func_Index(fi)
				break
			}
		}

		if match != 0 {
			break
		}
	}

	if match != 0 {
		f := pg.funcs[match]

		if match == ch.cur_func {
			check_error(
				ch,
				tok.file,
				tok.line,
				"'%s' calls itself, recursion is not allowed",
				tok.text,
			)
			return {}
		}

		for p, p_idx in f.params {
			param := pg.vars[p]

			if param.param_qualifier != .In {
				if !is_assignable(modes[p_idx]) {
					check_error(
						ch,
						tok.file,
						tok.line,
						"Argument %d of '%s' must be a variable that can be written to",
						p_idx + 1,
						tok.text,
					)
					return {}
				}

				mark_written(pg, args[p_idx])
				continue
			}

			args[p_idx] = make_cast(pg, args[p_idx], param.type)
		}

		args_start, args_count := store_args(pg, args[:count])
		record_ref(ch, { .Func, i32(match) }, tok.file, tok.line)

		call := new_expr(pg, Expr {
			kind = .Call,
			type = f.return_type,
			func = match,
			args_start = args_start,
			args_count = args_count,
			file = tok.file,
			line = tok.line,
		})

		return { call, .Value }
	}

	if has_invalid_overload {
		return {}
	}

	if found_name {
		given := strings.builder_make(pg.allocator)

		for i in 0..<count {
			if i > 0 {
				strings.write_string(&given, ", ")
			}

			strings.write_string(&given, type_name(pg, pg.exprs[args[i]].type))
		}

		check_error(
			ch,
			tok.file,
			tok.line,
			"No version of '%s' takes the arguments (%s)",
			tok.text,
			strings.to_string(given),
		)
		return {}
	}

	builtin := known_names[tok.known].builtin

	if builtin == .None {
		check_error(ch, tok.file, tok.line, "'%s' is not a known function", tok.text)
		return {}
	}

	result := check_builtin_call(ch, builtin, args[:count], tok)

	if result == T_NONE {
		return {}
	}

	for a in args[:count] {
		if a == 0 {
			return {}
		}
	}

	if builtin == .DFdx || builtin == .DFdy || builtin == .Fwidth {
		mark_fragment_only(ch, tok)
	}

	if builtin == .DFdy {
		pg.uses_frag_coord_flip = true
	}

	if folded, folded_ok := fold_builtin(pg, builtin, args[:count], result, tok); folded_ok {
		return { folded, .Constant }
	}

	args_start, args_count := store_args(pg, args[:count])

	builtin_call := new_expr(pg, Expr {
		kind = .Builtin_Call,
		type = result,
		builtin = builtin,
		args_start = args_start,
		args_count = args_count,
		file = tok.file,
		line = tok.line,
	})

	mode := all_constant ? Operand_Mode.Constant : Operand_Mode.Value

	#partial switch builtin {
	case .Texture, .Texture_Lod, .Texture_Grad, .Texel_Fetch, .Texture_Size, .DFdx, .DFdy,
	     .Fwidth:
		mode = .Value
	}

	return { builtin_call, mode }
}

fold_builtin :: proc(
	pg: ^Program,
	b: Builtin,
	args: []Expr_Index,
	type: Type_Index,
	tok: Token,
) -> (Expr_Index, bool) {
	if pg.types[type].kind != .Scalar {
		return 0, false
	}

	for a in args {
		if pg.exprs[a].kind != .Literal || pg.exprs[a].type != type {
			return 0, false
		}
	}

	scalar := pg.types[type].scalar

	if scalar == .Float {
		x := f32(pg.exprs[args[0]].fval)
		r: f32

		#partial switch b {
		case .Abs: r = abs(x)
		case .Sign: r = x > 0 ? 1 : (x < 0 ? -1 : 0)
		case .Min: r = min(x, f32(pg.exprs[args[1]].fval))
		case .Max: r = max(x, f32(pg.exprs[args[1]].fval))
		case .Clamp:
			r = min(max(x, f32(pg.exprs[args[1]].fval)), f32(pg.exprs[args[2]].fval))
		case: return 0, false
		}

		return new_literal(pg, type, 0, f64(r), tok.file, tok.line), true
	}

	if scalar == .Int {
		x := i32(pg.exprs[args[0]].ival)
		r: i32

		#partial switch b {
		case .Abs: r = x < 0 ? -x : x
		case .Sign: r = x > 0 ? 1 : (x < 0 ? -1 : 0)
		case .Min: r = min(x, i32(pg.exprs[args[1]].ival))
		case .Max: r = max(x, i32(pg.exprs[args[1]].ival))
		case .Clamp:
			r = min(max(x, i32(pg.exprs[args[1]].ival)), i32(pg.exprs[args[2]].ival))
		case: return 0, false
		}

		return new_literal(pg, type, i64(r), 0, tok.file, tok.line), true
	}

	if scalar == .Uint {
		x := u32(pg.exprs[args[0]].ival)
		r: u32

		#partial switch b {
		case .Min: r = min(x, u32(pg.exprs[args[1]].ival))
		case .Max: r = max(x, u32(pg.exprs[args[1]].ival))
		case .Clamp:
			r = min(max(x, u32(pg.exprs[args[1]].ival)), u32(pg.exprs[args[2]].ival))
		case: return 0, false
		}

		return new_literal(pg, type, i64(r), 0, tok.file, tok.line), true
	}

	return 0, false
}

check_const_int :: proc(ch: ^Checker, e: Ast_Expr_Index, what: string) -> int {
	pg := ch.pg
	tok := ast_expr_start(ch.ast, e)
	value := check_expr(ch, e).expr

	if value == 0 {
		return 0
	}

	ex := pg.exprs[value]

	if ex.kind != .Literal || (ex.type != T_INT && ex.type != T_UINT) {
		check_error(ch, tok.file, tok.line, "Expected %s that is a constant integer", what)
		return 0
	}

	if ex.ival <= 0 || ex.ival > i64(max(i32)) {
		check_error(ch, tok.file, tok.line, "%d is not valid as %s", ex.ival, what)
		return 0
	}

	return int(ex.ival)
}
