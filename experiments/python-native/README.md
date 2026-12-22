# E04: experimental native Mojo/CPython boundary

This separate `moxi-native-experimental` wheel calls **compiled Mojo in the
Python process**, through a small C extension. It imports as `moxi_native`;
`moxi`, its dispatcher, and its PNG/SVG/PDF/RGBA contracts are unchanged.
Binding code lives here, outside the stable Mojo package roots. No subprocess,
CLI renderer, JIT, runtime compiler, Mojo import path, or retained Mojo handle
is used by `render`.

The local proof targets Mojo **1.1.0 (8189361e)** and separate CPython 3.13
and 3.14 wheels on macOS arm64. Builds target the build host’s macOS major
release. A wheel built on 27.2.1 targets 27.0 and carries a
`macosx_27_0_arm64` tag. Only the hosts actually exercised are verified.
These wheels are **not abi3**, universal, cross-platform, or a production
distribution. The [dated evidence record](../../artifacts/demo-slideshows/e04-python-native/REVIEW.md)
identifies exact tested versions, hosts, source hashes and remaining checks.
`--emit object` is explicitly experimental in this compiler's build help.
The first minimal C export needed only libSystem after object linking; the
actual Moxi scene renderer additionally needs the Mojo runtime.

## Boundary and ownership

```python
import numpy as np
from moxi import PlotSpec
from moxi_native import Column, ColumnKind, RenderFormat, capabilities, render

spec = PlotSpec("Native line")
spec.add_line("signal", "sample", "value")
columns = {
    "sample": Column(np.array([0., 1., 2.], dtype=np.float64)),
    "value": Column(np.array([1., np.nan, 3.]),
                    validity=np.array([True, False, True]),
                    kind=ColumnKind.NUMERIC),
}
png = render(spec.to_json(), columns, 320, 240, RenderFormat.PNG)
print(capabilities())
```

The public call accepts serialized PlotSpec JSON and a mapping of named
`Column` values. A column has a NumPy buffer, optional boolean validity mask,
`ColumnKind`, and optional category dictionary. `float32`, `float64`, `int32`,
and `int64` are supported. Buffers must be one-dimensional, C-contiguous,
native-endian arrays with equal lengths. Read-only and unaligned contiguous
arrays work because values are copied. Strided, object, string, boolean,
complex, unsigned, datetime and masked arrays are rejected. Use the explicit
mask for nulls. Category/string/timestamp kinds and any category metadata are
explicitly rejected, including an empty dictionary; no silent numeric coercion
is offered for them. The named enum is parsed at construction.

Every call snapshots validity and converts numeric values to owned Float64
storage. Invalid entries become zero before native dispatch; valid NaN,
infinity, or magnitudes above 1,000,000 are rejected. The C shim checks the
packed byte lengths, duplicate names, mask bytes, dimensions and finite values
again, and copies numbers into aligned C storage. Mojo copies these values
into a local `PlotDataTable`, parses the bounded spec, constructs the real
Moxi plot scene, and renders it. Scene coordinates are Float32: accepted
Float64/Int64 input does **not** promise 64-bit coordinate precision.

The C buffers are borrowed **only for that synchronous call**, with the GIL
held. Mojo writes into C-owned output memory and destroys all its local
strings, tables, scenes and renderers before returning. C copies that output
into Python-owned immutable bytes and frees its buffers on every exit.
PNG container encoding then runs in Python on those native pixels. PDF comes
directly from the native CoreGraphics context, with CoreText drawing its text.
No Mojo-owned object survives the Python call. This is deliberately a
**copied boundary, not zero-copy**. It does not promise an atomic snapshot
against concurrent writers: callers must not mutate inputs while calling it.
Python thread tests exercise sequential calls under the GIL, not parallel
native execution or free-threaded/subinterpreter support.

## Declared rendering slice

- 1–4 ordinary line/scatter layers; named quantitative x/y fields and constant
  color/opacity/size/line width. Printable ASCII titles/labels only. Shared
  scales retain their default. Transforms, non-default scales, facets,
  annotations, interactions and richer encodings are explicitly rejected.
- 1–8 columns, 1–4096 rows, ASCII identifier names up to 64 characters,
  dimensions 64–1024 per side, JSON up to 16 KiB, styles up to 64 pixels,
  SVG output up to 16 MiB. These are experimental resource bounds.
- Null rows are omitted by the existing plot model for the referenced fields.
  A line connects the remaining valid points; it does not introduce a gap mark.
