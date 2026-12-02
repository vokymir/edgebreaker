# Agent Instructions

## Project

Odin implementation of Edgebreaker compression/decompression plus a Raylib/Raygui
visualizer.

- `src/ebk` — codec, decoders and trace format.
- `src/ebk_vis` — replay model and GUI executable (`src/ebk_vis/cmd`).
- `src/corner_table` — corner-table mesh and OBJ I/O.

## Build and verify

Run from the repository root. Windows uses the Odin installation on `PATH`.

```sh
odin build src/ebk_vis/cmd -define:TRACE=true -strict-style -vet
odin test src/ebk_vis -define:TRACE=true -strict-style -vet
(cd src/ebk && odin test . -define:TRACE=true -strict-style -vet)
```

`src/ebk` round-trip tests load assets with paths relative to the package directory,
so run them from `src/ebk`, not the repository root.

The visualizer requires a `TRACE=true` build. Do not add trace calls that run in
normal release builds.

## Style

- Idiomatic Odin. Prefer small, single-purpose procedures and explicit types.
- `-strict-style -vet` is mandatory; do not commit code that fails it.
- No shadowed declarations, unused imports, or unused locals.
- Defensive code at boundaries (file input, table indices, mesh indices, nil).
- Keep algorithm/data logic in `ebk_vis` and drawing/input in `ebk_vis/cmd`.
- Reuse helpers already present in `ui_util.odin`, `replay.odin` and `render.odin`
  instead of adding near-duplicates.

## Visualizer conventions

- The mesh is the main canvas. Algorithm tables float on top and can be moved,
  resized and minimized.
- `SYMBOLS` is displayed as a growing history string, not numbered rows.
- `STACK` is displayed as vertical cells.
- Only a curated set of tables is visible per replay mode; see
  `visible_table_name`.
- Event log is developer-only. Keep normal playback navigation available without
  it (space, enter, backspace, timeline).
- Camera drag conventions:
  - Orbit: the model follows the drag (grab style).
  - Fly: FPS look, drag right turns the view right, drag up looks up.
  - Both modes share the same yaw/pitch sign convention.
- IDs and vertex marks are optional overlays. ID labels show the current element
  and its immediate neighbours, not every element.
- Decompression replay starts from deterministic jittered vertex positions and
  snaps vertices to decoded positions as `V` events arrive.

## Commits

Keep commits small and thematic (one fix or feature per commit). Every commit
must leave the build and the tests passing with the commands above.
