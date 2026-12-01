# `ebk_vis` — Problems & Fix Plan

## Scope

Reviewed the supplied source snapshot, mainly `src/ebk_vis/**`, plus trace instrumentation in `src/ebk/**`.

**Remote-branch caveat:** I could not inspect the GitHub `refactor/*` branch from this environment. This report is grounded in the uploaded archive, not a verified checkout of the latest remote branch. Re-check the named files against that branch before implementation.

## Findings and fixes

### P0 — Decompression replay is not the default; decoder selection needs a regression test

**Evidence**
- `ebk_vis.run` creates results in this order: `COMPRESS`, `WRAP_AND_ZIP`, `SPIRALE_REVERSI` (`src/ebk_vis/run.odin`).
- `run_all` selects the *first* successful result (`src/ebk_vis/cmd/main.odin`, `run_all`), so the visualizer always opens on compression when that result succeeds.
- Both decoders emit their own `MODE DECOMPRESS` and `DECODER ...` traces (`src/ebk/decoder_wrap_and_zip.odin`, `src/ebk/decoder_spirale_reversi.odin`). `run_test.odin` expects all three results and checks decoder metadata.
- The trace selector calls `select_result`, but the uploaded source alone does not explain why a manually selected decoder would later revert to compression.

**Fix**
1. Choose a decoder as the initial result (or make the initial replay mode explicit); do not silently default to compression.
2. Keep the selected result index authoritative. Verify the `GuiComboBox` return value and `result_index` after each selection; log/assert the selected result's `log.mode` and `log.decoder` during diagnosis.
3. Add a regression test that selects each result and verifies the active trace remains that result while playback advances, pauses, seeks, and reaches `DONE`.
4. Confirm decompression visibility/direction separately for both decoders; do not infer mode from the UI label.

**Important:** defaulting to compression is confirmed. The reported *snap-back after explicitly choosing a decoder* remains unproven in this snapshot and must be reproduced before assigning a narrower root cause.

### P1 — Orbit camera points away from the model

**Evidence**
- In orbit mode, `camera_pos` is `target + camera_dir * dist`.
- `camera3d` then sets the view target to `pos + camera_dir` (`src/ebk_vis/cmd/render.odin`). This points farther away from the orbit target instead of looking back at it.
- `frame_camera` computes a bounding-box center and distance, but the wrong view direction makes the fit appear broken.

**Fix**
- Use distinct semantics for orbit and fly cameras: orbit camera looks at `Camera.target`; fly camera looks at `Camera.pos + forward`.
- Keep `frame_camera` setting the orbit target and a distance derived from the mesh bounds; call it when a result is selected and on Fit.
- Add a small camera test/visual check: after Fit, the model bounds must be in front of the camera and fully inside the viewport.

### P1 — Mouse camera controls feel inverted / inconsistent

**Evidence**
- Orbit and fly both update yaw with `-delta.x` and pitch with `+delta.y` in `update_camera` (`render.odin`).
- The orbit view-direction convention is currently inconsistent with the orbit camera position, so mouse direction cannot be judged reliably until the camera-target bug is fixed.

**Fix**
- First fix orbit/fly direction semantics, then define one documented drag convention and apply it consistently to both modes.
- Verify: drag right/left changes azimuth in the expected direction; drag up/down changes elevation in the expected direction; zoom is bounded; orbit pitch stays away from the poles.

### P1 — Browser and event rows can select the wrong item

**Evidence**
- Both lists call `GuiListView`, ignore its result, then use custom `list_clicked` + `row_at` hit-testing (`cmd/settings.odin`, `cmd/panels.odin`, `cmd/ui_util.odin`).
- `row_at` assumes a fixed row origin/height and reads the scroll index after the widget has had a chance to change it. Raygui and the custom hit-test can therefore disagree about the clicked row.

**Fix**
- Use one source of truth for the active row: prefer Raygui's active/selection result and remove duplicate manual row selection.
- If custom hit-testing remains necessary, centralize it and derive content inset, row height, scrollbar width, and scroll offset from the same layout state used to draw the list.
- Add click tests/checks for first/last visible row, scrolled lists, scrollbar area, and clicks near row boundaries.

### P1 — Event log has no keyboard focus/navigation model

**Evidence**
- Clicking an event seeks playback, but `App` has no event-list focus state.
- `handle_global_keys` does not handle Up/Down for the event list; in orbit mode those arrows rotate the camera instead (`main.odin`, `render.odin`).

**Fix**
- Add explicit event-list focus. Clicking an event focuses the list and selects/seeks that event.
- While focused, Up/Down moves one event and pauses playback; suppress orbit-arrow controls until focus leaves the list.
- Keep event selection and playback cursor synchronized in one direction, with clear focus indication.

### P1 — Event scrollbar/selection state is coupled and can jump

