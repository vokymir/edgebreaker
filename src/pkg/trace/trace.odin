/*
Event trace format shared by the edgebreaker core and the visualizer.

The core emits small, typed events through a Listener. The listener implementation
turns them into one human readable line per event. The visualizer reads those
lines back with `parse`. Keeping the format in one package avoids a second,
silently diverging parser in the UI.

Example lines:

    # ebk trace v1
    MODE COMPRESS
    PHASE CONNECTIVITY
    DEF TABLE STACK DYN
    T 1 S
    PUSH STACK 7
    POP STACK 7
    V 3 0.1 0.2 0.3
    DONE

Lines starting with '#' are comments. Unknown lines are reported as issues
instead of aborting playback.
*/
package trace

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"

VERSION_LINE :: "# ebk trace v1"

Kind :: enum u8 {
	HEADER,
	MODE,
	SOURCE,
	CODEC,
	DECODER,
	TRIANGLES,
	COMPONENTS,
	PHASE,
	DEF_TABLE,
	SET_TABLE,
	PUSH,
	POP,
	T,
	V,
	GATE,
	GLUE,
	ZIP,
	COMPONENT,
	HOLE,
	TOPOLOGY,
	MARK,
	VID,
	TRI,
	NOTE,
	DONE,
}

Mode :: enum u8 {
	UNKNOWN,
	COMPRESS,
	DECOMPRESS,
}

Phase :: enum u8 {
	NONE,
	CONNECTIVITY,
	GEOMETRY,
}

/*
Generic event payload.

Not every field is meaningful for every kind; unused fields stay at zero so
events are cheap to construct at call sites. `text` and `extra` are borrowed
strings: listeners are expected to consume/format an event synchronously.
*/
Event :: struct {
	kind:  Kind,
	phase: Phase,
	a:     int,
	b:     int,
	c:     int,
	d:     int,
	// 'C', 'L', 'R', 'S' or 'E' for T events.
	symbol: u8,
	// Table name, phase/mode name, mark name, free-form note, ...
	text: string,
	// "DYN" / "N" for DEF_TABLE, side for TOPOLOGY, ...
	extra: string,
	pos:   [3]f32,
	// 1-based line number in the source log, 0 for events created directly.
	line: int,
}

Event_Callback :: #type proc(user_data: rawptr, ev: Event)

Listener :: struct {
	user_data: rawptr,
	on_event:  Event_Callback,
}

emit :: #force_inline proc(l: Listener, ev: Event) {
	if l.on_event != nil {
		l.on_event(l.user_data, ev)
	}
}

/******************************* Formatting **********************************/

kind_name :: proc(k: Kind) -> string {
	switch k {
	case .HEADER:     return "#"
	case .MODE:       return "MODE"
	case .SOURCE:     return "SOURCE"
	case .CODEC:      return "CODEC"
	case .DECODER:    return "DECODER"
	case .TRIANGLES:  return "TRIANGLES"
	case .COMPONENTS: return "COMPONENTS"
	case .PHASE:      return "PHASE"
	case .DEF_TABLE:  return "DEF TABLE"
	case .SET_TABLE:  return "SET TABLE"
	case .PUSH:       return "PUSH"
	case .POP:        return "POP"
	case .T:          return "T"
	case .V:          return "V"
	case .GATE:       return "GATE"
	case .GLUE:       return "GLUE"
	case .ZIP:        return "ZIP"
	case .COMPONENT:  return "COMPONENT"
	case .HOLE:       return "HOLE"
	case .TOPOLOGY:   return "TOPO"
	case .MARK:       return "MARK"
	case .VID:        return "VID"
	case .TRI:        return "TRI"
	case .NOTE:       return "NOTE"
	case .DONE:       return "DONE"
	}
	return "NOTE"
}

mode_name :: proc(m: Mode) -> string {
	switch m {
	case .COMPRESS:   return "COMPRESS"
	case .DECOMPRESS: return "DECOMPRESS"
	case .UNKNOWN:    return "UNKNOWN"
	}
	return "UNKNOWN"
}

phase_name :: proc(p: Phase) -> string {
	switch p {
	case .CONNECTIVITY: return "CONNECTIVITY"
	case .GEOMETRY:     return "GEOMETRY"
	case .NONE:         return "NONE"
	}
	return "NONE"
}

