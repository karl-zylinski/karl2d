#+vet explicit-allocators
#+private package
package karl2d_shader_compiler

import "base:runtime"
import "core:slice"
import "core:strconv"
import "core:strings"

MAX_NAME_LENGTH :: 1000

Token_Kind :: enum u8 {
	EOF,
	Ident,
	Int_Lit,
	Uint_Lit,
	Float_Lit,
	LParen,
	RParen,
	LBrace,
	RBrace,
	LBracket,
	RBracket,
	Dot,
	Comma,
	Semicolon,
	Colon,
	Question,
	Plus,
	Minus,
	Star,
	Slash,
	Percent,
	Inc,
	Dec,
	Lt,
	Gt,
	Le,
	Ge,
	Eq_Eq,
	Not_Eq,
	And_And,
	Or_Or,
	Xor_Xor,
	Not,
	Amp,
	Pipe,
	Caret,
	Tilde,
	Shl,
	Shr,
	Assign,
	Add_Assign,
	Sub_Assign,
	Mul_Assign,
	Div_Assign,
	Mod_Assign,
	And_Assign,
	Or_Assign,
	Xor_Assign,
	Shl_Assign,
	Shr_Assign,
	KW_Const,
	KW_Uniform,
	KW_In,
	KW_Out,
	KW_Inout,
	KW_Struct,
	KW_If,
	KW_Else,
	KW_For,
	KW_While,
	KW_Do,
	KW_Return,
	KW_Break,
	KW_Continue,
	KW_Discard,
	KW_True,
	KW_False,
	KW_Layout,
	KW_Flat,
	KW_Smooth,
	KW_Noperspective,
	KW_Precision,
	KW_Highp,
	KW_Mediump,
	KW_Lowp,
	KW_Switch,
	KW_Case,
	KW_Default,
}

Token :: struct {
	kind: Token_Kind,
	known: u8,
	using pos: Pos,
	text: string,
}

Macro :: struct {
	name: string,
	params: []string,
	is_function: bool,
	ready: bool,
	body: []Token,
}

Lexer :: struct {
	temp_allocator: runtime.Allocator,
	errors: ^[dynamic]Compile_Error,
	load_include: Load_Include_Proc,
	stage: Shader_Stage,
	files: ^[dynamic]Source_File,
	included: [dynamic]int,
	macros: [dynamic]Macro,
	tokens: [dynamic]Token,
	failed: bool,
}

lex :: proc(
	files: ^[dynamic]Source_File,
	source: []u8,
	filename: string,
	stage: Shader_Stage,
	load_include: Load_Include_Proc,
	temp_allocator: runtime.Allocator,
	errors: ^[dynamic]Compile_Error,
) -> ([]Token, bool) {
	l := Lexer {
		temp_allocator = temp_allocator,
		errors = errors,
		load_include = load_include,
		stage = stage,
		files = files,
		included = make([dynamic]int, temp_allocator),
		macros = make([dynamic]Macro, temp_allocator),
		tokens = make([dynamic]Token, 0, len(source) / 2 + 16, temp_allocator),
	}

	append(files, Source_File { name = filename, source = source })
	file_idx := len(files) - 1
	append(&l.included, file_idx)
	last_line := lex_file(&l, file_idx)

	if l.failed {
		return nil, false
	}

	append(&l.tokens, Token { kind = .EOF, file = u16(file_idx), line = last_line })
	return l.tokens[:], true
}

lex_error :: proc(l: ^Lexer, pos: Pos, format: string, args: ..any) {
	if l.failed {
		return
	}

	l.failed = true
	add_error(l.errors, l.files[:], pos, format, ..args)
}

find_macro :: proc(l: ^Lexer, name: string) -> int {
	for m, m_idx in l.macros {
		if m.ready && m.name == name {
			return m_idx
		}
	}

	return -1
}

