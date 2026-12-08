"""A same-type render snapshot can disagree with the live action receiver."""
from moxi import Rect, TEXT_INPUT_VIEW_KIND, Event, TextInputEvent
from moxi.authoring import HandlerHost
from check import Trial, control
from trial import Workspace


def main() raises:
    var app = Trial(HandlerHost(Workspace()), Rect(0, 0, 600, 1100))
    var id = control(app, "/k1:1/k1:1/k5:group/k6:pinned/k1:2/k1:1/p2", TEXT_INPUT_VIEW_KIND)
    ref ui = app.component.ui
    if ui.controls[ui.index(id)].editor.text != "Other first":
        raise Error("wrong owner fixture did not supply editor text")
    var edit = Event(TextInputEvent("changed live Alpha", 0, 1000000))
    edit.set_target(id)
    if not app.dispatch(edit):
        raise Error("colliding local key rejected")
    if app.component.root.groups.entries[0].value.drafts.entries[0].value.text != "changed live Alpha":
        raise Error("expected write to live Alpha group")
    if ui.controls[ui.index(id)].editor.text != "Other first":
        raise Error("expected rerender to read wrong owner again")
    print("PASS wrong-owner mutation displayed Other first while editing live Alpha")
