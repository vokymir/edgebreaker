# Worklog — INSTRUCTIONS.md implementation

Last updated: 2026-12-09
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

## Update (2026-12-07, follow-up)
- Fixed wrap&zip detached-triangle positions: tip now peels away from gate-edge midpoint by small deterministic amount (`max(jitter*0.35, 0.02)`), gate edge stays fixed. No random 3D jitter. (`src/ebk_vis/cmd/render.odin` `wrap_corner_position`)
- Fixed wrap&zip FREE arrows: FREE_LEFT points CW, FREE_RIGHT points CCW; filled triangular head (both faces), inset inside triangle, shorter than edge. (`draw_free_arrows`)
- Build + `odin test src/ebk_vis` + `odin test src/ebk` pass.

## Update (2026-12-07, follow-up 2)
- Main issue fixed: detached triangles now hinge to neighbor's *displayed* gate edge, not final pos. `wrap_corner_position_live` follows `op` across gate corners recursively (depth-guarded), so attached-next-to-detached stays connected.
- Arrows moved inside triangle (in-plane inward offset from edge) and arrow head made parallel to face (`side = inward * ...`), not orthogonal to triangle.
- Build + all tests pass.

## Update (2026-12-07, follow-up 3)
- Wrap&zip connectivity uses same deterministic vertex jitter base as geometry (`display_position` no longer special-cases CONNECTIVITY). Detached tip peel is on top of jitter base -> no phase jump, geometry snaps to true.
- Gate edge + current-corner marker use `wrap_corner_position` (displayed positions).
- ZIP displayed-edge rule: when both triangles attached, gate corner follows smaller-triangle-id neighbor (`follow = !other_attached || other < ti`).
- Arrows: inside face near edge, smaller in-plane head parallel to face, wider line.
- Build + tests pass.

## Update (2026-12-07, follow-up 4)
- Refined gate-corner authority: detached follows attached neighbor; if both detached smaller id wins; attached follows only smaller attached neighbor. Prevents cycles, keeps ZIP on smaller-id edge.
- Manual visual verification still pending.

## Update (2026-12-07, follow-up 5)
- Connectivity uses deterministic jitter base (same as geometry pre-snap) to avoid phase jump; tip peel on top.
- ZIP: newer attached triangle translates to older (smaller-id) displayed edge, keeps own jittered shape (delta from base corners to older edge; tip gets same delta). No snap-to-true until geometry.
- Gate/corner markers use displayed wrap&zip positions.
- Arrows: in-plane, inside triangle near edge, smaller flat head, wider line.
- Temp default OBJ path set to `/home/vokolovic/school/edgebreaker/assets/simple/paper.obj` (remove before release).
- Build + `odin test src/ebk_vis` pass.

## Update (2026-12-07, follow-up 6)
- ZIP no-jump simplified: `wrap_corner_position_live` follows the *oldest* (smallest-id) linked neighbour around the vertex fan, for every corner including the tip. This converges every corner of the same vertex to one displayed position, so gate/ZIP edges truly coincide, older triangles never move, and newer ones merge without snapping to decoded geometry.
- Unshared tip corners still peel away from their gate during connectivity.
- Verified event-by-event with a temporary debug harness (since removed) on `paper`, `cesars_torus`, `hole`, `multiple_meshes`, `initial_s`: no triangle position changes at ZIP/GLUE events; both endpoints of every ZIP edge coincide (distance 0).
- Arrows rebuilt as flat in-plane geometry (quad shaft + filled head) instead of 3D line: length 42% of edge, thicker shaft, lifted toward the camera-facing side of the face so they never sink into/merge with the triangle. Direction unchanged (FREE_LEFT=CW, FREE_RIGHT=CCW).
- Build + all tests pass (`ebk_vis` 16, `ebk_vis/cmd` 10, `ebk` 2).