substitute_macro :: proc(
	l: ^Lexer,
	macro: Macro,
	args: []Token,
	at: Token,
	active: ^[dynamic]string,
	condition_start: int,
	nesting: int,
) -> ([]Token, []bool) {
	arg_starts := make([dynamic]int, l.temp_allocator)
	arg_ends := make([dynamic]int, l.temp_allocator)
	depth := 0
	start := 0

	for t, t_idx in args {
		if t.kind == .LParen {
			depth += 1
		} else if t.kind == .RParen {
			depth -= 1
		} else if t.kind == .Comma && depth == 0 {
			append(&arg_starts, start)
			append(&arg_ends, t_idx)
			start = t_idx + 1
		}
	}

	if len(args) > 0 || len(macro.params) > 0 {
		append(&arg_starts, start)
		append(&arg_ends, len(args))
	}

	if len(arg_starts) != len(macro.params) {
		lex_error(
			l,
			at.pos,
			"The macro '%s' takes %d arguments but got %d",
			macro.name,
			len(macro.params),
			len(arg_starts),
		)
		return nil, nil
	}

	expanded_args := make([][]Token, len(arg_starts), l.temp_allocator)

	for &expanded, arg_idx in expanded_args {
		mark := len(l.tokens)
		expand_tokens(
			l,
			args[arg_starts[arg_idx]:arg_ends[arg_idx]],
			nil,
			at,
			active,
			condition_start == -1 ? -1 : mark,
			nesting + 1,
		)
		expanded = slice.clone(l.tokens[mark:], l.temp_allocator)
		resize(&l.tokens, mark)

		if l.failed {
			return nil, nil
		}
	}

	result := make([dynamic]Token, 0, len(macro.body) + len(args), l.temp_allocator)
	verbatim := make([dynamic]bool, 0, len(macro.body) + len(args), l.temp_allocator)

	for t in macro.body {
		param := -1

		if t.kind == .Ident {
			for p, p_idx in macro.params {
				if p == t.text {
					param = p_idx
					break
				}
			}
		}

		if param == -1 {
			append(&result, t)
			append(&verbatim, false)
		} else {
			append(&result, ..expanded_args[param])

			for _ in expanded_args[param] {
				append(&verbatim, true)
			}
		}
	}

	return result[:], verbatim[:]
}

expand_tokens :: proc(
	l: ^Lexer,
	tokens: []Token,
	verbatim: []bool,
	at: Token,
	active: ^[dynamic]string,
	condition_start: int,
	depth: int,
) {
	if depth > MAX_NESTING {
		lex_error(l, at.pos, "Macros are nested too deeply")
		return
	}

	i := 0

	for i < len(tokens) && !l.failed {
		t := tokens[i]
		m := t.kind == .Ident ? find_macro(l, t.text) : -1

		if m != -1 && slice.contains(active[:], t.text) {
			m = -1
		}

		if m != -1 && verbatim != nil && verbatim[i] && !l.macros[m].is_function {
			m = -1
		}

		if m != -1 && condition_start != -1 {
			count := len(l.tokens)

			if count > condition_start && l.tokens[count - 1].text == "defined" {
				m = -1
			} else if count > condition_start + 1 &&
			          l.tokens[count - 1].kind == .LParen &&
			          l.tokens[count - 2].text == "defined" {
				m = -1
			}
		}

		if m != -1 && !l.macros[m].is_function {
			append(active, t.text)
			expand_tokens(l, l.macros[m].body, nil, at, active, condition_start, depth + 1)
			pop(active)
			i += 1
			continue
		}

		if m != -1 && i + 1 < len(tokens) && tokens[i + 1].kind == .LParen {
			end := i + 2
			open := 1

			for end < len(tokens) && open > 0 {
				if tokens[end].kind == .LParen {
					open += 1
				} else if tokens[end].kind == .RParen {
					open -= 1
				}

				end += 1
			}

			if open == 0 {
				macro := l.macros[m]
				body, body_verbatim := substitute_macro(
					l,
					macro,
					tokens[i + 2:end - 1],
					at,
					active,
					condition_start,
					depth,
				)

				if l.failed {
					return
				}

				append(active, macro.name)
				expand_tokens(l, body, body_verbatim, at, active, condition_start, depth + 1)
				pop(active)
				i = end
				continue
			}
		}

		t.file = at.file
		t.line = at.line
		append(&l.tokens, t)
		i += 1
	}
}

Known_Name :: struct {
	name: string,
	kind: Token_Kind,
	type: Type_Index,
	builtin: Builtin,
	builtin_var: Builtin_Var,
}

Name_Table :: [256]string

known_name_table: Name_Table
known_names: [256]Known_Name

// The 32-bit FNV-1a offset basis, the starting value of the hash.
NAME_HASH_START :: u32(2166136261)

name_hash_step :: proc "contextless" (hash: u32, ch: u8) -> u32 {
	return (hash ~ u32(ch)) * 16777619
}

name_hash :: proc "contextless" (name: string) -> u32 {
	hash := NAME_HASH_START

	for i in 0..<len(name) {
		hash = name_hash_step(hash, name[i])
	}

	return hash
}

name_table_slot :: proc "contextless" (table: ^Name_Table, name: string, hash: u32) -> u8 {
	slot := hash % 255 + 1

	for table[slot] != "" && table[slot] != name {
		slot = slot % 255 + 1
	}

	return u8(slot)
}

