#+vet explicit-allocators
#+private package
package karl2d_shader_compiler

import "base:runtime"
import "core:math/bits"
import "core:slice"

DXO_TEMP :: 0
DXO_INPUT :: 1
DXO_OUTPUT :: 2
DXO_INDEXABLE :: 3
DXO_IMM :: 4
DXO_CONSTANTS :: 8
DXO_NULL :: 13

Dxo_Operand :: struct {
	type: u32,
	comps: u32,
	mode: u32,
	sel: u32,
	dims: u32,
	rep: [2]u32,
	index: [2]u32,
	rel: [2]int,
	mods: u32,
	imm: [4]u32,
}

Dxo_Ins :: struct {
	opcode: u32,
	class: Dxo_Class,
	dst_count: int,
	first: int,
	count: int,
	removed: bool,
}

Dxo_Copy :: struct {
	valid: bool,
	slot: u32,
	type: u32,
	reg: u32,
	elem: u32,
	comp: u32,
	mods: u32,
	value: u32,
}

Dxo_Avail :: struct {
	opcode: u32,
	ins: int,
	dst: u32,
	regs: [4]u32,
	versions: [4]u32,
	count: int,
}

Dxo_Class :: enum u8 {
	Unknown,
	Flow,
	Componentwise,
	Whole,
}

Dxo :: struct {
	allocator: runtime.Allocator,
	ins: [dynamic]Dxo_Ins,
	args: [dynamic]int,
	ops: [dynamic]Dxo_Operand,
	temps: int,
	words: int,
	end_at: []int,
	else_at: []int,
	owner: []int,
	live_in: []u64,
	live_out: []u64,
	defined_in: []u64,
	reads: []u64,
	kills: []u64,
	succ_start: []int,
	succ: [dynamic]int,
}

dxo_class :: proc(opcode: u32) -> Dxo_Class {
	switch opcode & 0x7ff {
	case DX_IF, DX_BREAKC, DX_DISCARD, DX_SWITCH, DX_CASE, DX_DEFAULT, DX_ENDSWITCH, DX_LOOP,
	     DX_ENDLOOP, DX_ELSE, DX_ENDIF, DX_BREAK, DX_CONTINUE, DX_RET:
		return .Flow

	case DX_DP2, DX_DP3, DX_DP4, DX_SAMPLE, DX_SAMPLE_L, DX_SAMPLE_D, DX_SAMPLE_B, DX_LD,
	     DX_RESINFO:
		return .Whole

	case DX_ADD, DX_AND, DX_DERIV_RTX, DX_DERIV_RTY, DX_DIV, DX_EQ, DX_EXP, DX_FRC, DX_FTOI,
	     DX_FTOU, DX_GE, DX_IADD, DX_IEQ, DX_IGE, DX_ILT, DX_IMAX, DX_IMIN, DX_IMUL, DX_INE,
	     DX_INEG, DX_ISHL, DX_ISHR, DX_ITOF, DX_LOG, DX_LT, DX_MAD, DX_MIN, DX_MAX, DX_MOV,
	     DX_MOVC, DX_MUL, DX_NE, DX_NOT, DX_OR, DX_ROUND_NE, DX_ROUND_NI, DX_ROUND_PI,
	     DX_ROUND_Z, DX_RSQ, DX_SQRT, DX_SINCOS, DX_UDIV, DX_ULT, DX_UGE, DX_UMAX, DX_UMIN,
	     DX_USHR, DX_UTOF, DX_XOR:
		return .Componentwise
	}

	return .Unknown
}

dxo_dst_count :: proc(opcode: u32) -> int {
	switch opcode & 0x7ff {
	case DX_SINCOS, DX_UDIV, DX_IMUL:
		return 2
	}

	if dxo_class(opcode) == .Flow {
		return 0
	}

	return 1
}

dxo_set_opcode :: proc(ins: ^Dxo_Ins, opcode: u32) {
	ins.opcode = opcode
	ins.class = dxo_class(opcode)
	ins.dst_count = dxo_dst_count(opcode)
}

dxo_float_modifiers :: proc(opcode: u32) -> bool {
	switch opcode & 0x7ff {
	case DX_ADD, DX_DERIV_RTX, DX_DERIV_RTY, DX_DIV, DX_DP2, DX_DP3, DX_DP4, DX_EQ, DX_EXP,
	     DX_FRC, DX_FTOI, DX_FTOU, DX_GE, DX_LOG, DX_LT, DX_MAD, DX_MIN, DX_MAX, DX_MOV, DX_MUL,
	     DX_NE, DX_ROUND_NE, DX_ROUND_NI, DX_ROUND_PI, DX_ROUND_Z, DX_RSQ, DX_SQRT, DX_SINCOS:
		return true
	}

	return false
}

dxo_decode_operand :: proc(o: ^Dxo, code: []u32, at: ^int) -> (index: int, ok: bool) {
	token := code[at^]
	at^ += 1
	op := Dxo_Operand {
		type = token >> 12 & 0xff,
		comps = token & 3,
		mode = token >> 2 & 3,
		sel = token >> 4 & 0xff,
		dims = token >> 20 & 3,
		rep = { token >> 22 & 7, token >> 25 & 7 },
		rel = { -1, -1 },
	}

	if token >> 28 & 7 != 0 {
		return 0, false
	}

	if op.comps == 3 {
		return 0, false
	}

	if op.dims == 3 {
		return 0, false
	}

	if token & 0x80000000 != 0 {
		ext := code[at^]
		at^ += 1
		op.mods = ext >> 6 & 0xff

		if ext != 1 | op.mods << 6 {
			return 0, false
		}

		if op.mods > 3 {
			return 0, false
		}
	}

	if op.type == DXO_IMM {
		if op.comps == 0 {
			return 0, false
		}

		count := op.comps == 1 ? 1 : 4

		for i in 0..<count {
			op.imm[i] = code[at^]
			at^ += 1
		}
	}

	index = len(o.ops)
	append(&o.ops, op)

	for d in 0..<int(op.dims) {
		rep := op.rep[d]

		if rep != 0 && rep != 2 && rep != 3 {
			return 0, false
		}

		if rep != 2 {
			o.ops[index].index[d] = code[at^]
			at^ += 1
		}

		if rep != 0 {
			rel, rel_ok := dxo_decode_operand(o, code, at)

			if !rel_ok {
				return 0, false
			}

			o.ops[index].rel[d] = rel
		}
	}

	if op.type == DXO_TEMP && int(o.ops[index].index[0]) >= o.temps {
		return 0, false
	}

	return index, true
}

dxo_encode_operand :: proc(o: ^Dxo, out: ^[dynamic]u32, index: int) {
	op := o.ops[index]
	token := op.comps | op.mode << 2 | op.sel << 4 | op.type << 12 | op.dims << 20
	token |= op.rep[0] << 22 | op.rep[1] << 25

	if op.mods != 0 {
		append(out, token | 0x80000000, 1 | op.mods << 6)
	} else {
		append(out, token)
	}

	if op.type == DXO_IMM {
		append(out, ..op.imm[:op.comps == 1 ? 1 : 4])
	}

	for d in 0..<int(op.dims) {
		if op.rep[d] != 2 {
			append(out, op.index[d])
		}

		if op.rep[d] != 0 {
			dxo_encode_operand(o, out, op.rel[d])
		}
	}
}

dxo_null :: proc() -> Dxo_Operand {
	return { type = DXO_NULL, rel = { -1, -1 } }
}

dxo_entry :: proc(op: Dxo_Operand, k: u32) -> u32 {
	if op.mode == 2 {
		return op.sel & 3
	}

	return op.sel >> (k * 2) & 3
}

dxo_write_mask :: proc(op: Dxo_Operand) -> u32 {
	if op.type == DXO_NULL {
		return 0
	}

	if op.comps == 1 {
		return 1
	}

	if op.comps == 2 && op.mode == 0 {
		return op.sel & 0xf
	}

	return 0
}

dxo_read_comps :: proc(op: Dxo_Operand, positions: u32) -> u32 {
	if op.comps == 1 {
		return 1
	}

	if op.comps != 2 {
		return 0
	}

	if op.mode == 0 {
		return op.sel & 0xf
	}

	if op.mode == 2 {
		return 1 << (op.sel & 3)
	}

	comps: u32

	for k in 0..<u32(4) {
		if positions & (1 << k) != 0 {
			comps |= 1 << dxo_entry(op, k)
		}
	}

	return comps
}

dxo_positions :: proc(o: ^Dxo, ins: Dxo_Ins) -> u32 {
	if ins.class != .Componentwise {
		return 0xf
	}

	mask: u32

	for a in 0..<ins.dst_count {
		mask |= dxo_write_mask(o.ops[o.args[ins.first + a]])
	}

	return mask
}

