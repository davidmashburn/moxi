# Moth repaint trial

The 21-action replay returned to the same colors often enough that sharing four
recent bitmaps cut full renders from 23 to 10. The median paired reduction in
projection time was **53.16%** across 35 comparisons. The cache was faster in
all 35. Every RGBA byte matched at all 44 pane displays in each comparison.

For this small palette I would use a four-entry FIFO shared by both panes if
an extra 4.79 MiB per view is acceptable. With many unique colors the extra
copies can cost more than the hits save. This trial only benchmarks the cache
in `projection_perf.mojo`.

## What took time

Measurements used Mojo 1.1.0 (8189361e), `-O1`, macOS on Apple M4, and the
834 × 1042 moth fixture. The 250 × 313 display rectangle uses a 501 × 626
backing bitmap at scale 0.60. Times below are medians in milliseconds for the
default gold wings.

| Operation | First call, 5 processes | Warm, 35 samples |
| --- | ---: | ---: |
| Project the two fills into SVG | 1.296 | 1.048 |
| Reopen and draw 19 paths into a new scene | 0.988 | 0.928 |
| Allocate Canvas renderer and rasterize | 3.747 | 2.465 |
| Extract RGBA bytes | 0.924 | 0.811 |
| Complete projection through `moth_bitmap` | 8.053 | 5.509 |

Rasterization was the largest individual stage. The whole pipeline was timed
separately and its pixels compared with the staged result. The medians need
not sum. Fresh processes measured first use after reading the fixture, with
no attempt to flush OS caches. First-call totals ranged from 6.491 to 42.450
ms, warm totals from 3.406 to 19.390 ms. Machine load was uncontrolled.

## Replay comparison

The trial dispatches the initial 21 actions in `native.mojo` through a real
`Workspace`. It records both panes before the first action and after each
action, excluding later paired-preview steps. Both variants keep the last
image for each pane, skipping the same 21 unchanged displays. Each comparison
starts with empty caches in a warm process. The variant measured first
alternates between runs.

| Strategy | Full renders | Shared hits | Median ms | Min–max ms |
| --- | ---: | ---: | ---: | ---: |
| Latest image per pane | 23 | 0 | 185.776 | 132.603–251.585 |
| Latest per pane plus four shared images | 10 | 13 | 84.077 | 60.230–166.276 |

The times sum pane lookups, rendering and image copies for the entire trace.
They exclude dispatch, file I/O, equality checks, frame assembly and window
presentation. The paired percentage uses the two times from each run before
taking the median. It measures projection work only.

Each RGBA image holds 1,254,504 bytes. The panes retain 2,509,008 bytes and a
full FIFO adds 5,018,016, for 7,527,024 bytes total. This excludes metadata,
temporary buffers and frame copies. The candidate also copies 28,853,592
bytes during a replay across 10 insertions and 13 hits.

Use the **ordered effective left and right RGBs** within one immutable,
validated source and fixed rendering configuration. A private preview can
change the displayed left color without changing the document version.
A single fill, unordered pair, artist, request ID or version alone can return
the wrong image. Reset the cache when source geometry, other paints, scale,
viewport or rendering options change. Keep approval, staleness checks, undo
and source validation independent of cached pixels.

## Reproduce

From the repository root with Mojo activated and a sibling `ymo` checkout,
run the following after a pilot run if desired.

```sh
work=$(mktemp -d) || exit 1
trap 'rm -f -- "$work/trial" && rmdir -- "$work"' EXIT
mojo build -O1 -I src -I ../ymo -I experiments/ink_collab \
  experiments/ink_collab/projection_perf.mojo -o "$work/trial" || exit 1
for round in 1 2 3 4 5; do
  "$work/trial" first || exit 1
  "$work/trial" || exit 1
done
```

`first_us` measures the full first call in its own process. Each default
invocation prints eight `stages_us` rows in table order. Use the first row
for cold stages only, since its full call follows the staged render. Use the
remaining seven rows for warm results. Each of seven `replay` rows reports
pane displays, baseline renders, candidate renders, hits and the two total
times in microseconds. The five measured pairs of processes exclude the pilot.
