package main

import "core:path/filepath"
import "core:strings"

/**************************** SUPPORTED FORMATS *******************************/

Format :: enum {
	OBJ,
	SIMPLE_EBK,
	EBK,
}

Format_Info :: struct {
	extension:        string,
	description:      string,
	operation_encode: bool,
	default_pair:     Format,
}

FORMAT_INFO := [3]Format_Info {
	{".obj", "Uncompressed mesh", true, .SIMPLE_EBK},
	{".simple.ebk", "Human-readable compressed mesh", false, .OBJ},
	{".ebk", "Compressed mesh", false, .OBJ},
}

format_info :: proc(format: Format) -> Format_Info {
	return FORMAT_INFO[int(format)]
}

format_extension :: proc(format: Format) -> string {
	return format_info(format).extension
}

/*
Match the compound `.simple.ebk` extension first, then fall back to the last
extension only. Using `long_ext` for everything would reject names such as
`mesh.out.obj` and accept them only when they have exactly one dot.
*/
format_from_filename :: proc(filename: string) -> (Format, bool) {
	compound := filepath.long_ext(filename)
	if strings.equal_fold(compound, format_info(.SIMPLE_EBK).extension) {
		return .SIMPLE_EBK, true
	}

	extension := filepath.ext(filename)
	for format in Format {
		if format == .SIMPLE_EBK {
			continue
		}
		if strings.equal_fold(extension, format_info(format).extension) {
			return format, true
		}
	}

	return .OBJ, false
}
