# Shared colors in Moxi Ink

Paint one moth in two offline copies. Connect them, inspect a scripted color
suggestion, and recover a color after simultaneous edits. Both artists run
inside one macOS window. Each has a separate ymo document and undo history.
The window starts fresh on every launch. It needs no account or model.

## Run

Use Moxi's locked Mojo environment and a sibling checkout of
[ymo](https://github.com/davidmashburn/ymo/tree/6e3be01283dd2d08feaf45534a527adaaab72935)
or set `YMO_ROOT` to that checkout's absolute path. See the
[scratchpad installation notes](../scratchpad/README.md#installing-from-a-clean-cache)
for the Canvas build backend override. Run from the Moxi repository root.

```sh
pixi run --locked bash experiments/ink_collab/run.sh native
```

The window needs macOS and the command line developer tools. The experiment
uses the checked-in [moth](../../examples/vector_editor/fixtures/moth.svg).
It leaves the fixture and the regular Ink application untouched.

## Try it

1. Press **Q** to paint A's left wing teal. Press **K** to paint B's right
   wing violet. **C** connects them. Each sees the other's color.
2. Press **P** to ask for a color on A's left wing. Paint B's right wing
   again. The suggestion still applies. Paint B's left wing instead and
   the suggestion expires. **R** requests a fresh one. **X** dismisses it.
3. Press **P**, then **A**. The confirmed fill reaches B. **Z** undoes A's
   edit. **U** undoes B's last available local edit.
4. Disconnect with **C**. Paint the same wing differently in each copy.
   Reconnect with **C**. The footer offers the other color for each disputed
   wing. **L** restores the left one, **H** the right one, and **M** keeps
   the remaining merged colors. Restoring makes a new paint by the artist
   who lost that choice. Editing that wing again retires the offer.

The buttons also support Tab and Return. A uses **Q** and **W**, B uses
**J** and **K**. Pressing the same color again returns the wing to gold.

## How it works

- [Editor](session.mojo) checks human paint, undo, scripted proposals and
  approvals through the [capability bus adapter](policy.mojo). The host
  supplies caller identity, constructs arguments and binds each review to
  a wing, RGB value and observed version. A script has no replication API.
  A local approval covers only changes already observed.
- [Replica](replica.mojo) stores opaque RGB values in two map keys.
  [Incremental exchange](sync-trial.md) sends both diffs even when vectors
  match. A private ymo map lookup distinguishes equal-color replacements
  and deletion. The experiment needs a supported version API before reuse.
- [Workspace](workspace.mojo) remembers the common version at disconnect.
  If both sides change a wing to different colors, it retains the losing
  choice until dismissed or superseded. This only works because the host
  can inspect both offline copies before merging. It cannot reconstruct
  arbitrary lost edits from a merged document.
- [Projection](moth.mojo) checks the two upper contours, applies the fills
  in Ink, then exports plain SVG. The [preview](moth_scene.mojo) reopens
  that SVG and draws all 19 paths through Canvas for the bitmap surface.
  The separate [path identity trial](binding.md) tests explicit IDs on
  other drawings. The moth still uses its original unnamed contours.

## Checks

Run these commands from a shell with the locked Mojo environment active.

```sh
bash experiments/ink_collab/run.sh test
bash experiments/ink_collab/run.sh build
bash experiments/ink_collab/run.sh replay /tmp/ink-frames-new
bash experiments/ink_collab/oracle.sh
bash experiments/ink_collab/recovery.sh
bash experiments/ink_collab/peers.sh
```

The replay needs a fresh directory and an interactive macOS desktop. It
drives the real AppKit host through the keyboard and accessibility actions,
asserts model state and captures each step. Inspect the PNGs for layout.
The log measures dispatch through frame submission, including the nested
exchange interval. This excludes queueing and physical screen refresh. On
one busy macOS arm64 run, submission took 5–89 ms over 21 actions. The
12 connected actions spent 32–167 µs each in exchange. These short samples
cannot predict interactive latency on another machine.
The build command checks the uninstrumented window and discards the binary.

The optional oracle requires Node and a cached Yjs 13.6.33 package or a
`NODE_PATH` containing Yjs. It exchanges actual v1 updates in both directions.
The recovery trial needs a C compiler and SQLite. It exits deliberately on
either side of COMMIT and retries the same approval after reopening. It
uses private journal methods for one stream of trusted full snapshots.
The interactive window does not yet journal its edits.

The [separate-process trial](peers.md) restarts two local writers and
exchanges framed snapshots. Other standalone trials cover [reshaping a
wing](reshape.md), [concurrent layer moves](layers.md), [raster
compositing](raster.md) and [expiring cursor previews](presence.md).
Each note includes reproduction instructions.

The window is an in-process experiment with trusted peers. Never feed it arbitrary
updates. The bus authorizes local commands and cannot authorize the contents
of a raw document update. The trial has no peer authentication, remote
revocation, general shared layer tree, or production file format.