**Evidence**
- `draw_events_content` overwrites `event_active` from the playback cursor every frame and automatically changes `event_scroll` to keep that row visible.
- `GuiListView` then mutates the same scroll index, after which the code performs another manual row calculation using that updated value (`cmd/panels.odin`).
- Event text is also capped by `LIST_TEXT_CAP`; large traces are explicitly truncated, so the list cannot expose every event.

**Fix**
- Separate selected event, playback cursor, and scroll position.
- Auto-scroll only when playback advances or the selected event leaves the visible range; do not reset user scrolling every frame.
- Let Raygui own wheel/scrollbar movement. Compute visible rows from the actual list content rectangle.
- Replace the giant semicolon-delimited text buffer with virtualized row rendering, or page the trace, so long traces remain fully navigable.

### P1 — Replayed tables are one hard-coded summary, not per-table windows

**Evidence**
- `draw_tables_content` renders one text summary containing selected hard-coded arrays (`cmd/panels.odin`).
- `Playback` owns fixed fields such as `marks`, `vid`, `stack`, `glues`, `zips`, `holes`, and `hole_len` (`replay.odin`).
- `apply_table_set` handles only a subset of table names; unknown names are intentionally ignored.
- The trace format already exposes `DEF_TABLE` and `SET_TABLE` events. Decoder/encoder traces define different tables (`src/ebk/events.odin`, `src/ebk/trace.odin`, and algorithm sources).

**Fix / target design**
- Add a generic `Alg_Window` model: table name, fixed/dynamic flag, values, visibility, and its own panel geometry/state.
- Store instances in a dynamic array owned by the active replay. Create one when a `DEF_TABLE` event is encountered; update it from `SET_TABLE` and relevant stack/semantic events.
- Render every instance through one reusable `draw_alg_window` implementation. Each instance gets its own title, scrolling, close/minimize behavior, and position.
- Keep **Replayed tables** as a manager/toggle panel listing all table instances; toggles show/hide their individual windows.
- Prefer making trace mutations generic/complete over adding more one-off fields to `Playback`. Ensure `PUSH`/`POP` and other table mutations are represented in the corresponding window.

### P2 — OBJ path field needs explicit paste-friendly UX

**Evidence**
- The `Directory` text box is backed by `browser_path`; `commit_browser_path` already accepts either a directory or an existing `.obj` file (`cmd/settings.odin`).
- Editing/paste behavior is delegated to `GuiTextBox`; there is no app-level clipboard-paste handling or explicit file-path label.

**Fix**
- Rename the field to **Directory / OBJ path** and retain Enter/Go as explicit commit actions.
- Verify Ctrl+V with the Raygui version bundled by the project. If clipboard paste is unsupported or unreliable, add explicit clipboard paste handling and test paths containing spaces and non-ASCII characters.
- On commit, distinguish directory navigation from OBJ selection and show a useful error without discarding the entered path.

### P2 — Drag-and-drop needs a visible target and clear feedback

**Evidence**
- Window-level drop handling already exists: `handle_dropped_files` reads the first dropped path and passes it to `select_file` (`cmd/main.odin`).
- The Settings screen has no visible drop zone or instruction; a drop is accepted globally rather than being presented as an intentional OBJ input area.

**Fix**
- Add a clear **Drop `.obj` here** target to Settings, with hover/drop feedback.
- Validate extension and file existence; display success/error feedback. Decide explicitly whether multiple dropped files are ignored or whether one is selected with a message.

### P2 — Typography still uses the default Raylib font

**Evidence**
- Labels and viewport annotations use `GetFontDefault()` (`cmd/settings.odin`, `cmd/render.odin`, `cmd/panels.odin`).

**Fix**
- Load a bundled, legible technical/monospaced font (for example IBM Plex Mono or an equivalent licensed project asset), use consistent sizes/line spacing, and fall back cleanly if loading fails.
- Keep code/data tables monospace; use the same family for controls where readability benefits.

## Suggested implementation order

1. Fix orbit camera direction and fit; verify both camera modes.
2. Fix default decoder selection, then reproduce and test decoder-selection snap-back.
3. Unify list selection hit-testing; add event focus and arrow navigation.
4. Decouple event cursor/scroll and remove the fixed-size event-text truncation.
5. Implement generic per-table `Alg_Window` instances and the table manager/toggles.
6. Improve Settings path/paste UX, visible drop zone, and font.

## Verification checklist

- Run the project's Odin build/tests with `-strict-style` and `-vet` on the target Odin version (`dev-2026-10:84bc3fc21`).
- Verify three results exist: compression + both decoders; selecting either decoder keeps `MODE DECOMPRESS` active through reset, seek, playback, and `DONE`.
- Fit the camera on small, large, off-origin, and non-uniform meshes; confirm the whole model is visible.
- Test browser/event list clicks at row boundaries and after scrolling; test Up/Down after focusing the event list.
- Scroll through a trace larger than the current text buffer and confirm every event remains reachable.
- Confirm each `DEF_TABLE` yields its own independently movable/closable window and that values update during replay.
- Paste a full `.obj` path; drag/drop a valid OBJ and an invalid file; verify clear feedback.