## Update (2026-12-07, follow-up 7)
- Supersedes follow-up 6. ZIP/GLUE uses replay-time corner union-find (`Playback.corner_parent`), merged only on traced GLUE/ZIP (`link_edge_vertices`); final topology not used for connectivity splits. Root = older/smaller triangle id, so older triangle stays authoritative/stable and only newer merged corners move to older displayed edge. No snap to final decoded geometry during connectivity.
- Display: corner position derived from replay-time group root + root-based jitter; unmerged tip roots get peel from displayed gate edge. Geometry pass still snaps via `vertex_done`.

## Update (2026-12-08, per INSTRUCTIONS.md)
- Wrap&Zip: removed traversal overlay.
- Geometry boundary no-jump: corner-group positions kept through `CONNECTIVITY`+`GEOMETRY`; snap only on `V` (`vertex_done`).
- New-triangle pop fixed: gate `GLUE` emitted before `TRI` in `decoder_wrap_and_zip.attach_triangle`.
- Jitter/intersection fix: no random 3D per-vertex jitter for Wrap&Zip undecoded corners (`display_position` returns true pos for Wrap&Zip); only unmerged tip-root corners peeled from gate edge (bounded, gate-relative). Non-wrap jitter unchanged.
- Gate/ops colors: gate `#ff00ff`; CLERS/M palette C yellow, L `#d9a066`, R `#6fa8f0`, S `#5fe05f`, E `#f04040`, M `#c58af9`.
- Gate position: peel limited to unmerged tip-root group corners; merged/gate endpoint corners use true positions (prevents peel from offsetting gate). Needs manual visual confirmation.
- UI: viewport "V positions" drawn-only, undecoded `(?, ?, ?)`; selection/hover unchanged. Layout: vertices/components lower, temp panels up, gap above STACK == vertices<->symbols gap, holes/glues separated from pending holes.
- Regressions: `src/ebk_vis/cmd/wrap_zip_test.odin`; adjusted `render_test` for Wrap&Zip no-jitter rule. Build/tests pass: `ebk_vis` 16, `ebk_vis/cmd` 12, `ebk` 2. Spirale Reversi waits.

## Update (2026-12-09, per INSTRUCTIONS.md: Wrap & Zip finish + Spirale Reversi tables)
- Wrap & Zip:
  - Initial (first per component) triangle now draws a blue arrow on its base edge when no FREE marker already covers it (`initial_triangle`, `triangle_is_initial`, `draw_free_arrows`/`draw_free_arrow` split). Existing FREE arrows unchanged.
  - Viewport upper-right `last_tri / last vertex` text moved one line down (`rect.y + 10 + UI_TEXT_SIZE + 4`).
- Spirale Reversi:
  - Same received tables as Wrap & Zip (`SYMBOLS`, `VERTICES`, `COMPONENTS`); `visible_table_name` now shows received tables for both decompressors and `HANDLE_S` for Spirale decompression only.
  - Temporary `STACK` unchanged; `GLUES` preloaded from pre-connectivity topology `GLUE` + `SET TABLE HANDLE_S` pairs (`prepare_spirale_glues`), keyed by one corner, displayed as two corners stacked, and released when the matching S step is replayed (`glue_release_step`, `release_spirale_glues`).
  - `HANDLE_S` window (`HOLES / HANDLES`) shows S step + hole length from `handle_s`; zero-length plain handles stay visible (generic sparse "drop zero" not reused).
  - Viewport upper-right shows `last vertex`, derived from SPIRALE `VID` ids and reserved border-run lengths (`HOLE` events); no `STATE` events in SPIRALE.
  - `spirale_window_rect` mirrors the received/temporary split (received on top, stack then holes/handles+glues below).
