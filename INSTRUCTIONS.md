# Current visualizer instructions 

Let's break it down between individual screens.

## compression

- its done, ok - don't break it!
- its important that any change doesn't change the behaviour of this
  window/panels

## wrap & zip

- the "Wrap&Zip traversal" info box with just one arrow should be removed.
- the "no jump after zip" you've done is just brilliant
- there is a new issue (old issue reintroduced): on the first step of geometry
  phase, all vertices jump to some other coordinates. It should be an easy fix,
  let them be where they are & only snap them to position as the geometry pass
  does it. the "drawn position" as displayed in the "selection info" panel
  doesn't change between the passes, but it definitely changes.

### future work, just written down here

- the jitter/offset/whatever which is applied to the vertices sometimes makes
  the mesh appear too broken.

## spirale reversi

- wait until wrap & zip is done
