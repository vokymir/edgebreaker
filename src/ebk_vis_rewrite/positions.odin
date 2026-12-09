package main

import ct "../corner_table"

import "core:math/linalg"

/*
Decoded positions during decompression replay.

The final mesh already holds every decoded position. A vertex is drawn at that
position once its V event has been replayed; before then it keeps a small
deterministic offset. Wrap & Zip is different: vertex copies stay detached until
a GLUE/ZIP merges their corners, and a merged group is anchored by its oldest
triangle so only the newer side moves.
*/

// Deterministic offset derived only from the vertex id, so seeking to the same
// event always produces the same picture.
jitter_offset :: proc(vertex: int, amount: f32) -> ct.Vec3 {
	if amount <= 0 || vertex < 0 {
		return {}
	}
	seed := u32(vertex) * 3 + 1
	return {
		jitter_noise(seed) * amount,
		jitter_noise(seed + 1) * amount,
		jitter_noise(seed + 2) * amount,
	}
}

jitter_noise :: proc(seed: u32) -> f32 {
	x := seed
	x = (x ~ (x >> 16)) * u32(0x7feb352d)
	x = (x ~ (x >> 15)) * u32(0x846ca68b)
	x = x ~ (x >> 16)
	return f32(x & 0xffff) / 65535.0 * 2 - 1
}

display_position :: proc(pb: ^Playback, t: ^ct.Corner_Table, vertex: int, jitter: f32) -> ct.Vec3 {
	if t == nil || vertex < 0 || vertex >= len(t.pos) {
		return {}
	}
	if pb == nil || pb.mode != .DECOMPRESS || !pb.distort_geometry {
		return t.pos[vertex]
	}
	if vertex < len(pb.vertex_done) && pb.vertex_done[vertex] {
		return t.pos[vertex]
	}
	// Wrap & Zip uses the replay group position instead of jitter; keeping the
	// true position here avoids visibly broken triangles.
	if pb.decoder == .WRAP_AND_ZIP {
		return t.pos[vertex]
	}
	return t.pos[vertex] + jitter_offset(vertex, jitter)
}

// Displayed position of a triangle corner. Only Wrap & Zip has per-corner
// identity; every other mode shares the vertex position.
wrap_corner_position :: proc(pb: ^Playback, t: ^ct.Corner_Table, corner: int, jitter: f32) -> ct.Vec3 {
	if t == nil || corner < 0 || corner >= len(t.c2v) {
		return {}
	}
	vertex := int(t.c2v[corner])
	if pb == nil ||
	   pb.mode != .DECOMPRESS ||
	   pb.decoder != .WRAP_AND_ZIP ||
	   !pb.distort_geometry {
		return display_position(pb, t, vertex, jitter)
	}
	// During geometry the connectivity shape must not jump at the phase
	// boundary: keep peeling until each vertex is snapped by a V event.
	if pb.phase != .CONNECTIVITY && pb.phase != .GEOMETRY {
		return display_position(pb, t, vertex, jitter)
	}
	return wrap_corner_group_position(pb, t, corner, jitter, 0)
}

triangle_positions :: proc(
	pb: ^Playback,
	t: ^ct.Corner_Table,
	triangle: int,
	jitter: f32,
) -> (
	a, b, c: ct.Vec3,
	ok: bool,
) {
	if t == nil {
		return
	}
	corner := triangle * 3
	if triangle < 0 || corner + 2 >= len(t.c2v) {
		return
	}
	va, vb, vc := t.c2v[corner], t.c2v[corner + 1], t.c2v[corner + 2]
	if int(va) < 0 ||
	   int(vb) < 0 ||
	   int(vc) < 0 ||
	   int(va) >= len(t.pos) ||
	   int(vb) >= len(t.pos) ||
	   int(vc) >= len(t.pos) {
		return
	}
	return wrap_corner_position(pb, t, corner, jitter),
		wrap_corner_position(pb, t, corner + 1, jitter),
		wrap_corner_position(pb, t, corner + 2, jitter),
		true
}

