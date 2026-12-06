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
odin build src/ebk_vis/cmd -out:ebk_vis.exe -define:TRACE=true -strict-style -vet
odin test src/ebk_vis -define:TRACE=true -strict-style -vet
odin test src/ebk_vis/cmd -define:TRACE=true -strict-style -vet
(cd src/ebk && odin test . -define:TRACE=true -strict-style -vet)
```

The GUI build uses an explicit `-out:ebk_vis.exe` because the default output name
for `src/ebk_vis/cmd` is `cmd.exe`, which Windows can refuse to create in some
checkout directories.

The stricter flags used during this work are `-vet-style -vet-tabs`; code must pass
those too. `src/ebk` round-trip tests load assets with paths relative to the
package directory, so run them from `src/ebk`, not the repository root.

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

## Recording user instructions

- Always put user instructions into `AGENTS.md` in a clear, structured form:
  what the user asked for, the scope, and the current status.
- Future agents must be able to read this file and know exactly what the user
  wants; do not leave critical requirements only in chat.

## Visualizer conventions

- The mesh is the main canvas. Algorithm tables float on top and can be moved,
  resized and minimized.
- The whole application is light-themed (scientific).
- The replay screen should be understandable without prior Edgebreaker knowledge.
  Do not show the old "Replayed tables" manager window; show the curated windows
  directly.
- Compression default window layout:
  - Viewport and Playback as before.
  - Under Playback: `STACK` and `VERTICES` (resized to fit).
  - Under that: `SYMBOLS`.
  - Under that: `TOPOLOGY` and `COMPONENTS`.
- Window types are visually differentiated: `SYMBOLS`/`TOPOLOGY`/`VERTICES` are
  saved in the compressed mesh; `STACK` is temporary. Use different window colors
  and indicate the type in the window label.
- Curated tables by mode/decoder:
  - Compression: `SYMBOLS`, `STACK`, `VERTICES`, `TOPOLOGY`, `COMPONENTS`.
  - Wrap&Zip decompression: `SYMBOLS`, `STACK`; the viewport also shows a clear
    LEFT-to-RIGHT direction cue for the traversal.
  - Spirale Reversi decompression: `SYMBOLS`, `STACK`.
  (Compression is the current focus; keep decompression working.)
- `SYMBOLS` is a growing history string in compression. In decompression it is
  the not-yet-consumed CLERS string: symbols disappear as the decoder reads them
  (Wrap&Zip from the front, Spirale Reversi per component from the back).
- `STACK` is displayed as vertical cells and contains the connectivity stack
  only. The geometry deferral stack lives in `GEOM_STACK` and must not leak into
  the STACK panel.
- `VERTICES` (compression) shows emission order: `new vertex index` + encoded
  correction/position value. Vertex events carry the original vertex id for
  mapping/display.
- Geometry replay is one pass over the whole mesh. A step fixes zero or one
  vertex position; do not present it as two geometry runs.
- Playback has one slider only. It is draggable and also displays phase info.
- Playback phases: init, marking, connectivity.
  - Init is skipped as a visible step sequence; initial tables/state are ready at step 0.
  - Marking shows border marking and also not-marking inner vertices (all vertices checked).
  - Connectivity border-vertex geometry walk follows the border; encoded-vertex
    emission is shown as a new entry in the vertices window (new vertex ID differs
    from original).
- Floating panels have real z-order: only the frontmost panel under the mouse
  receives input. Clicking a panel brings it to front.
- Settings has no OBJ browser window. The Run panel owns a direct OBJ path field
  plus a drop zone, and the developer-mode control stays compact.
- Default table windows are tiled and must not overlap. Every panel has a visible
  resize grip in its bottom-right corner.
- Event log is developer-only. Keep normal playback navigation available without
  it (space, enter, backspace, timeline).
- Camera drag conventions:
  - Orbit: the model follows the drag (grab style).
  - Fly: FPS look, drag right turns the view right, drag up looks up.
  - Both modes share the same yaw/pitch sign convention.
- IDs and vertex marks are optional overlays. `Tri IDs` and `Vert IDs` label
  every element currently visible in the viewport, not only the active one.
  Display uses encoded-world doubles: `T{orig}/{new}` (new = CLERS step) and
  `V{orig}/{new}` (new = vertex emission order).
- Vertex marks: black dot = unvisited inner, blue dot = unvisited border, black X = visited.
- Current corner is shown as a small corner triangle (tip at vertex, two points
  on incident edges, ending at 1/3 edge length), not a pink dot.
- Decompression replay starts from deterministic jittered vertex positions and
  snaps vertices to decoded positions as `V` events arrive.
- With multiple components, every component stays on screen. The component being
  decoded is opaque; the others are drawn translucent and become opaque when
  their turn comes.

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

## Current work state (temporary, update while working)

Last updated: 2026-12-06. Active branch: `master` in
`/home/vokolovic/school/edgebreaker`.

Current task: small visual/logical consistency polish in visualizer (no big
changes). Keep master green. Do not push (user pushes).

Completed in this pass (local, uncommitted; not pushed):
- Menu: `Run` renamed to `Settings`; removed `Viewport`/`Playback` toggles
  (not closable/should stay visible). Dev-only `Events` toggle remains.
- Settings screen: `Replay` renamed to `Back to mesh`; per-result `View`
  renamed to `Open replay`; status text updated to match.
- Playback: speed slider aligned/inset to avoid label overflow.
- Wrap&Zip direction cue shifted below viewport controls when needed.
- Kept edge/gap tradeoff: shrunken triangle faces for visible edges; depth
  buffer rasterizes same shrunken faces to limit label pop-through.
- Compression layout: standardized gaps (10px) and rebalanced rows so
  topology/components are smaller, stack/vertices larger; symbols kept middle.
- Symbols window auto-scrolls to bottom when new symbols appear (tracks length).

Needs user confirmation:
- Whether any remaining labels/marks pop through on problematic models.
- Whether mark/current-dot sizes feel right across small/large meshes.
- Whether viewport checkbox layout is now clean/aligned.

Deferred (after fixes): double-click table entries to center/zoom viewport target
(move/zoom only; no playback seek).

Remaining work:
- Confirm font artifact is fully gone on target display (needs user repro if it remains).
- Decompression-focused UI polish (compression was prioritized per instructions).
- `mobius_strip.obj` and `non_orientable.obj` round-trip failures are known and
  were not investigated in this work state.

Verification commands in use:
```sh
odin build src/ebk_vis/cmd -out:ebk_vis.exe -define:TRACE=true -strict-style -vet-style -vet-tabs
odin test src/ebk_vis -define:TRACE=true -strict-style -vet-style -vet-tabs
odin test src/ebk_vis/cmd -define:TRACE=true -strict-style -vet-style -vet-tabs
(cd src/ebk && odin test . -define:TRACE=true -strict-style -vet-style -vet-tabs)
```

Push policy for this session: commit small, run the checks above, don't push,
that's my work.

## Commits

Keep commits small and thematic (one fix or feature per commit). Every commit
must leave the build and the tests passing with the commands above.

## Current work state (temporary, update while working)

Last updated: 2026-12-06. Active branch: `master` in
`/home/vokolovic/school/edgebreaker`.

Current task: implement updated `INSTRUCTIONS.md` compression-screen fixes and
keep master green. Do not push (user pushes).

Completed in this pass (local, uncommitted; not pushed):
- Updated `INSTRUCTIONS.md` and this section before coding.
- Minimize (`-`) button moved to top-right title-bar position (same slot as old X).
- Removed misplaced camera/Fit controls from viewport overlay (camera controls
  remain in top menu only).
- Viewport ID controls laid out as aligned rows: Tri IDs + orig/new, Vert IDs +
  orig/new, Marks on its own row; checkbox hitboxes match the drawn box.
- Marks/current-vertex dot sized relative to mesh scene radius (scales with mesh).
- Vertex marks rendered in 3D (GPU depth-tested); labels occluded via cheap
  low-res CPU depth buffer built once per frame (no per-label raycast loop).
- Restored small triangle-face gap (shrunken faces) for visible edges; depth
  buffer rasterizes the same shrunken faces so labels don't pop through gaps.
- Kept earlier fixes: label stale-buffer corruption, vertices row format
  `{new}\t{orig}\t({correction:.2f})`, no window close button, layout bottom-aligned.

Needs user confirmation:
- Whether labels/marks still pop through gaps on problematic models.
- Whether mark/current-dot sizes feel right across small/large meshes.
- Whether viewport checkbox layout is now clean/aligned.

Deferred (after fixes): double-click table entries to center/zoom viewport target
(move/zoom only; no playback seek).

Remaining work:
- Confirm font artifact is fully gone on target display (needs user repro if it remains).
- Decompression-focused UI polish (compression was prioritized per instructions).
- `mobius_strip.obj` and `non_orientable.obj` round-trip failures are known and
  were not investigated in this work state.

Verification commands in use:
```sh
odin build src/ebk_vis/cmd -out:ebk_vis.exe -define:TRACE=true -strict-style -vet-style -vet-tabs
odin test src/ebk_vis -define:TRACE=true -strict-style -vet-style -vet-tabs
odin test src/ebk_vis/cmd -define:TRACE=true -strict-style -vet-style -vet-tabs
(cd src/ebk && odin test . -define:TRACE=true -strict-style -vet-style -vet-tabs)
```

Push policy for this session: commit small, run the checks above, don't push,
that's my work.

## Commits

Keep commits small and thematic (one fix or feature per commit). Every commit
must leave the build and the tests passing with the commands above.

## Current work state (temporary, update while working)

Last updated: 2026-12-06. Active branch: `master` in
`/home/vokolovic/school/edgebreaker`.

Current task: implement updated `INSTRUCTIONS.md` compression-screen fixes and
keep master green. Do not push (user pushes).

Completed in this pass (local, uncommitted; not pushed):
- Updated `INSTRUCTIONS.md` and this section before coding.
- Minimize (`-`) button moved to top-right title-bar position (same slot as old X).
- Removed misplaced camera/Fit controls from viewport overlay (camera controls
  remain in top menu only).
- Viewport ID controls laid out as aligned rows: Tri IDs + orig/new, Vert IDs +
  orig/new, Marks on its own row; checkbox hitboxes match the drawn box.
- Marks/current-vertex dot sized relative to mesh scene radius (scales with mesh).
- Vertex marks rendered in 3D (GPU depth-tested); labels occluded via cheap
  low-res CPU depth buffer built once per frame (no per-label raycast loop).
- Filled triangle faces on both windings to close inter-triangle gaps that let
  labels pop through.
- Kept earlier fixes: label stale-buffer corruption, vertices row format
  `{new}\t{orig}\t({correction:.2f})`, no window close button, layout bottom-aligned.

Needs user confirmation:
- Whether labels/marks still pop through any mesh gaps in problematic models.
- Whether mark/current-dot sizes feel right across small/large meshes.
- Whether viewport checkbox layout is now clean/aligned.

Deferred (after fixes): double-click table entries to center/zoom viewport target
(move/zoom only; no playback seek).

Remaining work:
- Confirm font artifact is fully gone on target display (needs user repro if it remains).
- Decompression-focused UI polish (compression was prioritized per instructions).
- `mobius_strip.obj` and `non_orientable.obj` round-trip failures are known and
  were not investigated in this work state.

Verification commands in use:
```sh
odin build src/ebk_vis/cmd -out:ebk_vis.exe -define:TRACE=true -strict-style -vet-style -vet-tabs
odin test src/ebk_vis -define:TRACE=true -strict-style -vet-style -vet-tabs
odin test src/ebk_vis/cmd -define:TRACE=true -strict-style -vet-style -vet-tabs
(cd src/ebk && odin test . -define:TRACE=true -strict-style -vet-style -vet-tabs)
```

Push policy for this session: commit small, run the checks above, don't push,
that's my work.

## Commits

Keep commits small and thematic (one fix or feature per commit). Every commit
must leave the build and the tests passing with the commands above.

## Current work state (temporary, update while working)

Last updated: 2026-12-06. Active branch: `master` in
`/home/vokolovic/school/edgebreaker`.

Current task: implement updated `INSTRUCTIONS.md` compression-screen fixes and
keep master green. Do not push (user pushes).

Completed in this pass (local, uncommitted; not pushed):
- Updated `INSTRUCTIONS.md` and this section before coding.
- Removed slow CPU per-label-vs-all-triangles raycast occlusion.
- Vertex marks now render in 3D (GPU depth-tested) so marks do not draw over
  closer geometry.
- 2D ID labels use a low-res CPU depth buffer built once per frame from visible
  front-facing triangles (cheap occlusion test; no per-label triangle ray loop).
  Note: labels are 2D text overlays, so true GPU occlusion would require a
  different render/readback path; this is the cheaper compromise.
- Fixed label/row stale-buffer corruption by using formatted string lengths /
  explicit null-termination (addresses `10` -> trailing `0`/garbage).
- Vertices window row format: `{new}\t{orig}\t({correction:.2f})`.
- Removed window close (`X`); minimize (`-`) remains, right-aligned in title bar.
- Compression layout adjusted (smaller lower row / larger symbols row guard) to
  reduce topology/components overlapping symbols while keeping bottom aligned to
  viewport bottom.
- Viewport ID controls: Tri/Vert IDs have `orig` and `new` toggles (both can be
  enabled). When both enabled, labels are placed above/below triangle center and
  above/below vertex.

Needs user confirmation:
- Visual confirmation that topology/components no longer overlap symbols.
- Whether depth-buffer label occlusion is acceptable/perf is good now.
- Whether minimize (`-`) placement now looks right.

Deferred (after fixes): double-click table entries to center/zoom viewport target
(move/zoom only; no playback seek).

Remaining work:
- Confirm font artifact is fully gone on target display (needs user repro if it remains).
- Decompression-focused UI polish (compression was prioritized per instructions).
- `mobius_strip.obj` and `non_orientable.obj` round-trip failures are known and
  were not investigated in this work state.

Verification commands in use:
```sh
odin build src/ebk_vis/cmd -out:ebk_vis.exe -define:TRACE=true -strict-style -vet-style -vet-tabs
odin test src/ebk_vis -define:TRACE=true -strict-style -vet-style -vet-tabs
odin test src/ebk_vis/cmd -define:TRACE=true -strict-style -vet-style -vet-tabs
(cd src/ebk && odin test . -define:TRACE=true -strict-style -vet-style -vet-tabs)
```

Push policy for this session: commit small, run the checks above, don't push,
that's my work.

## Commits

Keep commits small and thematic (one fix or feature per commit). Every commit
must leave the build and the tests passing with the commands above.

## Current work state (temporary, update while working)

Last updated: 2026-12-06. Active branch: `master` in
`/home/vokolovic/school/edgebreaker`.

Current task: implement updated `INSTRUCTIONS.md` compression-screen fixes and
keep master green. Do not push (user pushes).

Completed (previous pass, local/uncommitted changes may exist):
- Compression layout: uniform gap and bottom-aligned lower row.
- Symbols window scrollable; stack/vertices/topology/components scrollable.
- Playback speed label `speed`, range 1-100.
- Pink corner marker nudged toward camera.
- Vertex window/header formatting adjusted toward `{new}\torig\t(correction)`.
- Window close (`X`) removed (minimize only).

Active issues from latest `INSTRUCTIONS.md`:
- IMPORTANT: label text corruption when IDs reach 10 (`0`/garbage appended) due
  to stale/unsafe buffer use; labels must be exact.
- Topology & components still overlap symbols (too tall) though bottom-aligned;
  reduce height so tops stay below symbols with same gap as playback/stack.
- Vertices correction formatting sometimes shows extra `)` / trailing `0`.
- Minimize (`-`) button placement looks wrong; align it properly to window right.
- IMPORTANT: labels/vertex marks must respect depth (not drawn over closer
  geometry). Triangle back-face culling works and must remain.
- Occlusion must be cheap/GPU-friendly; current CPU per-label-vs-all-triangles
  raycast is too slow and bad UX (remove/replace it).
- Viewport ID controls: add `orig` and `new` toggles for Tri IDs and Vert IDs
  (both can be on). When both on, place labels above/below triangle center and
  above/below vertex to avoid overlap.

Deferred (after fixes): double-click table entries to center/zoom viewport target
(move/zoom only; no playback seek).

Remaining work:
- Confirm font artifact is fully gone on target display (needs user repro if it remains).
- Decompression-focused UI polish (compression was prioritized per instructions).
- `mobius_strip.obj` and `non_orientable.obj` round-trip failures are known and
  were not investigated in this work state.

Verification commands in use:
```sh
odin build src/ebk_vis/cmd -out:ebk_vis.exe -define:TRACE=true -strict-style -vet-style -vet-tabs
odin test src/ebk_vis -define:TRACE=true -strict-style -vet-style -vet-tabs
odin test src/ebk_vis/cmd -define:TRACE=true -strict-style -vet-style -vet-tabs
(cd src/ebk && odin test . -define:TRACE=true -strict-style -vet-style -vet-tabs)
```

Push policy for this session: commit small, run the checks above, don't push,
that's my work.

## Commits

Keep commits small and thematic (one fix or feature per commit). Every commit
must leave the build and the tests passing with the commands above.