dxo_set_bits :: proc(set: []u64, reg: u32, comps: u32) {
	bit := int(reg) * 4
	set[bit / 64] |= u64(comps & 0xf) << uint(bit % 64)
}

dxo_get_bits :: proc(set: []u64, reg: u32) -> u32 {
	bit := int(reg) * 4
	return u32(set[bit / 64] >> uint(bit % 64) & 0xf)
}

dxo_rel_reads :: proc(o: ^Dxo, reads: []u64, index: int) {
	op := o.ops[index]

	for d in 0..<int(op.dims) {
		if op.rel[d] < 0 {
			continue
		}

		rel := o.ops[op.rel[d]]

		if rel.type == DXO_TEMP {
			dxo_set_bits(reads, rel.index[0], dxo_read_comps(rel, 0xf))
		}

		dxo_rel_reads(o, reads, op.rel[d])
	}
}

dxo_effects :: proc(o: ^Dxo, ins: Dxo_Ins, reads: []u64, kills: []u64) {
	dst_count := ins.dst_count
	positions := dxo_positions(o, ins)

	for a in 0..<ins.count {
		index := o.args[ins.first + a]
		op := o.ops[index]
		dxo_rel_reads(o, reads, index)

		if a < dst_count {
			if op.type == DXO_TEMP {
				dxo_set_bits(kills, op.index[0], dxo_write_mask(op))
			}

			continue
		}

		if op.type == DXO_TEMP {
			dxo_set_bits(reads, op.index[0], dxo_read_comps(op, positions))
		}
	}
}

dxo_compact :: proc(o: ^Dxo) {
	kept := 0

	for ins in o.ins {
		if ins.removed {
			continue
		}

		o.ins[kept] = ins
		kept += 1
	}

	resize(&o.ins, kept)
}

dxo_clean_flow :: proc(o: ^Dxo) -> bool {
	changed := false

	for i in 0..<len(o.ins) - 1 {
		if o.ins[i].removed {
			continue
		}

		j := i + 1

		for j < len(o.ins) && o.ins[j].removed {
			j += 1
		}

		if j == len(o.ins) {
			break
		}

		op := o.ins[i].opcode & 0x7ff
		next := o.ins[j].opcode & 0x7ff

		if op == DX_IF && next == DX_ENDIF {
			o.ins[i].removed = true
			o.ins[j].removed = true
			changed = true
		} else if op == DX_ELSE && next == DX_ENDIF {
			o.ins[i].removed = true
			changed = true
		} else if op == DX_IF && next == DX_ELSE {
			o.ins[i].opcode ~= DX_TEST_NZ
			o.ins[j].removed = true
			changed = true
		}
	}

	return changed
}

dxo_structure :: proc(o: ^Dxo) -> bool {
	n := len(o.ins)
	o.end_at = make([]int, n, o.allocator)
	o.else_at = make([]int, n, o.allocator)
	o.owner = make([]int, n, o.allocator)
	stack := make([dynamic]int, 0, 16, o.allocator)

	for i in 0..<n {
		o.end_at[i] = -1
		o.else_at[i] = -1
		o.owner[i] = -1
		op := o.ins[i].opcode & 0x7ff

		switch op {
		case DX_IF, DX_LOOP, DX_SWITCH:
			append(&stack, i)

		case DX_ELSE:
			if len(stack) == 0 {
				return false
			}

			top := stack[len(stack) - 1]

			if o.ins[top].opcode & 0x7ff != DX_IF {
				return false
			}

			o.else_at[top] = i
			o.owner[i] = top

		case DX_ENDIF, DX_ENDLOOP, DX_ENDSWITCH:
			if len(stack) == 0 {
				return false
			}

			top := pop(&stack)
			opener := o.ins[top].opcode & 0x7ff

			if op == DX_ENDIF && opener != DX_IF {
				return false
			}

			if op == DX_ENDLOOP && opener != DX_LOOP {
				return false
			}

			if op == DX_ENDSWITCH && opener != DX_SWITCH {
				return false
			}

			o.end_at[top] = i
			o.owner[i] = top

		case DX_CASE, DX_DEFAULT:
			if len(stack) == 0 {
				return false
			}

			top := stack[len(stack) - 1]

			if o.ins[top].opcode & 0x7ff != DX_SWITCH {
				return false
			}

			o.owner[i] = top

		case DX_BREAK, DX_BREAKC, DX_CONTINUE:
			for s := len(stack) - 1; s >= 0; s -= 1 {
				opener := o.ins[stack[s]].opcode & 0x7ff

				if opener == DX_LOOP {
					o.owner[i] = stack[s]
					break
				}

				if opener == DX_SWITCH && op != DX_CONTINUE {
					o.owner[i] = stack[s]
					break
				}
			}

			if o.owner[i] < 0 {
				return false
			}
		}
	}

	if len(stack) != 0 {
		return false
	}

	o.succ_start = make([]int, n + 1, o.allocator)
	o.succ = make([dynamic]int, 0, n * 2 + 8, o.allocator)

	for i in 0..<n {
		o.succ_start[i] = len(o.succ)
		dxo_successors(o, i, &o.succ)
	}

	o.succ_start[n] = len(o.succ)
	return true
}

dxo_or_live_in :: proc(o: ^Dxo, out: []u64, at: int) {
	if at >= len(o.ins) {
		return
	}

	w := o.words

	for k in 0..<w {
		out[k] |= o.live_in[at * w + k]
	}
}

dxo_successors :: proc(o: ^Dxo, i: int, out: ^[dynamic]int) {
	switch o.ins[i].opcode & 0x7ff {
	case DX_RET:

	case DX_IF:
		append(out, i + 1)

		if o.else_at[i] >= 0 {
			append(out, o.else_at[i] + 1)
		} else {
			append(out, o.end_at[i])
		}

	case DX_ELSE:
		append(out, o.end_at[o.owner[i]])

	case DX_ENDLOOP, DX_CONTINUE:
		append(out, o.owner[i])

	case DX_BREAK:
		append(out, o.end_at[o.owner[i]] + 1)

	case DX_BREAKC:
		append(out, i + 1)
		append(out, o.end_at[o.owner[i]] + 1)

	case DX_SWITCH:
		has_default := false

		for j in i + 1..<o.end_at[i] {
			if o.owner[j] != i {
				continue
			}

			append(out, j)

			if o.ins[j].opcode & 0x7ff == DX_DEFAULT {
				has_default = true
			}
		}

		if !has_default {
			append(out, o.end_at[i])
		}

	case:
		append(out, i + 1)
	}
}

dxo_definitions :: proc(o: ^Dxo) {
	n := len(o.ins)
	w := o.words
	o.defined_in = make([]u64, n * w, o.allocator)

	for {
		changed := false

		for i in 0..<n {
			for s in o.succ[o.succ_start[i]:o.succ_start[i + 1]] {
				if s >= n {
					continue
				}

				for k in 0..<w {
					value := o.defined_in[s * w + k] | o.defined_in[i * w + k] | o.kills[i * w + k]

					if value != o.defined_in[s * w + k] {
						o.defined_in[s * w + k] = value
						changed = true
					}
				}
			}
		}

		if !changed {
			break
		}
	}
}

dxo_liveness :: proc(o: ^Dxo) {
	n := len(o.ins)
	w := o.words
	reads := make([]u64, n * w, o.allocator)
	kills := make([]u64, n * w, o.allocator)
	o.reads = reads
	o.kills = kills
	o.live_in = make([]u64, n * w, o.allocator)
	o.live_out = make([]u64, n * w, o.allocator)

	for ins, i in o.ins {
		if !ins.removed {
			dxo_effects(o, ins, reads[i * w:(i + 1) * w], kills[i * w:(i + 1) * w])
		}
	}

	for {
		changed := false

		for i := n - 1; i >= 0; i -= 1 {
			out := o.live_out[i * w:(i + 1) * w]
			slice.zero(out)

			for s in o.succ[o.succ_start[i]:o.succ_start[i + 1]] {
				dxo_or_live_in(o, out, s)
			}

			for k in 0..<w {
				value := reads[i * w + k] | (out[k] &~ kills[i * w + k])

				if value != o.live_in[i * w + k] {
					o.live_in[i * w + k] = value
					changed = true
				}
			}
		}

		if !changed {
			break
		}
	}
}

dxo_narrow_immediates :: proc(o: ^Dxo, ins: Dxo_Ins) {
	positions := dxo_positions(o, ins)

	if bits.count_ones(positions) != 1 {
		return
	}

	p := bits.trailing_zeros(positions)

	for a in ins.dst_count..<ins.count {
		op := &o.ops[o.args[ins.first + a]]

		if op.type != DXO_IMM {
			continue
		}

		if op.comps != 2 {
			continue
		}

		op.imm[0] = op.imm[p]
		op.comps = 1
		op.mode = 0
		op.sel = 0
	}
}

