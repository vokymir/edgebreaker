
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

- run 4 7h 22m 55s :)
- export in file `run_1797071497.jsonl`

```sh
=== DIAGNOSIS ===
logs=2 records=531944 files=46257 skipped=81 done=24881 failures=67349
by failure:
  EQUALITY/NONE: 22724
  WORKER_EXIT/UNKNOWN: 21294
  MESH/DEGENERATE: 1622
  MESH/DUPLICATE: 32
  MESH/SAME_DIR: 840
  MESH/NONMANIFOLD_EDGE: 661
  MESH/NONMANIFOLD_VERTEX: 20169
  MESH/UNREFERENCED: 7
worker exit codes:
  4: 106
  11: 21188
=== ANALYSIS ===
logs=2 records=531944 runs=2 files=46257 skipped=81
compression:
  RAW: n=24987 avg=67358.92µs
  DELTA_PARALLELOGRAM: n=24881 avg=65096.60µs
  all: n=49868 avg=66230.17µs
decompression:
  WRAP_AND_ZIP: n=49762 avg=10939.70µs
  SPIRALE_REVERSI: n=49762 avg=10204.02µs
  all: n=99524 avg=10571.86µs
compression ratio:
  RAW: n=24987 avg=29.955% overall=16.384%
  DELTA_PARALLELOGRAM: n=24881 avg=30.002% overall=16.471%
  all: n=49868 avg=29.978% overall=16.427%
worker wall: n=24881 avg=790.28ms
```