- SVG comes from the compiled Mojo `SvgSceneRenderer`. RGBA/PDF submit the
  same compiled Mojo scene to a C-owned CoreGraphics/CoreText context. RGBA
  includes real title, tick and legend glyphs; PNG losslessly wraps that RGBA.
  PDF contains vector geometry and selectable text, with no embedded page
  bitmap. The host resolves Helvetica at 14 points for unstyled plot chrome.
  Styled text and scene operations outside rectangles, rounded rectangles,
  lines, text and rectangular clipping fail explicitly. This is a macOS-only
  experimental scene sink, not a change to the stable portable renderers.
  Pixel, font/layout and scientific parity with the facade are not claimed.

`InputError` covers malformed inputs; `UnsupportedError` is its explicit
unsupported-feature subclass. Native statuses map to `NativeRenderError`
with a named `NativeStatus` (`INVALID_SPEC`, `INVALID_COLUMNS`, `OUTPUT_LIMIT`,
`RENDER_FAILED`). `MemoryError` may propagate for host allocation failure.
C validates memory extents even when its private method is called directly.
The private C ABI is version 2; import rejects a mismatched compiled object.
Its output/status wire values are independently tested. This checks agreement
between this C shim and its Mojo object; it is not a stable Python or external
ABI promise.

## Reproduce locally

From the repository root, with an installed Mojo 1.1.0 Pixi environment and
Xcode command-line tools:

```sh
# Defaults to this checkout's pixi.toml; optionally reuse another installed env.
MOXI_E04_MANIFEST=/path/to/moxi/pixi.toml \
  bash experiments/python-native/build.sh > /tmp/moxi-e04-build.log 2>&1
bash experiments/python-native/check.sh > /tmp/moxi-e04-clean-check.log 2>&1
```

Build-time dependencies are Mojo 1.1.0, clang/Apple SDK, `install_name_tool`,
`codesign`, Python, setuptools and wheel. The recipe copies three libraries
from that compiler installation into the local experimental wheel, rewrites
non-system dependencies to the bundled siblings, removes compiler paths, and
ad-hoc signs the copies. It never modifies the installed compiler libraries.
The recipe requires macOS 15 or newer. It explicitly targets the host’s
major release (major.0) for Mojo, both C objects and the extension link.
This matters because Mojo otherwise uses the host minor version, while the
interpreter’s build platform can be older and pip expects major.0 tags.
The build rejects mismatched object or extension minimums and bundled
libraries requiring a newer OS. It records the precompiled objects’ minimums
in the wheel so they remain inspectable after linking. The macOS 15 CI job
builds its own wheel on that host.

`check.sh` creates a new venv outside the repo, selects the wheel for its exact
CPython ABI and host major, checks the filename and WHEEL tags against the
build record and shipped Mach-O minimums, then installs it with the facade plus
NumPy and independent test decoders (Pillow/pypdf), and runs the tests with
`env -i`, `python -I`, no compiler PATH and no user site/import paths. It copies
tests to the consumer directory. The proof installs an audit hook before Moxi
imports that rejects process creation. Loaded-image inspection additionally
checks that all three Mojo runtimes came from the installed wheel, with no
Pixi image loaded. `inspect_wheel.py` independently inspects wheel members,
Mach-O dependency edges, RPATHs, signatures and minimum build versions without
importing the extension. Consumer directories are retained for inspection.

Set `MOXI_E04_PYTHON` for another locally installed CPython and
`MOXI_E04_ARTIFACTS` to keep its evidence in a separate directory. A new venv
on this build host is an isolated consumer, not fresh-host distribution proof.
The compiled object is an explicit extension dependency, so a new Mojo build
relinks the C extension even when the C sources have not changed.
The package build selects arm64 even under a universal2 Python interpreter and
ad hoc signs the final linked extension. Inspection requires an arm64-only wheel
tag and all four binaries to contain only arm64 with valid signatures.

[The targeted hosted check](../../.github/workflows/python-native-experimental.yml)
is configured to build CPython 3.13 and 3.14 wheels on fresh macOS 15 ARM64 runners and exercise
the installed consumers there. It runs only for relevant paths or an explicit
dispatch. Compiler environments and wheels are not cached or uploaded; temporary
bundled runtime outputs are removed at the end. A successful run supplies another
host check without publishing wheels; runtime redistribution approval stays open.

