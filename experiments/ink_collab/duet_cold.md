# Reusing committed ink after a stroke

**Keep the existing brush geometry. Test two shared snapshots for dense
pages.** A new stroke on two linked pages took 18 ms to project and draw
from a shared snapshot, down from 279 ms for two fresh renders. All 20
page images matched the original RGBA bytes. An uncached picture still
took about 140 ms to build once.

Run `bash experiments/ink_collab/duet_cold.sh` with Mojo on PATH,
Git history containing `285208cc` and ymo at `../ymo` or `YMO_ROOT`.
The runner stages a disposable archive with the same Moxi and scratchpad
dependencies as the [drag trial](duet_latency.md). No native window is
needed.

## Why two snapshots help

Use the [revision check](duet_latency.md) to skip all work during a drag.
For a changed dense page, project its ordered strokes and compare the
actual drawing inputs against two saved pictures. The trial compares
color, point count and each vertex’s coordinates and width. Duet draws
only opaque, untransformed marks over white with a fixed pixel scale.

1. On an exact match, point this pane to that slot. Linked panes can
   show the same image and keep the previous one for Undo.
2. If one or both saved pictures are exact prefixes, copy the longer
   matching image and render the remaining marks in order. Otherwise
   start from white.
3. Finish the image before replacing the slot. Always protect the other
   pane’s visible slot. A paused artist can keep drawing in the other
   slot, including when their previous image was the prefix.

Two 800 × 800 RGBA images take 5,120,000 bytes in total. The experiment also
retains two projected Studio books and allocates temporary render buffers.
A display implementation would have to release a pane’s claim when it
returns to vector drawing, and clear both slots on session or renderer
replacement. Export must still use the model.

## What changed after each edit

The seed is nine 1,024-point straight or wavy strokes plus a dot from
the other artist. Each row times two real Duet projections and two output
images, first fresh, then with the shared slots. Timing excludes the byte
comparison. Unchanged panes are deliberately projected again here.

| Action | Fresh pair (ms) | Shared (ms) | Marks redrawn, A / B |
|---|---:|---:|---:|
| First linked frame | 285.5 | 147.7 | 10 / 0 |
| Append 145 points | 279.4 | 17.8 | 1 / 0 |
| Undo | 283.0 | 14.9 | 0 / 0 |
| Redo | 286.8 | 12.9 | 0 / 0 |
| Pause and add B dot | 273.1 | 13.0 | 0 / 1 |
| Undo B dot and replace elsewhere, same count | 273.8 | 14.5 | 0 / 1 |
| Add overlapping A stroke | 276.9 | 19.6 | 1 / 0 |
| Rejoin with both edits | 286.7 | 16.1 | 1 / 0 |
| Undo A after merge | 271.6 | 11.9 | 0 / 0 |
| Undo beyond retained history | 264.2 | 136.2 | 11 / 0 |

One low-priority run on a shared Mac, one sample per transition, Mojo
`-j 1 -O1` with assertions enabled. These numbers exclude event handling,
the ymo edit, scene assembly and AppKit presentation. Actual frame latency
and the current Save integration were not tested.

## Why simplifying geometry fails

Canvas antialiases each primitive. Painting the same partially covered
edge more than once can change its color even with a fully opaque brush.
The trial compares one fresh page with two alternatives. The first drops
equal-width interior points exactly collinear and between their neighbors.
The second draws round lines without the extra discs, retaining single taps.

| Case | Changed pixels after simplification | Changed pixels without discs |
|---|---:|---:|
| Nine straight strokes | 9,558 | 585 |
| Nine sine waves | 0 | 8,181 |
| Tap | 0 | 0 |
| Repeated point over a tap | 56 | 64 |
| Clipped corner and crossing | 0 | 55 |

Simplifying straight strokes reduced 117.5 ms to 1.6 ms but changed
their edges. The sine waves took 130.4 ms fresh and 123.4 ms simplified.
Omitting discs brought the waves to 60.6 ms but changed 8,181 pixels.

## Renderer boundary

The experiment copies a validated previous image into the renderer’s
pixel buffer immediately after `begin_scene`. That works for this exact
opaque, fixed-size case. The [Canvas adapter](../../src/moxi/canvas_renderer.mojo)
currently clears on begin and reports bitmap commands as fallbacks.
Before shipping prefix reuse, give the renderer an explicit way to start
from its own validated RGBA output. A smaller change can share exact
matches across panes and Undo without reaching into renderer internals.
