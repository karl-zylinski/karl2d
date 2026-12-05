#+vet explicit-allocators
#+private package
package karl2d_shader_compiler

import "base:runtime"
import "core:strconv"

MAX_CALL_ARGS :: 64

Ast_Expr_Index :: distinct i32
Ast_Stmt_Index :: distinct i32

Ast_Expr_Kind :: enum u8 {
	None,
	Int_Literal,
	Uint_Literal,
	Float_Literal,
	Bool_Literal,
	Name,
	Call,
	Array_Construct,
	Unary,
	Postfix,
	Binary,
	Assign,
	Ternary,
	Comma,
	Index,
	Field,
	Length,
}

Ast_Expr :: struct {
	kind: Ast_Expr_Kind,
	tok: Token,
	a: Ast_Expr_Index,
	b: Ast_Expr_Index,
	c: Ast_Expr_Index,
	args_start: i32,
	args_count: i32,
	unsized: bool,
	depth: u16,
	ival: i64,
	fval: f64,
}

Ast_Stmt_Kind :: enum u8 {
	None,
	Block,
	Var,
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
	Struct,
}

Ast_Stmt :: struct {
	kind: Ast_Stmt_Kind,
	tok: Token,
	next: Ast_Stmt_Index,
	first: Ast_Stmt_Index,
	body: Ast_Stmt_Index,
	else_body: Ast_Stmt_Index,
	expr: Ast_Expr_Index,
	post: Ast_Expr_Index,
	index: i32,
	new_scope: bool,
}

Ast_Qualifiers :: struct {
	is_const: bool,
	is_uniform: bool,
	is_in: bool,
	is_out: bool,
	is_inout: bool,
	interpolation: Interpolation,
	location: Ast_Expr_Index,
}

Ast_Type :: struct {
	name: Token,
	size: Ast_Expr_Index,
}

Ast_Array_Suffix :: struct {
	tok: Token,
	present: bool,
	unsized: bool,
	size: Ast_Expr_Index,
}

Ast_Var :: struct {
	q: Ast_Qualifiers,
	type: Ast_Type,
	name: Token,
	suffix: Ast_Array_Suffix,
	init: Ast_Expr_Index,
}

Ast_Struct :: struct {
	name: Token,
	fields_start: i32,
	fields_count: i32,
}

Ast_Uniform_Block :: struct {
	q: Ast_Qualifiers,
	name: Token,
	members_start: i32,
	members_count: i32,
	has_instance: bool,
	instance: Token,
}

Ast_Func :: struct {
	return_type: Ast_Type,
	name: Token,
	params_start: i32,
	params_count: i32,
	has_body: bool,
	body: Ast_Stmt_Index,
}

Ast_Item_Kind :: enum u8 {
	Struct,
	Uniform_Block,
	Var,
	Func,
}

Ast_Item :: struct {
	kind: Ast_Item_Kind,
	index: i32,
}

Ast :: struct {
	root_file: u16,
	items: [dynamic]Ast_Item,
	exprs: [dynamic]Ast_Expr,
	expr_args: [dynamic]Ast_Expr_Index,
	stmts: [dynamic]Ast_Stmt,
	vars: [dynamic]Ast_Var,
	structs: [dynamic]Ast_Struct,
	uniform_blocks: [dynamic]Ast_Uniform_Block,
	funcs: [dynamic]Ast_Func,
}

Parser :: struct {
	ast: Ast,
	files: []Source_File,
	errors: ^[dynamic]Compile_Error,
	tokens: []Token,
	tok: int,
	nesting: int,
	failed: bool,
	panicking: bool,
	panic_tok: int,
}

