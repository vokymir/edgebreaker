/*
Package cmd is the Edgebreaker visualizer GUI (Raylib + raygui).

It is an immediate-mode UI: each frame `main.odin` rebuilds the whole screen
from `App` state. There is no retained widget tree beyond plain state structs.

Data split:
- `src/ebk_vis` (`vis.*`) owns trace replay/model (Playback, tables, mesh state).
  It knows nothing about drawing.
- `cmd` owns windows, input, layout, and drawing. It reads Playback and renders.

Frame flow (main.odin):
  init_app -> InitWindow/init_font/apply_style
  loop:
    handle_dropped_files / handle_global_keys
    vis.update_playback(...) while playing
    BeginDrawing -> draw_settings or draw_vis -> EndDrawing
  cleanup

App state (main.odin):
  App holds screen/mode, input buffers, loaded Results + selected replay index,
  floating panel rects/z state, Alg_Window list (per-table scroll/geometry),
  Playback (replay cursor/tables), Camera, viewport overlay toggles, and a small
  depth buffer used for cheap 2D label occlusion.

Panels (panels.odin):
  Panel is a floating window (rect, open/minimized, drag/resize state, z).
  draw_vis collects visible panels, brings clicked one to front, sorts by z, then
  draws bottom-to-top. Only the frontmost panel under mouse (or captured panel)
  receives input; others are drawn with GuiLock so raygui doesn't steal clicks.
  draw_one_panel dispatches content by panel identity/table name.

Compression layout (panels.odin):
  default_alg_window_rect computes deterministic non-overlapping rects from the
  Playback panel position and viewport bottom. Rows (uniform gap):
    row 1: STACK | VERTICES
    row 2: SYMBOLS (full width)
    row 3: TOPOLOGY | COMPONENTS (smaller, bottom-aligned to viewport)
  Rects are computed by name; no hidden layout framework.

Viewport/rendering (render.odin):
  update_camera handles orbit/fly input. draw_viewport_content renders mesh into
  a scissor+viewport region with an explicit projection matching panel aspect.
  Faces are slightly shrunken for visible edges. Marks are 3D (depth-tested).
  ID labels are 2D text; build_depth_buffer rasterizes shrunken front faces into
  a low-res CPU depth buffer so labels don't pop through gaps cheaply.
  focus_camera_on_point moves camera target (zoom/move only; no playback seek).

Double-click focus:
  table rows/cells detect a left double-click and call focus_camera_on_point with
  the corresponding mesh target (gate corner, vertex, triangle center, etc.).
  Playback cursor is not changed.
*/
package main
