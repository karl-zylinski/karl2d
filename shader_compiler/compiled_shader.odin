#+vet explicit-allocators
#+private package
package karl2d_shader_compiler

import "base:runtime"

COMPILED_SHADER_MAGIC :: 0x4853324b
COMPILED_SHADER_VERSION :: 3

Const_Scalar :: struct {
	scalar: Scalar,
	ival: i64,
	fval: f64,
}

const_components :: proc(
	pg: ^Program,
	e: Expr_Index,
	vals: ^[16]Const_Scalar,
	count: ^int,
) -> bool {
	ex := pg.exprs[e]

	#partial switch ex.kind {
	case .Literal:
		if count^ >= 16 {
			return false
		}

		vals[count^] = { pg.types[ex.type].scalar, ex.ival, ex.fval }
		count^ += 1
		return true

	case .Var:
		return const_components(pg, pg.vars[ex.var].init, vals, count)

	case .Unary:
		start := count^

		if ex.op != .Minus {
			return false
		}

		if !const_components(pg, ex.a, vals, count) {
			return false
		}

		for i in start..<count^ {
			vals[i].ival = i64(-i32(vals[i].ival))
			vals[i].fval = -vals[i].fval
		}

		return true

	case .Construct:
		ty := pg.types[ex.type]

		if ty.kind != .Scalar && ty.kind != .Vector && ty.kind != .Matrix {
			return false
		}

		args: [16]Const_Scalar
		num_args := 0

		for i in 0..<ex.args_count {
			arg := pg.expr_args[ex.args_start + i]

			if pg.types[pg.exprs[arg].type].kind == .Matrix {
				return false
			}

			if !const_components(pg, arg, &args, &num_args) {
				return false
			}
		}

		for i in 0..<num_args {
			a := args[i]

			if a.scalar == ty.scalar {
				continue
			}

			as_float := a.scalar == .Float ? a.fval : f64(a.ival)
			as_int := a.scalar == .Float ? i64(a.fval) : a.ival

			#partial switch ty.scalar {
			case .Float: args[i] = { .Float, 0, f64(f32(as_float)) }
			case .Int: args[i] = { .Int, i64(i32(as_int)), 0 }
			case .Uint: args[i] = { .Uint, i64(u32(as_int)), 0 }
			case .Bool: args[i] = { .Bool, as_float != 0 ? 1 : 0, 0 }
			}
		}

		needed := type_component_count(pg, ex.type)

		if count^ + needed > 16 {
			return false
		}

		if ty.kind == .Matrix && num_args == 1 {
			n := int(ty.size)

			for i in 0..<needed {
				vals[count^ + i] = { .Float, 0, i / n == i % n ? args[0].fval : 0 }
			}
		} else if num_args == 1 {
			for i in 0..<needed {
				vals[count^ + i] = args[0]
			}
		} else {
			if num_args < needed {
				return false
			}

			for i in 0..<needed {
				vals[count^ + i] = args[i]
			}
		}

		count^ += needed
		return true
	}

	return false
}

const_default_bytes :: proc(pg: ^Program, v: Var, dst: []u8) -> bool {
	ty := pg.types[v.type]

	if ty.kind != .Array {
		return const_value_bytes(pg, v.init, v.type, dst)
	}

	init := pg.exprs[v.init]

	if init.kind != .Construct || int(init.args_count) != int(ty.len) {
		return false
	}

	stride := type_array_stride(pg, v.type)

	for i in 0..<int(ty.len) {
		element := pg.expr_args[int(init.args_start) + i]

		if !const_value_bytes(pg, element, ty.elem, dst[i * stride:]) {
			return false
		}
	}

	return true
}

const_value_bytes :: proc(pg: ^Program, init: Expr_Index, type: Type_Index, dst: []u8) -> bool {
	vals: [16]Const_Scalar
	count := 0

	if !const_components(pg, init, &vals, &count) {
		return false
	}

	ty := pg.types[type]

	if count != type_component_count(pg, type) {
		return false
	}

	rows := int(ty.size)

	for i in 0..<count {
		offset := i * 4

		if ty.kind == .Matrix {
			offset = (i / rows) * 16 + (i % rows) * 4
		}

		word: u32

		if vals[i].scalar == .Float {
			word = transmute(u32)f32(vals[i].fval)
		} else {
			word = u32(vals[i].ival)
		}

		dst[offset + 0] = u8(word)
		dst[offset + 1] = u8(word >> 8)
		dst[offset + 2] = u8(word >> 16)
		dst[offset + 3] = u8(word >> 24)
	}

	return true
}

put_u32 :: proc(buf: ^[dynamic]u8, value: u32) {
	append(buf, u8(value), u8(value >> 8), u8(value >> 16), u8(value >> 24))
}

set_u32 :: proc(buf: []u8, offset: int, value: u32) {
	buf[offset + 0] = u8(value)
	buf[offset + 1] = u8(value >> 8)
	buf[offset + 2] = u8(value >> 16)
	buf[offset + 3] = u8(value >> 24)
}

get_u32 :: proc(buf: []u8, offset: int) -> u32 {
	return u32(buf[offset]) | u32(
		buf[offset + 1],
	) << 8 | u32(buf[offset + 2]) << 16 | u32(buf[offset + 3]) << 24
}

