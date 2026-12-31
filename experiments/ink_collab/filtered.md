# Can the same room omit superseded colors?

Yes for the tested two-wing map. The sender can export its full ymo update into a fresh GC-enabled Replica with no local edits, then ask the existing Pair to send that temporary replica. The original editor keeps its own undo history. The receiver still gets the writer identities and clocks needed for future edits. The trial changes no live publication path.

**This filters deleted values in one outgoing frame.** It cannot recall an earlier frame, hide a color that becomes current again, erase private storage or prevent a recipient recording every published state. A first Share can still expose a pending offline winner before it has merged with the peer. Room and member IDs, document, epoch, map and wing names, writer IDs, operation clocks, predecessor links and deletion ranges remain visible. Clocks reveal activity even when a wing looks untouched. The existing [sharing warning](disclosure.md) still applies to the live demo.

## What an independent reader saw

Run `experiments/ink_collab/filtered.sh --yjs` from Moxi with Mojo active and ymo next door. The script builds once at nice 15 with one compiler job, `-O1` and assertions. It passes the actual decimal bytes of both outgoing frames from each case to [the reader](filtered.cjs) in a private temporary directory. It uses Yjs 13.6.33 via `NODE_PATH` or npm's offline cache with installation scripts disabled. Omit `--yjs` for the Mojo trial alone.

Yjs decoded each Pair envelope and V1 payload before applying it to a document with GC disabled. All four cases used writer 41. The deleted clock ranges were identical before and after filtering. Each row shows the RGBs originally present at the deleted clocks, then the only live RGB remaining. Equal RGBs at different clocks are distinct edits.

| Actions before Share | Frame bytes, original → filtered | Removed clock and RGB | Live clock and RGB |
| --- | ---: | --- | --- |
| Paint, Undo | 49 → 44 | 0 `#445566` | None, default gold |
| Paint twice | 58 → 53 | 0 `#445566` | 1 `#778899` |
| Undo the second paint | 67 → 53 | 0 `#445566`, 1 `#778899` | 2 `#445566` |
| Approve a suggestion, Undo | 67 → 53 | 0 `#112233`, 1 `#ABCDEF` | 2 `#112233` |

The middle rows are consecutive publications from one author. Undo made the once-hidden first color visible again under a new clock. Replaying the older filtered overwrite afterward in Yjs left that restored color in place. The final case uses the real Editor approval path, starting from a base paint. It omits the private pin and recall steps that [the disclosure test](disclosure_test.mojo) found did not affect publication bytes.

## Intent and cost

[The Mojo trial](filtered_test.mojo) ran the same concurrent schedule with ordinary and filtered frames in both directions. It swapped writer IDs 41 and 72 and tried each artist first at Undo. In all four comparisons both wings' colors, winning versions including tombstones, state vectors and Undo outcomes agreed. Duplicate deliveries, a delayed older frame, fresh readers without local undo, subsequent independent edits and their Undo all passed. The higher ID won the concurrent write in these fixtures. Undo by the loser did nothing. Depending on the winner's local history, its Undo either restored its prior paint or left the wing at the default. Neither protocol recovered every losing intention.

Median elapsed time for nine warm sender calls per path, alternating which ran first, on the same shared Mac. Sizes include the Pair header. The timing includes original encoding and, on the filtered path, scratch import and re-encoding. It excludes verification, transport, disk and UI work. The cost fixtures used a five-byte writer ID.

| Local paints | Original → filtered bytes | Original → filtered ms |
| --- | ---: | ---: |
| 2 alternating | 79 → 79 | 0.003 → 0.016 |
| 64 alternating | 894 → 584 | 0.042 → 0.290 |
| 512 alternating | 7,102 → 4,552 | 0.451 → 2.553 |
| 512 on one wing | 2,624 → 68 | 0.021 → 0.097 |

On one key adjacent deleted clocks can coalesce. Alternating keys still retain substantial metadata. An earlier run measured 0.681 → 2.583 ms for 512 alternating paints. The extra work looks reasonable for an explicit Share in these small sessions. Measure longer histories and automatic sends before changing the live editor. The 64 KiB frame limit still applies.

These checks used Moxi `68aeb44a` with the standalone trial and ymo `6e3be01`. They cover trusted complete snapshots, two fixed keys and unused temporary client IDs. They do not establish a general privacy guarantee for arbitrary ymo types, missing dependencies, restart, mixed-version senders or earlier mailbox rows. A future sender promising this behavior should check the encoded payload before publication and stop on unexpected content, without falling back to the unfiltered update.
