# Take a Duet drawing into Ink

`drawing_svg(app: Duet, artist: Int) raises -> String` returns an editable
400 × 400 Ink SVG for `FIRST` or `SECOND`. Save the returned text as
`*.ink.svg`. Invalid artists raise. The host chooses the artist, obtains
consent and handles the destination and any write failure.

The function projects just that artist’s committed strokes with
`Duet.picture`. It never merges, accepts a proposal or serializes a ymo
update. Already shared strokes remain part of the drawing after pausing.
Colors and geometry can still suggest authorship. The file contains no
collaboration identities or history and cannot rejoin a session.

Run `experiments/ink_collab/duet_export.sh` with `MOJO` and `YMO_ROOT` set
as needed. The script builds and writes only temporary test outputs. The
headless trial observed the following results.

- A single tap reopened from 745 bytes. A pending reflection and another
  artist’s offline work left that file unchanged.
- After linking and accepting the reflected tap, both exports matched all
  1,375 bytes of a separately constructed Studio with the original tap, a
  variable-width stroke and the reflected tap. This compares the embedded
  metadata and the visible SVG. Both dots also had explicit circular paths.
- After pausing, a new peer stroke, an undone local stroke and another
  pending preview left the second artist’s export identical to the linked
  file. The preview ticket and local Redo remained available.
- Both files reopened with the expected page, layers, exact ordered mark
  data and empty history. A point edit and Undo worked on every mark.

The writer uses Ink’s `SizedDrawingSvg` with the Files limit of 256 MiB and
Studio’s internal ASCII text sink. The whole String and projected Studio
must fit in memory. Large files and resource exhaustion were not tested.
The trial checks `has_drawing_metadata` and runs `DrawingSvgDecoder` on
bytes read back from disk, matching the editable SVG route in
`examples/mobile/vector-editor/{application,base}.mojo`. It skips OS dialogs,
the host’s library copy and recovery steps, and third-party SVG rendering.
