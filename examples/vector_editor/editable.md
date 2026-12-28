# Editable pressure SVG experiment

This is a constrained interchange format: an ordinary SVG path renders the
mark in other viewers, while namespaced metadata retains exact author points
and pressure widths. It preserves the existing `svg_ink` path byte for byte.
Inkscape's normal path/node tools edit that fallback; they do not become Moxi
pressure node tools. If they change it, Moxi recovery refuses the stale source.

The portable Mojo codec has no XML, filesystem, platform, Studio or device
dependency. The companion Python file demonstrates the strict host XML adapter
and tests the installed Inkscape CLI; it is not a production XML library.

## Callable API

```mojo
from moxi_vector.svg_editable import (
    EditableSvgLimits, encode_editable_ink, recover_editable_ink,
)

var encoded = encode_editable_ink(points, UInt32(0xff008080))
var fragment = encoded.fragment(mark_id)  # ordinary SVG <g>, metadata, <path>

# A strict namespace-aware XML adapter must validate rendering context first.
var recovered = recover_editable_ink(
    payload, checksum, canonical_path_projection,
    version=1, encoding="base64-f64-le",
)
# recovered.points: List[InkVertex]; recovered.color: UInt32
# Move recovered.points^ into a replacement mark if the whole import succeeds.
```

Both calls raise on a bound, malformed data, unsupported version, invalid
scalar or mismatch. They return fresh values and do not mutate a document.
The caller must stage all recovered marks, then install a whole replacement
only after every required record succeeds.

`EditableSvgInk` exposes `payload`, `checksum`, `fallback`, `prefix(mark_id)`
and `fragment(mark_id)`. Prefix ends after `</metadata>`; suffix is `</g>\n`.
Ids are nonnegative integers, not caller-supplied XML. The metadata prefix can
be placed before the same streaming fallback path. This experiment itself
builds a capped per-mark fallback string; it does not bypass the existing
stream's state machine or add a new public raw-XML operation.

## Format and bounds

Namespace: `https://moxi.graphics/ns/editable-ink/1`. The `moxi:ink` element has
small `version="1"`, `encoding="base64-f64-le"` and 16-character checksum
attributes. Data is base64 **element text**, wrapped at 76 columns. The ordinary fallback
retains its existing capped compound-path `d` attribute; only the metadata is
moved out of attributes. The binary
layout, in little-endian order, is:

| Field | Bytes |
| --- | ---: |
| Magic `0x3149584d` | 4 |
| Version 1 / reserved zero | 2 / 2 |
| RGBA, red in high byte | 4 |
| Vertex count | 4 |
| IEEE Float64 x, y, width per vertex | 24 |

No positions or widths are quantized in metadata. Signed zero, subnormals and
all accepted finite Float64 bits survive. Coordinates are limited to absolute
1e12, widths to 0..1e6, matching the existing SVG geometry exporter. FNV-1a64
covers the binary metadata and detects ordinary corruption; it is **not an
authentication mechanism**. An intentionally reauthored, self-consistent SVG
has no cryptographic provenance.

Default limits are 4,096 vertices, 256 KiB metadata text and 2 MiB whole mark
fragment. Configurable ceilings are 16,384 vertices, 1 MiB metadata and 8 MiB
fragment. Over-limit marks raise; the app may explicitly export ordinary SVG
without editable metadata and report that loss, or retain its native archive.
It must not silently truncate source points. The decoder bounds input before
base64 allocation, validates header/count/length and every finite scalar before
allocating recovered vertices, then regenerates the bounded fallback.

## Safe recovery subset

The demo adapter accepts a flat SVG page with one metadata record followed by
one path per mark group, plus empty defs and Inkscape's nonrendering document
state. It limits document bytes (8 MiB), nodes (10,000), depth (8), marks (2,048),
metadata and path bytes. It accepts UTF-8 only and rejects DTDs, entities,
processing instructions, resource references, unknown rendering elements,
extra paths, inherited paint, CSS/style/class, effects and transforms.
Namespace prefixes and attribute order can change. Path ids added by the
editor are ignored. Path **attribute values** are kept exactly and reconstructed
in exporter order before the Mojo comparison. Benign equivalent reformatting
of path numbers or conversion of presentation attributes into CSS may reject.
A namespace alone never authorizes recovery.