dxo_remove_dead :: proc(o: ^Dxo) -> bool {
	changed := false
	w := o.words

	for &ins, i in o.ins {
		if ins.removed {
			continue
		}

		class := ins.class

		if class == .Flow {
			continue
		}

		dst_count := ins.dst_count
		out := o.live_out[i * w:(i + 1) * w]
		needed := false

		for a in 0..<dst_count {
			op := &o.ops[o.args[ins.first + a]]

			if op.type == DXO_NULL {
				continue
			}

			if op.type != DXO_TEMP {
				needed = true
				continue
			}

			mask := dxo_write_mask(op^)
			live := mask & dxo_get_bits(out, op.index[0])

			if live == mask {
				needed = true
				continue
			}

			changed = true

			if live != 0 {
				op.sel = live
				needed = true
				continue
			}

			op^ = dxo_null()
		}

		if !needed {
			ins.removed = true
			changed = true
			continue
		}

		if class == .Componentwise {
			dxo_narrow_immediates(o, ins)
		}
	}

	return changed
}

dxo_operand_reads :: proc(o: ^Dxo, index: int, positions: u32, is_dst: bool, reg: u32) -> u32 {
	op := o.ops[index]
	comps: u32

	if !is_dst && op.type == DXO_TEMP && op.index[0] == reg {
		comps |= dxo_read_comps(op, positions)
	}

	for d in 0..<int(op.dims) {
		if op.rel[d] >= 0 {
			comps |= dxo_operand_reads(o, op.rel[d], 0xf, false, reg)
		}
	}

	return comps
}

dxo_coalesce_safe :: proc(
	o: ^Dxo,
	first: int,
	last: int,
	t: u32,
	t_comps: u32,
	dst: Dxo_Operand,
	d_comps: u32,
) -> bool {
	for k in first..<last {
		ins := o.ins[k]

		if ins.removed {
			continue
		}

		dst_count := ins.dst_count
		positions := dxo_positions(o, ins)

		for a in 0..<ins.count {
			index := o.args[ins.first + a]
			op := o.ops[index]
			is_dst := a < dst_count

			if dst.type == DXO_INDEXABLE &&
			   op.type == DXO_INDEXABLE &&
			   op.index[0] == dst.index[0] {
				return false
			}

			if is_dst && op.type == dst.type && op.index[0] == dst.index[0] {
				if dxo_write_mask(op) & d_comps != 0 {
					return false
				}
			}

			if k == first {
				continue
			}

			if dxo_operand_reads(o, index, positions, is_dst, t) & t_comps != 0 {
				return false
			}

			if dst.type != DXO_TEMP {
				continue
			}

			if dxo_operand_reads(o, index, positions, is_dst, dst.index[0]) & d_comps != 0 {
				return false
			}
		}
	}

	return true
}

dxo_coalesce :: proc(o: ^Dxo) -> bool {
	w := o.words
	changed := false
	touched_temps := make([]bool, o.temps, o.allocator)
	touched_outputs: u64
	touched_arrays: u64
	writers := make([dynamic][2]int, 0, 8, o.allocator)

	for q in 0..<len(o.ins) {
		qi := o.ins[q]

		if qi.removed {
			continue
		}

		if qi.opcode != DX_MOV {
			continue
		}

		dst := o.ops[o.args[qi.first]]
		src := o.ops[o.args[qi.first + 1]]

		if src.type != DXO_TEMP {
			continue
		}

		if src.mods != 0 {
			continue
		}

		if dst.comps != 2 {
			continue
		}

		if dst.mode != 0 {
			continue
		}

		if dst.rep[0] != 0 {
			continue
		}

		if dst.rep[1] != 0 {
			continue
		}

		if dst.type == DXO_INDEXABLE {
			if dst.index[0] >= 64 {
				continue
			}

			if touched_arrays & (1 << dst.index[0]) != 0 {
				continue
			}
		} else if dst.type != DXO_TEMP && dst.type != DXO_OUTPUT {
			continue
		}

		mask := dst.sel & 0xf
		from: [4]u32
		read: u32
		identity := true
		injective := true

		for c in 0..<u32(4) {
			if mask & (1 << c) == 0 {
				continue
			}

			from[c] = dxo_entry(src, c)

			if read & (1 << from[c]) != 0 {
				injective = false
			}

			read |= 1 << from[c]

			if from[c] != c {
				identity = false
			}
		}

		if !injective {
			continue
		}

		t := src.index[0]
		d := dst.index[0]

		if touched_temps[t] {
			continue
		}

		if dst.type == DXO_TEMP {
			if touched_temps[d] {
				continue
			}

			if d == t && identity {
				o.ins[q].removed = true
				changed = true
				continue
			}

			if d == t {
				continue
			}
		} else if dst.type == DXO_OUTPUT {
			if d >= 64 {
				continue
			}

			if touched_outputs & (1 << d) != 0 {
				continue
			}
		}

		effective := read

		if dst.type != DXO_OUTPUT {
			effective &= dxo_get_bits(o.defined_in[q * w:(q + 1) * w], t)
		}

		if effective == 0 {
			o.ins[q].removed = true
			changed = true
			continue
		}

		clear(&writers)
		need := effective
		first := -1

		for k := q - 1; k >= 0; k -= 1 {
			ki := o.ins[k]

			if ki.removed {
				continue
			}

			if ki.class == .Flow {
				break
			}

			for a in 0..<ki.dst_count {
				op := o.ops[o.args[ki.first + a]]

				if op.type != DXO_TEMP {
					continue
				}

				if op.index[0] != t {
					continue
				}

				written := dxo_write_mask(op)

				if written & need == 0 {
					continue
				}

				append(&writers, [2]int { k, a })
				need &~= written
			}

			if need == 0 {
				first = k
				break
			}
		}

		if first < 0 {
			continue
		}

		if !identity && !dxo_can_reswizzle(o, writers[:]) {
			continue
		}

		extra: u32

		for wr in writers {
			extra |= dxo_write_mask(o.ops[o.args[o.ins[wr[0]].first + wr[1]]]) &~ effective
		}

		if dxo_get_bits(o.live_out[q * w:(q + 1) * w], t) & (effective | extra) != 0 {
			continue
		}

		d_comps: u32

		for c in 0..<u32(4) {
			if mask & (1 << c) != 0 && effective & (1 << from[c]) != 0 {
				d_comps |= 1 << c
			}
		}

		if !dxo_coalesce_safe(o, first, q, t, effective | extra, dst, d_comps) {
			continue
		}

		for wr in writers {
			ins := o.ins[wr[0]]
			op := &o.ops[o.args[ins.first + wr[1]]]
			written := dxo_write_mask(op^) & effective
			new_mask: u32

			for c in 0..<u32(4) {
				if mask & (1 << c) != 0 && written & (1 << from[c]) != 0 {
					new_mask |= 1 << c
				}
			}

			op.sel = new_mask
			op.type = dst.type
			op.dims = dst.dims
			op.rep = dst.rep
			op.index = dst.index

			if !identity {
				dxo_reswizzle(o, ins, new_mask, from)
			}
		}

		o.ins[q].removed = true
		touched_temps[t] = true

		if dst.type == DXO_TEMP {
			touched_temps[d] = true
		} else if dst.type == DXO_OUTPUT {
			touched_outputs |= 1 << d
		} else {
			touched_arrays |= 1 << d
		}

		changed = true
	}

	return changed
}

dxo_find_mul :: proc(o: ^Dxo, at: int, t: u32, comps: u32) -> int {
	for k := at - 1; k >= 0; k -= 1 {
		ki := o.ins[k]

		if ki.removed {
			continue
		}

		if ki.class == .Flow {
			return -1
		}

		written: u32

		for a in 0..<ki.dst_count {
			op := o.ops[o.args[ki.first + a]]

			if op.type == DXO_TEMP && op.index[0] == t {
				written |= dxo_write_mask(op)
			}
		}

		if written & comps == 0 {
			continue
		}

		if ki.opcode != DX_MUL {
			return -1
		}

		if written & comps != comps {
			return -1
		}

		for a in 1..<ki.count {
			op := o.ops[o.args[ki.first + a]]

			if op.rel[0] >= 0 {
				return -1
			}

			if op.rel[1] >= 0 {
				return -1
			}

			if op.type == DXO_INDEXABLE {
				return -1
			}

			if op.comps == 2 && op.mode == 0 {
				return -1
			}

			if op.type == DXO_TEMP && op.index[0] == t {
				return -1
			}
		}

		for j in k + 1..<at {
			ji := o.ins[j]

			if ji.removed {
				continue
			}

			for a in 0..<ji.dst_count {
				op := o.ops[o.args[ji.first + a]]

				if op.type != DXO_TEMP {
					continue
				}

				for s in 1..<ki.count {
					src := o.ops[o.args[ki.first + s]]

					if src.type == DXO_TEMP && src.index[0] == op.index[0] {
						return -1
					}
				}
			}
		}

		return k
	}

	return -1
}

