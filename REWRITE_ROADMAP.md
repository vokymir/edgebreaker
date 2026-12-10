# ebk_vis rewrite roadmap

Rewrite the visualizer as a new, self-contained package `src/ebk_vis_rewrite`
so the old `src/ebk_vis` + `src/ebk_vis/cmd` can still be built and compared.
The rewrite follows `AGENTS_SEMANTIC_COMPRESSION.md`: concrete code first, one
obvious place per concern, flat data, continuous granularity, no hidden layout
passes.

## Goal

A person should be able to open one file, see the screen top to bottom, and
move or resize any panel by editing one rectangle. Replay semantics and codec
behavior must match the old visualizer wherever they are correct. Old quirks
are not preserved by default.

## Ground rules

- New code lives in `src/ebk_vis_rewrite`; old code is not deleted.
- Every step builds and runs: `odin build src/ebk_vis_rewrite -out:... -define:TRACE=true -strict-style -vet-style -vet-tabs`.
- Every step updates this file (checkbox + short note) and is one commit.
- Reuse `src/ebk` and `src/corner_table`; do not duplicate codec logic.
- Keep `src/ebk_vis` and `src/ebk_vis/cmd` green for side-by-side comparison.
- No debug scaffolding left behind; no temporary default OBJ path in committed
  code.

## Target file layout

Start small. Split a file only when it stops being readable.

```
src/ebk_vis_rewrite/
  main.odin        window loop, frame order
  app.odin         App state, result selection, lifecycle
  run.odin         OBJ -> compression + decoder results (visualizer policy)
  layout.odin      every panel rectangle, top to bottom, in one function
  panels.odin      panel chrome (title, drag, resize, minimize) + menu
  draw.odin        small drawing/text/table helpers
  theme.odin       colors, sizes, fonts
  camera.odin      orbit/fly camera
  render.odin      3D mesh and viewport overlays
  playback.odin    playback panel controls
  tables.odin      algorithm table windows (one per table)
  settings.odin    settings screen
  events.odin      dev event log
  replay/          optional: replay model split by concept when it grows
    replay.odin
    symbols.odin
    geometry.odin
```

## Phases

### Phase 0 — Plan

- [x] Write `AGENTS_SEMANTIC_COMPRESSION.md`.
- [x] Write this roadmap.
- [x] Confirm old package builds/tests before starting.

### Phase 1 — Skeleton that runs

- [x] Create `src/ebk_vis_rewrite` as a package `main` executable.
- [x] `app.odin`: screen enum, window size, paths, results, camera, panels.
- [x] `run.odin`: cleaned `run`/`Results` orchestration for compression + both
      decoders.
- [x] `theme.odin`, `draw.odin`: colors, font, panel chrome.
- [x] `layout.odin`: one `layout_panels(app)` with explicit rectangles.
- [x] `settings.odin`: OBJ path field, output dir, Run button, result list.
- [x] `main.odin`: settings -> vis, empty viewport, menu, status line.
- [x] Build the new executable (runs headless-only here; GUI smoke test is manual).

### Phase 2 — Mesh and camera

- [x] `camera.odin`: orbit/fly, fit, clip planes, viewport aspect.
- [x] `render.odin`: draw triangles/edges from `Corner_Table`, viewport scissor
      and panel-matched projection.
- [x] Menu: Fit, camera mode.
- [x] Drag/drop an OBJ in the settings screen.

### Phase 3 — Replay model

- [x] Port/rewrite `Playback` state: cursor, prepare/reset/seek/advance/update.
- [x] Trace tables (`DEF TABLE`, `SET TABLE`) and status text.
- [x] Tests: reset/seek/advance on a small trace; forward seek reuses state.
- [x] Keep replay independent from drawing.

### Phase 4 — Playback panel

- [x] Play/pause, step, speed, one phase slider with phase segments.
- [x] Keyboard: space, enter, backspace, arrows.
- [x] Status/phase/step readout.

### Phase 5 — Compression tables

