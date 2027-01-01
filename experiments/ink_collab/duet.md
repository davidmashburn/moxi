# Draw a butterfly together

Duet puts two editable, 400 × 400 pages in one macOS window. Draw with
the mouse. A uses teal and B uses violet. Both pages start offline.
**Save SVG** keeps an editable drawing. Closing the window ends the
session and discards unsaved work, previews and history. Both artists and the
reflection script run on this Mac. A private preview appears only on
the requesting artist’s page. Anyone looking at the screen can see it.

## Open it

Use the [paired demo’s Mojo and ymo setup](README.md#run). Build once
into a new directory and run from the active environment.

```sh
bash experiments/ink_collab/duet.sh build "$HOME/Ink-duet"
"$HOME/Ink-duet/duet" --example
```

The example adds one stroke to each page. Omit `--example` for blank
pages. Use `--check` to link the pages, reflect, accept and encode the
result in memory without opening a window.

1. Choose **Link pages**. A’s wing and B’s butterfly body now appear
   together. Each artist still owns their own Undo stack.
2. Press **R**. Only A sees the mirrored coral wing. Click on B’s page
   to add a violet dot. It appears on both pages while A’s preview stays open.
3. Press **A** to keep the reflection. **Z** removes the added wing from
   both pages and leaves the dot. **X** restores the wing.
4. Press **U** to pause. Press **J** to remove B’s dot on B’s page.
   **L** merges the deletion. Draw more strokes on either side.

| Action | Artist A | Artist B |
| --- | --- | --- |
| Undo / Redo | Z / X | J / K |
| Reflect | R | M |
| Accept / Dismiss | A / D | Y / N |
| Save SVG | S | F |

**L** always links and **U** always pauses. Tab moves among available
controls. A click draws a dot. Drag within one page to draw a line.
Leaving the page while drawing cancels the stroke. A stroke can contain
at most 1,024 distinct consecutive samples.

## Save a page

Choose **Save SVG** above the page you want. Keep the suggested
`.ink.svg` extension. Reopen the copy in Ink to edit individual strokes.
The [editable file](duet_export.md) contains all committed marks on that
page, including received ones. A pending reflection appears on screen
but stays out of the saved picture. A save leaves the review open.

While paused, the two artists may save different pictures. A file has no
room identity or Undo stack. To continue drawing together, keep this window
open. The host encodes the whole file in memory before showing the standard
macOS save panel. Large exports can block the window.

## What gets shared

Each pen-up adds one native [mark](marks.md) to that artist’s ymo array.
Pause stops exchanges until you link again. Link shares the visible
strokes on both pages. While linked, each committed edit, Undo and
Redo sends another update. [Duet checks both outgoing copies](duet_wire.md)
for deleted stroke data before either page receives anything. If a check
fails, both pages pause. Your local edits and Undo history survive.

A stroke you draw and undo while paused leaves a clock and a deletion
record. Its shape stays local unless you restore it. Undo cannot take
back a stroke the other artist already saw. The
[model](duet.mojo) checks each operation through Moxi’s capability bus.
The trusted window supplies the caller and maps gestures to approvals.

Reflect sends the script the most recent visible stroke in the artist’s
own color. The host keeps the returned coral copy outside the document.
Acceptance checks the requesting side, current ticket and original writer
and clock. A newer stroke can coexist with that preview. Undo on the
requesting side drops the preview. An identical drawing at a different
clock cannot inherit approval. Dismissing a preview takes no Undo step.

These pages use fixed identities in one trusted process. They do not
exercise remote peer admission, encryption, an external model or stylus
pressure. The [two-process color demo](live.md) covers local files and
restart. [Yjs interoperability](marks_oracle.md) covers the binary mark
frames separately.

## Check the behavior

```sh
mojo run -j 1 -O1 -D ASSERT=all -I src -I "${YMO_ROOT:-../ymo}" -I experiments/ink_collab experiments/ink_collab/duet_test.mojo
bash experiments/ink_collab/duet.sh replay /tmp/ink-duet-new
```

The AppKit replay requires a desktop and a new output directory. It
drives native mouse, key and accessibility actions. The first 19 captures
cover canceled gestures, a held pen, offline drawing, private preview,
interleaved work, approval, separate histories and repeated Pause.
Check steps 5–9 for the preview, new dot, acceptance, Undo and Redo.

Frames 19–21 add seventeen 1,024-point strokes, preview the
last one and undo it. Both pages together would add 34,782 line commands
to an AppKit scene limited to 32,768. Above 8,192 committed vertices per
page, the view renders the committed drawing to an 800 × 800 bitmap
and draws previews separately. The original marks remain editable.
The replay checks the native event and command overflow counters.
The [page cache trial](duet_latency.md) compares drawing both pages
again with reusing a committed image until the next local or received
edit. Live drags and private reflections remain vector overlays.
Before adding Save, all 19 original captures matched the earlier
vector-only run byte for byte.
The [redraw trial](duet_cold.md) tests whether unchanged portions
of the previous image can also help after a new stroke.

Frames 22–24 focus Pause, press Space during a drag and then draw on A.
B must never see the new mark. Earlier steps cover the U shortcut and
a macOS accessibility press during a drag. The replay also tries a
previously valid accessibility button against a new preview.

The host redirects Save to the capture directory. A Python 3 check reads
the four SVGs. Expect two marks during review, four after acceptance and
three each after the two artists undo different marks. The saved pictures
have different colors in the two three-mark cases. This check skips the
native file chooser.

The [reopen test](duet_reopen.mojo) reads those four files with Ink.
It compares every byte with the drawing expected from the scripted
gestures, moves a point on every stroke and saves each edited drawing
to a temporary file. Another read checks every mark and a further
edit and Undo. The [headless codec test](duet_export.md) also covers
a tap and a line of varying width.
