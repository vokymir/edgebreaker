package ebk

/*
Order-0 adaptive arithmetic coding for the CLERS symbol stream.

Standard 32-bit integer arithmetic coder (Witten/Neal/Cleary style) with an
adaptive frequency model over the fixed 5-symbol alphabet (C, S, R, L, E).
Both encoder and decoder start from the same uniform model (count 1 per
symbol) and update it after each symbol, so no model is stored in the file.

The decoder knows the symbol count from the container, so no EOF symbol is
needed.
*/

ARITH_MAX_FREQ_TOTAL :: u32(1 << 14)

ARITH_MAX :: u32(0x7FFF_FFFF) // 31-bit range
ARITH_HALF :: u32(0x4000_0000)
ARITH_Q1 :: u32(0x2000_0000)
ARITH_Q3 :: u32(0x6000_0000)
ARITH_CODE_BITS :: uint(31)

operation_index :: proc(op: Operation) -> int {
	switch op {
	case .C:
		return 0
	case .S:
		return 1
	case .R:
		return 2
	case .L:
		return 3
	case .E:
		return 4
	}
	return 0
}

INDEX_OPERATION := [5]Operation{.C, .S, .R, .L, .E}

Arith_Model :: struct {
	freq:  [5]u32,
	cum:   [6]u32,
	total: u32,
}

arith_model_init :: proc(m: ^Arith_Model) {
	for i in 0 ..< 5 {
		m.freq[i] = 1
	}
	arith_model_rebuild(m)
}

arith_model_rebuild :: proc(m: ^Arith_Model) {
	m.cum[0] = 0
	for i in 0 ..< 5 {
		m.cum[i + 1] = m.cum[i] + m.freq[i]
	}
	m.total = m.cum[5]
}

arith_model_update :: proc(m: ^Arith_Model, sym: int) {
	m.freq[sym] += 1
	// Incremental cumulative update is enough (5 symbols), but rebuild is simpler.
	if m.total + 1 >= ARITH_MAX_FREQ_TOTAL {
		// Halve counts (keep at least 1) to limit denominator growth.
		for i in 0 ..< 5 {
			m.freq[i] = (m.freq[i] + 1) / 2
			if m.freq[i] == 0 {
				m.freq[i] = 1
			}
		}
	}
	arith_model_rebuild(m)
}

Arith_Bit_Writer :: struct {
	buf:     ^[dynamic]byte,
	acc:     u8,
	n:       uint,
	pending: u32,
}

arith_put_bit :: proc(w: ^Arith_Bit_Writer, bit: u32) {
	w.acc = (w.acc << 1) | u8(bit & 1)
	w.n += 1
	if w.n == 8 {
		append(w.buf, w.acc)
		w.acc = 0
		w.n = 0
	}

	opposite := u32(1 - (bit & 1))
	for _ in 0 ..< w.pending {
		w.acc = (w.acc << 1) | u8(opposite)
		w.n += 1
		if w.n == 8 {
			append(w.buf, w.acc)
			w.acc = 0
			w.n = 0
		}
	}
	w.pending = 0
}


arith_encode_symbols :: proc(
	symbols: []Operation,
	allocator := context.allocator,
	loc := #caller_location,
) -> [dynamic]byte {
	out := make([dynamic]byte, 0, max(8, len(symbols) / 2), allocator, loc)
	if len(symbols) == 0 {
		return out
	}

	model: Arith_Model
	arith_model_init(&model)

	w := Arith_Bit_Writer {
		buf = &out,
	}
	lo: u32 = 0
	hi: u32 = ARITH_MAX

	for sym in symbols {
		idx := operation_index(sym)
		range := u64(hi) - u64(lo) + 1
		hi = lo + u32((range * u64(model.cum[idx + 1])) / u64(model.total) - 1)
		lo = lo + u32((range * u64(model.cum[idx])) / u64(model.total))

		for {
			if hi < ARITH_HALF {
				arith_put_bit(&w, 0)
			} else if lo >= ARITH_HALF {
				arith_put_bit(&w, 1)
				lo -= ARITH_HALF
				hi -= ARITH_HALF
			} else if lo >= ARITH_Q1 && hi < ARITH_Q3 {
				w.pending += 1
				lo -= ARITH_Q1
				hi -= ARITH_Q1
			} else {
				break
			}
			lo = lo << 1
			hi = (hi << 1) | 1
		}

		arith_model_update(&model, idx)
	}

	// Finalize: emit a bit that distinguishes the final interval.
	w.pending += 1
	if lo < ARITH_Q1 {
		arith_put_bit(&w, 0)
	} else {
		arith_put_bit(&w, 1)
	}
	if w.n > 0 {
		append(w.buf, w.acc << (8 - w.n))
	}
	return out
}

Arith_Bit_Reader :: struct {
	data: []byte,
	pos:  int,
	acc:  u8,
	left: uint,
}

arith_get_bit :: proc(r: ^Arith_Bit_Reader) -> u32 {
	if r.left == 0 {
		if r.pos < len(r.data) {
			r.acc = r.data[r.pos]
			r.pos += 1
		} else {
			r.acc = 0
		}
		r.left = 8
	}
	r.left -= 1
	return u32((r.acc >> r.left) & 1)
}

arith_decode_symbols :: proc(
	data: []byte,
	n_symbols: int,
	allocator := context.allocator,
	loc := #caller_location,
) -> (
	out: [dynamic]Operation,
	ok: bool,
) {
	out = make([dynamic]Operation, 0, n_symbols, allocator, loc)
	if n_symbols == 0 {
		return out, true
	}

	model: Arith_Model
	arith_model_init(&model)

	r := Arith_Bit_Reader {
		data = data,
	}
	value: u32 = 0
	for _ in 0 ..< ARITH_CODE_BITS {
		value = (value << 1) | arith_get_bit(&r)
	}

	lo: u32 = 0
	hi: u32 = ARITH_MAX
	for _ in 0 ..< n_symbols {
		range := u64(hi) - u64(lo) + 1
		offset := ((u64(value) - u64(lo) + 1) * u64(model.total) - 1) / range
		if offset >= u64(model.total) {
			delete(out)
			return nil, false
		}

		idx := 0
		for idx < 4 && u64(model.cum[idx + 1]) <= offset {
			idx += 1
		}
		append(&out, INDEX_OPERATION[idx])

		hi = lo + u32((range * u64(model.cum[idx + 1])) / u64(model.total) - 1)
		lo = lo + u32((range * u64(model.cum[idx])) / u64(model.total))

		for {
			if hi < ARITH_HALF {
				// nothing
			} else if lo >= ARITH_HALF {
				value -= ARITH_HALF
				lo -= ARITH_HALF
				hi -= ARITH_HALF
			} else if lo >= ARITH_Q1 && hi < ARITH_Q3 {
				value -= ARITH_Q1
				lo -= ARITH_Q1
				hi -= ARITH_Q1
			} else {
				break
			}
			lo = lo << 1
			hi = (hi << 1) | 1
			value = (value << 1) | arith_get_bit(&r)
		}

		arith_model_update(&model, idx)
	}

	return out, true
}
