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
- `src/ebk` — compression, decompression, trace parsing and file-level runner
  - `src/ebk/cmd` — the `ebk` CLI
- `src/ebk_vis` — visualizer library: OBJ run orchestration and trace replay
  - `src/ebk_vis/cmd` — the GUI executable
- `src/wip` — earlier visualizer prototypes, kept as reference only

The CLI and visualizer share only the small runner procedures
(`compress_file`/`decode_file`). Operation choice, output names, replay state
and UI concerns live in `ebk_vis`.

## trace

Event tracing is compile-time optional. Build with

```sh
odin build src/ebk/cmd -define:TRACE=true
odin build src/ebk_vis/cmd -define:TRACE=true
```

to enable `-trace:<file>` and the visualizer workflow. A normal build contains
no listener calls at all. Trace parsing/writing remains available in both
builds; the visualizer needs a `TRACE=true` build to produce logs to replay.