name_table_add :: proc "contextless" (table: ^Name_Table, name: string) {
	table[name_table_slot(table, name, name_hash(name))] = name
}

name_table_has :: proc "contextless" (table: ^Name_Table, name: string) -> bool {
	return table[name_table_slot(table, name, name_hash(name))] != ""
}

@(init)
init_known_names :: proc "contextless" () {
	add :: proc "contextless" (entry: Known_Name) {
		slot := name_table_slot(&known_name_table, entry.name, name_hash(entry.name))
		known_name_table[slot] = entry.name
		known_names[slot] = entry
	}

	add({ name = "const", kind = .KW_Const })
	add({ name = "uniform", kind = .KW_Uniform })
	add({ name = "in", kind = .KW_In })
	add({ name = "out", kind = .KW_Out })
	add({ name = "inout", kind = .KW_Inout })
	add({ name = "struct", kind = .KW_Struct })
	add({ name = "if", kind = .KW_If })
	add({ name = "else", kind = .KW_Else })
	add({ name = "for", kind = .KW_For })
	add({ name = "while", kind = .KW_While })
	add({ name = "do", kind = .KW_Do })
	add({ name = "return", kind = .KW_Return })
	add({ name = "break", kind = .KW_Break })
	add({ name = "continue", kind = .KW_Continue })
	add({ name = "discard", kind = .KW_Discard })
	add({ name = "true", kind = .KW_True })
	add({ name = "false", kind = .KW_False })
	add({ name = "layout", kind = .KW_Layout })
	add({ name = "flat", kind = .KW_Flat })
	add({ name = "smooth", kind = .KW_Smooth })
	add({ name = "noperspective", kind = .KW_Noperspective })
	add({ name = "precision", kind = .KW_Precision })
	add({ name = "highp", kind = .KW_Highp })
	add({ name = "mediump", kind = .KW_Mediump })
	add({ name = "lowp", kind = .KW_Lowp })
	add({ name = "switch", kind = .KW_Switch })
	add({ name = "case", kind = .KW_Case })
	add({ name = "default", kind = .KW_Default })
	add({ name = "void", kind = .Ident, type = T_VOID })
	add({ name = "bool", kind = .Ident, type = T_BOOL })
	add({ name = "int", kind = .Ident, type = T_INT })
	add({ name = "uint", kind = .Ident, type = T_UINT })
	add({ name = "float", kind = .Ident, type = T_FLOAT })
	add({ name = "bvec2", kind = .Ident, type = T_BVEC2 })
	add({ name = "bvec3", kind = .Ident, type = T_BVEC3 })
	add({ name = "bvec4", kind = .Ident, type = T_BVEC4 })
	add({ name = "ivec2", kind = .Ident, type = T_IVEC2 })
	add({ name = "ivec3", kind = .Ident, type = T_IVEC3 })
	add({ name = "ivec4", kind = .Ident, type = T_IVEC4 })
	add({ name = "uvec2", kind = .Ident, type = T_UVEC2 })
	add({ name = "uvec3", kind = .Ident, type = T_UVEC3 })
	add({ name = "uvec4", kind = .Ident, type = T_UVEC4 })
	add({ name = "vec2", kind = .Ident, type = T_VEC2 })
	add({ name = "vec3", kind = .Ident, type = T_VEC3 })
	add({ name = "vec4", kind = .Ident, type = T_VEC4 })
	add({ name = "mat2", kind = .Ident, type = T_MAT2 })
	add({ name = "mat3", kind = .Ident, type = T_MAT3 })
	add({ name = "mat4", kind = .Ident, type = T_MAT4 })
	add({ name = "sampler2D", kind = .Ident, type = T_SAMPLER_2D })
	add({ name = "gl_Position", kind = .Ident, builtin_var = .Position })
	add({ name = "gl_FragCoord", kind = .Ident, builtin_var = .Frag_Coord })
	add({ name = "gl_VertexID", kind = .Ident, builtin_var = .Vertex_ID })
	add({ name = "gl_InstanceID", kind = .Ident, builtin_var = .Instance_ID })
	add({ name = "gl_FrontFacing", kind = .Ident, builtin_var = .Front_Facing })
	add({ name = "gl_FragDepth", kind = .Ident, builtin_var = .Frag_Depth })

	for name, builtin in builtin_names {
		if builtin != .None {
			add({ name = name, kind = .Ident, builtin = builtin })
		}
	}
}


