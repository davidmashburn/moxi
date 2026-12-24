# Dynamic geometry sketchpad

Draw four segments in a blank macOS window, join their midpoints, and drag the original vertices to explore why the inner quadrilateral stays a parallelogram. The construction follows steps 1–11 of Tour 2 in the [2002 Workshop Guide, printed pages 5–6](https://people.math.sc.edu/sharpley/math532/GSP_Wshp_Guide.pdf#page=7).

From the repository root, with Pixi and the macOS command-line developer tools installed, run:

```sh
python3 examples/sketchpad/run.py
```

1. Choose **Segment** in the toolbox. Press at the left corner, drag down and right, then release. You can also click the two endpoints. Start each successive drag on the previous endpoint. Draw the second side toward the right, the third toward the top, then close the fourth on the first point. A blue ring marks an existing endpoint under the drag.
2. Choose **Arrow**. Drag a corner and then the middle of an outer side. Their adjoining sides follow. Dragging one of several selected sides moves them together. Click in white space to clear the selection.
3. Click each side once in clockwise or counterclockwise order, away from the endpoints. Plain clicks accumulate. Clicking a selected object again removes it. Points take priority over nearby lines.
4. In the macOS menu bar choose **Construct → Midpoints**, then **Display → Show Labels**. The four midpoints remain selected in construction order. Choose **Construct → Segments** to connect them, then click white space to see the labels and both outlines.
5. Drag any outer vertex and watch the two adjacent midpoints move while the mouse is held. Try folding the figure inward, then moving the vertex back. Try dragging an individual midpoint. Its position is determined by its two parents. If you drop a corner exactly on a midpoint, the next drag picks up the free corner.

The editable sketch lives in memory for the life of the window. Relaunch to start another sketch. This example covers the construction portion of the tour. The later measuring and caption tools are outside its scope.

## Reproduce the checks

```sh
python3 examples/sketchpad/run.py --model-check
python3 examples/sketchpad/run.py --replay /tmp/sketchpad-tour2
```

`python3 examples/sketchpad/run.py --build-only` builds the standalone app in `dist/sketchpad/Sketchpad.app`. The replay has its own executable and links the shared backend test driver. Both entry points mount the same Mojo host, editor and geometry.

The replay opens two fresh windows in succession and builds each figure through AppKit pointer events and the installed menu items. The first fixture follows the printed outline. The second uses different coordinates and traverses the edges in the opposite order. Each fixture directory contains content-view PNGs and a state trace with selected object IDs, edge endpoints, midpoint parents and coordinates. Assertions check menu availability, shared endpoints, selection order, live motion, release and reversal. An active macOS GUI session is required for the window and replay.

The replay posts mouse events to the app’s own queue. In replay mode the canvas accepts the first click even if the window is still inactive. It calls enabled menu items directly and checks that incompatible items are disabled. Tracking-area transitions and loss of key status are injected through their AppKit callbacks. This does not test physical menu tracking or application switching.

Compare `07-inner.png` with `12-restored.png` after reversal. The trace records pointer phases (0 down, 1 drag, 2 up) in local coordinates, menu availability, selections and parent IDs. Exclude the two kinds of nanosecond timing lines when comparing runs. The guide supplies the order and illustrated landmarks. The compact two-tool palette, blue highlights, hit distances and exact coordinates are choices for this example.

To reuse another checkout’s locked Pixi environment, set `MOXI_PIXI_MANIFEST` to its absolute `pixi.toml` path. The launcher checks that the lockfiles match, skips installation in the other environment and builds this checkout’s sources. The Kiwi build fetches its pinned headers from GitHub.

Each vertex has a stable key in Moxi’s Kiwi-backed `ConstraintRegion`. Each midpoint has two required linear equalities, one per axis. A free vertex has a preferred position and the canvas supplies the required bounds. Shrinking the window can move a vertex to the edge. Widening the window restores its preferred position unless the user has moved it. An Arrow drag starts from the positions visible when you press, even if the window shrinks before the first movement. The scene and the hit test both read the published coordinates.

The replay checks midpoint coordinates against arithmetic during a held drag, outside the window, and after a resize. A captured corner follows movement along the edge, follows the pointer back inside, and stops on mouse-up even when released outside. The trace includes solver build counts and timings from synthetic pointer dispatch through frame publication.

The sketchpad publishes the toolbox and drawing together, using the same frame order as the interactive line fractal. The fractal can send its segments to a Metal canvas. The sketchpad uses a Moxi scene for segments, point markers and text.
