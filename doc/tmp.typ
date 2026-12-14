
= dead ends (blind ways)

1. handlers
idea: easily stream symbols/vertices over network "one-by-one" or easily change
the coding scheme (or change the output method, print to console to file easily)
bad because: some decoding schemes need to know metadata (number of vertices) in
advance and eg spirale-reversi even need to parse symbols from the end
last commit with handlers: 1e31aff93c1ba7f2195d5e453b1a1a55f7ab8bcb

2. explicit boundary
idea: in original eb. paper the current boundary is stored using half-edges
which I implemented as de-facto linked-list. It seems that for surfaces with
holes and handles (genus > 0) it is better to use triangle-marks and that it is
even simpler that original boundary approach
last commit with explicit boundary: d68b38456ab3cb26135065d7a407bd97de3f1fd4

3. decoder wrap&zip
what went wrong: forgot to zip after glue, took half a day to find
fix commit: 1851051097161e8cc8c3e2859a0f3b8016778ce6

= testing

- ran for 2h 28m 34s on this machine (all testing) in -o:speed (draco release) mode
- export in file `run_1797191381.jsonl` (not tracked)
- analysis in file `superlog69` (tracked)

the failing meshes (\# = 12) fails due to quantization - contains degenerate
triangles even before. namely it is for example `thingi10k/thingi_62587_g1.obj`
(you can see it is some 3d viewer 4 yourself)
