# Current visualizer instructions (compression screen focus)

## Fix now

- Minimize (`-`) button placement should look normal/right-aligned in the title bar
  (do not place it awkwardly).
- IMPORTANT: viewport must respect depth for labels/vertex marks. Do not draw
  labels or vertex X/dot marks over geometry that is closer to the camera.
  Triangle back-face culling already works; keep it. Occlusion must be cheap
  (current CPU per-label-vs-all-triangles raycast is too slow / bad UX).
- small change to rendering - now edges between triangles have a small gap and
  through that a lot of labels "pop through" and so please close that gap
- make the marks (black dot, "empty" dot, X) bigger - should be relative to the
  average triangle size, so it scales with the mesh size. Also, the "current
  vtx" dot should scale with the mesh size.
- the buttons for vertices & triangle IDs are overlayed with some cam button??
  it doesn't belong here??? it is already in the "menu" up. and its labels are
  x-offsetted or whatever and they are not at the same place as the buttons. the
  Marks button should get its own row, since it has its own role.

## Later (after fixes above)

- QoL: double-click entries in windows to center/zoom viewport on the target
  (gate/vertex/triangle/component/symbol as applicable). Move/zoom only; do not
  change playback position.
