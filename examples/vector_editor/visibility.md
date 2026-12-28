# Paint-order visibility trial

`PaintVisibility` stores a contiguous per-layer prefix of width-expanded `InkBounds` in `Layer.slots` order. `VisibilityCursor(index, view, total_count, start=0, padding=0)` yields paint positions without allocating results. Map positions through `Layer.slots`; read hidden and layer style state from the current model. Invalid bounds and an uncached tail are conservative candidates. Padding is in page units.

Use `append_at(position, bounds, max_bytes=-1)` and stop caching later rows after a cap failure. Growth is incremental, not reserved for the whole layer. `max_bytes` is also a public index limit; a smaller append limit prevents growth but does not shrink existing memory. `clear()` retains capacity; `release()` frees backing allocations. Payload accounting excludes list headers and allocator overhead. Use `truncate(layer_length)` for append undo and `update(position, bounds)` for point changes and their undo/redo. A cursor must be restarted after mutation. `paint_position(slots, global_slot)` binary-searches Studio's ascending layer slots.

The default is a union per 32 bounds. A row update merges at most 32 cached bounds, but computing a new source bound remains O(mark points). For a giant transient edit use `invalidate(position)` before changing geometry, then replace the bound after a background or resumable computation; this keeps rendering conservative. The whole-page shortcut retains a grow-only superset after updates and truncation. This can reduce shortcut effectiveness but cannot omit marks. Do not change `use_blocks` on a populated cache.

Measured 2026-12-27 on this contended macOS host, optimized installed Mojo. Both scenes contain 131,072 actual Studio marks with four pressure vertices. Twelve viewports at each zoom were checked before and after 1,024 point edits. Candidate counts and ordered rolling digests match source bounds exactly. CPU times use macOS `clock()`; wall scheduling was unstable, so these are observations rather than latency guarantees.

| Query | Rebuild source bounds | Flat cached | 32-bound blocks | Mutable grid |
|---|---:|---:|---:|---:|
| Local sparse, ~20 hits | 3.21–3.38 ms | 463–536 us | 19.5–33.6 us | 17.6–28.9 us |
| Local medium, ~10k hits | 2.84–3.27 ms | 435–472 us | 131–141 us | 419–422 us |
| Interleaved sparse, ~20 hits | 3.33–3.49 ms | 460–521 us | 427–485 us | 28.7–63.8 us |
| Interleaved medium, ~10k hits | 3.10–3.20 ms | 452–529 us | 498–540 us | 363–430 us |
| Whole page, all 131k hits | 2.91–3.38 ms | 410–510 us | 237–271 us | 383–458 us |

Retained payload: flat 4,194,304 bytes, blocks 4,325,376 bytes (3.125% extra), grid 18,087,936 bytes. Index construction excluding the Studio fixture took 5–9 ms CPU for blocks and 7–11 ms for grid. After 1,024 edits the block update averaged 0.28–0.38 us, grid 0.30–0.31 us, excluding 0.08–0.13 us to recompute each four-point source bound. The full comparison used 65,650,688 bytes maximum RSS, 0.70 s user CPU, 1.65 s wall. Both caches, the mutable grid, and the Studio fixture coexist in that peak.

Keep blocks as the default: small memory overhead and simple updates, large wins for spatially coherent paint order, and an efficient whole-page shortcut. The grid wins sparse scattered scenes but uses over four times the payload and a known bounded world in this favorable comparison. Its implementation stays in the benchmark, not the reusable API. Flat caching remains available with `use_blocks=False` when scene measurements justify it.

Verification covers disc and quad bounds for pressure, retrace, tiny and large coordinates; invalid geometry; actual Studio erase preview/cancel and inverse undo/redo, point edits, transient edits without a revision increment, global-slot reuse, layer style, all cursor start positions, mutation detection, and 121 small byte budgets with tail fallback, clear and release. Multiple layer slot arrays follow the same position mapping but were not separately stress-tested. Native UI, rendering time, frame rate, concurrent model mutation, and operating-system allocation failure were not tested.

Reproduce from the worktree with the installed Mojo environment:

```sh
mojo build -O3 -I src -I examples/vector_editor examples/vector_editor/visibility_check.mojo -o /tmp/moxi-visibility-check
/usr/bin/time -l /tmp/moxi-visibility-check
```
