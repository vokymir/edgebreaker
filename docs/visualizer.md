# Edgebreaker visualizer

The visualizer replays real offline logs produced by the compression and
decompression algorithms. It does not reimplement edgebreaker and it does not
spawn the `ebk` CLI: `pkg/runner` loads an OBJ, drives `pkg/edgebreaker` through
a listener, writes one log per run, parses the logs back from disk, and hands
the parsed logs and decoded meshes to the UI.

## Requirements

- An Odin compiler with the bundled `vendor:raylib` bindings (raylib 6.2).
- A C toolchain available to Odin.
- Linux: X11 development headers/libraries for GLFW (`libx11-dev` and friends).
- macOS: Xcode command line tools (for Cocoa/OpenGL frameworks).

The raylib libraries vendored with Odin are used by default, so a system-wide
raylib installation is not required.

## Build

Run these commands from the repository root. Replace `odin` with the full path
to your Odin executable if it is not on `PATH`.

### Windows

```powershell
odin build src/cmd/ebk       -out:ebk.exe
odin build src/cmd/ebk-vis   -out:ebk-vis.exe
```

### Linux and macOS

```sh
odin build src/cmd/ebk       -out:ebk
odin build src/cmd/ebk-vis   -out:ebk-vis
```

You can also skip the explicit build step while developing:

```sh
odin run src/cmd/ebk-vis
```

`src/cmd/ebk-vis/run.fish` contains the equivalent one-line command for fish
users.

## CLI trace logs

The CLI flag is `-trace:<path>` (single dash). Example:

```sh
odin run src/cmd/ebk -- assets/simple/tetrahedron.obj -out:tetrahedron.ebk -trace:compress.log
odin run src/cmd/ebk -- tetrahedron.ebk -out:tetrahedron-wz.obj -decoder:WRAP_AND_ZIP -trace:wrap-and-zip.log
odin run src/cmd/ebk -- tetrahedron.ebk -out:tetrahedron-sr.obj -decoder:SPIRALE_REVERSI -trace:spirale-reversi.log
```

On Windows use `.\\ebk.exe` instead of `odin run ... --` if you built the
binary.

Only the two implemented decoders are accepted:

- `WRAP_AND_ZIP`
- `SPIRALE_REVERSI`

## Visualizer workflow

1. Start `ebk-vis`. It opens on the **Settings** screen.
2. Pick an `.obj` file using the built-in browser or drag and drop it onto the
   window. The browser starts in your home directory and only lists folders and
   `.obj` files.
3. Optionally change the output directory. It defaults to a per-user cache
   directory.
4. Click **Run compression + both decoders**. The runner creates:
   - `<name>.ebk`
   - `<name>.compress.trace.log`
   - `<name>.wrap_and_zip.trace.log`
   - `<name>.spirale_reversi.trace.log`
   - one decoded `.obj` per decoder
5. The app switches to **Vis**. Use the combo box in the top right to choose
   compression, `WRAP & ZIP` or `SPIRALE REVERSI`.

### Playback controls

| Input | Action |
| --- | --- |
| `Space` | Play / pause |
| `Enter` | Step forward |
| `Backspace` | Step backward |
| `R` | Reset camera framing |
| `Esc` | Back to Settings |
| Drag in viewport | Orbit |
| Mouse wheel | Zoom |
| Arrow keys | Orbit |
| Click event row | Seek to that event |

The **Vis** screen shows the mesh with the active triangle, vertex and corner
highlighted, the full event stream with physical log line numbers, and a
replayed table view (`SYMBOLS`, `TRI_STEP`, `VERTEX_MARKS`, stacks, glues,
zips, holes, VID, ...). Table values are reconstructed by replaying the log, so
scrubbing backwards works without re-running the algorithm.

## Trace format

Logs are line oriented and start with a version comment. Unknown lines are
reported as issues instead of aborting playback.

```text
# ebk trace v1
SOURCE assets/simple/tetrahedron.obj
MODE COMPRESS
TRIANGLES 4
PHASE CONNECTIVITY
DEF TABLE SYMBOLS 4
DEF TABLE STACK DYN
TRI 0 11
T 0 C
PUSH STACK 7
POP STACK 7
V 3 0.10000 0.20000 0.30000
DONE
```

Useful event examples:

- `T 1 S` — triangle step 1 was classified as `S`.
- `DEF TABLE STACK DYN` — define a table named `stack` with dynamic length.
- `TRI 0 11` — step 0 processes the triangle containing corner 11.
- `GLUE 3 7` — corners 3 and 7 were glued.

The format is implemented once in `src/pkg/trace/trace.odin`. Core algorithms
only emit typed events through `src/pkg/edgebreaker/events.odin`; serialization
and parsing live in the trace package.

## Source layout

- `src/pkg/trace/` — event kinds, writer, parser and `Log`.
- `src/pkg/edgebreaker/events.odin` — typed wrappers used by the algorithms.
- `src/pkg/runner/` — shared in-process runner used by the visualizer.
- `src/cmd/ebk/` — CLI with optional `-trace:<path>` output.
- `src/cmd/ebk-vis/` — settings and vis screens.

All of this uses the same public `pkg/edgebreaker` API as the CLI; there is no
separate visualizer-specific copy of the algorithms.