dxo_fuse_operand :: proc(
	o: ^Dxo,
	source: int,
	positions: u32,
	t_op: Dxo_Operand,
	negate: bool,
) -> int {
	op := o.ops[source]
	first := dxo_entry(t_op, bits.trailing_zeros(positions))

	if op.type == DXO_IMM && op.comps == 2 {
		values: [4]u32

		for k in 0..<u32(4) {
			if positions & (1 << k) != 0 {
				values[k] = op.imm[dxo_entry(t_op, k)]
			}
		}

		op.imm = values
	} else if op.comps == 2 && op.mode == 1 {
		sel: u32

		for k in 0..<u32(4) {
			r := positions & (1 << k) != 0 ? dxo_entry(t_op, k) : first
			sel |= dxo_entry(op, r) << (k * 2)
		}

		op.sel = sel
	}

	if negate {
		if op.type == DXO_IMM {
			for &v in op.imm {
				v ~= 0x80000000
			}
		} else {
			op.mods = dxo_combine_mods(op.mods, 1)
		}
	}

	append(&o.ops, op)
	return len(o.ops) - 1
}

dxo_fuse_mad :: proc(o: ^Dxo) -> bool {
	w := o.words
	changed := false

	for &ins, i in o.ins {
		if ins.removed {
			continue
		}

		if ins.opcode != DX_ADD {
			continue
		}

		positions := dxo_write_mask(o.ops[o.args[ins.first]])

		if positions == 0 {
			continue
		}

		for side in 1..=2 {
			t_op := o.ops[o.args[ins.first + side]]

			if t_op.type != DXO_TEMP {
				continue
			}

			if t_op.mods > 1 {
				continue
			}

			if t_op.comps != 2 {
				continue
			}

			if t_op.mode == 0 {
				continue
			}

			comps := dxo_read_comps(t_op, positions)
			t := t_op.index[0]

			if dxo_get_bits(o.live_out[i * w:(i + 1) * w], t) & comps != 0 {
				continue
			}

			m := dxo_find_mul(o, i, t, comps)

			if m < 0 {
				continue
			}

			mi := o.ins[m]
			a := dxo_fuse_operand(o, o.args[mi.first + 1], positions, t_op, t_op.mods == 1)
			b := dxo_fuse_operand(o, o.args[mi.first + 2], positions, t_op, false)

			first := len(o.args)
			append(&o.args, o.args[ins.first], a, b, o.args[ins.first + 3 - side])
			ins.first = first
			ins.count = 4
			dxo_set_opcode(&ins, DX_MAD)
			changed = true
			break
		}
	}

	return changed
}

dxo_can_reswizzle :: proc(o: ^Dxo, writers: [][2]int) -> bool {
	for wr in writers {
		ins := o.ins[wr[0]]

		if ins.class != .Componentwise {
			return false
		}

		for a in 0..<ins.count {
			op := o.ops[o.args[ins.first + a]]

			if a < ins.dst_count {
				if a != wr[1] && op.type != DXO_NULL {
					return false
				}

				continue
			}

			if op.comps == 2 && op.mode == 0 {
				return false
			}
		}
	}

	return true
}

dxo_reswizzle :: proc(o: ^Dxo, ins: Dxo_Ins, new_mask: u32, from: [4]u32) {
	first := bits.trailing_zeros(new_mask)

	for a in ins.dst_count..<ins.count {
		op := &o.ops[o.args[ins.first + a]]

		if op.comps != 2 {
			continue
		}

		if op.type == DXO_IMM {
			values: [4]u32

			for c in 0..<u32(4) {
				if new_mask & (1 << c) != 0 {
					values[c] = op.imm[from[c]]
				}
			}

			op.imm = values
			continue
		}

		if op.mode != 1 {
			continue
		}

		sel: u32

		for c in 0..<u32(4) {
			source := new_mask & (1 << c) != 0 ? from[c] : from[first]
			sel |= dxo_entry(op^, source) << (c * 2)
		}

		op.sel = sel
	}
}

dxo_combine_mods :: proc(inner: u32, outer: u32) -> u32 {
	if outer == 2 {
		return 2
	}

	if outer == 3 {
		return 3
	}

	if outer == 0 {
		return inner
	}

	switch inner {
	case 0: return 1
	case 1: return 0
	case 2: return 3
	}

	return 2
}

dxo_apply_mods :: proc(value: u32, mods: u32) -> u32 {
	switch mods {
	case 1: return value ~ 0x80000000
	case 2: return value & 0x7fffffff
	case 3: return value | 0x80000000
	}

	return value
}

dxo_copy_source :: proc(src: Dxo_Operand, c: u32) -> Dxo_Copy {
	if src.type == DXO_IMM {
		if src.mods != 0 {
			return {}
		}

		value := src.comps == 1 ? src.imm[0] : src.imm[c]
		return { valid = true, type = DXO_IMM, value = value }
	}

	if src.comps != 2 {
		return {}
	}

	if src.mode == 0 {
		return {}
	}

	if src.rep[0] != 0 {
		return {}
	}

	if src.type == DXO_TEMP || src.type == DXO_INPUT {
		if src.dims != 1 {
			return {}
		}

		return {
			valid = true,
			type = src.type,
			reg = src.index[0],
			comp = dxo_entry(src, c),
			mods = src.mods,
		}
	}

	if src.type == DXO_CONSTANTS {
		if src.dims != 2 {
			return {}
		}

		if src.rep[1] != 0 {
			return {}
		}

		return {
			valid = true,
			type = src.type,
			reg = src.index[0],
			elem = src.index[1],
			comp = dxo_entry(src, c),
			mods = src.mods,
		}
	}

	return {}
}

dxo_lookup :: proc(table: []Dxo_Copy, slot: u32) -> Dxo_Copy {
	for i := len(table) - 1; i >= 0; i -= 1 {
		if table[i].slot == slot {
			return table[i]
		}
	}

	return {}
}

dxo_kill :: proc(table: ^[dynamic]Dxo_Copy, reg: u32, comp: u32) {
	kept := 0

	for e in table {
		if e.slot == reg * 4 + comp {
			continue
		}

		if e.type == DXO_TEMP && e.reg == reg && e.comp == comp {
			continue
		}

		table[kept] = e
		kept += 1
	}

	resize(table, kept)
}

