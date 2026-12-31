# Draw a butterfly together

Duet puts two editable, 400 × 400 pages in one macOS window. Draw with
the mouse. A uses teal and B uses violet. Both pages start offline.
**Closing the window discards the session.** The two artists and the
reflection script run on this Mac. A private preview appears only on
the requesting artist’s page. Anyone looking at the screen can see it.

## Open it

Use the [paired demo’s Mojo and ymo setup](README.md#run). Build once
into a new directory and run from the active environment.

```sh
bash experiments/ink_collab/duet.sh build "$HOME/Ink-duet"
"$HOME/Ink-duet/duet" --example
```

The example adds one stroke to each page. Omit `--example` for blank pages.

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

**L** always links and **U** always pauses. Tab moves among available
controls. A click draws a dot. Drag within one page to draw a line.
Leaving the page while drawing cancels the stroke. A stroke can contain
at most 1,024 distinct consecutive samples.

## What gets shared

Each pen-up adds one native [mark](marks.md) to that artist’s ymo array.
Link exchanges complete updates, including retained history. While linked,
each committed edit and history operation exchanges updates again. The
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

The last three frames add seventeen 1,024-point strokes, preview the
last one and undo it. Both pages together would add 34,782 line commands
to an AppKit scene limited to 32,768. Above 8,192 committed vertices per
page, the view renders the committed drawing to an 800 × 800 bitmap
and draws previews separately. The original marks remain editable.
The replay checks the native event and command overflow counters.
All 19 original captures matched the earlier vector-only run byte for byte.
This is a correctness test. It sets no latency target for large pages.
