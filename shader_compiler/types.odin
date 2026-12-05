#+vet explicit-allocators
#+private package
package karl2d_shader_compiler

Scalar :: enum u8 {
	None,
	Bool,
	Int,
	Uint,
	Float,
}

Type_Kind :: enum u8 {
	None,
	Void,
	Scalar,
	Vector,
	Matrix,
	Sampler_2D,
	Struct,
	Array,
}

Field :: struct {
	name: string,
	type: Type_Index,
	offset: i32,
}

Type :: struct {
	kind: Type_Kind,
	scalar: Scalar,
	size: u8,
	elem: Type_Index,
	len: i32,
	name: string,
	fields: []Field,
	local_name: string,
	stages: bit_set[Shader_Stage],
}

T_NONE :: Type_Index(0)
T_VOID :: Type_Index(1)
T_BOOL :: Type_Index(2)
T_INT :: Type_Index(3)
T_UINT :: Type_Index(4)
T_FLOAT :: Type_Index(5)
T_BVEC2 :: Type_Index(6)
T_BVEC3 :: Type_Index(7)
T_BVEC4 :: Type_Index(8)
T_IVEC2 :: Type_Index(9)
T_IVEC3 :: Type_Index(10)
T_IVEC4 :: Type_Index(11)
T_UVEC2 :: Type_Index(12)
T_UVEC3 :: Type_Index(13)
T_UVEC4 :: Type_Index(14)
T_VEC2 :: Type_Index(15)
T_VEC3 :: Type_Index(16)
T_VEC4 :: Type_Index(17)
T_MAT2 :: Type_Index(18)
T_MAT3 :: Type_Index(19)
T_MAT4 :: Type_Index(20)
T_SAMPLER_2D :: Type_Index(21)
T_FIRST_USER :: Type_Index(22)

TYPE_SIZE_LIMIT :: 1 << 30

BUILTIN_TYPES :: []Type {
	{ kind = .Void, name = "void" },
	{ kind = .Scalar, scalar = .Bool, size = 1, name = "bool" },
	{ kind = .Scalar, scalar = .Int, size = 1, name = "int" },
	{ kind = .Scalar, scalar = .Uint, size = 1, name = "uint" },
	{ kind = .Scalar, scalar = .Float, size = 1, name = "float" },
	{ kind = .Vector, scalar = .Bool, size = 2, name = "bvec2" },
	{ kind = .Vector, scalar = .Bool, size = 3, name = "bvec3" },
	{ kind = .Vector, scalar = .Bool, size = 4, name = "bvec4" },
	{ kind = .Vector, scalar = .Int, size = 2, name = "ivec2" },
	{ kind = .Vector, scalar = .Int, size = 3, name = "ivec3" },
	{ kind = .Vector, scalar = .Int, size = 4, name = "ivec4" },
	{ kind = .Vector, scalar = .Uint, size = 2, name = "uvec2" },
	{ kind = .Vector, scalar = .Uint, size = 3, name = "uvec3" },
	{ kind = .Vector, scalar = .Uint, size = 4, name = "uvec4" },
	{ kind = .Vector, scalar = .Float, size = 2, name = "vec2" },
	{ kind = .Vector, scalar = .Float, size = 3, name = "vec3" },
	{ kind = .Vector, scalar = .Float, size = 4, name = "vec4" },
	{ kind = .Matrix, scalar = .Float, size = 2, name = "mat2" },
	{ kind = .Matrix, scalar = .Float, size = 3, name = "mat3" },
	{ kind = .Matrix, scalar = .Float, size = 4, name = "mat4" },
	{ kind = .Sampler_2D, name = "sampler2D" },
}

type_vec :: proc(scalar: Scalar, size: int) -> Type_Index {
	if size == 1 {
		return Type_Index(int(T_BOOL) + int(scalar) - 1)
	}

	return Type_Index(int(T_BVEC2) + (int(scalar) - 1) * 3 + size - 2)
}

type_mat :: proc(size: int) -> Type_Index {
	return Type_Index(int(T_MAT2) + size - 2)
}

