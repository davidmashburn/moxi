# Two local mouse seats on one Canvas

This opt-in replay compares the existing single Canvas session with two overlapping
header drags on one flat document. No native registration or router edits are
required. From the repository root in a configured Mojo 1.1.0 environment, run

```sh
mojo run -I src experiments/seat-canvas/baseline.mojo
mojo run -I src -I experiments/pointer-ink experiments/seat-canvas/check.mojo
```

Pass an existing empty directory as the final argument to the second command to
save the version 1 packet trace, scene panel bounds (TSV), and software frames
(PPM). The test reads the trace back before running the comparison.

## What the replay measures

The same six decoded events drive the stock App via `dispatch_canvas` and the
experiment via `SeatCanvas.dispatch`. Both start with 80 × 80 nodes at (40, 40)
and (200, 100). Both downs precede either move. After both moves and before
either up, the original document is unchanged.

| Route | A preview and final origin | B preview and final origin | Undo entries |
| --- | --- | --- | --- |
| Stock Canvas | (40, 40) | (240, 130) | 1 |
| Two seats | (70, 60) | (240, 130) | 2 |

The stock capture reads the running App. The experiment publishes the composed
preview through a CanvasView in a fresh App with the same viewport. Both use
retained paint, the Canvas scene overlay and the software renderer. The checks
compare each document rectangle with its retained panel and scene command,
probe occupied and vacated pixels, and compare the full dual preview RGB image
with commit and redo. The optional selection frame adds a cyan disk for seat 0
and two amber bars for seat 1. The standard minimap overlaps the bottom of B.

## Policy and limits

- One seat is one participant with one assigned mouse and one active contact.
  Use `join` with a strictly newer epoch when replacing a disconnected seat.
  The pointer-ink envelope carries seat, device, epoch, pointer and generation.
  Supply increasing down generations per assigned mouse. Captured moves and
  releases must match that complete contact, even outside the viewport.
- CanvasSnapshot hits the visible preview. Each seat uses CanvasState for
  selection, drag threshold, zoom conversion and preview. During a tie the
  lower seat's active preview is visible. Each delta starts at the committed
  object. The first changed commit advances that object's revision and cancels
  competing previews. A click cannot win. Unrelated drags keep their offsets.
- CanvasState commits into one shared CanvasHistory in release order. Undo and
  redo replace the document and end all captures. Retirement uses Canvas delete,
  clears affected selections and keeps unrelated captures alive. Undoing delete
  cannot revive an old contact. All document changes must go through this
  adapter. The experiment assumes ordered input within a contact.
- For a merged host use `merged=True` and `mouse(event)`. It exposes one
  logical pointer. An ambiguous second down cancels the preview. Untagged
  events cannot reveal silently mixed devices or identify late generations.
- The experiment covers single-node moves on a fixed camera, with no child
  controls, ports, groups, resize, keyboard, pen, persistence or transport.
  It does not discover devices, authenticate participants, change the public
  router or claim physical input support.