put_blob :: proc(buf: ^[dynamic]u8, ref_offset: int, data: []u8) {
	set_u32(buf[:], ref_offset, u32(len(buf)))
	set_u32(buf[:], ref_offset + 4, u32(len(data)))
	append(buf, ..data)
}

HEADER_SIZE :: 32
TARGET_ENTRY_SIZE :: 16
INPUT_ENTRY_SIZE :: 16
CONSTANT_ENTRY_SIZE :: 40
TEXTURE_ENTRY_SIZE :: 12
TABLES_OFFSET :: HEADER_SIZE + len(Target) * TARGET_ENTRY_SIZE

serialize_compiled_shader :: proc(
	pg: ^Program,
	code: [Target]Target_Code,
	targets: bit_set[Target],
	allocator: runtime.Allocator,
) -> []u8 {
	total := HEADER_SIZE + len(Target) * TARGET_ENTRY_SIZE
	total += len(pg.inputs) * INPUT_ENTRY_SIZE + len(pg.uniforms) * CONSTANT_ENTRY_SIZE
	total += len(pg.textures) * TEXTURE_ENTRY_SIZE
	tables_size := total

	for tc in code {
		total += len(tc.vertex) + len(tc.fragment)
	}

	for i in pg.inputs {
		total += len(pg.vars[i].name)
	}

	for u in pg.uniforms {
		size, _ := type_std140_layout(pg, pg.vars[u].type)
		total += len(pg.vars[u].name) + size
	}

	for t in pg.textures {
		total += len(pg.vars[t].name)
	}

	buf := make([dynamic]u8, 0, total, allocator)
	resize(&buf, tables_size)
	targets_mask: u32

	for target in Target {
		if target in targets {
			targets_mask |= 1 << u32(target)
		}
	}

	set_u32(buf[:], 0, COMPILED_SHADER_MAGIC)
	set_u32(buf[:], 4, COMPILED_SHADER_VERSION)
	set_u32(buf[:], 8, targets_mask)
	set_u32(buf[:], 12, u32(pg.constants_size))
	set_u32(buf[:], 16, u32(len(pg.inputs)))
	set_u32(buf[:], 20, u32(len(pg.uniforms)))
	set_u32(buf[:], 24, u32(len(pg.textures)))
	frag_coord_flip_offset := pg.uses_frag_coord_flip ? u32(pg.frag_coord_flip_offset) : max(u32)
	set_u32(buf[:], 28, frag_coord_flip_offset)
	at := HEADER_SIZE

	for tc in code {
		put_blob(&buf, at, tc.vertex)
		put_blob(&buf, at + 8, tc.fragment)
		at += TARGET_ENTRY_SIZE
	}

	for i in pg.inputs {
		v := pg.vars[i]
		put_blob(&buf, at, transmute([]u8)v.name)
		set_u32(buf[:], at + 8, u32(pg.types[v.type].size) - 1)
		set_u32(buf[:], at + 12, u32(v.location))
		at += INPUT_ENTRY_SIZE
	}

	for u in pg.uniforms {
		v := pg.vars[u]
		size, _ := type_std140_layout(pg, v.type)
		put_blob(&buf, at, transmute([]u8)v.name)
		set_u32(buf[:], at + 8, u32(v.offset))
		set_u32(buf[:], at + 12, u32(size))
		set_u32(buf[:], at + 16, 0)
		set_u32(buf[:], at + 20, 0)
		shape := pg.types[v.type]
		array_len := 0
		array_stride := 0

		if shape.kind == .Array {
			array_len = int(shape.len)
			array_stride = type_array_stride(pg, v.type)
			shape = pg.types[shape.elem]
		}

		rows := 0
		columns := 0

		#partial switch shape.kind {
		case .Scalar, .Vector:
			rows = int(shape.size)
			columns = 1

		case .Matrix:
			rows = int(shape.size)
			columns = int(shape.size)
		}

		set_u32(buf[:], at + 24, u32(rows))
		set_u32(buf[:], at + 28, u32(columns))
		set_u32(buf[:], at + 32, u32(array_len))
		set_u32(buf[:], at + 36, u32(array_stride))

		if v.init != 0 {
			default_offset := len(buf)
			resize(&buf, default_offset + size)

			if const_default_bytes(pg, v, buf[default_offset:]) {
				set_u32(buf[:], at + 16, u32(default_offset))
				set_u32(buf[:], at + 20, u32(size))
			} else {
				resize(&buf, default_offset)
				compile_error(
					pg,
					v.file,
					v.line,
					"The default value of '%s' is too complex. Only numbers, vectors, " +
					"matrices and arrays of those are supported",
					v.name,
				)
			}
		}

		at += CONSTANT_ENTRY_SIZE
	}

	for t in pg.textures {
		put_blob(&buf, at, transmute([]u8)pg.vars[t].name)
		set_u32(buf[:], at + 8, .Vertex in pg.vars[t].used ? 1 : 0)
		at += TEXTURE_ENTRY_SIZE
	}

	return buf[:]
}

get_blob :: proc(bytes: []u8, ref_offset: int) -> (data: []u8, ok: bool) {
	offset := int(get_u32(bytes, ref_offset))
	length := int(get_u32(bytes, ref_offset + 4))

	if offset > len(bytes) {
		return nil, false
	}

	if length > len(bytes) - offset {
		return nil, false
	}

	return bytes[offset:offset + length], true
}
