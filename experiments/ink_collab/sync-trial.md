# Full updates and state-vector diffs

For an Ink peer one paint behind after 500 paints, the full Yjs v1 update
was **3,755 bytes**. The receiver sent a 4-byte state vector and got a
24-byte diff, **28 bytes total**. For the first paint the vector added one
byte and saved nothing. The two-editor experiment uses the differential path.

**Always exchange the diff on reconnect, even when state vectors match.**
Undoing the first paint deleted the winning map item without advancing the
insertion clock. The receiver still needed a 6-byte diff after sending its
3-byte vector. The full update was 35 bytes. Skipping the exchange would
have left one replica painted and the other showing the default fill.

## Reproduce

From the Moxi repository root with a sibling ymo checkout, run

```sh
mojo run -O1 -I src -I ../ymo -I experiments/ink_collab experiments/ink_collab/sync_trial.mojo
```

The recorded run used macOS arm64, Mojo 1.1.0 (8189361e), ymo at
`6e3be01`, and the Ink replica from Moxi commit
`04f468b7`. Run in the locked Moxi Pixi environment.

## Method and checks

The trial uses the real Replica with its undo manager. The benchmark uses the same
state vector and diff operations as the two-editor exchange. It checks both wing
colors, winning item versions (including deletion), and encoded state
vectors after sync. In addition to the delete-only case it runs the same
partition in two pairs of replicas. A dropped update contains an independent
edit. Both writers then change the other wing offline. The trial exchanges
both pre-merge heads, checks the winner and the missing edit, redelivers
the dropped packet twice, and sends a new post-merge paint.

One writer paints 500 times with a deterministic generator seeded at 12773.
At each checkpoint, each method gets five fresh receivers, each initialized
from the same full update captured immediately before the last paint.
Method order alternates. Receiver setup, history generation, validation,
and printing are outside the timed regions. Each sample must converge and
repeat the same byte counts. The table counts raw encoded bytes, including
the request vector for the differential path.

| Paints | Full | Vector | Diff | Vector + diff |
| ---: | ---: | ---: | ---: | ---: |
| 1 | 35 | 1 | 35 | 36 |
| 10 | 138 | 3 | 20 | 23 |
| 100 | 745 | 3 | 18 | 21 |
| 500 | 3,755 | 4 | 24 | 28 |

Median elapsed microseconds per operation, converted from the program's
nanosecond output, were as follows.

| Paints | Full encode | Vector encode | Diff encode | Full apply | Diff apply |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 2 | 0 | 2 | 5 | 5 |
| 10 | 9 | 1 | 4 | 21 | 12 |
| 100 | 63 | 1 | 11 | 98 | 37 |
| 500 | 335 | 1 | 77 | 974 | 280 |

These timings are exploratory. The machine was busy, the sample count was
small, and a zero interval fell below observable timer resolution. The
comparison excludes network latency, framing, and compression. A vector
request can add a round trip. Neither the one-writer timing workload nor
its short delete ranges predict costs for many writers or long partitions.
The correctness cases exercise two writers in memory. They do not test a
network transport or durable recovery.
