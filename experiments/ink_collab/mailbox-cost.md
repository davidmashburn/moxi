# Live mailbox cost on a local disk

Keep the current idle polling policy for short sessions. At 512 publications
the median unchanged check after a 150 ms sleep took 0.74 and 0.64 ms
in two runs. The slower median occupies about 0.49% of the wait interval.
The expensive step was **publishing a local edit**. The last twelve paint
commands took 39–49 ms each at the median, before drawing a frame.
Investigate how to bound both the private and shared journals before
changing the idle interval.

## What the live host does

`live_native.mojo` calls `Live.poll` after draining events. Its online wait
can end early for input. The 150 ms wait is neither a fixed rate nor a
guaranteed delivery deadline. A paused poll returns before opening the
peer journal. An online poll opens a new read-only SQLite connection,
checks the journal identity and reads its head. The head checks row count
and maximum sequence against the stored sequence. An unchanged head returns
without reading a frame, merging the document or saving a local snapshot.

For a newer head, [Mailbox.poll](mailbox.mojo#L146) reads the binding for that sequence and
`Journal.read` queries its payload twice for size and data. These reads
verify the row. A single full snapshot covers skipped publications.
[Live._receive](live.mojo#L81) then checks the local writer clock, updates private review
and recovery state, and saves changed local state. A poll is therefore
cheap when idle even though each new connection still does database work.
The journal checks do not imply constant time as the database grows.

## Results

Elapsed milliseconds, first run / second run. Each row starts after the
previous head was consumed. The first poll at head zero is an empty check.
The next column shows the immediately repeated poll. The paced and tight
columns show medians of 12 polls spaced by 150 ms and 128 back-to-back
polls. Paint includes dispatch, local save, publication and readback.

| Head | First poll | Next poll | Paced idle | Tight idle | Last 12 paints |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 0 | 0.182 / 0.178 | 0.162 / 0.151 | 0.468 / 0.981 | 0.144 / 0.130 | — |
| 1 | 0.241 / 0.228 | 0.164 / 0.155 | 0.477 / 0.818 | 0.145 / 0.130 | — |
| 16 | 1.569 / 1.333 | 0.181 / 0.357 | 0.567 / 0.760 | 0.229 / 0.133 | 2.12 / 1.95 |
| 64 | 1.273 / 1.366 | 0.197 / 0.171 | 0.581 / 0.827 | 0.146 / 0.149 | 2.62 / 3.31 |
| 128 | 1.392 / 1.560 | 0.213 / 0.166 | 0.530 / 0.887 | 0.149 / 0.144 | 6.73 / 4.41 |
| 256 | 1.866 / 1.994 | 0.192 / 0.214 | 0.722 / 0.507 | 0.138 / 0.164 | 11.37 / 11.72 |
| 512 | 3.078 / 3.345 | 0.232 / 0.234 | 0.736 / 0.638 | 0.143 / 0.152 | 49.25 / 39.23 |

The slowest paced check across both runs was 7.473 ms at head 1. The
largest back-to-back 95th percentile was 0.659 ms at head 0. Host load
was high and there is no clear increase in idle time with head size here.
First-poll times are single observations at each head. At head 512 the
receiver skipped 255 intermediate frames and made its fifth durable save.
A receiver keeping up with every edit would have a much larger private
journal, so this understates that receiver's save cost.

## Storage and history

| Head | Latest public frame, bytes | All public payloads, bytes |
| ---: | ---: | ---: |
| 1 | 27 | 27 |
| 16 | 271 | 2,689 |
| 64 | 895 | 30,985 |
| 128 | 1,727 | 115,305 |
| 256 | 3,518 | 451,818 |
| 512 | 7,102 | 1,812,970 |

At 512 the public sender database occupied 2,207,744 bytes in both trials.
Its private journal was the same size. The receiving side used another
20,480 bytes for one publication and 32,768 for five private saves.
These are file lengths excluding the SVG, markers and transient rollback
journals. Random client IDs have variable encoded widths. One should not
expect identical byte counts between sessions.

Doubling the head from 256 to 512 roughly quadrupled the retained public
payload in each run. Every paint appends growing snapshots to two journals.
[Live.dispatch](live.mojo#L119) synchronously saves locally and then
publishes. [Persistence.save](persistence.mojo#L186) and
[Mailbox.publish_if_fits](mailbox.mojo#L123) each encode, verify the old
prefix, append, read back and verify the new prefix. In ymo's
`native/journal.c`, `prefix` (line 167) reads and checks every row through
the chosen sequence. `ymo_append` (line 263) repeats the old-log check
under its write lock. That adds up to three history passes per journal
plus two durable commits per shared paint. The timings combine these
costs. They do not isolate time in each check.

A checkpoint experiment should preserve writer and identity checks and
test recovery in both journals. It must also address the growing latest
frame, which `Pair.encode_if_fits` caps at 65,536 bytes. The workload
never reached that limit.

## Reproduce

Run `bash experiments/ink_collab/mail_cost.sh` with Mojo, a C compiler,
SQLite and Python 3 available. The script uses a sibling ymo checkout or
`YMO_ROOT`. It compiles once, then runs two fresh trials with the real moth
fixture and two `Live` objects on one thread. The receiver shares first.
The sender publishes its initial state and alternates left and right paint
for 511 commands. Assertions check both colors, winning item versions and
state vectors at each head. All duplicate polls must return false and
leave the receiver's update bytes and local sequence unchanged.

Byte equality across peers would be too strict. At head 512 in the first
trial the sender encoded 7,076 bytes and the receiver 4,531 after import,
while clocks and both winning items agreed. The sender retains local undo
history. Neither length includes the mailbox envelope.

Measurements used a shared ten-core Apple M4 on macOS 27.3, Mojo 1.1.0
`-O1 -j 1` with assertions, and ymo `6e3be01`. Compilation and the trial
ran at nice 15. One-minute host load ranged from 24.02 to 39.96 at trial
boundaries. The tables use the version with the frame-limit check. Two
earlier runs before the check changed, under lighter load (6.28–6.80),
also showed sub-millisecond median idle polls and 34–37 ms recent
paint medians at head 512. The code and the load both changed, so
the timing difference cannot be attributed to either.

The timing excludes deliberate sleeps, native events, rendering and window
locks. No other writer contended for these journals. This measured elapsed
time with warm filesystem caches. CPU use, energy, physical disk traffic,
hot rollback recovery and lock waits remain unmeasured.
