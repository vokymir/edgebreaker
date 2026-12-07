# Worklog — INSTRUCTIONS.md implementation

Last updated: 2026-12-07
Owner: agent session (Big Pickle)
Branch: `master` (do not push)

This file is the hand-off log. Update it at every step so another agent can
continue without re-reading the whole history.

## Source instructions

`INSTRUCTIONS.md` has three scopes:

1. **All screens**
   - Togglable viewport option showing absolute vertex positions.
     Compression = original vertex positions; decompression = final decoded
     positions.
   - All togglable info (orig/new V/T IDs, vertex position) must be available in
     a panel on mouse right-click, and always shown at the bottom of the viewport
     for the hovered element.
2. **Compression**
   - Already good. Do not change behaviour or default layout.
3. **Wrap & zip**
   - Show `FREE_LEFT` / `FREE_RIGHT` edge arrows per triangle (from
     `Decoder_Common_State.t` `op` markers).
   - Show a real zipping visualization: triangles must not appear in their final
     place automatically. They start visibly detached and become attached on
     `ZIP` events. Each triangle individually.
   - Decoder view shows only "T"/"V" (no `orig`), no marks.
   - Panels split by colour into *received* (symbols, vertices, components,
     topology — topology default minimized) and *temporary* (stack/gates, holes,
     glues, pending holes).
   - Viewport header: `last_tri` + `last_vertex`.
   - Symbols: show all, remove last processed symbol, highlight current.
   - Vertices: index + correction only.
   - Components / topology / stack: same as compression.
   - Holes: unconsumed holes only, `tip corner\thole len`; hide when pending.
   - Glues: `corner <> corner`, disappear after use.
   - Pending holes: the obvious list.
4. **Spirale reversi**
   - Deferred until wrap & zip is done. Do not start it.

## Current code map (verified)

- `src/ebk/decoder_wrap_and_zip.odin`
  - `FREE_LEFT = -10`, `FREE_RIGHT = -20` stored in `t.op`.
  - `set_free` writes the marker but emits **no trace event**.
  - `zip` emits `ZIP c b next`; `attach_triangle` emits `GLUE edge tip`.
  - `reserve_hole_vertices` emits `HOLE tip len` but no pending-hole event.
  - `prepare_topology_lookups` pre-fills `GLUES` + `HOLES`; no "used/removed"
    event exists.
  - `last_tri` / `last_vertex` exist in `Wrap_a_Zip_State` but are not traced.
- `src/ebk/events.odin`, `src/ebk/trace.odin`
  - Typed emit wrappers; `TRACE` compile switch. Adding new event kinds is the
    natural way to expose decoder state without changing algorithms.
- `src/ebk_vis/replay.odin`
  - Replays trace into `Playback` tables/arrays. Currently stores `zips` but
    does not model attachments.
  - `visible_table_name` hides all decompression tables except `SYMBOLS` and
    `STACK` (and hides topology/vertices/components for both decoders).
- `src/ebk_vis/cmd/panels.odin`
  - `WINDOW_SAVED_*` (green) / `WINDOW_TEMP_*` (amber) already exist.
  - `default_alg_window_rect` is compression-specific.
  - `draw_symbol_history` already removes consumed decompression symbols but
    highlights only compression's newest symbol.
  - No `HOLES`/`GLUES`/`PENDING_HOLES` content renderers yet.
- `src/ebk_vis/cmd/render.odin`
  - `display_position` reveals decoded vertices after `V`; before that it
    applies deterministic jitter. Triangles are always drawn at their final
    decoded shape (shrunken) — this is what wrap & zip must change.
  - Viewport overlays (`Viewport_Overlays`) currently hold Tri/Vert ID toggles,
    Marks, Only near IDs.
- `src/ebk_vis/cmd/main.odin`
  - `App` holds all UI toggles and scratch state.
- `src/ebk_vis/run_test.odin`
  - Tests currently assert `TOPOLOGY`/`VERTICES`/`COMPONENTS` are
    compression-only and `GLUES`/`HOLES`/`HANDLE_S` are hidden in decompression.
    These expectations must be updated for the new wrap & zip screen.

## Constraints

- Do not change compression behaviour or its default layout.
- Algorithm behaviour must not change; trace additions are `when TRACE` only.
- Must pass build + tests from `AGENTS.md`.
- Keep commits thematic; user pushes manually.

## Decisions (answered 2026-12-07)

1. **Detached triangle** = keep the gate edge (shared with the previous
   triangle) at its final position and jitter only the unknown tip vertex.
   It must look disconnected but stay close. ZIP snaps the tip into place.
2. **ZIP** = instant snap + flash. Recursive zips emit one ZIP per pair; each
   one gets its own visible frame/pulse (playback briefly holds on ZIP).
3. **Info:** bottom strip always shows the hovered T/V details. Right-click
   opens a small movable info window pinned to the clicked element.
4. **Vertex positions:** show final coordinate and, in parentheses, the
   currently drawn coordinate when they differ.
5. **Wrap&Zip layout:** implement a sensible default with the existing layout
   helpers and two colour groups; user will refine after seeing it.
6. **Trace:** add minimal trace-only events (`when TRACE`) for FREE markers,
   pending holes, glue/hole consumption, last_tri/last_vertex, corrections.

## Design notes

- `FREE <corner> LEFT|RIGHT`: emitted by `set_free`; cleared by `ZIP`/`GLUE`.
- Corner markers map to the edge opposite that corner. For wrap & zip the
  marker is always on a side edge incident to the triangle tip, so arrows can
  be drawn as an opening V from the tip.
- Attachment test: a triangle is attached when every corner is either a final
  border (`mesh.op[c] < 0`) or has no live free marker. New `TRI` starts
  detached; `STATE` after the symbol recomputes. This handles border fans.
- Pending holes: `SET TABLE PENDING_HOLES <tip> <len>` on reserve and `0` on
  clear; consumed topology holes use `SET TABLE HOLES <tip> -1`.
- Consumed glues use `SET TABLE GLUES <arrival> -1`.
- `STATE <last_tri> <last_vertex>` after each symbol / new triangle.
- Geometry pass emits `CORR <vertex> <x> <y> <z>` with the raw codec residual
  so the wrap & zip vertices panel can show index + correction.

## Plan

- [ ] Step 0: baseline build + tests.
- [ ] Step 1: trace additions for wrap & zip state.
- [ ] Step 2: replay model (free marks, attachment, pending holes, zip flash,
      corrections, last_tri/last_vertex).
- [ ] Step 3: wrap & zip panel set (received/temporary), colours, default
      minimized topology, custom vertices/holes/glues/pending-holes renderers.
- [ ] Step 4: viewport arrows + detached/zip rendering.
- [ ] Step 5: all-screen vertex position + hover/right-click info.
- [ ] Step 6: tests + verify + document.