parse :: proc(
	tokens: []Token,
	files: []Source_File,
	allocator: runtime.Allocator,
	errors: ^[dynamic]Compile_Error,
) -> (Ast, bool) {
	token_count := len(tokens)

	parser := Parser {
		ast = {
			root_file = tokens[token_count - 1].file,
			items = make([dynamic]Ast_Item, 0, token_count / 16 + 16, allocator),
			exprs = make([dynamic]Ast_Expr, 1, token_count / 2 + 32, allocator),
			expr_args = make([dynamic]Ast_Expr_Index, 0, token_count / 4 + 16, allocator),
			stmts = make([dynamic]Ast_Stmt, 1, token_count / 5 + 32, allocator),
			vars = make([dynamic]Ast_Var, 0, token_count / 8 + 32, allocator),
			structs = make([dynamic]Ast_Struct, 0, 8, allocator),
			uniform_blocks = make([dynamic]Ast_Uniform_Block, 0, 4, allocator),
			funcs = make([dynamic]Ast_Func, 0, token_count / 24 + 16, allocator),
		},
		files = files,
		errors = errors,
		tokens = tokens,
	}

	ps := &parser

	for peek(ps) != .EOF {
		if ps.panicking {
			synchronize(ps)

			if peek(ps) == .RBrace {
				advance(ps)
			}

			continue
		}

		tok := ps.tokens[ps.tok]

		#partial switch tok.kind {
		case .Semicolon:
			advance(ps)

		case .Kw_Precision:
			for peek(ps) != .Semicolon && peek(ps) != .EOF {
				advance(ps)
			}

		case .Kw_Struct:
			index := parse_struct(ps)
			append(&ps.ast.items, Ast_Item { kind = .Struct, index = index })

		case:
			parse_global(ps)
		}
	}

	return ps.ast, !ps.failed
}

parse_error :: proc(ps: ^Parser, file: u16, line: i32, format: string, args: ..any) {
	ps.failed = true

	if ps.panicking {
		return
	}

	ps.panicking = true
	ps.panic_tok = ps.tok
	add_error(ps.errors, ps.files, file, line, format, ..args)

	if len(ps.errors) >= MAX_ERRORS {
		ps.tok = len(ps.tokens) - 1
	}
}

synchronize :: proc(ps: ^Parser) {
	depth := 0

	if ps.tok > ps.panic_tok && ps.tokens[ps.tok - 1].kind == .Semicolon {
		ps.panicking = false
		return
	}

	for peek(ps) != .EOF {
		k := peek(ps)

		if k == .RBrace {
			if depth == 0 {
				break
			}

			advance(ps)
			depth -= 1

			if depth == 0 {
				break
			}

			continue
		}

		if k == .LBrace {
			depth += 1
		}

		advance(ps)

		if k == .Semicolon && depth == 0 {
			break
		}
	}

	ps.panicking = false
}

peek :: proc(ps: ^Parser) -> Token_Kind {
	return ps.tokens[ps.tok].kind
}

peek_at :: proc(ps: ^Parser, offset: int) -> Token_Kind {
	idx := ps.tok + offset

	if idx >= len(ps.tokens) {
		return .EOF
	}

	return ps.tokens[idx].kind
}

advance :: proc(ps: ^Parser) -> Token {
	t := ps.tokens[ps.tok]

	if ps.tok < len(ps.tokens) - 1 {
		ps.tok += 1
	}

	return t
}

accept :: proc(ps: ^Parser, kind: Token_Kind) -> bool {
	if ps.tokens[ps.tok].kind != kind {
		return false
	}

	advance(ps)
	return true
}

expect :: proc(ps: ^Parser, kind: Token_Kind, what: string) -> Token {
	t := ps.tokens[ps.tok]

	if t.kind != kind {
		if t.kind == .EOF {
			last := ps.tokens[max(ps.tok - 1, 0)]
			parse_error(ps, last.file, last.line, "Expected %s but the file ended", what)
		} else {
			parse_error(ps, t.file, t.line, "Expected %s but found '%s'", what, t.text)
		}

		return t
	}

	advance(ps)
	return t
}

