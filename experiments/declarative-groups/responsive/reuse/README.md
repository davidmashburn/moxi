# Sharing placement between two screens

## Trial plan

Use the existing draft desk and add a review queue. The desk's pin follows the selected document. The queue's pin holds one review while the primary editor switches to another. This difference tests whether the declaration can express two document lifetimes and two edit handlers.

1. Run the desk and queue with screen-local routing, then run both with a shared editor-slot implementation. Keep the original drawer comparisons reproducible.
2. On the queue only, move the compact pinned editor from the editor drawer to the review context. Verify that its identity, text and handler survive a resize and that the desk still routes its pin into its original panel.
3. Compare the actual source edits, extra concepts and failure modes. Exercise the queue in AppKit and retain representative captures. Keep human participation pending.
