# Current visualizer instructions 

Let's break it down between individual screens.

## compression

- its done, ok - don't break it!
- its important that any change doesn't change the behaviour of this
  window/panels

## wrap & zip

- wonderful work with the geometry, now it is just WOW
- GRAVE ISSUE: when creating new triangle, you create it somewhere (I assume on
  final position) and then change the position to the displayed one. This
  shouldn't be visible, it shouldn't be a step. It must be that (for the
  uneducated user watching this visualization) the triangle is created already
  at the displayed positions, because this creates a weird inconsistency.

### future work, just written down here

- the jitter/offset/whatever which is applied to the vertices sometimes makes
  the mesh appear too broken.

## spirale reversi

- wait until wrap & zip is done
