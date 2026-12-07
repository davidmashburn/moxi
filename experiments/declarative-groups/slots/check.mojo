from std.sys import argv
from card import Desk
from moxi import App, BUTTON_KIND, Event, LABEL_KIND, Rect, TEXT_INPUT_VIEW_KIND, TextInputEvent
from moxi.authoring import HandlerHost, UI, deliver

comptime Trial = App[HandlerHost[Desk]]


def find(app: Trial, owner: Int, kind: Int, label: String) -> Int:
    var ui = UI[Desk]()
    app.component.root.render(ui)
    var prefix = String("/k1:1/k1:", owner, "/")
    for declaration in ui.declarations:
        if declaration.kind == kind and declaration.label == label and declaration.path.startswith(prefix):
            for control in app.component.ui.controls:
                if control.active and control.path == declaration.path:
                    return control.id
    return -1


def press(mut app: Trial, owner: Int, label: String) raises:
    var target = find(app, owner, BUTTON_KIND, label)
    if target < 0 or not deliver(app, app.component.capture(target)):
        raise Error("unavailable button: " + label)


def edit(mut app: Trial, owner: Int, text: String) raises:
    var target = find(app, owner, TEXT_INPUT_VIEW_KIND, "Draft")
    var event = Event(TextInputEvent(text, 0, 1000000))
    event.set_target(target)
    if target < 0 or not deliver(app, app.component.queue(event)):
        raise Error("draft editor did not accept input")


def main() raises:
    var args = argv()
    var app = Trial(HandlerHost(Desk()), Rect(0, 0, 600, 900))
    if len(args) != 2:
        raise Error("expected a check name")
    if args[1] == "custom":
        if find(app, 3, LABEL_KIND, "This card is available") < 0 or find(app, 3, LABEL_KIND, "No draft") >= 0:
            raise Error("empty state replacement failed")
        try:
            press(app, 3, "Save")
        except:
            pass
        else:
            raise Error("empty card saved")
        press(app, 3, "Start a draft")
        edit(app, 3, "Slot result")
        press(app, 3, "Save")
        press(app, 3, "Close draft")
        if app.component.root.document.title != "Slot result" or find(app, 3, BUTTON_KIND, "Start a draft") < 0:
            raise Error("custom toolbar or empty action missed its owner")
    elif args[1] == "target":
        if find(app, 1, LABEL_KIND, "Unsaved changes") >= 0 or find(app, 2, LABEL_KIND, "Unsaved changes") < 0:
            raise Error("warning must follow the individual dirty draft")
        edit(app, 1, "Pending")
        var target = find(app, 1, BUTTON_KIND, "Revert")
        if target < 0 or find(app, 1, LABEL_KIND, "Unsaved changes") < 0:
            raise Error("missing dirty draft affordance")
        var revert = app.component.capture(target)
        edit(app, 2, "New title")
        press(app, 2, "Save")
        edit(app, 2, "Independent edit")
        if not deliver(app, revert):
            raise Error("unavailable captured Revert")
        ref root = app.component.root
        if root.document.title != "New title" or root.cards.entries[0].value.draft.value().text != "New title" or root.cards.entries[1].value.draft.value().text != "Independent edit":
            raise Error("revert must use current title and preserve the sibling")
        if find(app, 1, LABEL_KIND, "Unsaved changes") >= 0 or find(app, 2, LABEL_KIND, "Unsaved changes") < 0 or find(app, 3, LABEL_KIND, "Unsaved changes") >= 0:
            raise Error("post-revert warnings are incorrect")
    elif args[1] == "baseline":
        if find(app, 2, BUTTON_KIND, "Revert") >= 0 or find(app, 2, LABEL_KIND, "Unsaved changes") >= 0 or find(app, 3, LABEL_KIND, "No draft") < 0:
            raise Error("unexpected starting state")
        edit(app, 1, "Before")
        press(app, 1, "Save")
        if app.component.root.document.title != "Before":
            raise Error("baseline save failed")
    else:
        raise Error("unknown check")
    print("PASS", args[1])
