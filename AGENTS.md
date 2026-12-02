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
- `SYMBOLS` is a growing history string in compression. In decompression it is
  the not-yet-consumed CLERS string: symbols disappear as the decoder reads
  them (Wrap&Zip from the front, Spirale Reversi per component from the back).
- `STACK` is displayed as vertical cells and contains the connectivity stack
  only. The geometry deferral stack lives in `GEOM_STACK` and must not leak into
  the STACK panel.
- Only a curated set of tables is visible per replay mode; see
  `visible_table_name`.
- Default table windows are tiled into a left column plus a right rail and must
  not overlap. Every panel has a visible resize grip in its bottom-right corner.
- Event log is developer-only. Keep normal playback navigation available without
  it (space, enter, backspace, timeline).
- Camera drag conventions:
  - Orbit: the model follows the drag (grab style).
  - Fly: FPS look, drag right turns the view right, drag up looks up.
  - Both modes share the same yaw/pitch sign convention.
- IDs and vertex marks are optional overlays. `Tri IDs` and `Vert IDs` label
  every element currently visible in the viewport, not only the active one.
- Decompression replay starts from deterministic jittered vertex positions and
  snaps vertices to decoded positions as `V` events arrive.
- With multiple components, every component stays on screen. The component being
  decoded is opaque; the others are drawn translucent and become opaque when
  their turn comes.
- The current theme is dark, terminal-inspired. A light/dark theme switch is
  planned but not implemented.

## Trace conventions

- Compression has three phases: `MARKING` (initial boundary-vertex marking),
  `CONNECTIVITY` (CLERS traversal) and `GEOMETRY` (vertex positions). Marking is
  not part of connectivity.
- Decompression has `CONNECTIVITY` then a single `GEOMETRY` pass.
- `T` events with `PHASE GEOMETRY` are traversal/gate markers whose `a` field is
  a triangle index; they must not be replayed as CLERS symbols or consume the
  CLERS string.
- `GEOM_STACK` pushes/pops belong to the single geometry pass. Do not treat them
  as a second geometry run or as connectivity stack operations.
- Keep trace-only changes (`when TRACE`) minimal in `src/ebk`; visualizer behavior
  belongs in `src/ebk_vis`.

## Known deferred work

- Several small label overflows and naming mismatches remain; fix them when
  touching the affected panels rather than in unrelated commits.

## Commits

Keep commits small and thematic (one fix or feature per commit). Every commit
must leave the build and the tests passing with the commands above.
