# Current visualizer instructions 

Let's break it down between individual screens.

### last prompt

well, the arrows are done. the ONLY but IMPORTANT ISSUE is the ZIP now. We didn't understand each other properly. before the two triangles are zipped they must be visible detached, ie their vertices are not all the same. that were done via the jitter. but when zip happens, the common edge between those two triangles need to merge into one, which requires at least one vertex to change its coordinates. what was happening is that all vertices in both triangles just snapped to their final positions, which is not what I need. I want only the "newer"=zipped triangle to adjust its according vertex positions to what the other triangle has. that is here because the user of the app will then understand, that at this step, those triangles are zipped together, but the final geometry is not yet known. For that a geometry pass works.

## compression

- its done, ok - don't break it!
- its important that any change doesn't change the behaviour of this
  window/panels

## wrap & zip

- the other VERY IMPORTANT thing for alg understanding is to have a "zipping"
  phase for it. Therefore, the visualizer mustn't automaticaly show the
  triangles in their "correct places" but rather show them only disjointly - the
  only information the decoder knows is the edge which is shared with the
  previous triangle. SO, it must be visibly detached & on ZIP (emitted from
  encoder) visibly attached - each individual triangle.
- the "Wrap&Zip traversal" info box with just one arrow should be removed.

## spirale reversi

- wait until wrap & zip is done