dxo_record_writes :: proc(o: ^Dxo, ins: Dxo_Ins, table: ^[dynamic]Dxo_Copy) {
	copies: [4]Dxo_Copy
	is_copy := ins.opcode == DX_MOV

	if is_copy {
		dst := o.ops[o.args[ins.first]]
		src := o.ops[o.args[ins.first + 1]]
		mask := dxo_write_mask(dst)

		for c in 0..<u32(4) {
			if mask & (1 << c) == 0 {
				continue
			}

			copies[c] = dxo_copy_source(src, c)

			if src.type != DXO_TEMP {
				continue
			}

			if src.index[0] == dst.index[0] && mask & (1 << copies[c].comp) != 0 {
				copies[c].valid = false
			}
		}
	}

	for a in 0..<ins.dst_count {
		op := o.ops[o.args[ins.first + a]]

		if op.type != DXO_TEMP {
			continue
		}

		mask := dxo_write_mask(op)

		for c in 0..<u32(4) {
			if mask & (1 << c) == 0 {
				continue
			}

			dxo_kill(table, op.index[0], c)

			if is_copy && copies[c].valid {
				copies[c].slot = op.index[0] * 4 + c
				append(table, copies[c])
			}
		}
	}
}
dxo_substitute :: proc(o: ^Dxo, ins: Dxo_Ins, table: []Dxo_Copy, defined: []u64) -> bool {
	positions := dxo_positions(o, ins)
	float_mods := dxo_float_modifiers(ins.opcode)
	changed := false
	wild: u32

	for a in ins.dst_count..<ins.count {
		op := &o.ops[o.args[ins.first + a]]

		if op.type != DXO_TEMP {
			continue
		}

		if op.comps != 2 {
			continue
		}

		if op.mode == 0 {
			continue
		}

		reads := op.mode == 2 ? 1 : positions
		entries: [4]Dxo_Copy
		first := -1
		ok := true
		known := dxo_get_bits(defined, op.index[0])

		for k in 0..<u32(4) {
			if reads & (1 << k) == 0 {
				continue
			}

			comp := dxo_entry(op^, k)

			if known & (1 << comp) == 0 {
				wild |= op.mode == 2 ? positions : 1 << k
				continue
			}

			e := dxo_lookup(table, op.index[0] * 4 + comp)

			if !e.valid {
				ok = false
				break
			}

			entries[k] = e

			if first < 0 {
				first = int(k)
				continue
			}

			f := entries[first]

			if e.type != f.type {
				ok = false
				break
			}

			if e.mods != f.mods {
				ok = false
				break
			}

			if e.type == DXO_IMM {
				continue
			}

			if e.reg != f.reg || e.elem != f.elem {
				ok = false
				break
			}
		}

		if !ok {
			continue
		}

		if first < 0 {
			if op.mode == 2 {
				op^ = { type = DXO_IMM, comps = 1, rel = { -1, -1 } }
			} else {
				op^ = { type = DXO_IMM, comps = 2, rel = { -1, -1 } }
			}

			changed = true
			continue
		}

		f := entries[first]

		if f.type == DXO_IMM {
			if op.mods != 0 && !float_mods {
				continue
			}

			values: [4]u32

			for k in 0..<u32(4) {
				if entries[k].valid {
					values[k] = dxo_apply_mods(entries[k].value, op.mods)
				}
			}

			if op.mode == 2 {
				op^ = { type = DXO_IMM, comps = 1, imm = { values[0], 0, 0, 0 }, rel = { -1, -1 } }
			} else {
				op^ = { type = DXO_IMM, comps = 2, imm = values, rel = { -1, -1 } }
			}

			changed = true
			continue
		}

		if f.mods != 0 && !float_mods {
			continue
		}

		sel := f.comp

		if op.mode == 1 {
			sel = 0

			for k in 0..<u32(4) {
				comp := f.comp

				if entries[k].valid {
					comp = entries[k].comp
				}

				sel |= comp << (k * 2)
			}
		}

		op.type = f.type
		op.dims = f.type == DXO_CONSTANTS ? 2 : 1
		op.rep = { 0, 0 }
		op.rel = { -1, -1 }
		op.index = { f.reg, f.elem }
		op.mods = dxo_combine_mods(f.mods, op.mods)
		op.sel = sel
		changed = true
	}

	if ins.opcode != DX_MOV {
		return changed
	}

	dst := &o.ops[o.args[ins.first]]

	if dst.type != DXO_TEMP && dst.type != DXO_INDEXABLE {
		return changed
	}

	mask := dxo_write_mask(dst^)

	if mask & wild != 0 && mask &~ wild != 0 {
		dst.sel = mask &~ wild
		dxo_narrow_immediates(o, ins)
		changed = true
	}

	return changed
}

dxo_propagate_copies :: proc(o: ^Dxo) -> bool {
	Frame :: struct {
		at_if: []Dxo_Copy,
		then_end: []Dxo_Copy,
		has_else: bool,
	}

	table := make([dynamic]Dxo_Copy, 0, 64, o.allocator)
	frames := make([dynamic]Frame, 0, 8, o.allocator)
	changed := false
	w := o.words

	for ins, i in o.ins {
		if ins.removed {
			continue
		}

		if dxo_substitute(o, ins, table[:], o.defined_in[i * w:(i + 1) * w]) {
			changed = true
		}

		switch ins.opcode & 0x7ff {
		case DX_IF:
			append(&frames, Frame { at_if = slice.clone(table[:], o.allocator) })

		case DX_ELSE:
			top := &frames[len(frames) - 1]
			top.then_end = slice.clone(table[:], o.allocator)
			top.has_else = true
			clear(&table)
			append(&table, ..top.at_if)

		case DX_ENDIF:
			top := pop(&frames)
			other := top.has_else ? top.then_end : top.at_if
			kept := 0

			for e in table {
				if slice.contains(other, e) {
					table[kept] = e
					kept += 1
				}
			}

			resize(&table, kept)

		case DX_LOOP, DX_ENDLOOP, DX_SWITCH, DX_CASE, DX_DEFAULT, DX_ENDSWITCH:
			clear(&table)

		case:
			dxo_record_writes(o, ins, &table)
		}
	}

	return changed
}
dxo_find :: proc(parent: []int, x: int) -> int {
	root := x

	for parent[root] != root {
		root = parent[root]
	}

	at := x

	for parent[at] != root {
		next := parent[at]
		parent[at] = root
		at = next
	}

	return root
}

dxo_union :: proc(parent: []int, a: int, b: int) {
	ra := dxo_find(parent, a)
	rb := dxo_find(parent, b)

	if ra != rb {
		parent[rb] = ra
	}
}

dxo_join :: proc(parent: []int, state: []int, other: []int, live: []u64) {
	for rc in 0..<len(state) {
		if live[rc / 64] >> uint(rc % 64) & 1 != 0 {
			dxo_union(parent, state[rc], other[rc])
		}
	}
}

dxo_merge_state :: proc(
	parent: []int,
	state: []int,
	reachable: ^bool,
	other: []int,
	other_reachable: bool,
	live: []u64,
) {
	if !other_reachable {
		return
	}

	if !reachable^ {
		copy(state, other)
		reachable^ = true
		return
	}

	dxo_join(parent, state, other, live)
}

dxo_split_use :: proc(
	o: ^Dxo,
	parent: ^[dynamic]int,
	node_of: []int,
	state: []int,
	index: int,
	positions: u32,
	is_dst: bool,
) {
	op := o.ops[index]

	if !is_dst && op.type == DXO_TEMP {
		comps := dxo_read_comps(op, positions)

		if comps == 0 {
			comps = 1 << dxo_entry(op, 0)
		}

		node := -1

		for c in 0..<int(4) {
			if comps & (1 << uint(c)) == 0 {
				continue
			}

			n := state[int(op.index[0]) * 4 + c]

			if node < 0 {
				node = n
			} else {
				dxo_union(parent[:], node, n)
			}
		}

		node_of[index] = node
	}

	for d in 0..<int(op.dims) {
		if op.rel[d] >= 0 {
			dxo_split_use(o, parent, node_of, state, op.rel[d], 0xf, false)
		}
	}
}

dxo_split :: proc(o: ^Dxo) {
	Frame :: struct {
		header: int,
		saved: []int,
		saved_reachable: bool,
		then_end: []int,
		then_reachable: bool,
		has_else: bool,
		has_default: bool,
		breaks: [dynamic][]int,
	}

	slots := o.temps * 4
	w := o.words
	parent := make([dynamic]int, slots, slots + len(o.ops), o.allocator)
	state := make([]int, slots, o.allocator)
	node_of := make([]int, len(o.ops), o.allocator)
	frames := make([dynamic]Frame, 0, 16, o.allocator)
	reachable := true

	for i in 0..<slots {
		parent[i] = i
		state[i] = i
	}

	for ins, i in o.ins {
		live := o.live_in[i * w:(i + 1) * w]
		opcode := ins.opcode & 0x7ff

		if opcode == DX_CASE || opcode == DX_DEFAULT {
			top := &frames[len(frames) - 1]
			dxo_merge_state(parent[:], state, &reachable, top.saved, top.saved_reachable, live)

			if opcode == DX_DEFAULT {
				top.has_default = true
			}
		}

		dst_count := ins.dst_count
		positions := dxo_positions(o, ins)

		for a in 0..<ins.count {
			dxo_split_use(
				o,
				&parent,
				node_of,
				state,
				o.args[ins.first + a],
				positions,
				a < dst_count,
			)
		}

		for a in 0..<dst_count {
			index := o.args[ins.first + a]
			op := o.ops[index]

			if op.type != DXO_TEMP {
				continue
			}

			node := len(parent)
			append(&parent, node)
			node_of[index] = node
			mask := dxo_write_mask(op)

			for c in 0..<int(4) {
				if mask & (1 << uint(c)) != 0 {
					state[int(op.index[0]) * 4 + c] = node
				}
			}
		}

		owner: ^Frame

		if o.owner[i] >= 0 {
			for k := len(frames) - 1; k >= 0; k -= 1 {
				if frames[k].header == o.owner[i] {
					owner = &frames[k]
					break
				}
			}
		}

		switch opcode {
		case DX_IF, DX_LOOP:
			append(&frames, Frame {
				header = i,
				saved = slice.clone(state, o.allocator),
				saved_reachable = reachable,
			})

		case DX_SWITCH:
			append(&frames, Frame {
				header = i,
				saved = slice.clone(state, o.allocator),
				saved_reachable = reachable,
			})
			reachable = false

		case DX_ELSE:
			top := &frames[len(frames) - 1]
			top.then_end = slice.clone(state, o.allocator)
			top.then_reachable = reachable
			top.has_else = true
			copy(state, top.saved)
			reachable = top.saved_reachable

		case DX_ENDIF:
			top := pop(&frames)
			other := top.has_else ? top.then_end : top.saved
			other_reachable := top.has_else ? top.then_reachable : top.saved_reachable
			dxo_merge_state(parent[:], state, &reachable, other, other_reachable, live)

		case DX_CONTINUE:
			if reachable {
				dxo_join(parent[:], owner.saved, state, o.live_in[owner.header * w:][:w])
			}

			reachable = false

		case DX_BREAK:
			if reachable {
				append(&owner.breaks, slice.clone(state, o.allocator))
			}

			reachable = false

		case DX_BREAKC:
			if reachable {
				append(&owner.breaks, slice.clone(state, o.allocator))
			}

		case DX_RET:
			reachable = false

		case DX_ENDLOOP:
			top := pop(&frames)

			if reachable {
				dxo_join(parent[:], top.saved, state, o.live_in[top.header * w:][:w])
			}

			reachable = false
			after := o.live_in[(i + 1) * w:][:w]

			for b in top.breaks {
				dxo_merge_state(parent[:], state, &reachable, b, true, after)
			}

		case DX_ENDSWITCH:
			top := pop(&frames)

			for b in top.breaks {
				dxo_merge_state(parent[:], state, &reachable, b, true, live)
			}

			if !top.has_default {
				dxo_merge_state(
					parent[:],
					state,
					&reachable,
					top.saved,
					top.saved_reachable,
					live,
				)
			}
		}
	}

	remap := make([]int, len(parent), o.allocator)
	slice.fill(remap, -1)
	count := 0

	for ins in o.ins {
		for a in 0..<ins.count {
			dxo_split_assign(o, parent[:], node_of, remap, &count, o.args[ins.first + a])
		}
	}

	o.temps = count
	o.words = max(1, (count * 4 + 63) / 64)
}

