package cmd

import ct "../../pkg/corner_table"
import eb "../../pkg/edgebreaker"
import runner "../../pkg/runner"
import "core:flags"
import "core:fmt"
import "core:log"
import "core:os"
import "core:path/filepath"
import "core:strings"

/********************************* RETURN CODES *******************************/

Error :: enum u8 {
	OK                                 = 0,
	DONE                               = 1,
	INVALID_INPUT_FILE                 = 2,
	INVALID_OUTPUT_FILE_COMPLETELY     = 3,
	INVALID_OUTPUT_FILE_FOR_INPUT_FILE = 4,
	CANNOT_LOAD_FILE                   = 5,
	COMPRESSION_FAILED                 = 6,
	FAILED_WRITE                       = 7,
	DECOMPRESSION_FAILED               = 8,
}

/********************************** CLI OPTIONS *******************************/

Options :: struct {
	input:        string `args:"pos=0" usage:"Input file to (de)compress,
  supported formats can be view via -formats."`,
	output:       string `args:"name=out" usage:"Optional output file path."`,
	vertex_codec: eb.Vertex_Codec_Kind `args:"name=codec" usage:"Optional vertex codec selection, see -codecs.
  (only for compression, in .ebk file the codec is already selected.)"`,
	decoder:      eb.Decoder_Kind `args:"name=decoder" usage:"Optional decoder selection, see -decoders.
  (only for decompression.)"`,
	formats:      bool `args:"name=formats" usage:"List supported file formats."`,
	codecs:       bool `args:"name=codecs" usage:"List available vertex codecs."`,
	decoders:     bool `args:"name=decoders" usage:"List available decoders."`,
	trace:        string `args:"name=trace" usage:"Optional path for a step-by-step event trace log."`,
}

/******************************** PROCS ***************************************/

main :: proc() {
	context.logger = log.create_console_logger()
	defer log.destroy_console_logger(context.logger)
	opt: Options
	flags.parse_or_exit(&opt, os.args)

	output_allocated := opt.output == "" // validate_options will allocate it
	defer if output_allocated {
		delete(opt.output)
	}

	err := validate_options(&opt)
	if err == .DONE {
		return
	}
	if err != .OK {
		os.exit(int(err))
	}

	f, _ := format_from_filename(opt.input) // opt.input validated before
	switch f {
	case .OBJ:
		err = handle_encode(opt)
	case .EBK:
		fallthrough
	// fallthrough // use here after is implemented
	case .SIMPLE_EBK:
		err = handle_decode(opt)
	}

	if err != .OK {
		os.exit(int(err))
	}
}

validate_options :: proc(opt: ^Options) -> Error {
	if opt.formats || opt.codecs || opt.decoders { 	// user wants to know about something
		if opt.formats {print_formats()}
		if opt.codecs {print_codecs()}
		if opt.decoders {print_decoders()}
		return .DONE
	}

	if opt.input == "" { 	// no input file given
		flags.write_usage(os.to_stream(os.stdout), typeid_of(Options), os.args[0])
		return .DONE
	}

	input_format, inp_ok := format_from_filename(opt.input)
	if !inp_ok { 	// unsupported input file
		fmt.print("invalid input file format")
		return .INVALID_INPUT_FILE
	}
	inp_info := format_info(input_format)

	if opt.output == "" { 	// set default output path next to the input file
		dir := filepath.dir(opt.input) // may alias opt.input, do not delete

		name := strings.concatenate(
			{filepath.short_stem(opt.input), format_info(inp_info.default_pair).extension},
		)
		defer delete(name)

		p, _ := filepath.join({dir, name}) // allocates its own result
		opt.output = p
	}

	output_format, out_ok := format_from_filename(opt.output)
	if !out_ok {
		fmt.print("invalid output file format", output_format, opt.output)
		return .INVALID_OUTPUT_FILE_COMPLETELY
	}
	out_info := format_info(output_format)

	if inp_info.operation_encode == out_info.operation_encode {
		fmt.print("input file cannot be converted to specified output file")
		return .INVALID_OUTPUT_FILE_FOR_INPUT_FILE
	}

	return .OK
}

/************************************ INFO PRINTS *****************************/

print_formats :: proc() {
	fmt.println("Supported formats:")
	fmt.println("")

	fmt.printf("  %-14s %-38s %-10s %s\n", "EXTENSION", "DESCRIPTION", "OPERATION", "DEFAULT PAIR")

	fmt.printf("  %s\n", strings.repeat("-", 78))

	for format in Format {
		info := format_info(format)

		operation := "Decode"
		if info.operation_encode {
			operation = "Encode"
		}

		pair := format_extension(info.default_pair)

		fmt.printf("  %-14s %-38s %-10s %s\n", info.extension, info.description, operation, pair)
	}
}

print_codecs :: proc() {
	fmt.println("Vertex codecs (-codec <name>, compression only):")
	for kind in eb.Vertex_Codec_Kind {
		info := eb.vertex_codec_info(kind)
		is_default := kind == eb.Vertex_Codec_Kind(0)

		fmt.printfln("  %v%s", kind, " (default)" if is_default else "")
		fmt.printfln("      %s", info.summary)
		fmt.printfln("      %s", info.notes)
	}
}

print_decoders :: proc() {
	fmt.println("Decoders (-decoder <name>, decompression only):")
	for kind in eb.Decoder_Kind {
		info := eb.decoder_info(kind)
		is_default := kind == eb.Decoder_Kind(0)

		fmt.printfln("  %v%s", kind, " (default)" if is_default else "")
		fmt.printfln("      %s", info.summary)
		fmt.printfln("      %s", info.notes)
	}
}

/********************************* ACTUAL HANDLERS ****************************/

handle_encode :: proc(opt: Options) -> Error {
	return to_error(runner.compress_file(opt.input, opt.output, opt.vertex_codec, opt.trace), opt)
}

handle_decode :: proc(opt: Options) -> Error {
	table: ct.Corner_Table
	ct.init(&table)
	defer ct.destroy(&table)

	if step_err := runner.decode_file(opt.input, &table, opt.decoder, opt.trace);
	   step_err != .NONE {
		return to_error(step_err, opt)
	}

	if !ct.save(table, opt.output) {
		log.fatal("failed write to file", opt.output)
		return .FAILED_WRITE
	}

	return .OK
}

// the runner never logs, reporting is the CLI's job
to_error :: proc(e: runner.Step_Error, opt: Options) -> Error {
	switch e {
	case .NONE:
		return .OK
	case .CANNOT_LOAD:
		log.fatal("cannot load file", opt.input)
		return .CANNOT_LOAD_FILE
	case .CANNOT_OPEN_TRACE:
		log.fatal("cannot open trace file", opt.trace)
		return .FAILED_WRITE
	case .COMPRESSION_FAILED:
		log.fatal("compression failed")
		return .COMPRESSION_FAILED
	case .DECOMPRESSION_FAILED:
		log.fatal("decompression failed")
		return .DECOMPRESSION_FAILED
	case .FAILED_WRITE:
		log.fatal("failed write to file", opt.output)
		return .FAILED_WRITE
	}
	return .OK
}
