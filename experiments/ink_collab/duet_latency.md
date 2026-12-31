# Keeping the brush responsive on dense pages

**Cache each pane’s committed bitmap by drawing revision.** Rebuild it
when the committed strokes change. Keep the current drag and the private
reflection as separate vector overlays. This saves work throughout a
gesture. The first frame after committing a stroke can still stall.

Run `bash experiments/ink_collab/duet_latency.sh` with Mojo on PATH,
Python 3, Git history containing `285208cc` and ymo in `../ymo` or
`YMO_ROOT`. The script instruments a disposable archive of that Duet
revision. It uses the checkout’s Moxi libraries and scratchpad panel.
It leaves the running demo unchanged.

## What the frame costs

Both linked pages start with nine 1,024-point strokes and one dot. The
presenter draws each committed page into an 800 × 800 RGBA image. During
a 145-point drag, the trial builds a frame after every 24 updates, rotating
which strategy goes first. The timer covers `DuetView.frame`, including
preparing both panes, copying the images into the scene, controls and
overlays. Pixel comparisons and event dispatch run outside the timer.

| Strategy | Drag min / median / max (ms) | Bitmap builds in 15 frames |
| --- | ---: | ---: |
| Project and redraw both pages | 305.976 / 340.134 / 393.106 | 30 |
| Project and compare every ordered mark, color and vertex | 14.174 / 16.546 / 19.821 | 11 |
| Reuse projection and bitmap on matching revision | 0.399 / 0.489 / 0.864 | 12 |

These are six drag samples in one low-priority run on a shared Mac with
`-j 1 -O1` and assertions enabled. All strategies use the same instrumented
view. The redraw control retains the previous projection until replacing
it. This measures scene preparation only. Native drawing, presentation,
event latency and redraws of smaller vector pages remain unmeasured.

## What must invalidate the image

The trial increments a local counter before each append, receive, Undo
or Redo. This also covers accepting a suggestion. It records the new
revision only after the bitmap succeeds. All three strategies produced
byte-identical pairs of images on every frame. The test also compares
scene order, text, bounds, fill, stroke and line endpoints.

- Drag, cancel followed by private reflection, and pause reuse both
  committed images. Accept, Undo and Redo rebuild both linked pages.
  The weighted byte sum changed from 1,795,296,696 to 1,786,681,503,
  reverted on Undo and returned on Redo.
- While paused, a dot on the second page rebuilt only that page. Undo
  and replace that dot elsewhere before drawing the next frame. Mark
  count and checksum stayed the same, but the byte comparison against a
  fresh render still checked the new location.
- Relinking rebuilt both panes on receipt, even though just one image
  changed. Exact comparison saved one rebuild here. That frame cost
  368 ms by revision and 189 ms by comparison. Rebuilding both panes
  on Accept, Undo and Redo took 295–361 ms by revision.

Scope the cache to one drawing session. A replacement document can
reuse a revision number. Clear on replacement, any renderer or sampling
change, and return below the dense threshold. Never key on stroke count
or the checksum. Two retained images need 5,120,000 bytes beyond the
frame's own images. The trial also retains both projected Studio books.
For a dense page the presenter could instead keep the image, count and
whether this artist has a stroke. Keep SVG export reading the model.
