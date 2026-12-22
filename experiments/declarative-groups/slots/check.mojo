from std.sys import argv
from card import Desk
from moxi import ACTION_PRESS, ActionEvent, App, BUTTON_KIND, Event, LABEL_KIND, Rect, TEXT_INPUT_VIEW_KIND, TextInputEvent
from moxi.authoring import HandlerHost, UI, deliver, update_model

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


def replace_draft(mut desk: Desk):
    ref card = desk.cards.entries[2].value
    card.close(desk.document)
    card.open_draft(desk.document)


def check_batched_reopen(mut app: Trial) raises:
    var saved_title = app.component.root.document.title
    edit(app, 1, "Pending")
    var sibling = app.component.capture(find(app, 1, BUTTON_KIND, "Save"))
    var editor = find(app, 1, TEXT_INPUT_VIEW_KIND, "Draft")
    var save_id = find(app, 3, BUTTON_KIND, "Save")
    var save = app.component.capture(save_id)
    var press_event = Event(ActionEvent(ACTION_PRESS))
    press_event.set_target(save_id)
    var queued_save = app.component.queue(press_event)
    var close = app.component.capture(find(app, 3, BUTTON_KIND, "Close draft"))
    var event = Event(TextInputEvent("Retired", 0, 1000000))
    event.set_target(find(app, 3, TEXT_INPUT_VIEW_KIND, "Draft"))
    var text = app.component.queue(event)

    # Publish only the replacement. No empty frame retires the old controls.
    update_model(app, replace_draft)
    edit(app, 3, "New draft")
    var accepted_text = deliver(app, text)
    var accepted_save = deliver(app, save)
    var accepted_press = deliver(app, queued_save)
    var accepted_close = deliver(app, close)
    if accepted_text or accepted_save or accepted_press or accepted_close:
        raise Error(String("retired deliveries: text=", accepted_text,
                           " Save=", accepted_save, " queued Save=", accepted_press,
                           " Close=", accepted_close))
    if app.component.root.document.title != saved_title or app.component.root.cards.entries[2].value.draft.value().text != "New draft":
        raise Error("retired input changed the replacement or saved title")
    if find(app, 1, TEXT_INPUT_VIEW_KIND, "Draft") != editor or not deliver(app, sibling) or app.component.root.document.title != "Pending":
        raise Error("replacement disturbed the sibling editor or captured Save")
    press(app, 3, "Save")
    if app.component.root.document.title != "New draft":
        raise Error("fresh Save failed after batched reopen")
    press(app, 3, "Close draft")
    if find(app, 3, BUTTON_KIND, "Start a draft") < 0:
        raise Error("fresh Close failed after batched reopen")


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
        var save = Event(ActionEvent(ACTION_PRESS))
        save.set_target(find(app, 3, BUTTON_KIND, "Save"))
        var queued_save = app.component.queue(save)
        var captured_close = app.component.capture(find(app, 3, BUTTON_KIND, "Close draft"))
        press(app, 3, "Close draft")
        if app.component.root.document.title != "Slot result" or find(app, 3, BUTTON_KIND, "Start a draft") < 0:
            raise Error("custom toolbar or empty action missed its owner")
        press(app, 3, "Start a draft")
        edit(app, 3, "Replacement")
        if deliver(app, queued_save) or app.component.root.document.title != "Slot result":
            raise Error("retired Save reached the replacement draft")
        if deliver(app, captured_close):
            raise Error("retired Close reached the replacement draft")
        press(app, 3, "Save")
        if app.component.root.document.title != "Replacement":
            raise Error("replacement draft did not save")
        check_batched_reopen(app)
    elif args[1] == "target":
        if find(app, 1, LABEL_KIND, "Unsaved changes") >= 0 or find(app, 2, LABEL_KIND, "Unsaved changes") < 0:
            raise Error("warning must follow the individual dirty draft")
        if find(app, 2, BUTTON_KIND, "Revert") < 0:
            raise Error("missing Revert on the initially dirty draft")
        edit(app, 1, "Pending")
        var target = find(app, 1, BUTTON_KIND, "Revert")
        if target < 0 or find(app, 1, LABEL_KIND, "Unsaved changes") < 0:
            raise Error("missing dirty draft affordance")
        var revert = app.component.capture(target)
        edit(app, 2, "New title")
        press(app, 2, "Save")
        if app.component.root.cards.entries[0].value.draft.value().text != "Pending":
            raise Error("saving the second draft changed the first")
        if app.component.root.document.title != "New title" or app.component.root.cards.entries[1].value.draft.value().text != "New title":
            raise Error("Save must keep the saved draft and document in sync")
        if find(app, 2, LABEL_KIND, "Unsaved changes") >= 0:
            raise Error("saved draft still shows a warning")
        edit(app, 2, "Independent edit")
        if not deliver(app, revert):
            raise Error("unavailable captured Revert")
        ref root = app.component.root
        if root.document.title != "New title" or root.cards.entries[0].value.draft.value().text != "New title" or root.cards.entries[1].value.draft.value().text != "Independent edit":
            raise Error("revert must use current title and preserve the sibling")
        if find(app, 1, LABEL_KIND, "Unsaved changes") >= 0 or find(app, 2, LABEL_KIND, "Unsaved changes") < 0 or find(app, 3, LABEL_KIND, "Unsaved changes") >= 0:
            raise Error("post-revert warnings are incorrect")
        edit(app, 1, "Keep this edit")
        press(app, 2, "Revert")
        if app.component.root.cards.entries[0].value.draft.value().text != "Keep this edit" or app.component.root.cards.entries[1].value.draft.value().text != "New title":
            raise Error("second Revert must preserve the first draft")
        if app.component.root.document.title != "New title" or find(app, 1, LABEL_KIND, "Unsaved changes") < 0 or find(app, 2, LABEL_KIND, "Unsaved changes") >= 0:
            raise Error("second Revert changed the saved title or left incorrect warnings")
        edit(app, 2, "Still pending")
        press(app, 1, "Save")
        if app.component.root.document.title != "Keep this edit" or app.component.root.cards.entries[1].value.draft.value().text != "Still pending":
            raise Error("saving the first draft must preserve the second")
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