new_ast_expr :: proc(ps: ^Parser, e: Ast_Expr) -> Ast_Expr_Index {
	e := e
	exprs := ps.ast.exprs[:]
	depth := max(exprs[e.a].depth, exprs[e.b].depth, exprs[e.c].depth)

	for i in 0..<e.args_count {
		depth = max(depth, exprs[ps.ast.expr_args[e.args_start + i]].depth)
	}

	if depth >= MAX_EXPR_DEPTH {
		parse_error(
			ps,
			e.tok.file,
			e.tok.line,
			"The expression is too long. Split it into several statements",
		)
	} else {
		depth += 1
	}

	e.depth = depth
	append(&ps.ast.exprs, e)
	return Ast_Expr_Index(len(ps.ast.exprs) - 1)
}

new_ast_stmt :: proc(ps: ^Parser, s: Ast_Stmt) -> Ast_Stmt_Index {
	append(&ps.ast.stmts, s)
	return Ast_Stmt_Index(len(ps.ast.stmts) - 1)
}

ast_expr_start :: proc(ast: ^Ast, e: Ast_Expr_Index) -> Token {
	ex := ast.exprs[e]

	#partial switch ex.kind {
	case .Postfix, .Binary, .Assign, .Ternary, .Comma, .Index, .Field, .Length:
		return ast_expr_start(ast, ex.a)
	}

	return ex.tok
}