parse_int_text :: proc(text: string) -> (u64, bool) {
	if len(text) > 2 && (text[1] == 'x' || text[1] == 'X') {
		return strconv.parse_u64_of_base(text[2:], 16)
	}

	if len(text) > 1 && text[0] == '0' {
		return strconv.parse_u64_of_base(text[1:], 8)
	}

	return strconv.parse_u64_of_base(text, 10)
}

is_ident_start :: proc(ch: u8) -> bool {
	return (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') || ch == '_'
}

is_digit :: proc(ch: u8) -> bool {
	return ch >= '0' && ch <= '9'
}

is_hex_digit :: proc(ch: u8) -> bool {
	return is_digit(ch) || (ch >= 'a' && ch <= 'f') || (ch >= 'A' && ch <= 'F')
}

lex_file :: proc(l: ^Lexer, file_idx: int) -> (last_line: i32) {
	src := l.files[file_idx].source
	file := u16(file_idx)
	line := i32(1)
	i := 0
	n := len(src)
	line_has_token := false
	active := make([dynamic]string, l.temp_allocator)
	call_start := -1
	call_depth := 0
	define_macro := -1
	define_start := 0
	open_conditions := 0
	skip_depth := 0
	skip_can_resume := false
	condition_start := -1
	condition_line := i32(0)

	for i <= n {
		if l.failed {
			return
		}

		ch := i < n ? src[i] : '\n'

		if ch == '\n' {
			line += 1
			i += 1
			line_has_token = false

			if define_macro != -1 {
				l.macros[define_macro].body = slice.clone(l.tokens[define_start:], l.temp_allocator)
				l.macros[define_macro].ready = true
				resize(&l.tokens, define_start)
				define_macro = -1
			}

			if condition_start != -1 {
				if call_start >= condition_start {
					lex_error(
						l,
						{ file, condition_line },
						"The macro call '%s' in #if or #elif is missing a ')'",
						l.tokens[call_start].text,
					)
					return
				}

				condition_true := eval_condition(
					l,
					l.tokens[condition_start:],
					{ file, condition_line },
				)
				resize(&l.tokens, condition_start)
				condition_start = -1

				if condition_true {
					open_conditions += 1
				} else {
					skip_depth = 1
					skip_can_resume = true
				}
			}

			continue
		}

		if ch == ' ' || ch == '\t' || ch == '\r' {
			i += 1
			continue
		}

		if ch == '\\' && i + 1 < n && src[i + 1] == '\n' {
			i += 2
			line += 1
			continue
		}

		if ch == '\\' && i + 2 < n && src[i + 1] == '\r' && src[i + 2] == '\n' {
			i += 3
			line += 1
			continue
		}

		if skip_depth > 0 && (ch != '#' || line_has_token) {
			for i < n && src[i] != '\n' {
				i += 1
			}

			continue
		}

		if ch == '/' && i + 1 < n && src[i + 1] == '/' {
			for i < n && src[i] != '\n' {
				i += 1
			}

			continue
		}

		if ch == '/' && i + 1 < n && src[i + 1] == '*' {
			i += 2

			for i < n {
				if src[i] == '*' && i + 1 < n && src[i + 1] == '/' {
					i += 2
					break
				}

				if src[i] == '\n' {
					line += 1
				}

				i += 1
			}

			continue
		}

		if ch == '#' && !line_has_token {
			i += 1

			for i < n && (src[i] == ' ' || src[i] == '\t') {
				i += 1
			}

			start := i

			for i < n && is_ident_start(src[i]) {
				i += 1
			}

			directive := string(src[start:i])

			if skip_depth > 0 {
				switch directive {
				case "ifdef", "ifndef", "if":
					skip_depth += 1

				case "elif":
					if skip_depth == 1 && skip_can_resume {
						skip_depth = 0
						condition_start = len(l.tokens)
						condition_line = line
						line_has_token = true
						continue
					}

				case "else":
					if skip_depth == 1 && skip_can_resume {
						skip_depth = 0
						open_conditions += 1
					}

				case "endif":
					skip_depth -= 1
				}

				for i < n && src[i] != '\n' {
					i += 1
				}

				continue
			}

			switch directive {
			case "define", "undef", "ifdef", "ifndef":
				for i < n && (src[i] == ' ' || src[i] == '\t') {
					i += 1
				}

				name_start := i

				for i < n && (is_ident_start(src[i]) || is_digit(src[i])) {
					i += 1
				}

				name := string(src[name_start:i])

				if name == "" {
					lex_error(l, { file, line }, "Expected a name after #%s", directive)
					return
				}

				existing := find_macro(l, name)

				if directive == "ifdef" || directive == "ifndef" {
					if (existing != -1) == (directive == "ifdef") {
						open_conditions += 1
					} else {
						skip_depth = 1
						skip_can_resume = true
					}

					break
				}

				if existing != -1 {
					ordered_remove(&l.macros, existing)
				}

				if directive == "undef" {
					break
				}

				macro := Macro { name = name }

				if i < n && src[i] == '(' {
					macro.is_function = true
					params := make([dynamic]string, l.temp_allocator)
					i += 1

					for i < n && src[i] != ')' && src[i] != '\n' {
						if src[i] == ' ' || src[i] == '\t' || src[i] == ',' {
							i += 1
							continue
						}

						param_start := i

						for i < n && (is_ident_start(src[i]) || is_digit(src[i])) {
							i += 1
						}

						if i == param_start {
							lex_error(
								l,
								{ file, line },
								"The parameters of the macro '%s' are not valid",
								name,
							)
							return
						}

						append(&params, string(src[param_start:i]))
					}

					if i >= n || src[i] != ')' {
						lex_error(
							l,
							{ file, line },
							"The parameters of the macro '%s' are missing a ')'",
							name,
						)
						return
					}

					i += 1
					macro.params = params[:]
				}

				append(&l.macros, macro)
				define_macro = len(l.macros) - 1
				define_start = len(l.tokens)
				line_has_token = true
				continue

			case "if":
				condition_start = len(l.tokens)
				condition_line = line
				line_has_token = true
				continue

			case "elif":
				if open_conditions == 0 {
					lex_error(l, { file, line }, "#elif without #if")
					return
				}

				open_conditions -= 1
				skip_depth = 1
				skip_can_resume = false

			case "error":
				message_start := i

				for i < n && src[i] != '\n' && src[i] != '\r' {
					i += 1
				}

				lex_error(l, { file, line }, "#error%s", string(src[message_start:i]))
				return

			case "else":
				if open_conditions == 0 {
					lex_error(l, { file, line }, "#else without #if")
					return
				}

				open_conditions -= 1
				skip_depth = 1
				skip_can_resume = false

			case "endif":
				if open_conditions == 0 {
					lex_error(l, { file, line }, "#endif without #if")
					return
				}

				open_conditions -= 1

			case "include":
				for i < n && (src[i] == ' ' || src[i] == '\t') {
					i += 1
				}

				if i >= n || src[i] != '"' {
					lex_error(l, { file, line }, "Expected a quoted path after #include")
					return
				}

				i += 1
				path_start := i

				for i < n && src[i] != '"' && src[i] != '\n' {
					i += 1
				}

				if i >= n || src[i] != '"' {
					lex_error(l, { file, line }, "Unterminated #include path")
					return
				}

				lex_include(l, file_idx, line, string(src[path_start:i]))
				i += 1

			case "extension", "pragma":

			case "version":
				lex_error(
					l,
					{ file, line },
					"Remove the #version line. The compiler adds its own for each backend",
				)
				return

			case "line":
				lex_error(
					l,
					{ file, line },
					"#%s is not supported. The directives are #include, #define, #undef, #if, " +
					"#ifdef, #ifndef, #elif, #else, #endif and #error",
					directive,
				)
				return

			case:
				lex_error(l, { file, line }, "Unknown directive #%s", directive)
				return
			}

			for i < n && src[i] != '\n' {
				i += 1
			}

			continue
		}

		line_has_token = true

		if is_ident_start(ch) {
			start := i
			hash := NAME_HASH_START

			for i < n && (is_ident_start(src[i]) || is_digit(src[i])) {
				hash = name_hash_step(hash, src[i])
				i += 1
			}

			text := string(src[start:i])

			if len(text) > MAX_NAME_LENGTH {
				lex_error(
					l,
					{ file, line },
					"The name '%s...' is too long, a name can be at most %d characters",
					text[:32],
					MAX_NAME_LENGTH,
				)
				return
			}

			known := name_table_slot(&known_name_table, text, hash)

			if known_name_table[known] == "" {
				known = 0
			}

			token := Token {
				kind = known == 0 ? .Ident : known_names[known].kind,
				known = known,
				pos = { file, line },
				text = text,
			}
			macro := -1
			collecting := call_start != -1 &&
			              (condition_start == -1 || call_start >= condition_start)

			if len(l.macros) > 0 && token.kind == .Ident && define_macro == -1 && !collecting {
				macro = find_macro(l, text)
			}

			if macro != -1 && condition_start != -1 {
				count := len(l.tokens)

				if count > condition_start && l.tokens[count - 1].text == "defined" {
					macro = -1
				} else if count > condition_start + 1 &&
				          l.tokens[count - 1].kind == .LParen &&
				          l.tokens[count - 2].text == "defined" {
					macro = -1
				}
			}

			if macro == -1 {
				append(&l.tokens, token)
				continue
			}

			if !l.macros[macro].is_function {
				expand_tokens(l, { token }, nil, token, &active, condition_start, 0)
				continue
			}

			after := i

			for after < n {
				next_char := src[after]

				if next_char == '\n' && condition_start != -1 {
					break
				}

				if next_char != ' ' && next_char != '\t' && next_char != '\r' && next_char != '\n' {
					break
				}

				after += 1
			}

			append(&l.tokens, token)

			if after < n && src[after] == '(' {
				call_start = len(l.tokens) - 1
				call_depth = 0
			}

			continue
		}

		if is_digit(ch) || (ch == '.' && i + 1 < n && is_digit(src[i + 1])) {
			start := i
			kind := Token_Kind.Int_Lit

			if ch == '0' && i + 1 < n && (src[i + 1] == 'x' || src[i + 1] == 'X') {
				i += 2

				for i < n && is_hex_digit(src[i]) {
					i += 1
				}
			} else {
				for i < n && is_digit(src[i]) {
					i += 1
				}

				if i < n && src[i] == '.' {
					kind = .Float_Lit
					i += 1

					for i < n && is_digit(src[i]) {
						i += 1
					}
				}

				if i < n && (src[i] == 'e' || src[i] == 'E') {
					kind = .Float_Lit
					i += 1

					if i < n && (src[i] == '+' || src[i] == '-') {
						i += 1
					}

					for i < n && is_digit(src[i]) {
						i += 1
					}
				}
			}

			text := string(src[start:i])

			if kind == .Float_Lit {
				if i < n && (src[i] == 'f' || src[i] == 'F') {
					i += 1
				}
			} else if i < n && (src[i] == 'u' || src[i] == 'U') {
				kind = .Uint_Lit
				i += 1
			}

			append(&l.tokens, Token { kind = kind, pos = { file, line }, text = text })
			continue
		}

		next := i + 1 < n ? src[i + 1] : 0
		next2 := i + 2 < n ? src[i + 2] : 0
		kind := Token_Kind.EOF
		length := 1

		switch ch {
		case '(': kind = .LParen
		case ')': kind = .RParen
		case '{': kind = .LBrace
		case '}': kind = .RBrace
		case '[': kind = .LBracket
		case ']': kind = .RBracket
		case '.': kind = .Dot
		case ',': kind = .Comma
		case ';': kind = .Semicolon
		case ':': kind = .Colon
		case '?': kind = .Question
		case '~': kind = .Tilde

		case '+':
			if next == '+' {
				kind = .Inc
				length = 2
			} else if next == '=' {
				kind = .Add_Assign
				length = 2
			} else {
				kind = .Plus
			}

		case '-':
			if next == '-' {
				kind = .Dec
				length = 2
			} else if next == '=' {
				kind = .Sub_Assign
				length = 2
			} else {
				kind = .Minus
			}

		case '*':
			if next == '=' {
				kind = .Mul_Assign
				length = 2
			} else {
				kind = .Star
			}

		case '/':
			if next == '=' {
				kind = .Div_Assign
				length = 2
			} else {
				kind = .Slash
			}

		case '%':
			if next == '=' {
				kind = .Mod_Assign
				length = 2
			} else {
				kind = .Percent
			}

		case '<':
			if next == '<' && next2 == '=' {
				kind = .Shl_Assign
				length = 3
			} else if next == '<' {
				kind = .Shl
				length = 2
			} else if next == '=' {
				kind = .Le
				length = 2
			} else {
				kind = .Lt
			}

		case '>':
			if next == '>' && next2 == '=' {
				kind = .Shr_Assign
				length = 3
			} else if next == '>' {
				kind = .Shr
				length = 2
			} else if next == '=' {
				kind = .Ge
				length = 2
			} else {
				kind = .Gt
			}

		case '=':
			if next == '=' {
				kind = .Eq_Eq
				length = 2
			} else {
				kind = .Assign
			}

		case '!':
			if next == '=' {
				kind = .Not_Eq
				length = 2
			} else {
				kind = .Not
			}

		case '&':
			if next == '&' {
				kind = .And_And
				length = 2
			} else if next == '=' {
				kind = .And_Assign
				length = 2
			} else {
				kind = .Amp
			}

		case '|':
			if next == '|' {
				kind = .Or_Or
				length = 2
			} else if next == '=' {
				kind = .Or_Assign
				length = 2
			} else {
				kind = .Pipe
			}

		case '^':
			if next == '^' {
				kind = .Xor_Xor
				length = 2
			} else if next == '=' {
				kind = .Xor_Assign
				length = 2
			} else {
				kind = .Caret
			}

		case:
			lex_error(l, { file, line }, "Unexpected character '%c'", rune(ch))
			return
		}

		append(
			&l.tokens,
			Token { kind = kind, pos = { file, line }, text = string(src[i:i + length]) },
		)
		i += length

		if call_start == -1 || define_macro != -1 {
			continue
		}

		if condition_start != -1 && call_start < condition_start {
			continue
		}

		if kind == .LParen {
			call_depth += 1
		} else if kind == .RParen {
			call_depth -= 1
		}

		if call_depth > 0 {
			continue
		}

		call := slice.clone(l.tokens[call_start:], l.temp_allocator)
		resize(&l.tokens, call_start)
		call_start = -1
		expand_tokens(l, call, nil, call[0], &active, condition_start, 0)
	}

	if open_conditions > 0 || skip_depth > 0 {
		lex_error(l, { file, line }, "An #if, #ifdef or #ifndef is missing its #endif")
	}

	last_line = line
	return
}

lex_include :: proc(l: ^Lexer, from_file: int, line: i32, path: string) {
	from_name := l.files[from_file].name
	dir_end := strings.last_index_any(from_name, "/\\")
	joined := path

	if dir_end >= 0 {
		joined = strings.concatenate({ from_name[:dir_end + 1], path }, l.temp_allocator)
	}

	parts := make([dynamic]string, l.temp_allocator)
	part_start := 0

	for i in 0..=len(joined) {
		if i < len(joined) && joined[i] != '/' && joined[i] != '\\' {
			continue
		}

		part := joined[part_start:i]
		part_start = i + 1

		if part == "." {
			continue
		}

		if part == ".." &&
		   len(parts) > 0 &&
		   parts[len(parts) - 1] != ".." &&
		   parts[len(parts) - 1] != "" {
			pop(&parts)
			continue
		}

		append(&parts, part)
	}

	full_path := strings.join(parts[:], "/", l.temp_allocator)

	for f_idx in l.included {
		if l.files[f_idx].name == full_path {
			return
		}
	}

	if l.load_include == nil {
		lex_error(
			l,
			{ u16(from_file), line },
			"Cannot #include \"%s\": no load_include procedure was supplied",
			path,
		)
		return
	}

	data, data_ok := l.load_include(
		full_path,
		l.files[from_file].name,
		l.files[l.included[0]].name,
		l.stage,
		l.temp_allocator,
	)

	if !data_ok {
		lex_error(l, { u16(from_file), line }, "Cannot read included file \"%s\"", full_path)
		return
	}

	if len(l.files) >= 65535 {
		lex_error(l, { u16(from_file), line }, "Too many included files")
		return
	}

	append(l.files, Source_File { name = full_path, source = data })
	append(&l.included, len(l.files) - 1)
	lex_file(l, len(l.files) - 1)
}

Condition_Parser :: struct {
	l: ^Lexer,
	tokens: []Token,
	tok: int,
	using pos: Pos,
	unevaluated: int,
}

eval_condition :: proc(l: ^Lexer, tokens: []Token, pos: Pos) -> bool {
	p := Condition_Parser { l = l, tokens = tokens, pos = pos }
	value := condition_expr(&p, 0)

	if !l.failed && p.tok < len(tokens) {
		lex_error(l, pos, "Unexpected '%s' in the condition of #if or #elif", tokens[p.tok].text)
	}

	return value != 0
}

condition_primary :: proc(p: ^Condition_Parser) -> i64 {
	if p.l.failed {
		return 0
	}

	if p.tok >= len(p.tokens) {
		lex_error(p.l, p.pos, "The condition of #if or #elif is incomplete")
		return 0
	}

	tok := p.tokens[p.tok]
	p.tok += 1

	#partial switch tok.kind {
	case .Int_Lit, .Uint_Lit:
		value, value_ok := parse_int_text(tok.text)

		if !value_ok {
			lex_error(p.l, p.pos, "'%s' is not a valid integer", tok.text)
			return 0
		}

		return i64(value)

	case .KW_True:
		return 1

	case .KW_False:
		return 0

	case .Not:
		return condition_primary(p) == 0 ? 1 : 0

	case .Minus:
		return -condition_primary(p)

	case .Plus:
		return condition_primary(p)

	case .Tilde:
		return ~condition_primary(p)

	case .LParen:
		value := condition_expr(p, 0)

		if p.l.failed {
			return 0
		}

		if p.tok >= len(p.tokens) || p.tokens[p.tok].kind != .RParen {
			lex_error(p.l, p.pos, "The condition of #if or #elif is missing a ')'")
			return 0
		}

		p.tok += 1
		return value

	case .Ident:
		if tok.text != "defined" {
			return 0
		}

		has_paren := p.tok < len(p.tokens) && p.tokens[p.tok].kind == .LParen

		if has_paren {
			p.tok += 1
		}

		if p.tok >= len(p.tokens) ||
		   p.tokens[p.tok].text == "" ||
		   !is_ident_start(p.tokens[p.tok].text[0]) {
			lex_error(p.l, p.pos, "Expected a name after 'defined'")
			return 0
		}

		name := p.tokens[p.tok].text
		p.tok += 1

		if has_paren {
			if p.tok >= len(p.tokens) || p.tokens[p.tok].kind != .RParen {
				lex_error(p.l, p.pos, "'defined(%s' is missing a ')'", name)
				return 0
			}

			p.tok += 1
		}

		return find_macro(p.l, name) != -1 ? 1 : 0
	}

	lex_error(p.l, p.pos, "Unexpected '%s' in the condition of #if or #elif", tok.text)
	return 0
}

