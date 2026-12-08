"""Exercise the participant screen through the host and its queued input path."""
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
    press(app, "Reverse")
    require(deliver(app, queued), "edit queued before reversal was lost")
    require(shown(app, pin) == "Edited via pin" and shown(app, rows[0]) == shown(app, pin), "copies diverged after reversal")
    require(shown(app, rows[1]) == "Second", "edit changed the sibling")
    require(app.dispatch(replacement(rows[0], "Edited via row")) and shown(app, pin) == "Edited via row", "row edit missed pin")
    var stale = app.component.queue(replacement(pin, "Old pin"))
    press(app, "Pin first draft")
    require(not deliver(app, stale), "repinning accepted input from the former editor")
    var next = editors(app)
    require(len(next) == 3 and next[2] != pin and shown(app, next[2]) == "Second", "expected a fresh editor for Second")
    require(app.dispatch(replacement(next[2], "New pin")), "fresh pin rejected input")
    require(shown(app, rows[1]) == "New pin" and shown(app, rows[0]) == "Edited via row", "fresh pin wrote to the wrong draft")
    print("PASS second presentation, reorder and repin")
