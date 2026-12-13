package ebk

import ct "../corner_table"
import "core:math"

// must be reasonable - difference between f32 (20 is ok) and f64 (might be
// higher)
QUANT_BITS_DEFAULT :: 16
QUANT_BITS_MAX :: 20

Quantization :: struct {
	bits:   u8,
	origin: Vector3, // bbox minimum
	step:   f32, // uniform cell size on all axes
}

// digest all points in mesh & produce good quantization
quantization_make :: proc(pos: []Vector3, bits: u8 = QUANT_BITS_DEFAULT) -> Quantization {
	assert(bits >= 1 && bits <= QUANT_BITS_MAX)
	lo := Vector3{max(f32), max(f32), max(f32)}
	hi := Vector3{-max(f32), -max(f32), -max(f32)}
	for p in pos {
		lo = {min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z)}
		hi = {max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z)}
	}
	extent := max(hi.x - lo.x, hi.y - lo.y, hi.z - lo.z)
	cells := f32((u32(1) << bits) - 1)
	step: f32 = extent / cells if extent > 0 else 1
	return {bits = bits, origin = lo, step = step}
}

// returns integer-valued floats; q[i] is in <0, 2^bits - 1>
quantize :: proc(q: Quantization, p: Vector3) -> Vector3 {
	r: Vector3
	for i in 0 ..< 3 {
		r[i] = f32(math.round((f64(p[i]) - f64(q.origin[i])) / f64(q.step)))
	}
	return r
}

dequantize :: proc(q: Quantization, v: Vector3) -> Vector3 {
	r: Vector3
	for i in 0 ..< 3 {
		r[i] = f32(f64(q.origin[i]) + f64(v[i]) * f64(q.step))
	}
	return r
}

///////////////////////

/*
What a lossless decoder must reproduce: the original connectivity with every
position passed through quantize -> dequantize. Shares c2v/op/v2c with `t`;
free only the returned .pos with destroy_quantized_reference.
*/
quantized_reference :: proc(
	t: ct.Corner_Table,
	q: Quantization,
	allocator := context.allocator,
	loc := #caller_location,
) -> ct.Corner_Table {
	ref := t
	ref.pos = make([dynamic]Vector3, len(t.pos), allocator, loc)
	for p, i in t.pos {
		ref.pos[i] = dequantize(q, quantize(q, p))
	}
	return ref
}

destroy_quantized_reference :: proc(
	ref: ^ct.Corner_Table,
	allocator := context.allocator,
	loc := #caller_location,
) {
	delete(ref.pos)
	ref.pos = nil
}