dxo_split_assign :: proc(
	o: ^Dxo,
	parent: []int,
	node_of: []int,
	remap: []int,
	count: ^int,
	index: int,
) {
	op := &o.ops[index]

	if op.type == DXO_TEMP {
		root := dxo_find(parent, node_of[index])

		if remap[root] < 0 {
			remap[root] = count^
			count^ += 1
		}

		op.index[0] = u32(remap[root])
	}

	for d in 0..<int(op.dims) {
		if op.rel[d] >= 0 {
			dxo_split_assign(o, parent, node_of, remap, count, op.rel[d])
		}
	}
}


dxo_imm_all :: proc(op: Dxo_Operand, positions: u32, value: u32) -> bool {
	if op.type != DXO_IMM {
		return false
	}

	if op.mods != 0 {
		return false
	}

	for k in 0..<u32(4) {
		if positions & (1 << k) == 0 {
			continue
		}

		if (op.comps == 1 ? op.imm[0] : op.imm[k]) != value {
			return false
		}
	}

	return true
}

dxo_is_denormal :: proc(v: u32) -> bool {
	return v & 0x7f800000 == 0 && v & 0x7fffff != 0
}

dxo_is_nan :: proc(v: u32) -> bool {
	return v & 0x7f800000 == 0x7f800000 && v & 0x7fffff != 0
}

dxo_bool :: proc(v: bool) -> u32 {
	return v ? 0xffffffff : 0
}

dxo_fold :: proc(opcode: u32, a: u32, b: u32, c: u32) -> (value: u32, ok: bool) {
	fa := transmute(f32)a
	fb := transmute(f32)b

	switch opcode {
	case DX_IADD: return a + b, true
	case DX_IMUL: return a * b, true
	case DX_AND: return a & b, true
	case DX_OR: return a | b, true
	case DX_XOR: return a ~ b, true
	case DX_NOT: return ~a, true
	case DX_INEG: return 0 - a, true
	case DX_ISHL: return a << (b & 31), true
	case DX_ISHR: return u32(i32(a) >> (b & 31)), true
	case DX_USHR: return a >> (b & 31), true
	case DX_IEQ: return dxo_bool(a == b), true
	case DX_INE: return dxo_bool(a != b), true
	case DX_ILT: return dxo_bool(i32(a) < i32(b)), true
	case DX_IGE: return dxo_bool(i32(a) >= i32(b)), true
	case DX_ULT: return dxo_bool(a < b), true
	case DX_UGE: return dxo_bool(a >= b), true
	case DX_IMIN: return u32(min(i32(a), i32(b))), true
	case DX_IMAX: return u32(max(i32(a), i32(b))), true
	case DX_UMIN: return min(a, b), true
	case DX_UMAX: return max(a, b), true
	case DX_MOVC: return a != 0 ? b : c, true

	case DX_ITOF:
		if i32(a) > 1 << 24 {
			return 0, false
		}

		if i32(a) < -(1 << 24) {
			return 0, false
		}

		return transmute(u32)f32(i32(a)), true

	case DX_UTOF:
		if a > 1 << 24 {
			return 0, false
		}

		return transmute(u32)f32(a), true
	}

	if dxo_is_denormal(a) {
		return 0, false
	}

	if dxo_is_denormal(b) {
		return 0, false
	}

	if dxo_is_nan(a) {
		return 0, false
	}

	if dxo_is_nan(b) {
		return 0, false
	}

	switch opcode {
	case DX_EQ: return dxo_bool(fa == fb), true
	case DX_NE: return dxo_bool(fa != fb), true
	case DX_LT: return dxo_bool(fa < fb), true
	case DX_GE: return dxo_bool(fa >= fb), true

	case DX_FTOI:
		if fa >= 2147483648 {
			return 0, false
		}

		if fa < -2147483648 {
			return 0, false
		}

		return u32(i32(fa)), true

	case DX_FTOU:
		if fa >= 4294967296 {
			return 0, false
		}

		if fa < 0 {
			return 0, false
		}

		return u32(fa), true

	case DX_ADD, DX_MUL:
		r := transmute(u32)(opcode == DX_ADD ? fa + fb : fa * fb)

		if dxo_is_denormal(r) {
			return 0, false
		}

		if dxo_is_nan(r) {
			return 0, false
		}

		return r, true
	}

	return 0, false
}

dxo_imm_value :: proc(op: Dxo_Operand, k: u32) -> u32 {
	return op.comps == 1 ? op.imm[0] : op.imm[k]
}

dxo_fold_constants :: proc(o: ^Dxo, ins: ^Dxo_Ins) -> bool {
	if ins.class != .Componentwise {
		return false
	}

	if ins.opcode == DX_MOV {
		return false
	}

	dst_count := ins.dst_count
	dst := o.args[ins.first]

	if dst_count == 2 {
		if ins.opcode != DX_IMUL {
			return false
		}

		if o.ops[dst].type != DXO_NULL {
			return false
		}

		dst = o.args[ins.first + 1]
	}

	srcs := o.args[ins.first + dst_count:][:ins.count - dst_count]

	if len(srcs) > 3 {
		return false
	}

	for s in srcs {
		if o.ops[s].type != DXO_IMM {
			return false
		}

		if o.ops[s].mods != 0 {
			return false
		}
	}

	positions := dxo_write_mask(o.ops[dst])
	values: [4]u32

	for k in 0..<u32(4) {
		if positions & (1 << k) == 0 {
			continue
		}

		x: [3]u32

		for s, si in srcs {
			x[si] = dxo_imm_value(o.ops[s], k)
		}

		value, ok := dxo_fold(ins.opcode & 0x7ff, x[0], x[1], x[2])

		if !ok {
			return false
		}

		values[k] = value
	}

	imm := Dxo_Operand { type = DXO_IMM, comps = 2, imm = values, rel = { -1, -1 } }

	if bits.count_ones(positions) == 1 {
		imm.comps = 1
		imm.imm[0] = values[bits.trailing_zeros(positions)]
	}

	append(&o.ops, imm)
	o.args[ins.first] = dst
	o.args[ins.first + 1] = len(o.ops) - 1
	dxo_set_opcode(ins, DX_MOV)
	ins.count = 2
	return true
}

dxo_fold_branch :: proc(o: ^Dxo, i: int) -> bool {
	ins := &o.ins[i]
	opcode := ins.opcode & 0x7ff

	if opcode != DX_IF && opcode != DX_BREAKC {
		return false
	}

	cond := o.ops[o.args[ins.first]]

	if cond.type != DXO_IMM {
		return false
	}

	if cond.mods != 0 {
		return false
	}

	taken := (cond.imm[0] != 0) == (ins.opcode & DX_TEST_NZ != 0)

	if opcode == DX_BREAKC {
		if taken {
			dxo_set_opcode(ins, DX_BREAK)
			ins.count = 0
		} else {
			ins.removed = true
		}

		return true
	}

	first := i
	last := o.end_at[i]

	if taken {
		first = o.else_at[i] >= 0 ? o.else_at[i] : last
		o.ins[i].removed = true
	} else if o.else_at[i] >= 0 {
		last = o.else_at[i]
		o.ins[o.end_at[i]].removed = true
	}

	for k in first..=last {
		o.ins[k].removed = true
	}

	return true
}

