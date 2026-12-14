# Agent Instructions

## Project

Odin implementation of Edgebreaker compression/decompression plus a Raylib/Raygui visualizer.

- `src/ebk` — codec, decoders and trace format.
- `src/ebk_vis` — replay model and GUI executable (`src/ebk_vis/cmd`).
- `src/ebk_vis_rewrite` — new self-contained visualizer (`package main`); rewrite in progress, kept side-by-side with the old one.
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

Rewrite package (build/test from the repository root):

```sh
odin build src/ebk_vis_rewrite -out:/tmp/opencode/ebk_vis_rewrite -define:TRACE=true -strict-style -vet-style -vet-tabs
odin test src/ebk_vis_rewrite -define:TRACE=true -strict-style -vet-style -vet-tabs
```

`run_test.odin` needs the repo as cwd (it loads `assets/simple/*.obj`).
`layout_test.odin` lays out every mode at 1280x800 and 800x600 and asserts panels
stay on screen without overlapping.

## Rewrite code map (`src/ebk_vis_rewrite`)

Self-contained `package main`; imports `../ebk` and `../corner_table`. Read the
roadmap in `REWRITE_ROADMAP.md` for phase status. Do not delete the old package.

- `app.odin`: `App`, `Panel`, result selection, replay lifecycle, global keys.
- `layout.odin`: the single place every default panel rectangle is computed.
  `stack_heights` fits a weighted stack; compression and decoder layouts are
  separate explicit branches. `place_panel` resets `home`/`open`/`full_height`.
- `panels.odin`: panel chrome, drag/resize/minimize, menu, z-order, `Distort`.
- `tables.odin`: every table drawer, reading replay state directly (no cache).
- `render.odin`: camera, mesh, viewport overlays/IDs, picking, header.
- `positions.odin`: display/wrap positions + corner memo keyed by `state_serial`.
- `arrows.odin`: Wrap & Zip FREE arrows, initial gate, ZIP flash.
- `replay.odin`: full replay model, decoder state, tables, visibility.
- `playback_panel.odin`, `events.odin`, `settings.odin`, `run.odin`,
  `theme.odin`, `util.odin`, `camera.odin`.

Rewrite layout conventions: compression = playback, symbols, stack+vertices,
topology+components; decoder = playback, symbols, vertices+components,
topology (W&Z only), stack, glues+holes/handles. Panels are movable/resizable/
minimizable with z-order; `PANEL_MIN_W` bounds both layout and user resize.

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
- Settings owns OBJ path + drop zone + compact dev-mode toggle. Menu has `Settings`, camera controls, Fit, replay selector; decompression adds the `Distort: on/off` button. Dev-only Events toggle.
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

Last updated: 2026-12-14. Branch: `master` (`/home/vokolovic/school/edgebreaker`). Do not push.

### Active
- Visualizer rewrite (`src/ebk_vis_rewrite`): Phase 0–10 complete in `REWRITE_ROADMAP.md`. Old package stays green and side-by-side. Next: parity review in the real app, then decide when/if it replaces `src/ebk_vis/cmd`. Do not delete the old package.
- Rewrite visual pass per `INSTRUCTIONS.md` (done, needs eyes): faces inset (`TRIANGLE_FACE_INSET`) so edges show a gap; no current-triangle fill/edge highlight (only the gate corner marker); hovered/pinned faces turn gray; `CLERS: on/off` menu toggle colors already-processed triangles by symbol (Spirale Reversi uses its reverse traversal order); playback panel drops the phase/step + status text (transport buttons, timeline, speed slider stay); viewport toggles use measured spacing (`control_toggle`).
- 11-item visualizer polish batch (2026-12-10, `src/ebk_vis_rewrite` only): orbit-only camera (no fly toggle); playback panel fixed content height; panel titles carry live counts (`symbols 11/24`, `vertices 0/21`, `components 4`, ...) and table first lines are gone; `?` ID labels fixed (draw returned `fmt.bprintf` string); V position labels centered; decoder vert IDs/positions show only decoded vertices; hover line adds corner id + vertex position; menu/settings grey stripes removed; menu `Help` + settings bottom-right `Help` open a floating panel whose text is `HELP_LINES` in `help.odin`.
- W&Z decompression performance (per `INSTRUCTIONS.md`): fixed the exponential corner-position recursion with a per-playback-state memo cache (`state_serial` key in `Playback`). Bunny full pass 25s+ -> ~72ms cold / ~27ms warm. Keep render-only caches keyed to `state_serial`; do not reuse them across events.
- Wrap&Zip (per `INSTRUCTIONS.md`): done for now. Initial triangle of each component gets a blue base-edge arrow (only if no FREE arrow already marks that edge); viewport `last_tri / last vertex` header is one line lower. Prior work retained: geometry boundary no-jump, replay-time corner union-find for ZIP/GLUE, no random per-vertex jitter, gate/ops colors.
- Spirale Reversi (per `INSTRUCTIONS.md`): received tables match Wrap&Zip (`SYMBOLS`, `VERTICES`, `COMPONENTS`); temporary `STACK`, preloaded topology `GLUES` (one `c1 <> c2` pair per row, vanish on matching S step; panel exists even with no glues), and `HANDLE_S` as `HOLES / HANDLES` (S step + hole length, zero-length handles visible). Viewport upper-right shows derived `last vertex` (VID ids + border-run `HOLE` lengths; SPIRALE emits no `STATE`). Viewport hides `Marks`/`orig`/`new` toggles and shows only decoder-local IDs (also in hover/pinned info), matching Wrap&Zip. Undecoded-position jitter is `0.04` (reduced from `0.08`). Layout via `spirale_window_rect`.
- Distortion toggle (per `INSTRUCTIONS.md`): menu button `Distort: on/off`, shown only for decompression (both decoders), default on. Off => display positions are the true vertex positions (no jitter/peel) while connectivity replay and ZIP arrows still run. `App.distort_geometry` is synced into `Playback.distort_geometry` each frame; render helpers `display_position`/`wrap_corner_position` short-circuit to true positions.
- Awaiting manual visual confirmation: Spirale empty first frame, decoded-component-only reveal, prefilled VERTICES rows, and playback scrubbing responsiveness on large meshes. Regressions: `src/ebk_vis/cmd/wrap_zip_test.odin`, `src/ebk_vis/run_test.odin`. Do not break Compression. Temp default OBJ path still in `src/ebk_vis/cmd/main.odin` (remove before release).

