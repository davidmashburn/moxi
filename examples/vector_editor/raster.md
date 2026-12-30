# Transparent PNG export

`native/ios/MoxiInkRaster.{h,m}` is an independent ARC exporter using
Foundation, CoreGraphics and system zlib. Link `-lz`. It has no UIKit or ImageIO
dependency; ImageIO is used only by the headless test as an independent decoder.
There is no application integration in these files.

The exporter keeps one RGBA strip, accepts no queued strips and compresses on a
private serial queue. PNG is straight-alpha sRGB RGBA8; transparent paper stays
transparent. A successful final callback returns a closed, fsynced `Drawing.png`
in the host's unique app-private temporary subdirectory. Existing files are
never overwritten. The caller owns the completed file and its later deletion.

## Host contract

Create a new job for each export, retain it through its callbacks and supply a
serial callback queue (the main queue is suitable):

```objc
MoxiInkRaster *job = [[MoxiInkRaster alloc]
    initWithDirectoryURL:uniquePrivateDirectory
    maxBufferBytes:8 * 1024 * 1024
    maxOutputBytes:60 * 1024 * 1024
    callbackQueue:dispatch_get_main_queue()
    error:&error];
// Off the input frame, on a setup worker:
BOOL started = [job beginWithWidth:pixelWidth height:pixelHeight error:&error];
// After an explicit dispatch handoff to the serialized drawing owner:
MoxiInkRasterStrip strip;
MoxiInkRasterResult result = [job acquireStrip:&strip error:&error];
// On Accepted, push strip.context in the host's drawing-context stack,
// replay the ordered scene, then pop it and close every transparency group.
result = [job finishStripWithCompletion:^(MoxiInkRasterResult status,
                                         NSURL *png, NSError *failure) {
    // Handle failure/cancel first. If png is nonnil, publish it to the picker.
    // Otherwise acquire/draw/finish the next strip from this callback.
}];
```

Only an accepted `finish` promises one callback. `acquire` returns `Busy` during
encoding; never spin or wait for it on an input frame. Begin/acquire/finish must
be serialized, but may use different threads with an explicit dispatch
handoff. Begin does allocation and file setup; cancellation is supported after
begin returns, including after the setup-worker to main-queue handoff.

Use one fixed document revision for all strips. Freeze an immutable export
snapshot, hold edits for this explicit export, or cancel when its revision
changes. Otherwise an edit between callbacks can produce a hybrid image.

The context already uses **full page-pixel coordinates, y down**. Do not flip it
again or subtract `firstRow`. Apply the page-to-pixel transform once if Scene
commands use logical page units. Do not draw the editor's white paper/backdrop.
Paint visible layers in order and implement layer opacity once around a
transparency group, rather than multiplying every primitive's alpha. Repaint
the whole scene, or conservatively cull to `CGContextGetClipBoundingBox`;
`firstRow`/`rowCount` describe output rows and exclude the eight-row guard bands.
Context/data pointers are borrowed and become unusable at finish/cancel.

`cancel` is thread-safe after begin. It does not interrupt a CoreGraphics call:
keep the job alive until drawing returns. Accepted finish callbacks still arrive
once, with `Cancelled`, after private encoder I/O retires. Before its final
callback claims the result, cancellation suppresses publication. A concurrent
cancel after that claim can still receive a valid URL; the host must check its
export generation and remove unwanted completed files. Cancel after successful
publication never deletes the caller's file. Cancel with no accepted finish has
no callback. Private partial-file cleanup is asynchronous and best effort if
filesystem permissions change; keep the unique directory under host ownership.
A process interruption can leave that directory behind for normal temp cleanup.

## Bounds and fidelity

Each side is 1..32768 pixels and the total is at most 256M pixels. The caller's
pixel-buffer limit is at most 32MiB and must hold `min(height,17)` complete RGBA
rows. The exporter chooses up to 256 output rows plus up to eight guard rows on
each side. `stats.bufferBytes`/`peakBufferBytes` cover that explicit buffer;
zlib (~0.3MiB), a 64KiB encoder stack buffer and CoreGraphics internals are extra.
Drawing commands that create arbitrary images, huge groups or filters can use
additional memory. Release the job when done to release its pixel buffer.
`maxOutputBytes` is enforced during writes, never exceeds 60MiB, and returns
`Limit` with no published URL. Filesystem failures return `IO` with a POSIX
underlying error, including low-space errors.

