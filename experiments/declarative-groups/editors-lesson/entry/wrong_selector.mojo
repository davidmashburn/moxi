"""Observe a valid key chosen from the wrong place in the application."""
from moxi import Rect
from moxi.authoring import HandlerHost
from editors import Workspace
from lesson_check import Lesson, editors, press, replacement, require, shown


def main() raises:
    var app = Lesson(HandlerHost(Workspace()), Rect(0, 0, 520, 740))
    press(app, "Pin first draft")
    var original = editors(app)[2]
    press(app, "Reverse")
    var now = editors(app)[2]
    require(now != original and shown(app, now) == "Second", "expected pin to switch drafts")
    require(app.dispatch(replacement(now, "Updated second")), "fresh edit failed")
    require(shown(app, editors(app)[0]) == "Updated second" and shown(app, now) == "Updated second" and
            shown(app, editors(app)[1]) == "First", "fresh edit diverged from displayed target")
    print("PASS wrong selector moved the pin to Second; fresh input edited that displayed draft")
