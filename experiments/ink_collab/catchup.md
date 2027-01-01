# Catching up after three long strokes

Run `experiments/ink_collab/catchup.sh` with Yjs 13.6.33 in `NODE_PATH` or
npm's offline cache. This is an in-memory Yjs trial. It borrows Live's
65,536-byte ceiling and Duet's binary mark layout. Live's Pair reader
expects a complete map update and cannot consume these chunks.

[The SQLite trial](catchup_store.md) restarts the writer between these
chunks and tests which drawing a reader can still open.

Each visible mark occupies 24,592 bytes for 1,024 XY and width triples
plus the archive header. The sender deletes a private mark before
sending, then replaces another mark for the next generation. An untracked
GC reader removes deleted geometry. The trial decodes its outgoing structs
before application and compares every binary item with the expected bytes.

| Generation | Raw V1 | Filtered V1 | Three chunks including headers |
| --- | ---: | ---: | ---: |
| 1 | 98,412 | 73,818 | 32,780 + 32,780 + 8,294 |
| 2 | 123,010 | 73,818 | 32,780 + 32,780 + 8,294 |

Both filtered sends exceeded the ceiling before routing overhead. Each
trial chunk has a 12-byte header for generation, total and offset. Two
equal-length generations arrived interleaved. Cross-generation chunks,
conflicting duplicates, truncation and totals above 128 KiB were rejected.
Missing chunks left the drawing unchanged with zero update events. Reordered
chunks reassembled byte for byte. Each completion produced one event and
matched direct application on live strokes, clocks and deletion ranges.
Exact duplicates before and after completion produced no additional events.

## A saved state vector can outlive its drawing

With mark 1 already present, a 49,209-byte difference restored all three
marks. After losing that base, Yjs accepted the same difference without
throwing, left pending structs and showed **zero** marks. Applying to a
scratch copy first and checking both pending stores caught the missing
base. A full retry restored the drawing. An empty pending store alone
cannot prove that a sender included everything the peer needs.

Use a fresh transfer ID per immutable update and discard incomplete work
on cancellation. This trial trusts the sender and generation labels within
one room. It checks assembly, without authentication, expiry, supersession
policy or a global memory budget. Scratch validation costs another copy.
Clocks and deletions remain visible. The trial doesn't erase old receipts
or test SQLite delivery or native rendering. [The Mojo trial](catchup_ymo.md)
also finds missing strokes when the receiver has no pending work.
