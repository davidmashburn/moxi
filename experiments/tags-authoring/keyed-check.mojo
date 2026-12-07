"""Real Marko keyed drafts through the generated Moxi Screen and HandlerHost."""
from moxi import (
    App, ActionEvent, ClickEvent, CompositionEvent, Event, KeyEvent,
    TextInputEvent, TextInputState, Point, Rect, ViewNode, test_check,
    BUTTON_KIND, TEXT_INPUT_VIEW_KIND, KEY_A, MOD_COMMAND,
)
from moxi.authoring import Screen, HandlerHost, QueuedEvent, deliver, reset_headless
from Drafts import Drafts
from IntegerDrafts import IntegerDrafts


def find[R: Screen & Deinitable](app: App[HandlerHost[R]], label: String, kind: Int) -> ViewNode:
    for i in range(app.view.child_count()):
        var node = app.view.child(i)
        if node.kind == kind and (node.semantics.label == label or node.text == label):
            return node^
    test_check(False)
    return app.view.child(0)


def editor[R: Screen & Deinitable](app: App[HandlerHost[R]], id: Int) -> TextInputState:
    for control in app.component.ui.controls:
        if control.id == id:
            return control.editor
    test_check(False)
    return TextInputState()


def command[R: Screen & Deinitable](mut app: App[HandlerHost[R]], text: String):
    var event = Event(ActionEvent(0))
    event.set_target(find(app, text, BUTTON_KIND).id)
    test_check(app.update(event))


def queued_edit[R: Screen & Deinitable](app: App[HandlerHost[R]], id: Int, text: String) -> QueuedEvent:
    var event = Event(TextInputEvent(text, 0, 11))
    event.set_target(id)
    return app.component.queue(event)


def main():
    var app = App(HandlerHost(Drafts()), Rect(0, 0, 620, 800))
    test_check(app.paint().count() > 0)
    var alpha = find(app, "Alpha", TEXT_INPUT_VIEW_KIND)
    var beta = find(app, "Beta", TEXT_INPUT_VIEW_KIND)
    var gamma = find(app, "Gamma", TEXT_INPUT_VIEW_KIND)
    test_check(alpha.text == "Alpha draft")
    test_check(beta.text == "Beta draft")
    test_check(gamma.text == "Gamma draft")
    test_check(alpha.bounds.y < beta.bounds.y and beta.bounds.y < gamma.bounds.y)

    test_check(app.update(ClickEvent(Point(alpha.bounds.x + 8.0, alpha.bounds.y + 8.0))))
    test_check(app.update(Event(KeyEvent(KEY_A, MOD_COMMAND))))
    test_check(app.update(Event(CompositionEvent("に", 0, 1))))
    var cursor = editor(app, alpha.id).cursor
    var anchor = editor(app, alpha.id).anchor
    var delayed_alpha = queued_edit(app, alpha.id, "Edited Alpha")
    command(app, "Reverse drafts")
    test_check(app.component.root.s0_drafts[0].p0_id == "gamma")
    test_check(app.component.root.s0_drafts[2].p0_id == "alpha")
    test_check(find(app, "Alpha", TEXT_INPUT_VIEW_KIND).id == alpha.id)
    test_check(find(app, "Beta", TEXT_INPUT_VIEW_KIND).id == beta.id)
    test_check(find(app, "Gamma", TEXT_INPUT_VIEW_KIND).id == gamma.id)
    test_check(find(app, "Gamma", TEXT_INPUT_VIEW_KIND).bounds.y < find(app, "Alpha", TEXT_INPUT_VIEW_KIND).bounds.y)
    test_check(app.focus_id() == alpha.id)
    test_check(editor(app, alpha.id).cursor == cursor)
    test_check(editor(app, alpha.id).anchor == anchor)
    test_check(editor(app, alpha.id).composition == "に")
    test_check(deliver(app, delayed_alpha))
    test_check(app.component.root.s0_drafts[2].p2_text == "Edited Alpha")
    test_check(app.component.root.s0_drafts[0].p2_text == "Gamma draft")
    test_check(find(app, "Alpha", TEXT_INPUT_VIEW_KIND).text == "Edited Alpha")
    test_check(not editor(app, alpha.id).has_composition())
    print("PASS keyed Marko reorder keeps editor IDs, focus, selection and marked text; delayed edit resolves current row")

    var delayed_beta = queued_edit(app, beta.id, "Wrong owner")
    var composition = Event(CompositionEvent("stale", 0, 1))
    composition.set_target(beta.id)
    var delayed_composition = app.component.queue(composition)
    command(app, "Remove Beta")
    test_check(len(app.component.root.s0_drafts) == 2)
    test_check(not deliver(app, delayed_beta))
    test_check(not deliver(app, delayed_composition))
    test_check(find(app, "Alpha", TEXT_INPUT_VIEW_KIND).id == alpha.id)
    test_check(find(app, "Gamma", TEXT_INPUT_VIEW_KIND).id == gamma.id)
    test_check(find(app, "Alpha", TEXT_INPUT_VIEW_KIND).text == "Edited Alpha")
    test_check(find(app, "Gamma", TEXT_INPUT_VIEW_KIND).text == "Gamma draft")
    command(app, "Remove Beta")
    test_check(len(app.component.root.s0_drafts) == 2)
    command(app, "Reverse drafts")
    test_check(app.component.root.s0_drafts[0].p0_id == "alpha")
    test_check(app.component.root.s0_drafts[0].p2_text == "Edited Alpha")
    print("PASS keyed Marko removal rejects delayed text/IME input and preserves surviving drafts")

    var previous_owner = queued_edit(app, alpha.id, "Previous owner")
    reset_headless(app, Drafts())
    test_check(not deliver(app, previous_owner))
    test_check(find(app, "Alpha", TEXT_INPUT_VIEW_KIND).id != alpha.id)
    test_check(find(app, "Alpha", TEXT_INPUT_VIEW_KIND).text == "Alpha draft")
    print("PASS generated draft root replacement rejects queued edits from the previous owner")

    var integers = App(HandlerHost(IntegerDrafts()), Rect(0, 0, 620, 800))
    var integer_beta = find(integers, "Beta", TEXT_INPUT_VIEW_KIND).id
    var integer_edit = queued_edit(integers, integer_beta, "Edited Beta")
    command(integers, "Reverse drafts")
    test_check(deliver(integers, integer_edit))
    test_check(integers.component.root.s0_drafts[1].p0_id == 2)
    test_check(integers.component.root.s0_drafts[1].p2_text == "Edited Beta")
    var retired_integer = queued_edit(integers, integer_beta, "Removed")
    command(integers, "Remove Beta")
    test_check(not deliver(integers, retired_integer))
    test_check(len(integers.component.root.s0_drafts) == 2)
    print("PASS integer-key source variation uses the same production routing")
    print("All keyed Marko draft checks passed")
