# Current visualizer instructions (compression screen focus)

## Fix now

- IMPORTANT: when you hit 10th triangle or vtx, label rendering adds `0`/garbage
  (stale buffer / formatting issue). Labels must be exact (`T{orig}/{new}`,
  `V{orig}/{new}`) with no leftover chars.
- Topology & components windows overlap symbols window. Keep bottom aligned with
  viewport bottom, keep same gap as between playback & stack, but reduce their
  height so their top does not go over the symbols window.
- Vertices window rows must display: `{new}\t{orig}\t({correction:.2f})`
  (no extra `)` / no trailing garbage).
- Don't show the window close (`X`) button; minimize (`-`) is enough (no reopen UI).
- Minimize (`-`) button placement should look normal/right-aligned in the title bar
  (do not place it awkwardly).
- IMPORTANT: viewport must respect depth for labels/vertex marks. Do not draw
  labels or vertex X/dot marks over geometry that is closer to the camera.
  Triangle back-face culling already works; keep it. Occlusion must be cheap
  (current CPU per-label-vs-all-triangles raycast is too slow / bad UX).
- Viewport ID controls: for Tri IDs and Vert IDs provide toggles for `orig` and
  `new` (both can be enabled). When both enabled, place them around the element
  so they don't overlap (one above/one below around triangle center; one
  above/one below around vertex).

## Later (after fixes above)

- QoL: double-click entries in windows to center/zoom viewport on the target
  (gate/vertex/triangle/component/symbol as applicable). Move/zoom only; do not
  change playback position.
