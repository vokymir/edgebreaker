# Current visualizer instructions 

Let's break it down between individual screens.

## all screens

- the viewport MUST include (togglable) option to display vertex position. that
  is, their absolute position. Therefore in compression window it must just show
  the original vtx position & in decompression the final vtx position
- all toglable info (orig/new V/T, vtx pos) should display in "panel" on mouse
  right-click on it - and it should also be displayed on the bottom of the
  viewport panel at all times & change based on what is hovered.

## compression

- its done, ok - don't break it!
- its important that any change doesn't change the behaviour of this
  window/panels

## wrap & zip

- the arrows - the visualizer window should in each triangle display its edges
  arrow - its either FREE_LEFT or FREE_RIGHT. show it as an arrow in that
  direction. These arrows can be found in decoders structure
  Decoder_Common_State.t . This functionality is CRUCIAL for algorithm
  understanding.
- the other VERY IMPORTANT thing for alg understanding is to have a "zipping"
  phase for it. Therefore, the visualizer mustn't automaticaly show the
  triangles in their "correct places" but rather show them only disjointly - the
  only information the decoder knows is the edge which is shared with the
  previous triangle. SO, it must be visibly detached & on ZIP (emitted from
  encoder) visibly attached - each individual triangle.
- the decoder does not know "original T/V" and it is not important, so please
  don't show it here, just "T" and "V"
- marks are also not important, so don't show them either
- visible panels should be expicitely (and by colour) divided into (received)
  (temporary). and the panels to show are: (received: symbols, vertices,
  components - the topology should be also there, but by default minimized,
  because its info is in temp panels) (temporary: stack (gates), holes, glues,
  pending holes) 
- the viewport panel info should on the up write last_tri & last vertex.
- the symbols panel should initialy show all symbols and incrementaly remove
  the last one after processing it, highlighting the one it is processing now
- the vertices panel should just show the vtx index & correction
- the components panel can be the same as in compression
- the topology panel can be also the same
- the stack panel can be also the same as in compression
- the holes panel should display all not-yet-consumed holes, that is if that
  becomes a pending hole, hide it. it should just simply display "tip
  corner\thole len".
- the glues panel should be very similar, displaying "corner <> corner" and also
  disappear after it is used.
- the pending holes panel should just do what would you expect

## spirale reversi

- wait until wrap & zip is done