Layers, ancestor opacity, mark transforms/offsets, arbitrary external SVG,
clipping/masking, arbitrary page origins, edited fallback nodes and renamed
mark group ids are outside this version. They safely reject rather than
silently dropping visual semantics. The app can retain the ordinary external
SVG through a separate import path; this codec does not implement that path.
The v1 fallback renderer is part of the compatibility contract: changing its
numeric precision or geometry requires retaining that decoder or versioning
the format. Canonical comparison is to the serialized fallback, so ordinary
sub-grid quantization in that fallback is unchanged.

## Reproduction

From this worktree, using the existing Mojo installation:

```sh
prefix="$PWD/.pixi/envs/default"
CONDA_PREFIX=$prefix MODULAR_HOME=$prefix/share/max PATH=$prefix/bin:$PATH \
  $prefix/bin/mojo build -O3 -I src \
  examples/vector_editor/svg_editable_check.mojo -o /tmp/moxi-svg-editable-check
/tmp/moxi-svg-editable-check
MOJO_PYTHON_LIBRARY=/opt/homebrew/opt/python@3.14/Frameworks/Python.framework/Versions/3.14/Python \
  /tmp/moxi-svg-editable-check --inkscape
rm /tmp/moxi-svg-editable-check
```

The optional suite requires the already installed Inkscape CLI and Pillow.
It writes only synthetic SVG/PNG fixtures inside automatically cleaned
`TemporaryDirectory` scopes. It opens and serializes through Inkscape 1.4.4
`--export-type=svg --export-filename=...`, exercises actual object transform
and style actions, and reserializes externally altered geometry/paint/opacity
and metadata. This is the real Inkscape SVG parser/serializer, not a GUI Save As
test; the CLI does not expose a `document-save` action in this installation.

Verified fixtures include dots, uniform strokes, pressure ramps, loops,
near-stationary pressure, reversals and signed-zero/subnormal values. The
metadata page and ordinary fallback page also get independent transparent
512 x 512 Inkscape renders, compared in all RGBA channels.

## Measured tradeoffs

For 1,000 synthetic 32-point marks, excluding the tiny page wrapper:

| Mark type | Ordinary fallback | Editable envelope | Ratio |
| --- | ---: | ---: | ---: |
| Uniform | 592,000 B | 1,841,890 B | 3.11x |
| Variable pressure | 4,006,000 B | 5,255,890 B | 1.31x |

The fixed cost is about 32.42 bytes per point, plus roughly 212 bytes per mark
and its count-dependent id. A 4,096-point pressure mark is 132,821 B metadata,
515,309 B fallback and 648,316 B envelope. Default worst-case buffers are
bounded by a mark, not by the number of marks; they are still several
concurrent capped strings. This is larger than plain SVG and much larger than
the native binary archive. Compression was not enabled or measured.

Initial optimized Mojo runs put 1,000-mark encode/recover in tens to hundreds
of milliseconds depending on mark type and competing local work; these are
observations, not a stable performance comparison. A core-only run used
14.0 MiB maximum RSS. Inkscape/Python verification used about 132 MiB maximum
RSS as reported by macOS time, including the external tool workflow. The
largest raster temporary set was well below 1 MiB; all task scratch was removed.

For frame-budgeted export, the useful follow-up is a resumable metadata
producer that emits base64 in bounded chunks and reuses the existing fallback
cursor. The checksum attribute needs a preliminary bounded pass; alternatively
a new format could place the checksum after the payload. The current capped
API is suitable for a background export/import worker. It is not a promise
of sub-millisecond main-thread latency at its largest point limit.

Recommendation: use this only as opt-in exact pressure interchange for the
explicit subset. Keep the binary archive as the full-fidelity native document.
General Inkscape editing and layer-aware round-trip require a wider, separately
specified model; the present codec deliberately refuses those cases.