The [November 23 matching run](https://github.com/davidmashburn/moxi/actions/runs/45131806275)
passed on source `424126e12385`: CPython 3.13.17 and 3.14.10 each passed
48 native and 364 facade tests on macOS 15 arm64, including isolated import/render
and wheel dependency, architecture and signature checks. The
[portable evidence](../../artifacts/demo-slideshows/e04-python-native/hosted.json)
retains job links and actual consumer summaries.

The native suite decodes PNG/PDF with independent libraries, validates SVG,
requires selectable PDF title/legend text and vector strokes without page
images, checks title-only raster pixel changes, visible axis labels outside the
data clip and JSON-punctuation labels,
compares all four facade contracts, tests accepted/rejected dtypes and masks,
checks private C extents and malformed Mojo JSON, and runs 500 successful
renders alternating public and native failures, retaining outputs across GC
and input destruction/mutation. It also checks 40 calls from four Python
threads. This is bounded lifetime evidence, not a leak-proof or sanitizer claim.
The entire existing Python facade regression suite runs against its clean
installed wheel afterward.

Each format has 30 timed calls after three warmups at 320×240, six rows and two
layers. Results retain all samples, mean, sample standard deviation, median,
p95, minimum and maximum. They include validation, copies, parsing, native
render and container encoding; exclude build/install/import, initial warmup,
file IO and screenshots. No comparison ratio or broad speed claim is made.
The shared host was not load-controlled; the recorded dispersion is substantial.

## Deployment decision

**Retain a working local experimental artifact; leave the production E4 gate
open.** The installed artifact works without a compiler or Mojo import paths,
but the runtime dependency has not disappeared: it is bundled. Installed
compiler metadata says `LicenseRef-Modular-Proprietary`. Redistribution terms
were not reviewed and wheel publication is not authorized. A production decision also
needs a supported ABI/runtime distribution policy, other supported hosts and
Python versions, and a deliberate render-coverage policy. Host success alone
does not establish any of these.

The build records the source revision **plus dirty state and source hashes**,
compiler hash, object hash, original/bundled runtime hashes. The wheel
inspection adds hashes of the wheel and installed binary members. The evidence
manifest adds fixture, report, output and screenshot hashes. Build binaries and
machine-specific raw reports remain ignored local outputs. The
[gallery publication bundle](../../artifacts/demo-slideshows/e04-python-native/README.md)
retains selected exports, evidence pages, screenshots and portable summaries;
it contains no wheels, objects or runtime libraries.

No E02/E03 specialized plot dispatcher or implementation is edited. The
compiled object imports their shared `moxi_plot` base, so integration must
rebuild and rerun this proof after those branches land; an existing wheel's
source hashes cannot establish behavior of a newer integrated revision.

## Distribution notices

The build retains the exact installed Mojo compiler package's `LICENSE` and
`Third-Party-Notices` under `moxi_native/runtime-notices/`. Missing installed
notices fail the build before runtime bundling. Build metadata records their
hashes, and the independent wheel inspector verifies those bytes without loading
the extension. These notices apply to the bundled runtime libraries; the local
proof's redistribution and production gates remain open.

The Python facade ships the pinned dataviz_mojo MIT notice under
`moxi/licenses/DATAVIZ-LICENSE.txt`. `scripts/python_package_consumer.sh` verifies
its exact contents in both the wheel and source distribution.

### Replay the minimum declared CPython ABI

On macOS arm64, from a clean worktree with CPython 3.11 and the build
prerequisites above, select the interpreter for both stages. A separate report
directory preserves the November 23 gallery.

```sh
export MOXI_E04_PYTHON=python3.11  # or an absolute CPython 3.11 path
export MOXI_E04_ARTIFACTS="$PWD/experiments/python-native/dist/cp311-proof"
bash experiments/python-native/build.sh
bash experiments/python-native/check.sh
```

The consumer checks the project MIT license against the repository's
`LICENSE` and the dataviz MIT notice against its pinned fixture in each wheel.
The native archive also carries the two compiler package notices.

To verify the retained consumer, wheel contents, compiled inputs and eight
export files after a run, keep the report directory set and run from the root:

```sh
(cd experiments/python-native && python3 -c 'from evidence import verify_inputs; print(verify_inputs())')
```

On November 25, 2026, a clean build of `0605f79ca6be` with Mojo
1.1.0 (8189361e) passed on macOS 27.2.1 arm64 under CPython 3.11.16.
The isolated installed consumer passed 48 native and 372 facade tests with
NumPy 2.4.6, Pillow 13.0.0, pypdf 7.1.1 and pytest 9.2.0.
Verification matched 141 native inputs, 11 facade files, four installed
binaries and eight exports. dyld loaded all three runtimes from that consumer.
A copy of a loaded library at a different location failed the evidence check.

| Built wheel | SHA-256 |
| --- | --- |
| `moxi_native_experimental-0.1.0-cp311-cp311-macosx_15_0_arm64.whl` | `4041244109d7421b7404407df8cf4701eb212bb383905bad6ca766c677e1fda9` |
| `moxi-0.6.0-py3-none-any.whl` | `4ee4983c11f9f6049975123f1919a78f28266a075751d002c058b8b08087c89f` |

All four Mach-O binaries passed signature verification and recorded a minimum
OS of 11.0. The wheel carries a macOS 15 tag. CPython 3.13 pip rejected this
cp311 wheel on the same host. The CPython 3.11 run did not exercise macOS 15.
The compiler license and third-party notices matched the installed compiler
package byte for byte. Redistribution rights and sanitizer coverage remain open.