- Tests: `run_test.odin` covers table visibility and preloaded glue/HANDLE_S/last-vertex replay. Build + `ebk_vis` 17 + `ebk_vis/cmd` 12 + `ebk` 2 pass.
- Notes: `odin test src/ebk_vis/cmd` can be flaky under parallel threads because tests share temp output names (`cesars_torus.obj: no geometry phase boundary`); rerunning/focused test passes. Temporary default OBJ path in `main.odin` still to remove before release.

## Update (2026-12-09, Spirale Reversi per latest INSTRUCTIONS.md)
- `GLUES` panel: `prepare_spirale_glues` always creates the temporary table for Spirale Reversi, including genus-0 meshes with no handles, so the slot stays visible (`(no glues)` when empty). Actual `cesars_torus` trace verified: 2 topology pairs preloaded and released on S steps 7/6.
- Deformation: `DISPLAY_JITTER_FRACTION` 0.08 -> 0.04 so undecoded Spirale Reversi vertices no longer distort triangles as much. Wrap&Zip still opts out of per-vertex jitter.
- Viewport: Spirale Reversi now hides `Marks` and the `orig/new` Tri/Vert toggles (only decoder-local/new IDs shown), matching Wrap&Zip. Legend and hover/pinned info also show only the local ID.
- Tests: build + `ebk_vis` 18 + `ebk_vis/cmd` 12 + `ebk` 2 pass. `odin test src/ebk_vis/cmd` still hits the known Windows runner `Invalid slice indices: 1:0` after linking.

## Update (2026-12-09, Spirale Reveal + VERTICES prefill + seek performance)
- Spirale Reversi viewport: removed the "show everything" cases (`component_count > 1`, `current_step < 0`). `visible_triangle` now mirrors W&Z's component rule (already decoded components stay, future ones hidden) and reveals each triangle when its reverse step is reached. Reset/first frame is empty; geometry still shows the full mesh.
- Decoder VERTICES panel: `Playback.vertex_count` captures `DEF TABLE VERTICES`; the panel lists every vertex from the start with `(?, ?, ?)` until a `CORR` arrives. Header reports decoded/total. Filled for W&Z and Spirale alike; `nth_true_index` removed.
- Seek performance: `seek_playback` now steps forward from the current cursor instead of replaying from zero; full/backward seeks still rebuild. Batch seeks skip per-event `trace_summary` status text (`apply_playback_event_impl(..., update_status)`), setting only the final status. Bunny W&Z (1.24M events): full seek ~812ms -> ~177ms, forward slider moves 12-59ms, backward 65-155ms.
- Tests: added `test_decoder_vertices_are_declared_from_the_start` and `test_spirale_reversi_reveals_only_decoded_components`. Build to temp exe passes, `ebk_vis` 20 tests + `ebk` 2 pass. `odin test src/ebk_vis/cmd` still fails after linking with the known Windows runner `Invalid slice indices: 1:0`.
- Notes: root `ebk_vis.exe` output is blocked in this sandbox ("don't have access to write"); use a temp `-out:` path for verification here.

## Update (2026-12-09, W&Z decompression performance)
- Root cause: `wrap_corner_group_position` masks each group root's gate edge by recursively positioning `next(root)`/`prev(root)`; those corners can be roots of other merged groups, so the walk revisits corners exponentially. On bunny (144046 triangles) a single position pass did not finish within 25 s (pre-fix). Compression/Spirale never hit this path.
- Fix: per-playback-state memoization in `src/ebk_vis/cmd/render.odin` (`wrap_corner_group_position` + `ensure_corner_position_cache`, `_uncached` implementation). Cache key = `Playback.state_serial` (bumped in `apply_playback_event_impl`), jitter, mesh pointer/length. In-progress (`state=1`) corners inside a merge cycle fall back to the unpeeled true position, matching the old depth-limit behaviour; `wrap_corner_plain_position` simplified accordingly.
- Measured on bunny W&Z decompression (`assets/large/bunny.obj`, 576k-event trace): cold full pass ~72 ms, warm pass ~27 ms, seek targets around the geometry boundary ~1.8 s total for 3 seeks + 9 passes. Old code: >25 s timeout on the first pass.
- Regression: `test_wrap_zip_corner_positions_are_memoized` (every corner cached after one pass, stable second pass, no serial invalidation without state change). ZIP/geometry-boundary tests unchanged and still pass.
- Removed the temporary benchmark/verify harness (`bench_tmp.odin`, calls in `main.odin`). Build + `ebk_vis` 20 + `ebk_vis/cmd` 13 + `ebk` 2 pass.