type_array :: proc(pg: ^Program, elem: Type_Index, length: int) -> Type_Index {
	for i in int(T_FIRST_USER)..<len(pg.types) {
		t := pg.types[i]

		if t.kind == .Array && t.elem == elem && int(t.len) == length {
			return Type_Index(i)
		}
	}

	append(&pg.types, Type { kind = .Array, elem = elem, len = i32(length) })
	return Type_Index(len(pg.types) - 1)
}

type_is_numeric :: proc(pg: ^Program, t: Type_Index) -> bool {
	ty := pg.types[t]

	if ty.kind != .Scalar && ty.kind != .Vector && ty.kind != .Matrix {
		return false
	}

	return ty.scalar != .Bool
}

type_is_scalar_or_vector :: proc(pg: ^Program, t: Type_Index) -> bool {
	k := pg.types[t].kind
	return k == .Scalar || k == .Vector
}

type_contains_sampler :: proc(pg: ^Program, t: Type_Index) -> bool {
	ty := pg.types[t]

	switch ty.kind {
	case .Sampler_2D:
		return true

	case .Array:
		return type_contains_sampler(pg, ty.elem)

	case .Struct:
		for f in ty.fields {
			if type_contains_sampler(pg, f.type) {
				return true
			}
		}

	case .None, .Void, .Scalar, .Vector, .Matrix:
	}

	return false
}

type_contains_bool :: proc(pg: ^Program, t: Type_Index) -> bool {
	ty := pg.types[t]

	#partial switch ty.kind {
	case .Scalar, .Vector:
		return ty.scalar == .Bool

	case .Array:
		return type_contains_bool(pg, ty.elem)

	case .Struct:
		for f in ty.fields {
			if type_contains_bool(pg, f.type) {
				return true
			}
		}
	}

	return false
}

type_component_count :: proc(pg: ^Program, t: Type_Index) -> int {
	ty := pg.types[t]

	#partial switch ty.kind {
	case .Scalar, .Vector:
		return int(ty.size)

	case .Matrix:
		return int(ty.size) * int(ty.size)
	}

	return 0
}

type_register_count :: proc(pg: ^Program, t: Type_Index) -> int {
	ty := pg.types[t]

	#partial switch ty.kind {
	case .Scalar, .Vector:
		return 1

	case .Matrix:
		return int(ty.size)

	case .Array:
		return min(int(ty.len) * type_register_count(pg, ty.elem), TYPE_SIZE_LIMIT)

	case .Struct:
		count := 0

		for f in ty.fields {
			count = min(count + type_register_count(pg, f.type), TYPE_SIZE_LIMIT)
		}

		return count
	}

	return 0
}

type_array_stride :: proc(pg: ^Program, array: Type_Index) -> int {
	elem_size, elem_align := type_std140_layout(pg, pg.types[array].elem)
	elem_align = max(elem_align, 16)
	return (elem_size + elem_align - 1) / elem_align * elem_align
}

type_std140_layout :: proc(pg: ^Program, t: Type_Index) -> (size: int, align: int) {
	ty := pg.types[t]

	switch ty.kind {
	case .Scalar:
		return 4, 4

	case .Vector:
		switch ty.size {
		case 2: return 8, 8
		case 3: return 12, 16
		case 4: return 16, 16
		}

	case .Matrix:
		return 16 * int(ty.size), 16

	case .Array:
		return min(type_array_stride(pg, t) * int(ty.len), TYPE_SIZE_LIMIT), 16

	case .Struct:
		offset := 0
		struct_align := 16

		for f in ty.fields {
			field_size, field_align := type_std140_layout(pg, f.type)
			offset = (offset + field_align - 1) / field_align * field_align
			offset = min(offset + field_size, TYPE_SIZE_LIMIT)
			struct_align = max(struct_align, field_align)
		}

		return (offset + struct_align - 1) / struct_align * struct_align, struct_align

	case .None, .Void, .Sampler_2D:
	}

	return 0, 1
}

type_name :: proc(pg: ^Program, t: Type_Index) -> string {
	ty := pg.types[t]

	if ty.kind == .Array {
		return "array"
	}

	if ty.local_name != "" {
		return ty.local_name
	}

	return ty.name
}