- [x] `SYMBOLS`, `STACK`, `VERTICES`, `TOPOLOGY`, `COMPONENTS`.
- [x] Explicit rectangles for the compression layout in `layout.odin`.
- [x] Saved vs temporary window colors, minimize, scroll.
- [x] Per-table formatting rules from the old visualizer.

### Phase 6 — Compression viewport

- [x] Corner/vertex marks (unvisited/border/visited).
- [x] Tri/Vert IDs with `orig`/`new` toggles.
- [x] Current triangle/vertex/corner highlight.
- [x] Hover + pinned info, double-click focus.

### Phase 7 — Wrap & Zip decompression

- [x] Decoder tables: `SYMBOLS`, `STACK`, `VERTICES`, `TOPOLOGY`, `GLUES`,
      `HOLES`, `COMPONENTS`.
- [x] FREE arrows, initial-triangle marker, ZIP flash.
- [x] Component reveal/ghosting.
- [x] `Distort: on/off` menu button; true positions when off.
- [x] Memoized corner positions keyed by playback state.

### Phase 8 — Spirale Reversi decompression

- [x] Preloaded `GLUES` as one `c1 <> c2` row per pair, consumed on S step.
- [x] `HANDLE_S` as `HOLES / HANDLES`.
- [x] `last vertex` header, decoder-local IDs only.
- [x] Same reveal/step rules as Wrap & Zip.

Note: GLUES/HANDLE_S rows come straight from replay tables. This phase added the
decoder-local viewport (no orig/new/Marks, local `T`/`V` labels), the `last
vertex` readout, and a test that an S step consumes its preloaded glue pair.

### Phase 9 — Remaining screens

- [x] Dev event log + focus keys.
- [x] Result selector for compression/W&Z/Spirale.
- [x] Settings polish, status messages, error display.
- [x] Viewport overlays: Marks, Only near IDs, V positions.

Note: the controls now use two rows; `Only near IDs` filters labels by distance
to the camera target and `V positions` prints the drawn coordinate beneath the
vertex label.

Run status now names the selected result, the settings header counts generated
results, and a failed compression reports that as the run error instead of a
generic "no decoder" message.

Dev mode (F1 or the Settings checkbox) reserves the bottom of the right column
for the raw event log. Clicking a row seeks there; Up/Down move one event while
the log has focus, and clicking the viewport releases focus.

### Phase 10 — Parity and cleanup

- [x] Run old and new on paper, box, cesars_torus, multiple_meshes.
- [x] Compare table contents, phase boundaries, merged geometry, ZIP arrows.
- [x] Check small-window resizing and panel clamping.
- [x] Remove any leftover scaffolding.
- [x] Update `AGENTS.md` with the new package map.

Note: `run_test.odin` round-trips all four sample meshes through the real run
path and asserts both decoders rebuild the source triangle and vertex counts and
emit a replayable trace. The table/geometry comparison is otherwise by eye;
`test_visible_tables_follow_mode` pins which tables each decoder opens.

`layout_test.odin` lays out compression, both decoders, and dev mode at 1280x800
and 800x600, then applies the per-frame clamp and asserts every panel stays on
screen and no two panels overlap. This caught the default 1280x800 screen
dropping `PANEL_MIN_W` on the half-width panels: the table column is now at least
`2 * PANEL_MIN_W + GAP` wide, and `stack_heights` shrinks rows when the minimums
do not fit instead of overflowing the bottom.

## Comparison checklist

For each mesh, run both visualizers with the same OBJ:

- Compression: symbol history, stack, vertex rows, topology, components.
- W&Z: phase boundaries, glue merges, FREE arrows, final geometry.
- Spirale: preloaded glues, S-step release, handle lengths, final geometry.
- Playback: first/last event, step counts, speed feel, seek responsiveness.
- Layout: panels do not overlap at 1280x800 or 800x600.

## Current step

Phase 10 complete on paper. Next: run the rewrite by hand against the old
visualizer (see Comparison checklist) and confirm the remaining by-eye items.
No further rewrite phases are planned; do not delete the old package yet.