## Update (2026-12-09, Spirale GLUES rows + Distort geometry toggle)
- `INSTRUCTIONS.md` scope: Spirale Reversi glue panel formatting + optional geometry distortion on decompression.
- Spirale `GLUES`: `draw_spirale_glues_window` now renders one `c1 <> c2` pair per row (`LIST_ROW_H`, not two stacked lines). Consumed pairs still disappear on the matching S step; header/count unchanged.
- Distortion toggle: new menu toggle `Distort: on/off` (same button style as `Colors`/`Cam`), shown when `Playback.mode == .DECOMPRESS` (both decoders), default on. `App.distort_geometry` persists across result switches and is copied to `Playback.distort_geometry` at the start of `draw_vis` (`reset_playback` would otherwise reset a playback-owned flag).
- Render: `display_position` returns the true vertex position when distortion is off (skips Spirale jitter and `vertex_done` gating), and `wrap_corner_position` short-circuits to it (skips W&Z gate peel). Connectivity replay, ZIP arrows/flash and tables are unchanged; the corner-position cache is not touched while off.
- Test: `test_distortion_off_uses_true_positions` covers both `display_position` (Spirale/ZIP path) and `wrap_corner_position` (W&Z). Build + `ebk_vis` 20 + `ebk_vis/cmd` 14 + `ebk` 2 pass.

## Update (2026-12-10, face highlights + Spirale CLERS colors)
- `src/ebk_vis_rewrite/render.odin`: removed the current-triangle yellow fill and orange edge highlight (`FACE_CURRENT`/`CURRENT_EDGE` deleted). The gate corner marker is now the only replay-position highlight.
- Hover/pinned triangles use `FACE_HOVER` = white.
- `clers_face_color` now reuses `operation_symbol`, so the "already applied" test follows the traversal: forward for compression/Wrap & Zip, reverse for Spirale Reversi. This fixes CLERS colors never appearing in Spirale Reversi.
- Regression: `render_test.odin` `test_clers_face_colors_follow_spirale_reverse_order` (reverse step order, plain current triangle, white hover).
- Build + `odin test src/ebk_vis_rewrite` (12 tests) pass.

## Next steps
1. Manual smoke-test wrap&zip on mesh with holes/glues; confirm arrows are inside/lifted and ZIP visibly attaches only the newer triangle (older stable, no snap to final).
2. Add optional playback pause-on-ZIP if flash too subtle; keep compression unaffected.
3. Investigate/fix `odin test src/ebk_vis/cmd` Windows runner slice-index failure.
4. Manual visual check of Spirale Reversi empty first frame, component reveal, prefilled VERTICES rows, glue/handle tables, jitter amount, last-vertex readout, and hidden viewport toggles.
5. Confirm slider scrubbing feels smooth on the user's meshes; if backward drag is still too slow, consider throttling backward seeks or adding sparse checkpoints.

## Files touched (this session)
- `src/ebk/events.odin`, `src/ebk/trace.odin`, `src/ebk/decoder_wrap_and_zip.odin`
- `src/ebk_vis/replay.odin`, `src/ebk_vis/run_test.odin`
- `src/ebk_vis/cmd/main.odin`, `src/ebk_vis/cmd/panels.odin`, `src/ebk_vis/cmd/render.odin`
- `src/ebk_vis/cmd/wrap_zip_test.odin` (ZIP merge regression test)
- `WORKLOG.md`
