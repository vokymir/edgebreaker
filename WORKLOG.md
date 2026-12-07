# Worklog — INSTRUCTIONS.md implementation

Last updated: 2026-12-07
Owner: agent session (Big Pickle)
Branch: `master` (do not push)

This file is the hand-off log. Update it at every step so another agent can
continue without re-reading the whole history.

## Source instructions

`INSTRUCTIONS.md` scopes:

1. **All screens**
   - Togglable viewport option showing absolute vertex positions.
     Compression = original vertex positions; decompression = final decoded
     positions.
   - All togglable info (orig/new V/T IDs, vertex position) must be available in
     a panel on mouse right-click, and always shown at the bottom of the viewport
     for the hovered element.
2. **Compression** — done; do not break behaviour/layout.
3. **Wrap & zip** — arrows for FREE_LEFT/FREE_RIGHT, detached-then-zip
   visualization, no orig IDs/marks in decoder view, received/temporary panels,
   viewport last_tri/last_vertex, symbols consume+highlight, vertices show
   index+correction, holes/glues/pending-holes as specified.
4. **Spirale reversi** — deferred until wrap & zip is done.

## Status (2026-12-07, this session)

### Verified
- `odin build src/ebk_vis/cmd -out:ebk_vis.exe -define:TRACE=true -strict-style -vet-style -vet-tabs` passes.
- `odin test src/ebk_vis -define:TRACE=true -strict-style -vet-style -vet-tabs` passes (16 tests).
- `(cd src/ebk && odin test . -define:TRACE=true -strict-style -vet-style -vet-tabs)` passes (2 tests).
- `odin test src/ebk_vis/cmd ...` on Windows exits with Odin test runner `Invalid slice indices: 1:0` after linking (same failure mode seen before in this environment); package compiles via `odin build` and cmd unit tests compile as part of package sources. Needs investigation if CI relies on `odin test` for this package on Windows.

### Implemented (code present)
- **Trace/events (`src/ebk`)**: added `FREE`, `STATE`, `CORRECTION` trace kinds + emit/parse/format; `TABLE_PENDING_HOLES` constant. Wrap&zip emits `FREE` on `set_free`, `STATE` after each symbol/new triangle, `CORRECTION` during geometry, `SET TABLE PENDING_HOLES` reserve/clear, `SET TABLE HOLES/GLUES` consumed markers (`-1/0`). All guarded by `when TRACE` / trace listener.
- **Replay (`src/ebk_vis/replay.odin`)**: models `free` markers, `attached` triangles, corrections, `last_tri/last_vertex`, zip corners; clears free markers on GLUE/ZIP/geometry; attaches on ZIP/component end/DONE; exposes `visible_table_name` for wrap&zip received+temporary tables (`PENDING_HOLES` visible); `remaining_symbols()` supports wrap&zip current-symbol highlight.
- **Panels (`src/ebk_vis/cmd/panels.odin`)**: wrap&zip-specific layout (`wrap_zip_window_rect`) with received block (SYMBOLS/VERTICES/COMPONENTS/TOPOLOGY minimized by default) and temporary block (STACK/HOLES/GLUES/PENDING_HOLES); colour/kind labels switch to received/temporary for wrap&zip; symbols panel highlights current consumed symbol for wrap&zip and shows remaining count; vertices panel shows decoded vertex index + correction for decompression; sparse-table renderers for HOLES/GLUES/PENDING_HOLES (consumed rows disappear); topology/stack/components reused.
- **Viewport (`src/ebk_vis/cmd/render.odin`)**: wrap&zip draws FREE_LEFT/FREE_RIGHT arrows per live marker (green/blue) and ZIP flash (red) on last ZIP; detached triangles keep gate edge and jitter tip (`triangle_attached` + `wrap_corner_position`); hides orig/new/marks toggles in wrap&zip mode and labels show decoder-local T/V only; viewport header shows `last_tri`/`last vertex`; hover strip + right-click pinned info window show togglable info (IDs/pos) and absolute/final vertex position with drawn position when different; `V positions` toggle available on all screens.
- **Main (`src/ebk_vis/cmd/main.odin`)**: App holds hover/info/vertex-position state, depth/visibility scratch kept; info panel integrated into panel system.
- **Tests (`src/ebk_vis/run_test.odin`)**: updated for wrap&zip visible tables; added tests for free markers+attachment, correction replay, decode consumption/traversal expectations.

## Needs manual/UI confirmation (not run here)
- Visual check of wrap&zip: detached triangles readability, arrow direction/placement, ZIP flash visibility, panel layout/sizing defaults, hover strip vs right-click info window behaviour, vertex-position toggle in compression.
- Confirm "instant snap + flash" is sufficient; INSTRUCTIONS also says "each one gets its own visible frame/pulse (playback briefly holds on ZIP)" — **no playback hold implemented yet** (only flash). Add a small ZIP hold in playback advance if desired.
- Confirm FREE arrows should appear for *all* live markers on visible triangles (current) vs only specific edges.

## Next steps
1. Manual smoke-test wrap&zip replay on a mesh with holes/glues (e.g. assets with handles) and tune layout/colors/sizes.
2. Add optional playback pause-on-ZIP (frame/short delay) if flash is too subtle; keep compression unaffected.
3. Investigate/fix `odin test src/ebk_vis/cmd` Windows runner slice-index failure (may be environment/Odin version issue).
4. After wrap&zip accepted, start Spirale Reversi per INSTRUCTIONS.

## Files touched (this session)
- `src/ebk/events.odin`, `src/ebk/trace.odin`, `src/ebk/decoder_wrap_and_zip.odin`
- `src/ebk_vis/replay.odin`, `src/ebk_vis/run_test.odin`
- `src/ebk_vis/cmd/main.odin`, `src/ebk_vis/cmd/panels.odin`, `src/ebk_vis/cmd/render.odin`
- `WORKLOG.md`
