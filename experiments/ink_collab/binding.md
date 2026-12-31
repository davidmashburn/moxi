# Keeping path identity through an Ink round trip

Use explicit, unique path IDs for this experiment. Keep the IDs alongside
the imported marks while editing. Save with `BoundDrawing.export_svg()` so
the IDs travel with the drawing. Do not reattach a detached list of IDs to
an independently edited SVG.

## Why the wrapper owns the save

Ink's ordinary SVG reader checks IDs but does not store a path ID in a
`Studio` mark. Two paths with equal geometry and paint can trade places and
produce byte-identical `plain_svg` output. A geometry match, paint match or
saved index cannot tell which of those two paths received an edit.

`BoundDrawing.read` uses Ink's reader for the document and its markup parser
for path IDs in source order. The in-memory sidecar maps each live mark slot
to its ID. `Studio.move_layer` changes display order while retaining the
slots. On save, the wrapper walks layer order and each layer's display list,
then inserts the corresponding IDs into Ink's own exported path tags. It
reopens the result to check the ID sequence and detect collisions with
generated layer IDs. This depends on the current writer emitting one path
per line in display order.

## Scope

- One editable solid fill per path. Only unprefixed SVG, group and path
  elements are supported. Styles, strokes, references, definitions, comments
  and XML declarations are outside this subset. IDs use 1–128 ASCII letters,
  digits, underscores, dots or hyphens.
- The wrapper edits fill RGB, preserves alpha, and moves whole layers. Start
  a fresh import after external structural edits. A deleted target fails
  lookup. A copy needs its own ID. An unnamed or duplicate ID fails import.
- The caller must preserve ID ownership across revisions. Deleting a path
  and giving its ID to another object is indistinguishable from editing the
  original object. This experiment cannot detect ID reuse. Do not mutate
  the wrapped Studio or sidecar directly.
- The original moth fixture has no path IDs. This experiment does not
  infer IDs for it or change the interactive demo.

## Verification

From the repository root in the Mojo environment, run

```sh
mojo run -D ASSERT=all -I src -I ../ymo -I experiments/ink_collab experiments/ink_collab/binding_test.mojo
```

The test moves a layer, reopens, paints one of two identical cubic shapes,
and restores order and paint to compare the entire canonical SVG. It also
checks bare-export identity loss, deletion, duplicate and missing IDs, a
newly named copy, a generated layer ID collision and a use reference.
