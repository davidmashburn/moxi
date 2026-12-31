# What a peer receives when sharing starts or resumes

**Sharing can reveal colors you undid or painted over while offline.** In
the [synthetic test](disclosure_test.mojo), an authorized peer could read
the exact RGB of a paint that had never been visible in that peer's window.
A pending suggestion or private pin did not change the publication bytes.

Tell the artist before first sharing and again before resuming. Suggested
copy for the sharing control and paused state follows.

> Sharing includes edit history. Your peer may see colors you undid or
> replaced. Unaccepted suggestions and private pins stay local.

> Sharing paused. Edits made now can be shared when you resume.

Pause delays publication. It cannot recall earlier updates. Undo changes
the drawing and cannot guarantee removal of a color from future updates.
An accepted suggestion is a paint, even if the artist immediately undoes it.

## Visible fill versus received values

Each case used the left wing and a fresh pair of editors. The third case
started with a previously shared base. No intermediate edits were delivered.

| Actions before publication | Peer sees | RGB values in the incoming update, in order | Deleted clocks | Update / frame bytes |
| --- | --- | --- | --- | ---: |
| Paint, undo | Default gold `#E69D23` | `#445566` | 0 | 38 / 49 |
| Paint, paint again | `#778899` | `#445566`, `#778899` | 0 | 47 / 58 |
| Approve recalled suggestion, undo | Original `#112233` | `#112233`, `#ABCDEF`, `#112233` | 0–1 | 56 / 67 |

The third case compared the complete frame with the base after requesting
a paired review, pinning and declining approval, dismissing, and recalling.
All comparisons were byte-identical before approval. The test found no
review or pin data in those publications. The approved RGB by itself does
not identify how the artist chose it.

## How the test distinguishes history from the current picture

[Live](live.mojo) passes the editor's replica to [Mailbox](mailbox.mojo)
on Share. The mailbox stores a [Pair](peers.mojo) frame. The test generated
that frame in memory and checked its payload against the full V1 update.
The envelope identifies the document, session, epoch, sender and recipient.
ymo's `decode_update` and `any_at` exposed the map name, wing key, numeric
writer ID, logical clocks, predecessor links, RGB values and deletion ranges.
Logical clocks order a writer's operations. They do not give wall-clock times.

After normal Pair delivery the receiving editor had no local undo for these
paints. Re-encoding its replica produced deletion markers in place of the
one, one and two deleted values respectively. Inspecting only that later
encoding would miss what the original publication disclosed. Retention can
vary with undo history and garbage collection. These results establish that
earlier values **can** travel, without promising a complete audit trail.

Run from the Moxi root with Mojo active and ymo beside Moxi.

```sh
mojo run -j 1 -O1 -D ASSERT=all -I src -I ../ymo -I experiments/ink_collab experiments/ink_collab/disclosure_test.mojo
```

Passed with Moxi `4a9ae825` and ymo `6e3be01`. This checks the collaboration
frame, separate from SVG export. It does not exercise the native window,
SQLite storage, recovery after restart or access to local files. Frame sizes
use small synthetic IDs. No network or service was involved.
