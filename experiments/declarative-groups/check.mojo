"""Exercise each renderer through the production app and retained host."""
from moxi import App, BUTTON_KIND, Event, FocusEvent, Rect, TEXT_INPUT_VIEW_KIND, TextInputEvent
from moxi.authoring import HandlerHost, deliver, update_model
from moxi_demo.authoring_examples.shared import Draft
from trial import Workspace

comptime Trial = App[HandlerHost[Workspace]]


def control(app: Trial, path: String, kind: Int) raises -> Int:
    for item in app.component.ui.controls:
        if item.active and item.path == path and item.kind == kind:
            return item.id
    raise Error("missing control at " + path)


def replace_alpha(mut root: Workspace):
    for ref group in root.groups.entries:
        if group.key == 1:
            group.value.drafts.reset()


def add_alpha(mut root: Workspace):
    for ref group in root.groups.entries:
        if group.key == 1:
            _ = group.value.drafts.append(Draft("new draft"))


def check_filter_and_remount() raises:
    var app = Trial(HandlerHost(Workspace()), Rect(0, 0, 600, 1100))
    var alpha = String("/k1:1/k1:1/k5:group")
    var details = alpha + "/k7:details"
    var first = details + "/k1:2/k1:1"
    var second = details + "/k1:2/k1:2"
    var header = app.component.capture(control(app, alpha + "/p2", BUTTON_KIND))
    var toggle = app.component.capture(control(app, alpha + "/p3", BUTTON_KIND))
    var filter_rows = app.component.capture(control(app, alpha + "/p4", BUTTON_KIND))
    var footer_id = control(app, details + "/p0", BUTTON_KIND)
    var footer = app.component.capture(footer_id)
    var editor = control(app, second + "/p2", TEXT_INPUT_VIEW_KIND)
    var retired_editor = control(app, first + "/p2", TEXT_INPUT_VIEW_KIND)
    var edit = Event(TextInputEvent("late", 0, 1000000))
    edit.set_target(retired_editor)
    var queued = app.component.queue(edit)
    var old_apply = app.component.capture(control(app, first + "/p3", BUTTON_KIND))

    # Make the first draft clean and focus its dirty sibling. Filtering should
    # remove only the first mount, preserving the surviving editor's identity.
    if not deliver(app, old_apply):
        raise Error("could not save first draft")
    _ = app.dispatch(Event(FocusEvent(editor)))
    if not deliver(app, filter_rows) or app.focus_id() != editor:
        raise Error("filtering a sibling displaced the focused editor")
    if app.component.ui.index(retired_editor) >= 0 or control(app, second + "/p2", TEXT_INPUT_VIEW_KIND) != editor:
        raise Error("filter removed the wrong mount")
    if not deliver(app, footer) or app.component.ui.index(editor) >= 0:
        raise Error("footer revert did not remove the newly clean draft")
    if app.component.root.groups.entries[0].value.drafts.entries[1].value.text != "Alpha first":
        raise Error("footer revert failed to update current group")

    if not deliver(app, toggle) or app.component.ui.index(footer_id) >= 0:
        raise Error("collapsing details kept the footer active")
    if not deliver(app, header) or not deliver(app, filter_rows) or not deliver(app, toggle):
        raise Error("persistent header failed while details were closed")
    if control(app, details + "/p0", BUTTON_KIND) == footer_id or control(app, first + "/p2", TEXT_INPUT_VIEW_KIND) == retired_editor:
        raise Error("remount reused a retired control ID")
    if deliver(app, queued) or deliver(app, old_apply) or deliver(app, footer):
        raise Error("remounted controls accepted retired input")
    if app.component.root.groups.entries[0].value.drafts.entries[0].value.text != "Alpha first":
        raise Error("stale editor changed the model")
    print("PASS filtered focus, footer revert, collapsed header, remount and stale packet rejection")


