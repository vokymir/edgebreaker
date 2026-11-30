# edgebreaker

Implementation of the
[edgebreaker](https://faculty.cc.gatech.edu/~jarek/papers/EdgeBreaker.pdf)
algorithm in the [odin](https://odin-lang.org/) programming language as seminar
work for [KIV-ZPOS](https://cw.zcu.cz/predmety/kiv/zpos) and KIV-APG in WS2026.

## specs

CLI tool capable of loading
[.obj](https://en.wikipedia.org/wiki/Wavefront_.obj_file) files into in-memory
corner-table representation and compressing them into custom .ebk binary format.
Simultaneously able of loading .ebk files and decompressing them back into .obj
file format.

## layout

Each package is self-contained under `src/`:

- `src/corner_table` — mesh representation and OBJ load/save
- `src/mesh_diagnose` — mesh validation
- `src/obj` — conversions between supported mesh formats and OBJ
  - `src/obj/cmd` — the `objconv` CLI
- `src/edgebreaker` — compression, decompression, trace and runner in one package
  - `src/edgebreaker/cmd` — the `ebk` CLI, using only the runner API

The CLI and the visualizer call the same runner procedures
(`compress_file`/`decode_file`), so the workflow is independent of the command
line.

## trace

Event tracing is compile-time optional. Build with

```sh
odin build src/edgebreaker/cmd -define:TRACE=true
```

to enable `-trace:<file>` and the visualizer workflow. A normal build contains
no listener calls at all. Trace parsing/writing remains available in both
builds; the `ebk-vis` tool needs a `TRACE=true` build to produce logs to replay.