parse_qualifiers :: proc(ps: ^Parser) -> Ast_Qualifiers {
	q: Ast_Qualifiers

	for !ps.panicking {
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
			parse_error(
				ps,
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

			for !ps.panicking {
				name := expect(ps, .Ident, "a layout name")

				if name.text == "std140" {
					if !accept(ps, .Comma) {
						break
					}

					continue
				}

				if name.text != "location" {
					parse_error(
						ps,
						name.file,
						name.line,
						"layout(%s) is not supported, only layout(location = N) and layout(std140)",
						name.text,
					)
					return q
				}

				expect(ps, .Assign, "'='")
				q.location = parse_ternary(ps)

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

parse_type :: proc(ps: ^Parser) -> Ast_Type {
	tok := ps.tokens[ps.tok]

	if tok.kind != .Ident {
		expect(ps, .Ident, "a type")
		return {}
	}

	advance(ps)
	type := Ast_Type { name = tok }

	if peek(ps) == .LBracket && peek_at(ps, 1) != .RBracket {
		advance(ps)
		type.size = parse_ternary(ps)
		expect(ps, .RBracket, "']'")
	}

	return type
}

parse_array_suffix :: proc(ps: ^Parser) -> Ast_Array_Suffix {
	if peek(ps) != .LBracket {
		return {}
	}

	suffix := Ast_Array_Suffix { tok = advance(ps), present = true }

	if accept(ps, .RBracket) {
		suffix.unsized = true
		return suffix
	}

	suffix.size = parse_ternary(ps)
	expect(ps, .RBracket, "']'")

	if peek(ps) == .LBracket {
		parse_error(ps, suffix.tok.file, suffix.tok.line, "Arrays of arrays are not supported")
	}

	return suffix
}

parse_struct :: proc(ps: ^Parser) -> i32 {
	advance(ps)
	s := Ast_Struct { name = expect(ps, .Ident, "a struct name") }
	expect(ps, .LBrace, "'{'")
	s.fields_start = i32(len(ps.ast.vars))

	for peek(ps) != .RBrace && peek(ps) != .EOF {
		if ps.panicking {
			synchronize(ps)
			continue
		}

		parse_qualifiers(ps)
		field_type := parse_type(ps)

		for !ps.panicking {
			field := Ast_Var { type = field_type, name = expect(ps, .Ident, "a field name") }
			field.suffix = parse_array_suffix(ps)
			append(&ps.ast.vars, field)

			if !accept(ps, .Comma) {
				break
			}
		}

		expect(ps, .Semicolon, "';'")
	}

	expect(ps, .RBrace, "'}'")
	expect(ps, .Semicolon, "';'")
	s.fields_count = i32(len(ps.ast.vars)) - s.fields_start
	append(&ps.ast.structs, s)
	return i32(len(ps.ast.structs) - 1)
}

parse_uniform_block :: proc(ps: ^Parser, q: Ast_Qualifiers) {
	b := Ast_Uniform_Block { q = q, name = advance(ps) }
	advance(ps)
	b.members_start = i32(len(ps.ast.vars))

	for peek(ps) != .RBrace && peek(ps) != .EOF {
		if ps.panicking {
			synchronize(ps)
			continue
		}

		parse_qualifiers(ps)
		member_type := parse_type(ps)

		for !ps.panicking {
			member := Ast_Var { type = member_type, name = expect(ps, .Ident, "a name") }
			member.suffix = parse_array_suffix(ps)
			append(&ps.ast.vars, member)

			if !accept(ps, .Comma) {
				break
			}
		}

		expect(ps, .Semicolon, "';'")
	}

	expect(ps, .RBrace, "'}'")
	b.members_count = i32(len(ps.ast.vars)) - b.members_start

	if peek(ps) == .Ident {
		b.has_instance = true
		b.instance = advance(ps)
	}

	expect(ps, .Semicolon, "';'")
	append(&ps.ast.uniform_blocks, b)
	append(
		&ps.ast.items,
		Ast_Item { kind = .Uniform_Block, index = i32(len(ps.ast.uniform_blocks) - 1) },
	)
}

parse_global :: proc(ps: ^Parser) {
	q := parse_qualifiers(ps)

	if ps.panicking {
		return
	}

	first := ps.tokens[ps.tok]

	if q.is_uniform && first.kind == .Ident && peek_at(ps, 1) == .LBrace {
		parse_uniform_block(ps, q)
		return
	}

	type := parse_type(ps)
	name := expect(ps, .Ident, "a name")

	if ps.panicking {
		return
	}

	if peek(ps) == .LParen {
		parse_function(ps, type, name)
		return
	}

	for !ps.panicking {
		v := Ast_Var { q = q, type = type, name = name, suffix = parse_array_suffix(ps) }

		if accept(ps, .Assign) {
			v.init = parse_assign(ps)
		}

		append(&ps.ast.vars, v)
		append(&ps.ast.items, Ast_Item { kind = .Var, index = i32(len(ps.ast.vars) - 1) })

		if !accept(ps, .Comma) {
			break
		}

		name = expect(ps, .Ident, "a name")
	}

	expect(ps, .Semicolon, "';'")
}

parse_function :: proc(ps: ^Parser, return_type: Ast_Type, name: Token) {
	advance(ps)
	f := Ast_Func { return_type = return_type, name = name, params_start = i32(len(ps.ast.vars)) }

	if peek(ps) == .Ident && ps.tokens[ps.tok].text == "void" && peek_at(ps, 1) == .RParen {
		advance(ps)
	}

	for peek(ps) != .RParen && !ps.panicking {
		param := Ast_Var { q = parse_qualifiers(ps), type = parse_type(ps) }
		param.name = ps.tokens[ps.tok]

		if param.name.kind == .Ident {
			advance(ps)
		} else {
			param.name.text = ""
		}

		param.suffix = parse_array_suffix(ps)
		append(&ps.ast.vars, param)

		if !accept(ps, .Comma) {
			break
		}
	}

	expect(ps, .RParen, "')'")
	f.params_count = i32(len(ps.ast.vars)) - f.params_start

	if !accept(ps, .Semicolon) {
		if peek(ps) != .LBrace {
			expect(ps, .LBrace, "'{'")
			return
		}

		f.has_body = true
		f.body = parse_block(ps, false)
	}

	append(&ps.ast.funcs, f)
	append(&ps.ast.items, Ast_Item { kind = .Func, index = i32(len(ps.ast.funcs) - 1) })
}

parse_block :: proc(ps: ^Parser, new_scope: bool) -> Ast_Stmt_Index {
	open := expect(ps, .LBrace, "'{'")
	block := new_ast_stmt(ps, Ast_Stmt { kind = .Block, tok = open, new_scope = new_scope })
	last := Ast_Stmt_Index(0)

	for peek(ps) != .RBrace && peek(ps) != .EOF {
		if ps.panicking {
			synchronize(ps)
			continue
		}

		s := parse_statement(ps)

		if s == 0 {
			continue
		}

		if last == 0 {
			ps.ast.stmts[block].first = s
		} else {
			ps.ast.stmts[last].next = s
		}

		last = s

		for ps.ast.stmts[last].next != 0 {
			last = ps.ast.stmts[last].next
		}
	}

	if peek(ps) == .RBrace {
		ps.panicking = false
	}

	expect(ps, .RBrace, "'}'")
	return block
}

is_declaration_start :: proc(ps: ^Parser) -> bool {
	#partial switch peek(ps) {
	case .Kw_Const, .Kw_Highp, .Kw_Mediump, .Kw_Lowp:
		return true

	case .Ident:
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

parse_local_decl :: proc(ps: ^Parser) -> Ast_Stmt_Index {
	q := parse_qualifiers(ps)
	type := parse_type(ps)
	first := Ast_Stmt_Index(0)
	last := Ast_Stmt_Index(0)

	for !ps.panicking {
		v := Ast_Var { q = q, type = type, name = expect(ps, .Ident, "a name") }
		v.suffix = parse_array_suffix(ps)

		if accept(ps, .Assign) {
			v.init = parse_assign(ps)
		}

		append(&ps.ast.vars, v)

		s := new_ast_stmt(
			ps,
			Ast_Stmt { kind = .Var, tok = v.name, index = i32(len(ps.ast.vars) - 1) },
		)

		if first == 0 {
			first = s
		} else {
			ps.ast.stmts[last].next = s
		}

		last = s

		if !accept(ps, .Comma) {
			break
		}
	}

	return first
}

parse_statement :: proc(ps: ^Parser) -> Ast_Stmt_Index {
	ps.nesting += 1
	defer ps.nesting -= 1

	if ps.nesting > MAX_NESTING {
		parse_error(
			ps,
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
		cond := parse_expr(ps)
		expect(ps, .RParen, "')'")
		body := parse_statement(ps)
		else_body: Ast_Stmt_Index

		if accept(ps, .Kw_Else) {
			else_body = parse_statement(ps)
		}

		return new_ast_stmt(
			ps,
			Ast_Stmt { kind = .If, tok = tok, expr = cond, body = body, else_body = else_body },
		)

	case .Kw_For:
		advance(ps)
		expect(ps, .LParen, "'('")
		init: Ast_Stmt_Index

		if !accept(ps, .Semicolon) {
			if is_declaration_start(ps) {
				init = parse_local_decl(ps)
			} else {
				init_tok := ps.tokens[ps.tok]
				init = new_ast_stmt(
					ps,
					Ast_Stmt { kind = .Expr, tok = init_tok, expr = parse_expr(ps) },
				)
			}

			expect(ps, .Semicolon, "';'")
		}

		cond: Ast_Expr_Index

		if peek(ps) != .Semicolon {
			cond = parse_expr(ps)
		}

		expect(ps, .Semicolon, "';'")
		post: Ast_Expr_Index

		if peek(ps) != .RParen {
			post = parse_expr(ps)
		}

		expect(ps, .RParen, "')'")
		body := peek(ps) == .LBrace ? parse_block(ps, false) : parse_statement(ps)

		return new_ast_stmt(
			ps,
			Ast_Stmt {
				kind = .For,
				tok = tok,
				first = init,
				expr = cond,
				post = post,
				body = body,
			},
		)

	case .Kw_While:
		advance(ps)
		expect(ps, .LParen, "'('")
		cond := parse_expr(ps)
		expect(ps, .RParen, "')'")
		body := parse_statement(ps)
		return new_ast_stmt(ps, Ast_Stmt { kind = .While, tok = tok, expr = cond, body = body })

	case .Kw_Do:
		advance(ps)
		body := parse_statement(ps)
		expect(ps, .Kw_While, "'while'")
		expect(ps, .LParen, "'('")
		cond := parse_expr(ps)
		expect(ps, .RParen, "')'")
		expect(ps, .Semicolon, "';'")
		return new_ast_stmt(ps, Ast_Stmt { kind = .Do_While, tok = tok, expr = cond, body = body })

	case .Kw_Return:
		advance(ps)
		value: Ast_Expr_Index

		if peek(ps) != .Semicolon {
			value = parse_expr(ps)
		}

		expect(ps, .Semicolon, "';'")
		return new_ast_stmt(ps, Ast_Stmt { kind = .Return, tok = tok, expr = value })

	case .Kw_Break, .Kw_Continue:
		advance(ps)
		expect(ps, .Semicolon, "';'")
		kind := tok.kind == .Kw_Break ? Ast_Stmt_Kind.Break : Ast_Stmt_Kind.Continue
		return new_ast_stmt(ps, Ast_Stmt { kind = kind, tok = tok })

	case .Kw_Discard:
		advance(ps)
		expect(ps, .Semicolon, "';'")
		return new_ast_stmt(ps, Ast_Stmt { kind = .Discard, tok = tok })

	case .Kw_Switch:
		advance(ps)
		expect(ps, .LParen, "'('")
		selector := parse_expr(ps)
		expect(ps, .RParen, "')'")
		expect(ps, .LBrace, "'{'")
		first := Ast_Stmt_Index(0)
		last := Ast_Stmt_Index(0)
		has_default := false

		for peek(ps) != .RBrace && peek(ps) != .EOF {
			if ps.panicking {
				synchronize(ps)
				continue
			}

			label := ps.tokens[ps.tok]
			s: Ast_Stmt_Index

			if label.kind == .Kw_Case {
				advance(ps)
				value := parse_ternary(ps)
				expect(ps, .Colon, "':'")
				s = new_ast_stmt(ps, Ast_Stmt { kind = .Case, tok = label, expr = value })
			} else if label.kind == .Kw_Default {
				advance(ps)
				expect(ps, .Colon, "':'")

				if has_default {
					parse_error(ps, label.file, label.line, "The switch already has a default")
				}

				has_default = true
				s = new_ast_stmt(ps, Ast_Stmt { kind = .Default, tok = label })
			} else {
				if first == 0 {
					parse_error(
						ps,
						label.file,
						label.line,
						"A switch must start with 'case' or 'default'",
					)
				}

				s = parse_statement(ps)
			}

			if s == 0 {
				continue
			}

			if first == 0 {
				first = s
			} else {
				ps.ast.stmts[last].next = s
			}

			last = s

			for ps.ast.stmts[last].next != 0 {
				last = ps.ast.stmts[last].next
			}
		}

		close := expect(ps, .RBrace, "'}'")

		if ps.panicking {
			return 0
		}

		last_kind := ps.ast.stmts[last].kind

		if last != 0 && (last_kind == .Case || last_kind == .Default) {
			parse_error(
				ps,
				close.file,
				close.line,
				"The last case of the switch has no statements. Add a 'break;'",
			)
			return 0
		}

		return new_ast_stmt(
			ps,
			Ast_Stmt { kind = .Switch, tok = tok, expr = selector, first = first },
		)

	case .Kw_Case, .Kw_Default:
		parse_error(ps, tok.file, tok.line, "'%s' can only be used inside a switch", tok.text)
		return 0

	case .Kw_Struct:
		return new_ast_stmt(ps, Ast_Stmt { kind = .Struct, tok = tok, index = parse_struct(ps) })
	}

	if is_declaration_start(ps) {
		s := parse_local_decl(ps)
		expect(ps, .Semicolon, "';'")
		return s
	}

	e := parse_expr(ps)
	expect(ps, .Semicolon, "';'")
	return new_ast_stmt(ps, Ast_Stmt { kind = .Expr, tok = tok, expr = e })
}

parse_expr :: proc(ps: ^Parser) -> Ast_Expr_Index {
	e := parse_assign(ps)

	for peek(ps) == .Comma {
		tok := advance(ps)
		r := parse_assign(ps)
		e = new_ast_expr(ps, Ast_Expr { kind = .Comma, tok = tok, a = e, b = r })
	}

	return e
}

parse_assign :: proc(ps: ^Parser) -> Ast_Expr_Index {
	lhs := parse_ternary(ps)
	k := peek(ps)

	if k >= .Assign && k <= .Shr_Assign {
		tok := advance(ps)
		rhs := parse_assign(ps)
		return new_ast_expr(ps, Ast_Expr { kind = .Assign, tok = tok, a = lhs, b = rhs })
	}

	return lhs
}

parse_ternary :: proc(ps: ^Parser) -> Ast_Expr_Index {
	cond := parse_binary(ps, 1)

	if peek(ps) != .Question {
		return cond
	}

	tok := advance(ps)
	a := parse_assign(ps)
	expect(ps, .Colon, "':'")
	b := parse_assign(ps)
	return new_ast_expr(ps, Ast_Expr { kind = .Ternary, tok = tok, a = cond, b = a, c = b })
}

binary_precedence :: proc(kind: Token_Kind) -> int {
	#partial switch kind {
	case .Or_Or: return 1
	case .Xor_Xor: return 2
	case .And_And: return 3
	case .Pipe: return 4
	case .Caret: return 5
	case .Amp: return 6
	case .Eq_Eq, .Not_Eq: return 7
	case .Lt, .Gt, .Le, .Ge: return 8
	case .Shl, .Shr: return 9
	case .Plus, .Minus: return 10
	case .Star, .Slash, .Percent: return 11
	}

	return 0
}

parse_binary :: proc(ps: ^Parser, min_precedence: int) -> Ast_Expr_Index {
	lhs := parse_unary(ps)

	for {
		prec := binary_precedence(peek(ps))

		if prec < min_precedence || prec == 0 {
			break
		}

		tok := advance(ps)
		rhs := parse_binary(ps, prec + 1)
		lhs = new_ast_expr(ps, Ast_Expr { kind = .Binary, tok = tok, a = lhs, b = rhs })
	}

	return lhs
}

parse_unary :: proc(ps: ^Parser) -> Ast_Expr_Index {
	ps.nesting += 1
	defer ps.nesting -= 1

	if ps.nesting > MAX_NESTING {
		parse_error(
			ps,
			ps.tokens[ps.tok].file,
			ps.tokens[ps.tok].line,
			"The code is nested too deeply, the limit is %d levels",
			MAX_NESTING,
		)
		ps.tok = len(ps.tokens) - 1
		return 0
	}

	k := peek(ps)

	if k != .Minus && k != .Plus && k != .Not && k != .Tilde && k != .Inc && k != .Dec {
		return parse_postfix(ps)
	}

	tok := advance(ps)
	a := parse_unary(ps)
	return new_ast_expr(ps, Ast_Expr { kind = .Unary, tok = tok, a = a })
}

parse_postfix :: proc(ps: ^Parser) -> Ast_Expr_Index {
	e := parse_primary(ps)

	for !ps.panicking {
		k := peek(ps)

		if k == .LBracket {
			tok := advance(ps)
			idx := parse_expr(ps)
			expect(ps, .RBracket, "']'")
			e = new_ast_expr(ps, Ast_Expr { kind = .Index, tok = tok, a = e, b = idx })
			continue
		}

		if k == .Dot {
			advance(ps)
			name := expect(ps, .Ident, "a field name")

			if name.text == "length" && peek(ps) == .LParen {
				advance(ps)
				expect(ps, .RParen, "')'")
				e = new_ast_expr(ps, Ast_Expr { kind = .Length, tok = name, a = e })
				continue
			}

			e = new_ast_expr(ps, Ast_Expr { kind = .Field, tok = name, a = e })
			continue
		}

		if k == .Inc || k == .Dec {
			tok := advance(ps)
			e = new_ast_expr(ps, Ast_Expr { kind = .Postfix, tok = tok, a = e })
			continue
		}

		break
	}

	return e
}

parse_args :: proc(ps: ^Parser, e: ^Ast_Expr) {
	args: [MAX_CALL_ARGS]Ast_Expr_Index
	count := 0

	if accept(ps, .RParen) {
		return
	}

	if peek(ps) == .Ident && ps.tokens[ps.tok].text == "void" && peek_at(ps, 1) == .RParen {
		advance(ps)
		advance(ps)
		return
	}

	for !ps.panicking {
		if count >= MAX_CALL_ARGS {
			t := ps.tokens[ps.tok]
			parse_error(ps, t.file, t.line, "Too many arguments")
			return
		}

		args[count] = parse_assign(ps)
		count += 1

		if accept(ps, .Comma) {
			continue
		}

		expect(ps, .RParen, "')'")
		break
	}

	e.args_start = i32(len(ps.ast.expr_args))
	e.args_count = i32(count)
	append(&ps.ast.expr_args, ..args[:count])
}

is_array_construct_start :: proc(ps: ^Parser) -> bool {
	if peek(ps) != .LBracket {
		return false
	}

	depth := 0
	i := 0

	for {
		#partial switch peek_at(ps, i) {
		case .LBracket:
			depth += 1

		case .RBracket:
			depth -= 1

			if depth == 0 {
				return peek_at(ps, i + 1) == .LParen
			}

		case .EOF:
			return false
		}

		i += 1
	}
}

parse_primary :: proc(ps: ^Parser) -> Ast_Expr_Index {
	tok := ps.tokens[ps.tok]

	if tok.kind != .Semicolon && tok.kind != .RBrace {
		advance(ps)
	}

	#partial switch tok.kind {
	case .Int_Lit, .Uint_Lit:
		value: u64
		value_ok: bool

		if len(tok.text) > 2 && (tok.text[1] == 'x' || tok.text[1] == 'X') {
			value, value_ok = strconv.parse_u64_of_base(tok.text[2:], 16)
		} else if len(tok.text) > 1 && tok.text[0] == '0' {
			value, value_ok = strconv.parse_u64_of_base(tok.text[1:], 8)
		} else {
			value, value_ok = strconv.parse_u64_of_base(tok.text, 10)
		}

		if !value_ok || value > 0xffffffff {
			parse_error(ps, tok.file, tok.line, "'%s' is not a valid integer", tok.text)
			return 0
		}

		if tok.kind == .Uint_Lit {
			return new_ast_expr(
				ps,
				Ast_Expr { kind = .Uint_Literal, tok = tok, ival = i64(u32(value)) },
			)
		}

		return new_ast_expr(
			ps,
			Ast_Expr { kind = .Int_Literal, tok = tok, ival = i64(i32(u32(value))) },
		)

	case .Float_Lit:
		value, value_ok := strconv.parse_f64(tok.text)

		if !value_ok {
			parse_error(ps, tok.file, tok.line, "'%s' is not a valid number", tok.text)
			return 0
		}

		return new_ast_expr(
			ps,
			Ast_Expr { kind = .Float_Literal, tok = tok, fval = f64(f32(value)) },
		)

	case .Kw_True:
		return new_ast_expr(ps, Ast_Expr { kind = .Bool_Literal, tok = tok, ival = 1 })

	case .Kw_False:
		return new_ast_expr(ps, Ast_Expr { kind = .Bool_Literal, tok = tok, ival = 0 })

	case .LParen:
		e := parse_expr(ps)
		expect(ps, .RParen, "')'")
		return e

	case .Ident:
		if is_array_construct_start(ps) {
			e := Ast_Expr { kind = .Array_Construct, tok = tok }
			advance(ps)

			if accept(ps, .RBracket) {
				e.unsized = true
			} else {
				e.a = parse_ternary(ps)
				expect(ps, .RBracket, "']'")
			}

			expect(ps, .LParen, "'('")
			parse_args(ps, &e)
			return new_ast_expr(ps, e)
		}

		if accept(ps, .LParen) {
			e := Ast_Expr { kind = .Call, tok = tok }
			parse_args(ps, &e)
			return new_ast_expr(ps, e)
		}

		return new_ast_expr(ps, Ast_Expr { kind = .Name, tok = tok })
	}

	if tok.kind == .EOF {
		last := ps.tokens[max(ps.tok - 1, 0)]
		parse_error(ps, last.file, last.line, "Expected an expression but the file ended")
		return 0
	}

	parse_error(ps, tok.file, tok.line, "Expected an expression but found '%s'", tok.text)
	return 0
}
