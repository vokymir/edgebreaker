# what is done

- font, very good
- overall its very good, but those things remain an issue:

# what needs fixing

- marks: the pink X must not exist, instead use "empty dot" - outline only, the
  blue dot shouldn't exist in the first place. it must start as everything just
  being black dot and after the "marking phase" all of it will be either black
  dot or empty dot. only in connectivity phase will it incrementally become X
- the vtx ID should be below the vertex and centered on X-axis, the tri ID
  should be centered in the triangle (take into account the label w/h in both
  cases)
- drop the "active triangle" color - the current corner is sufficient
- the current corner is awesome, but it sometimes is maybe behind some triangle,
  maybe some z-index float issue makes it like dotted, or even invisible but
  sometimes visible... should be always ok
- vertices window should be scrollable, the vertices saved as:
  "{orig}\t{new}\t{correction}" and the "header row" should be there with those
  texts
- the playback window has the speed slider - its labels are out of the window,
  make it fit nicely
- in the stack window, you say "cell" but rather call it "gate"
- in the viewport window, some text are not visible under buttons (tri id...) so
  move the buttons to "new line" under text
- components window (and topology) have some leftovers from dark mode and
  it is not nicely visible
- in the layout, there is a lot of space between symbols & topology/components
  so make the latter heigher to fit nicely
- the topology is weird - after pushing just one value (in
  assets/medium/torus.obj) at the end, it all of a sudden has a lot of -1 values
  in an array??? this should be just a simple "tuple-like" value which is
  independant of all other (previous) corners...

# ask if not sure :)
