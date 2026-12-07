# Carrying a page choice between windows

## Trial plan

Open two independent Moxi hosts with equal local notebook and editor IDs but different documents. Forward a saved local page reference and a queued keystroke. Check which window and page change. Try a bookmark made from a stable catalog document ID and a page key. Following the bookmark should navigate to its document in the receiving window, and a fresh edit should be possible there.

Move or reopen the original document, rename it, and reuse its old title for a different document. An old edit should expire. A bookmark should still resolve the original identity or report that it is missing. Write the bookmark to disk and resolve it in a fresh process against a reordered fixture catalog. Exercise the window handoff in two actual AppKit window instances. Keep the experiment within one catalog and leave human participation pending.