def check_pinned_draft() raises:
    var app = Trial(HandlerHost(Workspace()), Rect(0, 0, 600, 1100))
    var alpha = String("/k1:1/k1:1/k5:group")
    var pinned_path = alpha + "/k6:pinned/k1:2"
    var details_path = alpha + "/k7:details/k1:2"
    var pinned = control(app, pinned_path + "/k1:1/p2", TEXT_INPUT_VIEW_KIND)
    var detail = control(app, details_path + "/k1:1/p2", TEXT_INPUT_VIEW_KIND)
    var toggle = app.component.capture(control(app, alpha + "/p3", BUTTON_KIND))
    var next_pin = app.component.capture(control(app, alpha + "/p5", BUTTON_KIND))
    _ = app.dispatch(Event(FocusEvent(pinned)))
    _ = app.dispatch(Event(TextInputEvent("shared edit", 0, 1000000)))
    ref retained = app.component.ui
    if pinned == detail or retained.controls[retained.index(detail)].editor.text != "shared edit":
        raise Error("two presentations did not retain distinct IDs and share text")

    var edit = Event(TextInputEvent("late pin", 0, 1000000))
    edit.set_target(pinned)
    var queued = app.component.queue(edit)
    if not deliver(app, toggle) or app.focus_id() != pinned:
        raise Error("closing details displaced the pinned editor")
    _ = app.dispatch(Event(TextInputEvent("while closed", 0, 1000000)))
    if not deliver(app, toggle):
        raise Error("failed to reopen details")
    var restored = control(app, details_path + "/k1:1/p2", TEXT_INPUT_VIEW_KIND)
    if restored == detail or retained.controls[retained.index(restored)].editor.text != "while closed":
        raise Error("remounted editor missed the pinned edit")
    if not deliver(app, next_pin) or deliver(app, queued):
        raise Error("repinning retained an obsolete input target")
    var new_pin = control(app, pinned_path + "/k1:2/p2", TEXT_INPUT_VIEW_KIND)
    if new_pin == pinned or retained.controls[retained.index(new_pin)].editor.text != "Alpha second":
        raise Error("repinned editor has wrong identity or text")
    if control(app, details_path + "/k1:1/p2", TEXT_INPUT_VIEW_KIND) != restored:
        raise Error("repinning disturbed the other presentation")
    print("PASS shared text, distinct editor IDs, pinned focus, editing while collapsed and safe repinning")


def main() raises:
    check_pinned_draft()
    check_filter_and_remount()
    var app = Trial(HandlerHost(Workspace()), Rect(0, 0, 600, 1100))
    var alpha = String("/k1:1/k1:1/k5:group")
    var beta = String("/k1:1/k1:2/k5:group")
    var alpha_first = alpha + "/k7:details/k1:2/k1:1"
    var editor = control(app, alpha_first + "/p2", TEXT_INPUT_VIEW_KIND)
    var revert = app.component.capture(control(app, alpha + "/p2", BUTTON_KIND))
    var apply_beta = app.component.capture(control(app, beta + "/k7:details/k1:2/k1:2/p3", BUTTON_KIND))
    var reverse = app.component.capture(control(app, alpha + "/p1", BUTTON_KIND))

    _ = app.dispatch(Event(FocusEvent(editor)))
    if app.focus_id() != editor:
        raise Error("initial focus failed")
    if not deliver(app, app.component.capture(control(app, "/p0", BUTTON_KIND))) or not deliver(app, reverse):
        raise Error("reverse actions failed")
    if app.focus_id() != editor or control(app, alpha_first + "/p2", TEXT_INPUT_VIEW_KIND) != editor:
        raise Error("focused editor changed identity during reorder")
    _ = app.dispatch(Event(TextInputEvent("edited after move", 0, 1000000)))
    if app.component.root.groups.entries[1].value.drafts.entries[1].value.text != "edited after move":
        raise Error("typing after reorder missed the focused draft")

    if not deliver(app, apply_beta) or not deliver(app, revert):
        raise Error("captured actions failed")
    ref groups = app.component.root.groups.entries
    if app.component.root.document.title != "Beta second" or groups[0].key != 2 or groups[1].key != 1:
        raise Error("wrong saved title or group order")
    for i in range(2):
        ref draft = groups[1].value.drafts.entries[i]
        if draft.key != 2 - i or draft.value.text != "Beta second":
            raise Error("revert changed draft order or missed a draft")
    if groups[0].value.drafts.entries[0].value.text != "Beta first" or groups[0].value.drafts.entries[1].value.text != "Beta second":
        raise Error("revert changed sibling group")
    print("PASS focus, typing, captured actions, both reorder levels, current title and sibling isolation")

    update_model(app, replace_alpha)
    if not deliver(app, revert) or len(app.component.root.groups.entries[1].value.drafts.entries) != 0:
        raise Error("reverting an empty group failed")
    update_model(app, add_alpha)
    if not deliver(app, revert):
        raise Error("reverting a newly added draft failed")
    ref fresh = app.component.root.groups.entries[1].value.drafts.entries[0]
    if fresh.key != 3 or fresh.value.text != "Beta second":
        raise Error("new draft lost its identity or missed the current title")
    print("PASS empty group and fresh draft in existing group")
