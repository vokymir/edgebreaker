# Current visualizer instructions 

Let's break it down between individual screens.

## compression

- its done, ok - don't break it!
- its important that any change doesn't change the behaviour of this
  window/panels

## wrap & zip

- the initial triangle should also have a blue arrow at the "base" (edge
  opposite to tip) :)
- in viewport panel, the last_sym & last vertex in the upper right should have a
  little y offset - to be "a one line below" where it currently is
- after that its done and don't break it

## spirale reversi

- show the same (received) tables as in wrap & zip
- the temporary tables what should have be there:
    - stack (gates) - same as in other
    - glues - the opposite corners which are mapped from the beginning should be
      displayed in a table - just which 2 corners are glues, one below other
      one. after the glue is applied, it should vanish from this table
    - holes/handles - a table with step/triangleID and hole length - as stored
      in Spirale_Reversi_State.handle_s