/*
The peel offset walks merged corner groups, so without a cache the cost is
exponential in the number of merged triangles. Cache each corner for the current
playback state; `state_serial` changes on every replayed event.
*/
wrap_corner_group_position :: proc(
	pb: ^Playback,
	t: ^ct.Corner_Table,
	corner: int,
	jitter: f32,
	depth: int,
) -> ct.Vec3 {
	if t == nil || corner < 0 || corner >= len(t.c2v) {
		return {}
	}
	ensure_corner_position_cache(pb, t, jitter)
	if depth <= 64 {
		switch pb.corner_pos_state[corner] {
		case 2:
			return pb.corner_pos_cache[corner]
		case 1:
			// A merge cycle cannot be peeled forever; use the unpeeled base.
			return wrap_corner_plain_position(t, corner)
		}
		pb.corner_pos_state[corner] = 1
	}
	position := wrap_corner_group_position_uncached(pb, t, corner, jitter, depth)
	if depth <= 64 {
		pb.corner_pos_cache[corner] = position
		pb.corner_pos_state[corner] = 2
	}
	return position
}

ensure_corner_position_cache :: proc(pb: ^Playback, t: ^ct.Corner_Table, jitter: f32) {
	if pb == nil || t == nil {
		return
	}
	if pb.corner_pos_serial == pb.state_serial &&
	   pb.corner_pos_jitter == jitter &&
	   pb.corner_pos_mesh == t &&
	   len(pb.corner_pos_cache) == len(t.c2v) &&
	   len(pb.corner_pos_state) == len(t.c2v) {
		return
	}
	resize(&pb.corner_pos_cache, len(t.c2v))
	resize(&pb.corner_pos_state, len(t.c2v))
	for &state in pb.corner_pos_state {
		state = 0
	}
	pb.corner_pos_serial = pb.state_serial
	pb.corner_pos_jitter = jitter
	pb.corner_pos_mesh = t
}

wrap_corner_plain_position :: proc(t: ^ct.Corner_Table, corner: int) -> ct.Vec3 {
	if t == nil || corner < 0 || corner >= len(t.c2v) {
		return {}
	}
	vertex := int(t.c2v[corner])
	if vertex < 0 || vertex >= len(t.pos) {
		return {}
	}
	return t.pos[vertex]
}

wrap_corner_group_position_uncached :: proc(
	pb: ^Playback,
	t: ^ct.Corner_Table,
	corner: int,
	jitter: f32,
	depth: int,
) -> ct.Vec3 {
	if t == nil || corner < 0 || corner >= len(t.c2v) {
		return {}
	}
	if depth > 64 {
		return wrap_corner_plain_position(t, corner)
	}
	root := corner_group_root(pb, corner)
	if root < 0 || root >= len(t.c2v) {
		root = corner
	}
	vertex := int(t.c2v[corner])
	if vertex < 0 || vertex >= len(t.pos) {
		vertex = int(t.c2v[root])
	}
	if vertex < 0 || vertex >= len(t.pos) {
		return {}
	}
	if vertex < len(pb.vertex_done) && pb.vertex_done[vertex] {
		return t.pos[vertex]
	}
	base := t.pos[vertex]
	if root % 3 != 0 {
		return base
	}
	c := ct.Corner(root)
	root_vertex := int(t.c2v[root])
	if root_vertex < 0 || root_vertex >= len(t.pos) {
		return base
	}
	root_base := t.pos[root_vertex]
	gate_next := wrap_corner_group_position(pb, t, int(ct.next(c)), jitter, depth + 1)
	gate_prev := wrap_corner_group_position(pb, t, int(ct.prev(c)), jitter, depth + 1)
	gate_mid := (gate_next + gate_prev) * 0.5
	away := root_base - gate_mid
	away_len := linalg.length(away)
	if away_len > 0.000001 {
		away = away / away_len
	} else {
		normal := linalg.cross(gate_next - root_base, gate_prev - root_base)
		normal_len := linalg.length(normal)
		away = normal / normal_len if normal_len > 0.000001 else ct.Vec3{0, 1, 0}
	}
	gate_len := linalg.length(gate_next - gate_prev)
	peel := clamp(gate_len * 0.18, max(jitter * 0.05, 0.008), max(jitter * 0.18, 0.02))
	return base + away * peel
}
