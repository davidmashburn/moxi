from std.sys import argv
from moxi.authoring import deliver
from fixtures import FIELD, SKETCH, app_at, catalog, control, edit, editor_id, press, require
from library import Book, Bookmark
from reader import CLOSE, FOLLOW, REMEMBER, Reader
from shelf import PageRef
from workspace import DraftKey


# Negative control: apply the previous trial's local reference in another host.
def mark_local(mut recipient: Reader, saved: PageRef) -> Bool:
    if recipient.current and recipient.opening == saved.book:
        var target = recipient.current.value()
        var i = recipient.library[].find(target)
        if i >= 0:
            recipient.library[].books[i].write(saved.page, "Wrong window.")
            return True
    return False


def save(path: String) raises:
    var lib = catalog()
    var a = app_at(lib, FIELD)
    var b = app_at(lib, SKETCH)
    var editor = editor_id(a, "Field notes Beacon")
    require(editor == editor_id(b, "Sketchbook Beacon"), "expected editor ID collision")
    var old = a.component.queue(edit(editor))
    require(not deliver(b, old), "wrong host accepted queued edit")
    var local = PageRef(a.component.root.opening, DraftKey.BEACON)
    require(mark_local(b.component.root, local), "local reference did not alias")
    require(lib[].books[1].beacon == "Wrong window." and lib[].books[0].beacon == "Field notes Beacon.", "wrong negative control")
    print("Equal local editor IDs:", editor, "Local reference edited the other book. Queued edit rejected.")

    press(a, REMEMBER)
    with open(path, "w") as f:
        f.write(lib[].saved.value().encode())
    press(a, CLOSE)
    require(not deliver(a, old), "closed source accepted edit")
    lib[].books[0].title = "Travel notes"
    lib[].books[1].title = "Field notes"
    press(b, FOLLOW)
    var dest = editor_id(b, "Travel notes Beacon")
    require(dest != editor and not deliver(b, old), "destination accepted retired input")
    press(b, FOLLOW)
    require(dest == editor_id(b, "Travel notes Beacon"), "following current page changed editor")
    require(deliver(b, b.component.queue(edit(dest))), "fresh destination edit failed")
    press(a, FOLLOW)
    require(editor_id(a, "Travel notes Beacon") != editor and not deliver(a, old), "reopen revived old edit")
    require(lib[].books[0].beacon == "Field notes Beacon.!" and lib[].books[1].beacon == "Wrong window." and
            lib[].books[0].atlas == "Field notes Atlas." and lib[].books[1].atlas == "Sketchbook Atlas.", "edit isolation failed")
    print("Rename, title reuse, handoff, reopen and current-page repeat passed.")


def restore(path: String) raises:
    var lib = catalog(True)
    with open(path, "r") as f:
        lib[].saved = Bookmark.decode(f.read())
    var b = app_at(lib, SKETCH)
    press(b, FOLLOW)
    var dest = editor_id(b, "Travel notes Beacon")
    require(deliver(b, b.component.queue(edit(dest))), "restored page rejected fresh edit")
    require(lib[].books[1].beacon == "Travel notes Beacon.!" and lib[].books[0].beacon == "Field notes Beacon.", "reordered book alias")
    var other = app_at(lib, SKETCH)
    var prior = editor_id(other, "Field notes Beacon")
    lib[].books[1] = Book("book/99", "Travel notes")
    press(other, FOLLOW)
    _ = control(other, "Book unavailable")
    require(editor_id(other, "Field notes Beacon") == prior and lib[].books[1].beacon == "Travel notes Beacon.", "missing book redirected")
    for wire in ["", "index/book/41", "atlas/"]:
        var rejected = False
        try:
            _ = Bookmark.decode(wire)
        except:
            rejected = True
        require(rejected, "accepted invalid bookmark " + wire)
    print("Fresh process resolved saved page after catalog reorder. Deleted/recreated book and malformed bookmarks rejected.")


def main() raises:
    var args = argv()
    require(len(args) == 3, "expected save or restore and a path")
    if args[1] == "save":
        save(String(args[2]))
    elif args[1] == "restore":
        restore(String(args[2]))
    else:
        raise Error("unknown operation")
