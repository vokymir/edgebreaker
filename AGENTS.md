# Agent Instructions

## Project

Odin implementation of Edgebreaker compression/decompression plus a Raylib/Raygui visualizer.

- `src/ebk` — codec, decoders and trace format.
- `src/ebk_vis` — replay model and GUI executable (`src/ebk_vis/cmd`).
- `src/corner_table` — corner-table mesh and OBJ I/O.

## Build and verify

Run from the repository root. Use the Windows Odin install on `PATH`.

```sh
odin build src/ebk_vis/cmd -out:ebk_vis.exe -define:TRACE=true -strict-style -vet-style -vet-tabs
odin test src/ebk_vis -define:TRACE=true -strict-style -vet-style -vet-tabs
odin test src/ebk_vis/cmd -define:TRACE=true -strict-style -vet-style -vet-tabs
(cd src/ebk && odin test . -define:TRACE=true -strict-style -vet-style -vet-tabs)
```

Notes:
- `-out:ebk_vis.exe` avoids the default `cmd.exe` name collision on Windows.
- `src/ebk` tests load assets relative to the package dir; run them from `src/ebk`.
- Visualizer requires `TRACE=true`. Do not add trace calls in normal release builds.

## Style

- Idiomatic Odin, small single-purpose procedures, explicit types.
- Must pass `-strict-style -vet -vet-style -vet-tabs`.
- No shadowed/unused declarations/imports/locals.
- Defensive at boundaries (file input, mesh/table indices, nil).
- Keep algorithm/data logic in `ebk_vis`; drawing/input in `ebk_vis/cmd`.
- Reuse existing helpers (`ui_util.odin`, `replay.odin`, `render.odin`) before adding new ones.

## Recording user instructions

- Put user instructions in `AGENTS.md` in clear, structured form (ask/scope/status).
- Keep this file as compressed knowledge: replace stale detail with current truth; do not append long historical logs.

## Visualizer conventions (current)

- Light scientific theme. Mesh is main canvas; algorithm windows float over it.
- Floating panels are movable/resizable/minimizable with real z-order (frontmost gets input). No close (`X`) button.
- Settings owns OBJ path + drop zone + compact dev-mode toggle. Menu has `Settings`, camera controls, Fit, replay selector; dev-only Events toggle.
- Compression default layout (uniform 10px gaps, bottom-aligned to viewport): Playback; then STACK+VERTICES; then SYMBOLS; then TOPOLOGY+COMPONENTS. Topology/components smaller than stack/vertices.
- Window kinds: `SYMBOLS/TOPOLOGY/VERTICES/COMPONENTS` = saved (green tint), `STACK` = temporary (amber tint).
- Compression tables shown: `SYMBOLS, STACK, VERTICES, TOPOLOGY, COMPONENTS`.
- `SYMBOLS`: compression = growing history (auto-scroll to newest); decompression = remaining CLERS (consumed symbols disappear).
- `STACK`: connectivity gates only (vertical cells). Geometry deferral stack is `GEOM_STACK`.
- `VERTICES`: rows `{new}\t{orig}\t({correction:.2f})`; header shown.
- `TOPOLOGY`: rows `{s_step}L <> {arrival}{side}\t{hole_len}`.
- Playback: one draggable phase slider (init/marking/connectivity/geometry), speed `1..100`.
- Viewport overlays: Tri/Vert ID toggles each have `orig`/`new` toggles (both allowed; drawn above/below to avoid overlap). Marks toggle separate row; `Only near IDs` limits ID labels to elements near camera target. Labels are 2D; marks/current vertex are 3D depth-tested; labels use cheap low-res depth buffer (once/frame, no per-label raycast). Triangle faces slightly shrunken for visible edges; depth buffer matches that.
- IDs/marks only for visible/front-facing relevant elements. Mark meaning: black dot=unvisited, empty dot=border/marking, X=visited.
- Camera: orbit grab-drag, fly FPS drag, wheel zoom/speed, Fit frames mesh.