dxo_simplify :: proc(o: ^Dxo) -> bool {
	NEG_ZERO :: 0x80000000
	ONE :: 0x3f800000
	changed := false

	for &ins, i in o.ins {
		if ins.removed {
			continue
		}

		if dxo_fold_branch(o, i) {
			changed = true
			continue
		}

		if dxo_fold_constants(o, &ins) {
			changed = true
			continue
		}

		positions := dxo_positions(o, ins)
		args := o.args[ins.first:][:ins.count]

		switch ins.opcode {
		case DX_MOVC:
			cond := o.ops[args[1]]

			if cond.type != DXO_IMM {
				break
			}

			if cond.mods != 0 {
				break
			}

			truth := u32(0)

			for k in 0..<u32(4) {
				if positions & (1 << k) != 0 {
					truth |= (dxo_imm_value(cond, k) != 0 ? 1 : 2)
				}
			}

			if truth == 1 {
				args[1] = args[2]
			} else if truth == 2 {
				args[1] = args[3]
			} else {
				break
			}

			dxo_set_opcode(&ins, DX_MOV)
			ins.count = 2
			changed = true

		case DX_ADD:
			if dxo_imm_all(o.ops[args[2]], positions, NEG_ZERO) {
				dxo_set_opcode(&ins, DX_MOV)
				ins.count = 2
				changed = true
			} else if dxo_imm_all(o.ops[args[1]], positions, NEG_ZERO) {
				args[1] = args[2]
				dxo_set_opcode(&ins, DX_MOV)
				ins.count = 2
				changed = true
			}

		case DX_MUL:
			if dxo_imm_all(o.ops[args[2]], positions, ONE) {
				dxo_set_opcode(&ins, DX_MOV)
				ins.count = 2
				changed = true
			} else if dxo_imm_all(o.ops[args[1]], positions, ONE) {
				args[1] = args[2]
				dxo_set_opcode(&ins, DX_MOV)
				ins.count = 2
				changed = true
			}

		case DX_AND, DX_OR, DX_XOR, DX_IADD:
			identity := ins.opcode == DX_AND ? u32(0xffffffff) : 0

			if dxo_imm_all(o.ops[args[2]], positions, identity) {
				dxo_set_opcode(&ins, DX_MOV)
				ins.count = 2
				changed = true
			} else if dxo_imm_all(o.ops[args[1]], positions, identity) {
				args[1] = args[2]
				dxo_set_opcode(&ins, DX_MOV)
				ins.count = 2
				changed = true
			}

		case DX_ISHL, DX_ISHR, DX_USHR:
			shift := o.ops[args[2]]

			if shift.type != DXO_IMM {
				break
			}

			if shift.mods != 0 {
				break
			}

			zero := true

			for k in 0..<u32(4) {
				if positions & (1 << k) != 0 && dxo_imm_value(shift, k) & 31 != 0 {
					zero = false
				}
			}

			if zero {
				dxo_set_opcode(&ins, DX_MOV)
				ins.count = 2
				changed = true
			}

		case DX_IMUL:
			if o.ops[args[0]].type != DXO_NULL {
				break
			}

			lo_positions := dxo_write_mask(o.ops[args[1]])

			if dxo_imm_all(o.ops[args[3]], lo_positions, 1) {
				args[0] = args[1]
				args[1] = args[2]
				dxo_set_opcode(&ins, DX_MOV)
				ins.count = 2
				changed = true
			} else if dxo_imm_all(o.ops[args[2]], lo_positions, 1) {
				args[0] = args[1]
				args[1] = args[3]
				dxo_set_opcode(&ins, DX_MOV)
				ins.count = 2
				changed = true
			}

		case DX_MAD:
			if dxo_imm_all(o.ops[args[2]], positions, ONE) {
				args[2] = args[3]
				dxo_set_opcode(&ins, DX_ADD)
				ins.count = 3
				changed = true
			} else if dxo_imm_all(o.ops[args[1]], positions, ONE) {
				args[1] = args[2]
				args[2] = args[3]
				dxo_set_opcode(&ins, DX_ADD)
				ins.count = 3
				changed = true
			}
		}
	}

	return changed
}

dxo_cse_dst :: proc(o: ^Dxo, ins: Dxo_Ins) -> int {
	if ins.class == .Flow {
		return -1
	}

	if ins.opcode & 0x7ff == DX_MOV {
		return -1
	}

	dst := -1

	for a in 0..<ins.dst_count {
		index := o.args[ins.first + a]
		op := o.ops[index]

		if op.type == DXO_NULL {
			continue
		}

		if op.type != DXO_TEMP {
			return -1
		}

		if dst >= 0 {
			return -1
		}

		dst = index
	}

	for a in 0..<ins.count {
		op := o.ops[o.args[ins.first + a]]

		if op.rel[0] >= 0 {
			return -1
		}

		if op.rel[1] >= 0 {
			return -1
		}

		if op.type == 3 {
			return -1
		}
	}

	return dst
}

dxo_cse_match :: proc(
	o: ^Dxo,
	ins: ^Dxo_Ins,
	dst: int,
	avail: []Dxo_Avail,
	version: []u32,
) -> bool {
	mask := dxo_write_mask(o.ops[dst])
	dst_count := ins.dst_count
	is_dot := false

	switch ins.opcode & 0x7ff {
	case DX_DP2, DX_DP3, DX_DP4:
		is_dot = true
	}

	for k := len(avail) - 1; k >= 0; k -= 1 {
		if avail[k].opcode != ins.opcode {
			continue
		}

		entry := avail[k]
		e := o.ins[entry.ins]

		if e.count != ins.count {
			continue
		}

		same := true

		for r in 0..<entry.count {
			if version[entry.regs[r]] != entry.versions[r] {
				same = false
			}
		}

		for a in 0..<ins.count {
			ea := o.args[e.first + a]
			ia := o.args[ins.first + a]

			if a < dst_count {
				if (o.ops[ea].type == DXO_NULL) != (o.ops[ia].type == DXO_NULL) {
					same = false
				}

				continue
			}

			if o.ops[ea] != o.ops[ia] {
				same = false
			}
		}

		if !same {
			continue
		}

		e_mask := dxo_write_mask(o.ops[dxo_cse_dst(o, e)])
		sel := u32(0xe4)

		if is_dot {
			first_comp := bits.trailing_zeros(e_mask)
			sel = first_comp | first_comp << 2 | first_comp << 4 | first_comp << 6
		} else if mask &~ e_mask != 0 {
			continue
		}

		append(&o.ops, Dxo_Operand {
			type = DXO_TEMP,
			comps = 2,
			mode = 1,
			sel = sel,
			dims = 1,
			index = { entry.dst, 0 },
			rel = { -1, -1 },
		})
		o.args[ins.first] = dst
		o.args[ins.first + 1] = len(o.ops) - 1
		dxo_set_opcode(ins, DX_MOV)
		ins.count = 2
		return true
	}

	return false
}

