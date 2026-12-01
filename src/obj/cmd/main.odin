package main

import obj ".."

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"

main :: proc() {
	args := os.args[1:]
	if len(args) == 0 {
		usage()
		return
	}

	out := ""
	inputs: [dynamic]string
	defer delete(inputs)

	for i := 0; i < len(args); i += 1 {
		switch args[i] {
		case "-h", "--help":
			usage()
			return
		case "-o", "--out":
			i += 1
			if i >= len(args) {
				die("%s needs a value", args[i-1])
			}
			out = args[i]
		case:
			append(&inputs, args[i])
		}
	}

	if len(inputs) == 0 {
		die("no input file")
	}
	if out != "" && len(inputs) != 1 {
		die("-o works with exactly one input file")
	}

	for src in inputs {
		dst := out
		if dst == "" {
			name := strings.concatenate({filepath.short_stem(src), ".obj"})
			defer delete(name)
			d, err := filepath.join({filepath.dir(src), name})
			if err != nil {
				die("cannot build output path for %s", src)
			}
			dst = d
			defer delete(d)
		}

		if err := obj.convert_file(src, dst); err != .None {
			die("%s: %v", src, err)
		}
		fmt.println(dst)
	}
}

usage :: proc() {
	fmt.println(
		"usage: objconv [-o out.obj] input.stx [input.stx ...]\n" +
		"Convert STX mesh files to Wavefront OBJ.",
	)
}

die :: proc(format: string, args: ..any) {
	fmt.eprintf("objconv: ")
	fmt.eprintf(format, ..args)
	fmt.eprintln()
	os.exit(1)
}
