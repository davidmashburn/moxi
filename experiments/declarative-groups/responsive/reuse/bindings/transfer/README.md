# Carrying a page choice between windows

Use a catalog book ID and a page key for a bookmark that can cross windows or survive reopening. Keep a fresh local opening ID for the mounted editor. The bookmark gives another window enough information to open the page, and that window creates its own editor for subsequent input.

| What crossed from window A to B | What happened |
| --- | --- |
| A saved local opening ID and page key | Both windows had opening 1 and editor 6. B accepted the reference and marked its own book’s Beacon page. |
| A queued edit for editor 6 | B rejected it even while its editor also had ID 6. A rejected the edit after closing and again after reopening. |
| A bookmark for book `book/41`, page Beacon | B opened the renamed book after a different book took its old title. A fresh edit changed only the bookmarked page. |
| The same bookmark read from disk in a second process | It opened the right page with the catalog rows reversed. Replacing the book with another of the same title produced “Book unavailable” and preserved the current editor. |

The editor declaration still takes one mount key. The extra concept lives at the point where the app promises to remember a destination. Following the current bookmark twice kept the editor ID. Closing and following it again allocated a new opening. The reader uses Moxi’s existing host-scoped delivery for queued input and a separate catalog lookup for navigation. A title change touches display data only. Deletion requires the catalog to retire the book ID permanently or an old bookmark could select its replacement. [Reader](reader.mojo) · [Bookmark format and lookup](library.mojo)

## Reproduce

Run both commands from this directory on macOS for the native check.

```sh
bash check.sh headless
bash check.sh native destination.png
```

The headless command builds one executable, runs it twice and transfers only the bookmark through a temporary file. Both processes construct their own synthetic catalog. It checks both books’ pages after the edit and rejects malformed bookmark records. [Headless scenarios](transfer_check.mojo)

On December 7, 2026, two 412 × 280 pt AppKit windows ran against the same in-memory catalog on macOS 27.2.1. Accessibility presses bookmarked Beacon and closed the source document. After the rename, the destination opened the bookmark and acquired native text focus. Committing text through AppKit changed Beacon in the original book. The other three page values were intact. Reopening the source produced a fresh editor and rejected its old packet. [Native check](native.mojo) · [Destination after the edit](destination.png)

The trial assumes unique, never-recycled book IDs in one catalog and two fixed page keys. It exercised bookmark persistence, with fixture data recreated on launch. Document storage, live updates between simultaneously edited views, transfer between catalogs and the full repository suite were untested. Human participation remains pending.

## Trial plan

Open two independent Moxi hosts with equal local notebook and editor IDs but different documents. Forward a saved local page reference and a queued keystroke. Check which window and page change. Try a bookmark made from a stable catalog document ID and a page key. Following the bookmark should navigate to its document in the receiving window, and a fresh edit should be possible there.

Move or reopen the original document, rename it, and reuse its old title for a different document. An old edit should expire. A bookmark should still resolve the original identity or report that it is missing. Write the bookmark to disk and resolve it in a fresh process against a reordered fixture catalog. Exercise the window handoff in two actual AppKit window instances. Keep the experiment within one catalog and leave human participation pending.