### Done recently (compressed)
- `src/ebk/test_all_meshes` has placeholders for an external EBK encoder/decoder (`EBK_EXTERNAL_*` in `main.odin`) benchmarked with the Draco process/file-I/O boundary; logs use `EXTERNAL_COMPRESSION` / `EXTERNAL_DECOMPRESSION` and `--analyse` prints an external-vs-Draco comparison.
- Binary `.ebk` symbols now use order-0 adaptive arithmetic coding (`src/ebk/arithmetic.odin`) with `BINARY_VERSION = 3`; vertices/topology/components are unchanged. Added `arithmetic_test.odin` unit + binary roundtrip checks. Existing `src/ebk` asset roundtrip failures are pre-existing on this Linux box (confirmed via stash); new arithmetic tests and `ebk_vis` tests pass.
- `src/ebk/test_all_meshes` logs JSONL (`storing.odin`, one typed record per line; `run_<ts>.jsonl` / `convert_<ts>.jsonl`). Records include `RUN` header, `WORKER_EXIT` (stderr tail), `DONE` stats, sampled `PROBLEM` indices, `SAVE_FILE` bytes, and `EQUALITY.difference` (`Mesh_Difference`). `--analyse [dir|log]` runs `diagnose()`/`print_diagnosis` (summary, validity + first-failing-check histogram, worker crash split before/after compression, per-attempt compression/decompression, equality by codec/decoder + first differing property, up to 10 samples per category) and `analyse()`/`print_analysis`. All reasons are readable labels (no raw enum pairs). Old logs print `not recorded` / `stderr was not captured`; a rerun with the current harness is needed to fill `difference` and stderr. `.gitignore` pattern `ebk` also hides new files under `src/ebk`; use `git add -f` there.
- Spirale Reversi viewport: no special-case "show everything"; reset is empty, only components already decoded are visible, and reverse step reveal matches W&Z's forward rule. Geometry still shows the full mesh.
- Decoder VERTICES panel: lists all vertices declared by `DEF TABLE VERTICES` from the start (`vertex_count`), showing `(?, ?, ?)` until `CORR` arrives; header is decoded/total. Applies to both W&Z and Spirale.
- Playback seek performance: forward seeks reuse current state, and batch seeks skip per-event `trace_summary` status text. Bunny W&Z (1.24M events): full seek ~812ms -> ~177ms, forward slider steps 12-59ms, backward ~65-155ms.
- Spirale Reversi tables/HUD: `prepare_spirale_glues`/`release_spirale_glues`, `visible_table_name` covers received tables + SPIRALE `HANDLE_S`, `draw_spirale_glues_window`, `draw_handle_s_window`, `spirale_window_rect`, viewport last-vertex header.
- Wrap&Zip polish: `initial_triangle`/`triangle_is_initial` + shared `draw_free_arrow`; header offset.
- Compression UI fixes/polish: layout, table formats/scroll, playback slider, marks/IDs/corner rendering, cheap occlusion (3D marks + low-res depth buffer for 2D labels), label corruption fix, menu/settings naming, symbols auto-scroll.
- QoL: double-click table entries focuses viewport target (move/zoom + rotate to face target triangle when applicable; no playback seek). Wired for STACK gate, VERTICES original vertex, TOPOLOGY arrival (step->triangle), COMPONENTS row value vertex, SYMBOLS best-effort symbol->triangle.
- Viewport IDs: added `Only near IDs` toggle (off=all IDs, on=labels near camera target only).
- Readability: added `src/ebk_vis/cmd/doc.odin` (package/frame/layout/render map) and clarified compression layout naming in `panels.odin`.

## Commits

Keep commits small and thematic. Each commit must pass required build/tests. User pushes manually.
