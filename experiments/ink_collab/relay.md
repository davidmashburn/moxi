# Reopen the drawing while the other artist keeps working

Run five sequential Mojo processes on one Mac. Each starts a new Duet
model with a fresh writer. Python carries four checked snapshots through
SQLite. A separate Yjs reader compares all ten stages with the private
documents and the editable rows in the saved SVGs.

From the repository root, activate the [Mojo and ymo environment](README.md#run).
Use Python 3.11 or later, Node with support for `Array.at` and a cached npm installation
of Yjs 13.6.33, or set `NODE_PATH` to a directory containing that package.
The runner works offline and removes its temporary directory.

```sh
bash experiments/ink_collab/relay.sh
```

| Opening | Drawing and review | Checked bytes delivered |
| --- | --- | ---: |
| A, writer 11 | Draw three long strokes, undo a fourth, leave a reflection pending | 73,818 |
| B, writer 22 | Draw the body independently | 1,789 |
| B, writer 42 | Restore the body, receive A’s drawing and add a violet dot | 75,652 |
| A, writer 31 | Reopen, receive the body, draw a wing, preview, receive the dot, accept twice, Undo, Redo | 81,803 |
| B, writer 62 | Reopen and receive the final drawing twice | No further delivery |

## What survived

- Reopening A dropped the proposal and old Undo history. The three
  surviving teal marks remained visible. [Reflect required a new stroke
  by this writer](writer_fork.md). A denied one-shot Receive kept A unchanged.
- Opening a preview changed no document bytes, outgoing bytes or SVG.
  The dot arrived during review without changing the proposed reflection.
  Two Accept attempts produced one authorization and one wing.
  Undo kept the dot. Redo restored the picture with a new item ID. Both final SVGs matched byte for byte.
- The first private document held the undone fourth stroke. No checked
  update carried its shape. After Undo the checked update also omitted
  the removed reflection. Deletion records still crossed. A recipient
  that saw an earlier version can retain that geometry.
- [Yjs](relay.cjs) decoded each update before collection and compared
  ordered IDs, geometry, clocks and deletions. A continuing reader applied
  each of four versions twice. Independent cubic evaluation differed by
  at most 5.69 × 10⁻¹⁴ drawing units here. Only the first comparison of
  the two input curves allows 10⁻¹³. Copies, reflected coordinates and
  editable geometry are checked exactly against those input samples.

## Three ways to lose a drawing

1. **Keep only the most recent publication.** Opening B’s first update
   alone produced one stroke with no pending work. A fresh reader needs
   both independent publications to see all four. [The checkpoint test](relay_heads.cjs)
   replaces them only when a complete update covers their clocks and
   deletion ranges. Replaying the accepted version after Undo failed that
   coverage check even though the clocks matched.
2. **Treat an interrupted send as complete.** [The sender](relay.py)
   splits the final drawing across two rows of at most 65,536 bytes.
   Exiting after the first insert left no readable update. Exiting after
   commit left both rows. Exact retry completed delivery with zero writes.
   Reusing the name with one changed byte failed.
3. **Record a receipt before saving the merge.** [The receiver trial](relay_receipt.py)
   starts with A’s wing and receives B’s dot. An early receipt suppressed a
   retry and lost the dot. Saving the merged drawing and receipt in the
   same transaction survived exits on either side of commit. A retry
   produced exactly one merged revision. A changed private revision
   blocked stale work even with identical starting bytes.

## Why checkpoints and receipts need different checks

The [checkpoint test](relay_heads.cjs) treats the dot as private until
B explicitly publishes it. B’s local state covers both published versions
and contains the extra dot. Rebuilding from the two public inputs in either
order kept it out. The same test withheld an unpublished Undo even though
the clocks matched. After publishing the Undo, both deletion records
survived with no deleted geometry.

A separate SQLite test inserts a new publication between reading the
list of inputs and replacing them. Deleting the whole list lost that
publication. Replacing only the named inputs kept it. This is one
serialized schedule with immutable names.

[Yjs](relay.cjs) emitted the same two bytes, `00 00`, for an up-to-date
body and for an up-to-date body plus dot. A receiver that lost its
drawing and retained the earlier receipt could mistake one for the
other. Checking the target against the restored state required a
1,836-byte full retry. This control has no additional local work.
In a general receive, allow extra local edits and require coverage of
the specified publication’s clocks and deletion ranges.

## Can Pause overtake a send?

[The publication trial](relay_publish.py) models one opening in a
private SQLite file. A second file holds the public frames. After the
sender checks its grant and private revision, a competing connection
tries to commit Pause or Undo. Without a lock, both actions succeeded
before the older reflected wing became public.

Holding a private write reservation from validation through the public
commit made the competing action return busy. It succeeded on retry.
After that success, the older job could no longer send. When the sender
exited after the public commit, the row survived and a retry against
the previous public head failed.

The lock orders successful writes. The window must stop queuing sends
on a Pause request, show that a send already in progress may finish
and confirm Pause only when it has taken effect. A busy result requires
retry. The two files do not form one atomic transaction. The test uses
cooperating writers and checked pictures as opaque data. The
[native journal check](late_publish.md#a-save-between-the-check-and-the-append)
repeats the private save collision through ymo and verifies the outgoing
color frame before releasing the reservation.

## Who stops the next send?

During a busy Pause, let a private Undo save first. The next send has
a fresh base, a valid grant and a current public head. The lock alone
permits that send. With the same input, the three schedules produced
these results.

| Who can queue a send | Published frames before Pause succeeded |
| --- | --- |
| Stop only after Pause commits | Accepted wing, then Undo |
| One owner stops on click | Accepted wing only |
| Another queue ignores that owner | Accepted wing, then Undo |

Retrying Pause preserved the private Undo in all three schedules. The
third case simulates bypassing a local flag. Keep one sending authority
per opening and route callbacks through it. The test does not implement
cross-window arbitration.

## Limits

This is a headless transport trial with trusted fixtures. It scripts
Link, Exchange and Save checks and adds a one-shot Receive capability.
The harness chooses every filename, writer ID and delivery. It compares
the transport bytes with the sender before the model imports them.
The receiver crash trial uses the verified before, incoming and merged
bytes as opaque inputs to SQLite. It does not rerun the merge in SQLite.

The processes share a temporary directory. Only the designated checked
updates enter the transfer database. Private files are accessible to
the test harness. The relay checks capability requests when it prepares
a snapshot. Its transfer script has no live grant to recheck at commit.
This establishes neither isolation between accounts
nor safety for arbitrary input. The native [Duet window](duet.md) still
uses two in-memory pages. [Live](live.md) still exchanges single-frame
color updates. Neither demo implements this restart protocol.