mode_from_string :: proc(s: string) -> Mode {
	switch s {
	case "COMPRESS":   return .COMPRESS
	case "DECOMPRESS": return .DECOMPRESS
	case:              return .UNKNOWN
	}
}

phase_from_string :: proc(s: string) -> Phase {
	switch s {
	case "CONNECTIVITY": return .CONNECTIVITY
	case "GEOMETRY":     return .GEOMETRY
	case:                return .NONE
	}
}

/*
Format one event as a log line. Uses the temp allocator, so callers should
write the result immediately (which is exactly what Writer does).
*/
format :: proc(ev: Event) -> string {
	symbol := rune(ev.symbol)
	if symbol == 0 {
		symbol = '?'
	}

	switch ev.kind {
	case .HEADER:
		return VERSION_LINE
	case .MODE:
		return fmt.tprintf("MODE %s", mode_name(mode_from_string(ev.text)))
	case .SOURCE, .CODEC, .DECODER, .PHASE, .NOTE:
		return fmt.tprintf("%s %s", kind_name(ev.kind), ev.text)
	case .TRIANGLES, .COMPONENTS:
		return fmt.tprintf("%s %d", kind_name(ev.kind), ev.a)
	case .DEF_TABLE:
		if ev.extra == "DYN" {
			return fmt.tprintf("DEF TABLE %s DYN", ev.text)
		}
		return fmt.tprintf("DEF TABLE %s %d", ev.text, ev.a)
	case .SET_TABLE:
		return fmt.tprintf("SET TABLE %s %d %d", ev.text, ev.a, ev.b)
	case .PUSH, .POP:
		return fmt.tprintf("%s %s %d", kind_name(ev.kind), ev.text, ev.a)
	case .T:
		return fmt.tprintf("T %d %c", ev.a, symbol)
	case .V:
		return fmt.tprintf(
			"V %d %.5f %.5f %.5f",
			ev.a,
			f64(ev.pos[0]),
			f64(ev.pos[1]),
			f64(ev.pos[2]),
		)
	case .GATE, .GLUE, .VID, .TRI:
		return fmt.tprintf("%s %d %d", kind_name(ev.kind), ev.a, ev.b)
	case .ZIP:
		return fmt.tprintf("ZIP %d %d %d", ev.a, ev.b, ev.c)
	case .COMPONENT:
		return fmt.tprintf("COMPONENT %d %d", ev.a, ev.b)
	case .HOLE:
		return fmt.tprintf("HOLE %d %d", ev.a, ev.b)
	case .TOPOLOGY:
		return fmt.tprintf("TOPO %d %d %s %d", ev.a, ev.b, ev.extra, ev.c)
	case .MARK:
		return fmt.tprintf("MARK %d %s", ev.a, ev.text)
	case .DONE:
		return "DONE"
	}
	return fmt.tprintf("NOTE %s", ev.text)
}

/*
Short human readable description used by the visualizer. Unlike `format`, this
is not meant to be parsed; it adds context such as table names and symbols.
*/
summary :: proc(ev: Event) -> string {
	switch ev.kind {
	case .T:
		return fmt.tprintf("triangle %d -> %c", ev.a, ev.symbol == 0 ? '?' : rune(ev.symbol))
	case .V:
		return fmt.tprintf("vertex %d", ev.a)
	case .PUSH:
		return fmt.tprintf("push %s <- %d", ev.text, ev.a)
	case .POP:
		return fmt.tprintf("pop %s -> %d", ev.text, ev.a)
	case .SET_TABLE:
		return fmt.tprintf("%s[%d] = %d", ev.text, ev.a, ev.b)
	case .DEF_TABLE:
		return fmt.tprintf("define %s (dynamic)", ev.text) if ev.extra == "DYN" else fmt.tprintf("define %s [%d]", ev.text, ev.a)
	case .GLUE:
		return fmt.tprintf("glue corners %d <-> %d", ev.a, ev.b)
	case .ZIP:
		return fmt.tprintf("zip %d <-> %d, next %d", ev.a, ev.b, ev.c)
	case .TOPOLOGY:
		return fmt.tprintf("topology S%d -> %d (%s), hole %d", ev.a, ev.b, ev.extra, ev.c)
	case .MARK:
		return fmt.tprintf("vertex %d = %s", ev.a, ev.text)
	case .VID:
		return fmt.tprintf("corner %d = vertex %d", ev.a, ev.b)
	case .TRI:
		return fmt.tprintf("step %d = triangle %d", ev.a, ev.b / 3)
	case .COMPONENT:
		return fmt.tprintf("component %d (boundary %d)", ev.a, ev.b)
	case .HOLE:
		return fmt.tprintf("hole at corner %d, length %d", ev.a, ev.b)
	case .PHASE:
		return fmt.tprintf("phase %s", ev.text)
	case .DECODER:
		return fmt.tprintf("decoder %s", ev.text)
	case .CODEC:
		return fmt.tprintf("codec %s", ev.text)
	case .MODE:
		return fmt.tprintf("mode %s", ev.text)
	case .SOURCE:
		return fmt.tprintf("source %s", ev.text)
	case .TRIANGLES:
		return fmt.tprintf("%d triangles", ev.a)
	case .COMPONENTS:
		return fmt.tprintf("%d components", ev.a)
	case .GATE:
		return fmt.tprintf("gate %d at corner %d", ev.a, ev.b)
	case .DONE:
		return "finished"
	case .NOTE:
		return ev.text
	case .HEADER:
		return "trace header"
	}
	return kind_name(ev.kind)
}

