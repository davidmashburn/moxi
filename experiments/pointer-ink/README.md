# Independent ink replay

Run from the Moxi root in the locked Mojo environment. The optional, existing output directory receives `interleaved.json` and `ink.ppm`. Omit it for a read-only check.

```sh
mojo run -I src experiments/pointer-ink/check.mojo
```

The check constructs two real `ColumnView` canvas nodes, normalizes synthetic events with `WebBackend.pointer`, round-trips them and rasterizes the resulting Moxi scene with `SoftwareSceneRenderer`. It tests target IDs, selected pixels, complete RGB output, stroke values and undo depth. It also reads the existing event-replay archive unchanged.

## Where this fits

This is a separate consumer for a fixed-layout ink surface. Call `InkSurface.dispatch(view, packet)` instead of sending the same pointer through `App.dispatch`. It returns the captured canvas ID or −1 for ignored input and control records. Other controls retain their normal dispatch path. No change to the public event type, archive versions, registration or host ABI is required. Removing this directory removes the experiment.

- **Capture.** Down hit-tests the view. Each accepted contact gets a unique local stroke ID for `HostedPointerCapture`. A move, drag update, up or cancel resolves against the originating contact even outside the canvas. Painting clips to that canvas. A missing or disabled target cancels the preview on its next input.
- **Identity.** One surface owns one replay session. The adapter supplies a seat, device, fresh device epoch after disconnect, pointer ID and strictly increasing generation on reuse within that epoch. Disconnect retires the whole epoch, including all its active contacts. A released stroke can still finish. Legacy input uses one default seat and device, synthesizing generations in arrival order. It cannot identify late events from an earlier lifetime.
- **Merged mouse.** Advertise `Source.MERGED_MOUSE` when the host exposes one logical mouse. Seat, device and pointer become zero. A second distinguishable down cannot steal capture. An indistinguishable double-down discards the ambiguous preview. If the host emits only one down and silently mixes moves, the original streams cannot be recovered.
- **Ink.** Coordinates are content pixels at unit zoom. A measured batch replaces the scalar position for drawing. Sample IDs start at zero and are consecutive per stroke, with nondecreasing timestamps in microseconds. Scalar events use the last timestamp or zero and have unknown pressure. Width is 1–9 pixels for measured pressure 0–1 and 3 pixels without pressure. The brush uses the segment endpoint's width.
- **History.** Up releases capture immediately. Corrections can still change pressure by contact and sample ID until the release frame closes. Call `finish_frame()` once per frame, or record `Action.FRAME_END`. Each released stroke then gets its own transaction on the current document in release order, with 32 local undo steps. Cancel never restores a stale snapshot. Only previews are discarded.

## Replay boundary

Use `replay(view, wire, legacy=True)` for plain Moxi archives and `replay(view, wire)` for the experiment. End of input closes the last frame. A truncated gesture remains a preview. Replaying an event trace is distinct from restoring a saved document.

The version 1 envelope is `[version, packets]`. Each packet is `[action, source, seat, device, epoch, generation, event, samples]`. The nested event uses Moxi's existing codec, including its pointer ID. Control and correction records use an empty event with the relevant pointer ID. Samples are `[id, micros, xBits, yBits, hasPressure, pressureBits]`. Corrections consume only ID and pressure. The experiment reuses private replay reader helpers, the archive size and count limits, and caps batches at 64 samples.

This fixture assumes trusted, bounded traces, a stable surface and a fixed canvas layout. It retains session identities to reject stale input. It does not implement native device discovery, registration, general widget or scrollbar capture, dynamic target lifetimes, zoom, orientation, prediction, erasing, document persistence or collaborative undo.