condition_expr :: proc(p: ^Condition_Parser, min_precedence: int) -> i64 {
	left := condition_primary(p)

	for !p.l.failed && p.tok < len(p.tokens) {
		op := p.tokens[p.tok].kind
		precedence := 0

		#partial switch op {
		case .Question: precedence = 1
		case .Or_Or: precedence = 2
		case .And_And: precedence = 3
		case .Pipe: precedence = 4
		case .Caret: precedence = 5
		case .Amp: precedence = 6
		case .Eq_Eq, .Not_Eq: precedence = 7
		case .Lt, .Gt, .Le, .Ge: precedence = 8
		case .Shl, .Shr: precedence = 9
		case .Plus, .Minus: precedence = 10
		case .Star, .Slash, .Percent: precedence = 11
		}

		if precedence == 0 {
			break
		}

		if precedence < min_precedence {
			break
		}

		p.tok += 1

		if op == .Question {
			if left == 0 {
				p.unevaluated += 1
			}

			when_true := condition_expr(p, 0)

			if left == 0 {
				p.unevaluated -= 1
			}

			if p.l.failed {
				return 0
			}

			if p.tok >= len(p.tokens) || p.tokens[p.tok].kind != .Colon {
				lex_error(p.l, p.pos, "The condition of #if or #elif has a '?' without a ':'")
				return 0
			}

			p.tok += 1

			if left != 0 {
				p.unevaluated += 1
			}

			when_false := condition_expr(p, 1)

			if left != 0 {
				p.unevaluated -= 1
			}

			left = left != 0 ? when_true : when_false
			continue
		}

		short_circuit := (op == .Or_Or && left != 0) || (op == .And_And && left == 0)

		if short_circuit {
			p.unevaluated += 1
		}

		right := condition_expr(p, precedence + 1)

		if short_circuit {
			p.unevaluated -= 1
		}

		if p.l.failed {
			return 0
		}

		#partial switch op {
		case .Or_Or: left = left != 0 || right != 0 ? 1 : 0
		case .And_And: left = left != 0 && right != 0 ? 1 : 0
		case .Pipe: left |= right
		case .Caret: left ~= right
		case .Amp: left &= right
		case .Eq_Eq: left = left == right ? 1 : 0
		case .Not_Eq: left = left != right ? 1 : 0
		case .Lt: left = left < right ? 1 : 0
		case .Gt: left = left > right ? 1 : 0
		case .Le: left = left <= right ? 1 : 0
		case .Ge: left = left >= right ? 1 : 0
		case .Shl: left <<= u64(right & 63)
		case .Shr: left >>= u64(right & 63)
		case .Plus: left += right
		case .Minus: left -= right
		case .Star: left *= right

		case .Slash, .Percent:
			if right == 0 && p.unevaluated == 0 {
				lex_error(p.l, p.pos, "The condition of #if or #elif divides by zero")
				return 0
			}

			if right == 0 {
				left = 0
			} else if op == .Slash {
				left /= right
			} else {
				left %= right
			}
		}
	}

	return left
}