/********************************* Writer ************************************/

Writer :: struct {
	f:     ^os.File,
	ok:    bool,
	lines: int,
}

open_writer :: proc(path: string) -> (w: Writer, err: os.Error) {
	f, oerr := os.open(path, os.File_Flags{.Write, .Create, .Trunc})
	if oerr != nil {
		return {}, oerr
	}
	return {f = f, ok = true}, nil
}

close_writer :: proc(w: ^Writer) {
	if w == nil || w.f == nil {
		return
	}
	os.close(w.f)
	w.f = nil
	w.ok = false
}

write_line :: proc(w: ^Writer, line: string) -> bool {
	if w == nil || w.f == nil || !w.ok {
		return false
	}
	if _, err := os.write_string(w.f, line); err != nil {
		w.ok = false
		return false
	}
	if _, err := os.write_string(w.f, "\n"); err != nil {
		w.ok = false
		return false
	}
	w.lines += 1
	return true
}

write_event :: proc(w: ^Writer, ev: Event) -> bool {
	return write_line(w, format(ev))
}

/*
Callback suitable for `Listener.on_event`; `user_data` must be a ^Writer.
*/
write_callback :: proc(user_data: rawptr, ev: Event) {
	if user_data == nil {
		return
	}
	w := cast(^Writer)user_data
	_ = write_event(w, ev)
}

/*
Write the file version and source path. The core algorithm emits its own MODE,
phase and event lines, so no mode is written here.
*/
write_start :: proc(w: ^Writer, source: string) -> bool {
	if !write_line(w, VERSION_LINE) {
		return false
	}
	return write_event(w, {kind = .SOURCE, text = source})
}

/*
Write a self-contained header. Kept for callers that do not drive an algorithm
through a listener (mostly tests and external producers).
*/
write_header :: proc(w: ^Writer, mode: Mode, source: string) -> bool {
	if !write_start(w, source) {
		return false
	}
	return write_event(w, {kind = .MODE, text = mode_name(mode)})
}

/********************************* Parser ************************************/

Log :: struct {
	events:     []Event,
	lines:      [dynamic]string,
	issues:     [dynamic]string,
	mode:       Mode,
	source:     string,
	codec:      string,
	decoder:    string,
	triangles:  int,
	components: int,
}

destroy_log :: proc(log: ^Log, allocator := context.allocator, loc := #caller_location) {
	if log == nil {
		return
	}
	for ev in log.events {
		delete_field(ev.text, allocator, loc)
		if ev.kind == .TOPOLOGY {
			delete_field(ev.extra, allocator, loc)
		}
	}
	for line in log.lines {
		delete_field(line, allocator, loc)
	}
	for issue in log.issues {
		delete_field(issue, allocator, loc)
	}
	delete(log.events, allocator, loc)
	delete(log.lines, loc)
	delete(log.issues, loc)
	log^ = {}
}

