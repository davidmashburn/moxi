"""Exercise the candidate screen through the host and its queued input path."""
from moxi import Rect
from moxi.authoring import HandlerHost, deliver
from editors import Workspace
from lesson_check import Lesson, editors, press, replacement, require, shown


def main() raises:
    var app = Lesson(HandlerHost(Workspace()), Rect(0, 0, 520, 740))
    var rows = editors(app)
    require(len(rows) == 2, "expected two drafts at startup")
    press(app, "Pin first draft")
    var mounted = editors(app)
    require(len(mounted) == 3, "expected a third editor below the list")
    var pin = mounted[2]
    require(pin != rows[0] and shown(app, pin) == "First", "expected an independent editor for First")
    var queued = app.component.queue(replacement(pin, "Edited via pin"))
    press(app, "Pin first draft")
    press(app, "Reverse")
    var reversed_rows = editors(app)
    require(len(reversed_rows) == 3 and reversed_rows[0] == rows[1] and
            reversed_rows[1] == rows[0] and reversed_rows[2] == pin,
            "Reverse must move the two rows without replacing their editors or the pin")
    require(deliver(app, queued), "edit queued before reversal was lost")
    require(shown(app, pin) == "Edited via pin" and shown(app, rows[0]) == shown(app, pin), "copies diverged after reversal")
    require(shown(app, rows[1]) == "Second", "edit changed the sibling")
    require(app.dispatch(replacement(rows[0], "Edited via row")) and shown(app, pin) == "Edited via row", "row edit missed pin")
    var stale = app.component.queue(replacement(pin, "Old pin"))
    var late = app.component.queue(replacement(pin, "Late edit for First"))
    press(app, "Pin first draft")
    require(not deliver(app, stale), "repinning accepted input from the former editor")
    var next = editors(app)
    require(len(next) == 3 and next[2] != pin and shown(app, next[2]) == "Second", "expected a fresh editor for Second")
    require(app.dispatch(replacement(next[2], "New pin")), "fresh pin rejected input")
    require(shown(app, rows[1]) == "New pin" and shown(app, rows[0]) == "Edited via row", "fresh pin wrote to the wrong draft")
    press(app, "Reverse")
    press(app, "Pin first draft")
    var returned = editors(app)[2]
    require(not deliver(app, late), "returning to First revived its retired pin")
    require(shown(app, returned) == "Edited via row" and
            shown(app, rows[0]) == "Edited via row" and shown(app, rows[1]) == "New pin",
            "returning to First changed a draft")
    require(app.dispatch(replacement(returned, "Back on First")) and
            shown(app, returned) == "Back on First" and shown(app, rows[0]) == "Back on First" and
            shown(app, rows[1]) == "New pin",
            "returned pin must accept fresh input for First alone")
    print("PASS second presentation, reorder, same-draft pin and round-trip repin")
