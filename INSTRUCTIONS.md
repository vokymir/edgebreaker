# what to finish in compression screen

- topology & components windows are a little much too high - they overlap with
  the symbols window. just make the gap the same width as between playback &
  stack a align bottom with viewport bottom.
- vertices window should rather display "{orig}\t{new}\t{correction:.2f}" to
  save on space and make the order simple to grasp
- topology entries should be labeled "triangles\thole length" and the values
  should be like "{s_step}L <> {arrival}{side}" and side should be either R or L
- component entries should be simple, don't "leftpad" zeroes on idx
- all windows must be scrollable (stack, vertices, symbols, topology,
  components)
- the playback speed should be named "speed" instead of "slow" and be from 1 to
  100 by default
- in the viewport window, the issue with pink corners z-index fighting with
  default grey triangle is still there - just put the pink triangle a little bit
  "over" the triangle
- in the viewport window, the labels for tris/vtxs which are not visible
  (cullface) shouldn't be visible also, because now its cluttered...