parse :: proc(data: []byte, allocator := context.allocator, loc := #caller_location) -> Log {
	log: Log
	log.issues = make([dynamic]string, 0, 4, allocator, loc)

	lines, err := strings.split_lines(string(data), allocator, loc)
	if err != nil {
		append(&log.issues, clone_field("cannot split log into lines", allocator, loc), loc)
		return log
	}
	defer delete(lines, allocator, loc)

	events := make([dynamic]Event, 0, len(lines), allocator, loc)
	current_phase := Phase.NONE

	for line, line_index in lines {
		if len(line) == 0 || line[0] == '#' {
			continue
		}

		fields, ferr := strings.fields(line, context.temp_allocator, loc)
		if ferr != nil || len(fields) == 0 {
			continue
		}
		defer delete(fields, context.temp_allocator, loc)

		append(&log.lines, clone_field(line, allocator, loc), loc)
		ev := Event{phase = current_phase, line = line_index + 1}
		head := fields[0]

		switch head {
		case "MODE":
			if len(fields) < 2 {
				issue(&log, line_index, "MODE without value", allocator, loc)
				continue
			}
			log.mode = mode_from_string(fields[1])
			ev.kind = .MODE
			ev.text = clone_field(fields[1], allocator, loc)

		case "SOURCE":
			ev.kind = .SOURCE
			ev.text = join_from(fields, 1, allocator, loc)

		case "CODEC":
			ev.kind = .CODEC
			ev.text = join_from(fields, 1, allocator, loc)
			log.codec = ev.text

		case "DECODER":
			ev.kind = .DECODER
			ev.text = join_from(fields, 1, allocator, loc)
			log.decoder = ev.text

		case "TRIANGLES", "COMPONENTS":
			ev.kind = head == "TRIANGLES" ? .TRIANGLES : .COMPONENTS
			ev.a = parse_field_int(fields, 1, &log, line_index, allocator, loc)
			if ev.kind == .TRIANGLES {
				log.triangles = ev.a
			} else {
				log.components = ev.a
			}

		case "PHASE":
			if len(fields) < 2 {
				issue(&log, line_index, "PHASE without value", allocator, loc)
				continue
			}
			current_phase = phase_from_string(fields[1])
			ev.kind = .PHASE
			ev.text = clone_field(fields[1], allocator, loc)

		case "DEF":
			// DEF TABLE <name> DYN | DEF TABLE <name> <length>
			if len(fields) < 4 || fields[1] != "TABLE" {
				issue(&log, line_index, "malformed DEF TABLE line", allocator, loc)
				continue
			}
			ev.kind = .DEF_TABLE
			ev.text = clone_field(fields[2], allocator, loc)
			if fields[3] == "DYN" {
				ev.extra = "DYN"
			} else {
				length, ok := strconv.parse_int(fields[3])
				if !ok {
					issue(&log, line_index, "bad table length", allocator, loc)
				}
				ev.a = length
				ev.extra = "N"
			}

		case "SET":
			// SET TABLE <name> <index> <value>
			if len(fields) < 5 || fields[1] != "TABLE" {
				issue(&log, line_index, "malformed SET TABLE line", allocator, loc)
				continue
			}
			ev.kind = .SET_TABLE
			ev.text = clone_field(fields[2], allocator, loc)
			ev.a = parse_field_int(fields, 3, &log, line_index, allocator, loc)
			ev.b = parse_field_int(fields, 4, &log, line_index, allocator, loc)

		case "PUSH", "POP":
			if len(fields) < 3 {
				issue(&log, line_index, "malformed stack line", allocator, loc)
				continue
			}
			ev.kind = head == "PUSH" ? .PUSH : .POP
			ev.text = clone_field(fields[1], allocator, loc)
			ev.a = parse_field_int(fields, 2, &log, line_index, allocator, loc)

		case "T":
			if len(fields) < 3 {
				issue(&log, line_index, "malformed T line", allocator, loc)
				continue
			}
			ev.kind = .T
			ev.a = parse_field_int(fields, 1, &log, line_index, allocator, loc)
			ev.symbol = symbol_byte(fields[2][0])

		case "V":
			if len(fields) < 5 {
				issue(&log, line_index, "malformed V line", allocator, loc)
				continue
			}
			ev.kind = .V
			ev.a = parse_field_int(fields, 1, &log, line_index, allocator, loc)
			for i in 0 ..< 3 {
				value, ok := strconv.parse_f32(fields[2 + i])
				if !ok {
					issue(&log, line_index, "malformed V position", allocator, loc)
				}
				ev.pos[i] = value
			}

		case "GATE", "GLUE", "VID", "TRI":
			ev.kind = head == "GATE" ? .GATE : head == "GLUE" ? .GLUE : head == "VID" ? .VID : .TRI
			ev.a = parse_field_int(fields, 1, &log, line_index, allocator, loc)
			ev.b = parse_field_int(fields, 2, &log, line_index, allocator, loc)

		case "ZIP":
			ev.kind = .ZIP
			ev.a = parse_field_int(fields, 1, &log, line_index, allocator, loc)
			ev.b = parse_field_int(fields, 2, &log, line_index, allocator, loc)
			ev.c = parse_field_int(fields, 3, &log, line_index, allocator, loc)

		case "COMPONENT", "HOLE":
			ev.kind = head == "COMPONENT" ? .COMPONENT : .HOLE
			ev.a = parse_field_int(fields, 1, &log, line_index, allocator, loc)
			ev.b = parse_field_int(fields, 2, &log, line_index, allocator, loc)

		case "TOPO":
			if len(fields) < 5 {
				issue(&log, line_index, "malformed TOPO line", allocator, loc)
				continue
			}
			ev.kind = .TOPOLOGY
			ev.a = parse_field_int(fields, 1, &log, line_index, allocator, loc)
			ev.b = parse_field_int(fields, 2, &log, line_index, allocator, loc)
			ev.extra = clone_field(fields[3], allocator, loc)
			ev.c = parse_field_int(fields, 4, &log, line_index, allocator, loc)

		case "MARK":
			if len(fields) < 3 {
				issue(&log, line_index, "malformed MARK line", allocator, loc)
				continue
			}
			ev.kind = .MARK
			ev.a = parse_field_int(fields, 1, &log, line_index, allocator, loc)
			ev.text = clone_field(fields[2], allocator, loc)

		case "NOTE":
			ev.kind = .NOTE
			ev.text = join_from(fields, 1, allocator, loc)

		case "DONE":
			ev.kind = .DONE

		case:
			issue(&log, line_index, fmt.tprintf("unknown event '%s'", head), allocator, loc)
			continue
		}

		append(&events, ev, loc)
	}

	log.events = events[:]
	return log
}