## GUI code map (`src/ebk_vis/cmd`)

Pattern is immediate-mode (raygui/raylib): each frame rebuilds UI from `App` state.
- `main.odin`: `App` state, init/cleanup, frame loop, run/select-result.
- `panels.odin`: panel/window state + layout + table/playback/event drawing.
- `render.odin`: camera, 3D mesh rendering, viewport overlays/ID-label occlusion.
- `settings.odin`: settings screen.
- `ui_util.odin`: small UI/text/scroll helpers.
- `replay.odin` (`src/ebk_vis`): trace replay state/model (no drawing).

Layout is intentionally explicit: `default_alg_window_rect` computes compression table rectangles from playback/viewport bounds using named row heights/gaps (row1 stack/vertices, row2 symbols, row3 topology/components).

## Trace conventions

- Compression phases: `MARKING` (boundary marking) then `CONNECTIVITY` (CLERS) then `GEOMETRY` (vertex positions). Decompression: `CONNECTIVITY` then one `GEOMETRY` pass.
- `T` events in `GEOMETRY` are traversal/gate markers (`a` = triangle index), not CLERS symbols.
- `GEOM_STACK` push/pop belongs to geometry pass; never mix into connectivity `STACK`.
- Keep trace-only changes minimal and guarded by `when TRACE`.

## Known deferred work

- `mobius_strip.obj` / `non_orientable.obj` round-trip failures (not investigated).
- Decompression-focused UI polish (compression prioritized).
- Font artifact needs user repro if still present.

## Current work state

Last updated: 2026-12-07. Branch: `master` (`/home/vokolovic/school/edgebreaker`). Do not push.

### Active
- Wrap&Zip (per `INSTRUCTIONS.md`): removed traversal box; geometry boundary no-jump (positions kept through GEOMETRY, snap only on `vertex_done`/`V`); new-triangle pop fixed (gate `GLUE` before `TRI` in `decoder_wrap_and_zip.attach_triangle`). ZIP/GLUE merge = replay-time corner union-find (`Playback.corner_parent`, older authoritative), no final snap during connectivity.
- Jitter/intersections: no random 3D per-vertex jitter for Wrap&Zip undecoded corners (`display_position` true pos for Wrap&Zip). Only unmerged tip-root group corners peeled from gate edge (bounded, gate-relative); merged/gate endpoint corners stay true. Non-wrap jitter unchanged.
- Gate/ops colors: gate `#ff00ff`; C yellow, L `#d9a066`, R `#6fa8f0`, S `#5fe05f`, E `#f04040`, M `#c58af9`.
- UI (Wrap&Zip): viewport "V positions" drawn-only, undecoded `(?, ?, ?)`. Selection/hover unchanged. Layout: vertices/components lower; temp panels up; gap above STACK == vertices<->symbols gap; holes/glues separated from pending holes.
- Awaiting manual visual confirmation (especially gate position). Regression: `src/ebk_vis/cmd/wrap_zip_test.odin`. Spirale Reversi after Wrap&Zip accepted. Temp default OBJ path still in `src/ebk_vis/cmd/main.odin` (remove before release).

### Done recently (compressed)
- Compression UI fixes/polish: layout, table formats/scroll, playback slider, marks/IDs/corner rendering, cheap occlusion (3D marks + low-res depth buffer for 2D labels), label corruption fix, menu/settings naming, symbols auto-scroll.
- QoL: double-click table entries focuses viewport target (move/zoom + rotate to face target triangle when applicable; no playback seek). Wired for STACK gate, VERTICES original vertex, TOPOLOGY arrival (step->triangle), COMPONENTS row value vertex, SYMBOLS best-effort symbol->triangle.
- Viewport IDs: added `Only near IDs` toggle (off=all IDs, on=labels near camera target only).
- Readability: added `src/ebk_vis/cmd/doc.odin` (package/frame/layout/render map) and clarified compression layout naming in `panels.odin`.

## Commits

Keep commits small and thematic. Each commit must pass required build/tests. User pushes manually.
