# overall

- the font rendering seems to sometimes be a little off - artifacts which made
  the text partly invisible???

- the whole application should be light-themed, its scientific after-all...

# compression

- the default window layout should be:
    - viewport & playback as is
    - under playback a stack & vertices (little resized to fit)
    - under that a symbols window
    - under that a topology window and a component window

- windows should be visibly differentiated by type - symbols&topology&vertices
  are saved in compressed mesh, stack is only temporary. (do color-different
  windows but also write it in the window label)

- playback window:
    - the phases (init, marking, connectivity) are ok
    - however, it shows the action in much greater detail than it should
    - init: just create the tables
    - marking: ok, but it should also display not-marking the inner vertices -
      its in the code, one loop over all vertices and just get if they are
      border or not.
    - connectivity: in the phase that goes through all border vertices (to send
      their geometry) it should only walk the border - now there is always one
      vtx visited (AND DISPLAYED!) which is not on the border per one on border
        - and yeah, there should be a window for vertices. this is an important
          information, which gets saved. and in this window a list of vertices
          should be shown always a (id/pos) (encoded position) as an array
          (which it defacto is)
    - slider: there should be just one - a slider which can be moved by user but
      it at the same time displays the info of phase.

- viewport window:
    - black dot is ok, pink dot does not really show the corner so instead do a
      small triangle in the corner place. that is a triangle with one tip on
      vertex and two on respective edges. this "corner triangle" should end in
      1/3 of edge length.
    - marks: black dot = unvisited inner, blue dot = unvisited border, 
      black X = visited
    - tri ID & vert ID should get a "double" but in the encoded world (so new
      tri ID & new vert ID)