load :: proc(path: string, allocator := context.allocator, loc := #caller_location) -> (Log, bool) {
	data, ferr := os.read_entire_file_from_path(path, allocator, loc)
	if ferr != nil {
		log: Log
		log.issues = make([dynamic]string, 0, 1, allocator, loc)
		append(&log.issues, clone_field(fmt.tprintf("cannot read %s: %v", path, ferr), allocator, loc), loc)
		return log, false
	}
	defer delete(data, allocator, loc)
	return parse(data, allocator, loc), true
}

symbol_byte :: proc(c: u8) -> u8 {
	switch c {
	case 'C', 'L', 'R', 'S', 'E':
		return c
	case 'c', 'l', 'r', 's', 'e':
		return c - 32
	case:
		return 0
	}
}

clone_field :: proc(s: string, allocator := context.allocator, loc := #caller_location) -> string {
	value, err := strings.clone(s, allocator, loc)
	return err == nil ? value : ""
}

delete_field :: proc(s: string, allocator := context.allocator, loc := #caller_location) {
	if s != "" {
		delete(s, allocator, loc)
	}
}

join_from :: proc(fields: []string, start: int, allocator := context.allocator, loc := #caller_location) -> string {
	if start >= len(fields) {
		return ""
	}
	return strings.join(fields[start:], " ", allocator, loc) or_else ""
}

parse_field_int :: proc(
	fields: []string,
	index: int,
	log: ^Log,
	line_index: int,
	allocator := context.allocator,
	loc := #caller_location,
) -> int {
	if index >= len(fields) {
		issue(log, line_index, "missing integer field", allocator, loc)
		return 0
	}
	value, ok := strconv.parse_int(fields[index])
	if !ok {
		issue(log, line_index, fmt.tprintf("bad integer '%s'", fields[index]), allocator, loc)
		return 0
	}
	return value
}

issue :: proc(
	log: ^Log,
	line_index: int,
	message: string,
	allocator := context.allocator,
	loc := #caller_location,
) {
	append(&log.issues, clone_field(fmt.tprintf("line %d: %s", line_index + 1, message), allocator, loc), loc)
}