dxo_cse :: proc(o: ^Dxo) -> bool {
	avail := make([dynamic]Dxo_Avail, 0, 32, o.allocator)
	version := make([]u32, o.temps, o.allocator)
	changed := false

	for &ins, i in o.ins {
		if ins.removed {
			continue
		}

		if ins.class == .Flow {
			clear(&avail)
			continue
		}

		dst := dxo_cse_dst(o, ins)

		if dst >= 0 && dxo_cse_match(o, &ins, dst, avail[:], version) {
			changed = true
		}

		dst_count := ins.dst_count

		for a in 0..<dst_count {
			op := o.ops[o.args[ins.first + a]]

			if op.type == DXO_TEMP {
				version[op.index[0]] += 1
			}
		}

		if ins.opcode & 0x7ff == DX_MOV {
			continue
		}

		dst = dxo_cse_dst(o, ins)

		if dst < 0 {
			continue
		}

		entry := Dxo_Avail { opcode = ins.opcode, ins = i, dst = o.ops[dst].index[0] }
		reads_dst := false

		for a in dst_count..<ins.count {
			op := o.ops[o.args[ins.first + a]]

			if op.type != DXO_TEMP {
				continue
			}

			if op.index[0] == entry.dst {
				reads_dst = true
			}

			entry.regs[entry.count] = op.index[0]
			entry.versions[entry.count] = version[op.index[0]]
			entry.count += 1
		}

		if reads_dst {
			continue
		}

		entry.regs[entry.count] = entry.dst
		entry.versions[entry.count] = version[entry.dst]
		entry.count += 1
		append(&avail, entry)
	}

	return changed
}
dxo_merge_color :: proc(o: ^Dxo, pack: bool) -> (merged: bool, renumbered: bool) {
	count := o.temps
	w := o.words
	row := (count + 63) / 64
	adjacent := make([]u64, count * row, o.allocator)
	parent := make([]int, count, o.allocator)

	for v in 0..<count {
		parent[v] = v
	}

	for ins, i in o.ins {
		if ins.removed {
			continue
		}

		out := o.live_out[i * w:(i + 1) * w]
		copy_src := -1
		copy_mask: u32

		if dxo_identity_copy(o, ins) {
			copy_src = int(o.ops[o.args[ins.first + 1]].index[0])
			copy_mask = dxo_write_mask(o.ops[o.args[ins.first]])
		}

		for a in 0..<ins.dst_count {
			op := o.ops[o.args[ins.first + a]]

			if op.type != DXO_TEMP {
				continue
			}

			v := int(op.index[0])
			written := dxo_write_mask(op)

			for word, k in out {
				rest := word

				for rest != 0 {
					rc := k * 64 + int(bits.trailing_zeros(rest))
					rest &= rest - 1
					other := rc / 4
					comp := u32(1) << uint(rc % 4)

					if other == v {
						continue
					}

					if written & comp == 0 {
						continue
					}

					if other == copy_src && copy_mask & comp != 0 {
						continue
					}

					adjacent[v * row + other / 64] |= 1 << uint(other % 64)
					adjacent[other * row + v / 64] |= 1 << uint(v % 64)
				}
			}
		}
	}

	for &ins in o.ins {
		if ins.removed {
			continue
		}

		if !dxo_identity_copy(o, ins) {
			continue
		}

		t := dxo_find(parent, int(o.ops[o.args[ins.first + 1]].index[0]))
		d := dxo_find(parent, int(o.ops[o.args[ins.first]].index[0]))

		if t != d {
			if adjacent[t * row + d / 64] >> uint(d % 64) & 1 != 0 {
				continue
			}

			parent[d] = t

			for k in 0..<row {
				rest := adjacent[d * row + k]
				adjacent[t * row + k] |= rest

				for rest != 0 {
					x := k * 64 + int(bits.trailing_zeros(rest))
					rest &= rest - 1
					adjacent[x * row + t / 64] |= 1 << uint(t % 64)
				}
			}
		}

		ins.removed = true
		merged = true
	}

	color := make([]int, count, o.allocator)
	taken := make([]u64, row, o.allocator)
	colors := 0
	slice.fill(color, -1)

	for v in 0..<count {
		if dxo_find(parent, v) != v {
			continue
		}

		if !pack {
			color[v] = colors
			colors += 1
			continue
		}

		slice.zero(taken)

		for k in 0..<row {
			rest := adjacent[v * row + k]

			for rest != 0 {
				x := dxo_find(parent, k * 64 + int(bits.trailing_zeros(rest)))
				rest &= rest - 1

				if color[x] >= 0 {
					taken[color[x] / 64] |= 1 << uint(color[x] % 64)
				}
			}
		}

		pick := 0

		for taken[pick / 64] >> uint(pick % 64) & 1 != 0 {
			pick += 1
		}

		color[v] = pick
		colors = max(colors, pick + 1)
	}

	for v in 0..<count {
		color[v] = color[dxo_find(parent, v)]

		if color[v] != v {
			renumbered = true
		}
	}

	for ins in o.ins {
		if ins.removed {
			continue
		}

		for a in 0..<ins.count {
			dxo_recolor(o, o.args[ins.first + a], color)
		}
	}

	if colors != count {
		renumbered = true
	}

	o.temps = colors
	o.words = max(1, (colors * 4 + 63) / 64)

	if !renumbered {
		return
	}

	o.live_in = dxo_remap_set(o, o.live_in, w, color)
	o.live_out = dxo_remap_set(o, o.live_out, w, color)
	o.reads = dxo_remap_set(o, o.reads, w, color)
	o.kills = dxo_remap_set(o, o.kills, w, color)
	return
}

dxo_remap_set :: proc(o: ^Dxo, set: []u64, old_words: int, color: []int) -> []u64 {
	n := len(o.ins)
	w := o.words
	out := make([]u64, n * w, o.allocator)

	for i in 0..<n {
		for k in 0..<old_words {
			rest := set[i * old_words + k]

			for rest != 0 {
				rc := k * 64 + int(bits.trailing_zeros(rest))
				rest &= rest - 1
				bit := color[rc / 4] * 4 + rc % 4
				out[i * w + bit / 64] |= 1 << uint(bit % 64)
			}
		}
	}

	return out
}

dxo_identity_copy :: proc(o: ^Dxo, ins: Dxo_Ins) -> bool {
	if ins.opcode != DX_MOV {
		return false
	}

	dst := o.ops[o.args[ins.first]]
	src := o.ops[o.args[ins.first + 1]]

	if dst.type != DXO_TEMP {
		return false
	}

	if src.type != DXO_TEMP {
		return false
	}

	if src.mods != 0 {
		return false
	}

	if src.comps != 2 {
		return false
	}

	mask := dxo_write_mask(dst)

	for c in 0..<u32(4) {
		if mask & (1 << c) != 0 && dxo_entry(src, c) != c {
			return false
		}
	}

	return true
}
dxo_recolor :: proc(o: ^Dxo, index: int, color: []int) {
	op := &o.ops[index]

	if op.type == DXO_TEMP {
		op.index[0] = u32(color[op.index[0]])
	}

	for d in 0..<int(op.dims) {
		if op.rel[d] >= 0 {
			dxo_recolor(o, op.rel[d], color)
		}
	}
}

dx_optimize :: proc(g: ^Dx) {
	c := g.c
	o := Dxo {
		allocator = c.allocator,
		temps = int(g.max_temps),
	}
	o.words = max(1, (o.temps * 4 + 63) / 64)
	o.ins = make([dynamic]Dxo_Ins, 0, len(g.code) / 4 + 8, c.allocator)
	o.args = make([dynamic]int, 0, len(g.code) / 2 + 8, c.allocator)
	o.ops = make([dynamic]Dxo_Operand, 0, len(g.code) / 2 + 8, c.allocator)
	at := 0

	for at < len(g.code) {
		token := g.code[at]
		length := int(token >> 24 & 0x7f)

		if token & 0x80000000 != 0 {
			return
		}

		if length == 0 {
			return
		}

		if dxo_class(token) == .Unknown {
			return
		}

		end := at + length
		ins := Dxo_Ins {
			opcode = token & 0x00ffffff,
			class = dxo_class(token),
			dst_count = dxo_dst_count(token),
			first = len(o.args),
		}
		at += 1

		for at < end {
			index, ok := dxo_decode_operand(&o, g.code[:end], &at)

			if !ok {
				return
			}

			append(&o.args, index)
		}

		if at != end {
			return
		}

		ins.count = len(o.args) - ins.first

		if ins.count < ins.dst_count {
			return
		}

		append(&o.ins, ins)
	}

	converged := false
	pack := false

	for pass in 0..<16 {
		dxo_compact(&o)

		if dxo_clean_flow(&o) {
			dxo_compact(&o)
		}

		if !dxo_structure(&o) {
			return
		}

		dxo_liveness(&o)

		if pass == 0 {
			dxo_split(&o)
			dxo_liveness(&o)
			pack = o.temps * len(o.ins) > 1_000_000
		}

		changed, _ := dxo_merge_color(&o, pack)
		dxo_definitions(&o)

		if dxo_remove_dead(&o) {
			changed = true
		}

		if dxo_coalesce(&o) {
			changed = true
		}

		if dxo_simplify(&o) {
			changed = true
		}

		if dxo_fuse_mad(&o) {
			changed = true
		}

		if dxo_cse(&o) {
			changed = true
		}

		if dxo_propagate_copies(&o) {
			changed = true
		}

		if !changed {
			converged = true
			break
		}
	}

	if !converged {
		dxo_compact(&o)

		if dxo_clean_flow(&o) {
			dxo_compact(&o)
		}

		if !dxo_structure(&o) {
			return
		}

		dxo_liveness(&o)
	}

	dxo_merge_color(&o, true)

	code := make([dynamic]u32, 0, len(g.code), c.allocator)

	for ins in o.ins {
		start := len(code)
		append(&code, ins.opcode)

		for a in 0..<ins.count {
			dxo_encode_operand(&o, &code, o.args[ins.first + a])
		}

		code[start] |= u32(len(code) - start) << 24
	}

	g.code = code
	g.max_temps = u32(o.temps)
}