The test verifies **exact decoded-pixel parity with each produced strip**,
including all alpha values and layer overlap. Integer rectangles with ordered
group opacity also match a full bitmap exactly. General CoreGraphics curves
rasterized into differently clipped bitmap extents are not bit-identical: the
1x/2x pressure/disc, curved-fill and stroke fixtures showed sparse antialias
coverage differences (maximum 8/255 alpha at 1x and 15/255 at 2x). These are
already present in the raw CoreGraphics strips. The PNG encoder adds no observed
pixel difference. Guard bands reduce boundary clipping but do not establish a
general pixel-parity guarantee. Shadows and image filters are not validated;
effects requiring larger neighborhoods need a separate rendering policy.

Prefer a full bitmap for small exports when exact matching to its particular
CoreGraphics rasterization is essential. Use strips to keep large exports
bounded. Drawing and scene replay still occur on the caller's queue; asynchronous
compression alone does not make expensive scene traversal inexpensive.

## Reproduction and measured tradeoff

```sh
clang -O2 -fobjc-arc -std=c17 -Wall -Wextra -Werror \
  native/ios/MoxiInkRaster.m tests/vector_ink_raster.m \
  -framework Foundation -framework CoreGraphics -framework ImageIO -lz \
  -o /tmp/vector-ink-raster
/tmp/vector-ink-raster
/tmp/vector-ink-raster --measure full sparse
/tmp/vector-ink-raster --measure strip sparse 64
/tmp/vector-ink-raster --measure strip dense 256
/tmp/vector-ink-raster --measure strip large 256
```

The harness uses private directories and removes its PNGs. It compares 1x/2x
transparent, pressure, filled/curved, group-opacity and 1,000-overlapping-ellipse
scenes with 1/7/64/256-row strips, verifies PNG chunks/CRCs and independent ImageIO
decoding, malformed target bounds, preservation of existing paths, explicit
queue handoff, cancellation with a blocked callback queue, output caps and late
cancel ownership. Measurement includes compression, file sync and callback
delivery. The full baseline renders one RGBA bitmap and encodes with ImageIO.

Sequential fresh-process medians of three runs on a 32GiB Mac16,13,
macOS 27.2.1 (26B131), Apple clang 21.0.0,
2048x2048 pixels; elapsed milliseconds include sync. Peak RSS is Darwin process
high-water memory, not only the explicit buffer:

| Scene | Full ms / peak MiB | 64-row ms / peak MiB | 256-row ms / peak MiB |
| --- | ---: | ---: | ---: |
| Transparent | 55.3 / 27.1 | 85.4 / 8.5 | 84.2 / 9.9 |
| Pressure, paths, layer overlap | 111.9 / 64.3 | 217.4 / 10.9 | 184.9 / 15.8 |
| Same plus 1,000 overlapping ellipses | 173.0 / 65.3 | 367.6 / 11.0 | 340.2 / 15.9 |

Explicit buffers were 16MiB full, 0.625MiB for 64 rows and 2.125MiB for 256 rows
(including guards). One 8192x8192 strip run used an 8.5MiB buffer, peaked at
37.8MiB RSS, took 2.196s and produced a 2,321,610-byte PNG. Its full RGBA buffer
alone would require 256MiB. Output stayed below 2MiB for the 2048-square cases.
Strips reduced memory substantially but were slower; 256 rows traded some of
that memory saving for fewer scene replays. These are local export timings,
not iPad frame-time guarantees.

ASan/UBSan, strict host compilation, static analysis, and arm64 iOS15 Simulator
and Mac Catalyst source compilation were run. Simulator/Catalyst compilation
checks do not exercise a device, UIKit bridge,
picker, background suspension or a physically full filesystem. The configured
output-cap failure is covered; real ENOSPC is not induced. Those remain
integration checks.
