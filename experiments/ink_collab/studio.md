# A reviewed fill in an editable Ink drawing

Run `experiments/ink_collab/studio.sh` from the repository root with Mojo and a C compiler on PATH. Set `YMO_ROOT` if ymo is outside the default sibling checkout. Ink and this experiment each have a module named `replica`. The script stages the collaboration modules in a temporary package and makes the two local imports in its copy of `session.mojo` relative. One Mojo build uses the real mobile editor modules alongside that package.

On macOS with the Apple SDK, `experiments/ink_collab/studio.sh --host` also checks the native journal fixture. The other Studio trials can source `studio.sh` and call `stage_studio_modules` with an empty temporary directory to share the package setup and `studio_fixture.mojo`. Sourcing the script only defines the helper.

## Approval boundary

The host assigns each opening a serial and binds the known left shape once. A movable Review owns its Editor, request and target. Its displayed snapshot carries the opening and review numbers, slot, curve index, document revision and both RGBA values. Only the review can submit the approved paint to the drawing. It checks the snapshot, current editable path, Editor request, original color, suggested RGB, alpha and journal admission. Confirmation is a simulated human action through the existing Policy.

The host tracks one explicit single-selection raise. It encodes the old slot before `Studio.restack` and takes the new slot from the returned selection. A curve reference moves with its mark. It must match the original curve after this operation. Any untracked document revision invalidates the address. The host treats a new review as superseding the previous one.

## Runtime checks

1. Load a saved 320 × 200 Studio drawing with two identically colored, outlined gold paths, a pressure stroke and another stroke on a hidden, locked layer at 57% opacity. Translate the visible stroke by (12.25, −3.5).
2. Refuse an unconfirmed request. Reopen the very same journal and start the same proposal. Verify the displayed snapshots differ only by opening. Try the first review on the second drawing and the second snapshot on the first review.
3. Raise the left path from slot 0 to 1. Reject its old snapshot, the other valid gold path and changes to the displayed RGB or alpha. Every refusal must leave the model revision, journal write count and pending state unchanged.
4. Confirm once. Check Editor replay detection, one `Recovery.recolor` journal write, and the exact change from `E69D237F` to `087F817F`. Reject replay before and after native undo. Redo restores the approved fill. Compare the full editable layer manifest and every emitted path and pressure block against independently constructed expected drawings.
5. A new process runs `Recovery.refresh` and undoes and redoes all three edits. A third opens a history-free `base.CopyCursor` copy and moves the pressure stroke again, then undoes that edit.

The ordinary run passed with a 447-byte drawing journal and a 400-byte editable copy. Those sizes include the test shim’s four-byte lengths. The example preserves the pressure edit, outline and alpha, hidden layer and stack order through native undo and both reopenings.

## Optional host interoperability

`save_gate.sh --emit` reads back the host journal from the undo-before-ready scenario. The trial feeds its length-prefixed payloads to `Recovery.refresh` in three fresh processes. The first receives the page and triangle. The second also receives the color record. The third receives the final undo. Each reader checks the page bounds, editable fill, three vertex positions and widths, color, history cursor and redo availability. The last reader exercises redo and undo. This checks how Ink interprets the journal’s replayed records, independently of the host byte comparisons.

The host reported 243 acknowledged bytes in a 243-byte journal. All three prefixes from its replay passed.

| Prefix including test lengths | Visible RGBA | Native undo cursor | Can redo |
| --- | --- | --- | --- |
| 128 bytes, page and triangle | `E69D237F` | 1 | No |
| 142 bytes, plus recolor | `087F817F` | 2 | No |
| 147 bytes, plus undo | `E69D237F` | 1 | Yes |

## Limits

The host owns a single process-local serial allocator and trusted fixture mapping. No identifier or approval survives process restart. A curve index alone cannot establish identity across edits or reopenings. The isolated replica is disposable. The drawing owns native chronological undo. Journal admission is advisory. An error after Editor acceptance or a failed append can leave the replica, drawing and disk out of sync. The trial raises on that path and provides no atomic commit or rollback.

A synchronous C shim counts attempted journal writes and stores length-prefixed records in a private temporary directory. The editable payloads, replay and model use Ink code. The ordinary run skips the shipping host’s storage framing. Neither run covers crash recovery, platform UI, rendering, synchronization or arbitrary documents.
