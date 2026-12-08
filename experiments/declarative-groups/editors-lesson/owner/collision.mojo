from moxi import Event, Rect, TEXT_INPUT_VIEW_KIND, TextInputEvent
from moxi.authoring import HandlerHost
from check import Trial, control
from trial import Workspace


def main() raises:
    var app = Trial(HandlerHost(Workspace()), Rect(0, 0, 600, 1100))
    var pin = String("/k5:group/k6:pinned/k1:2/k1:1/p2")
    var alpha = control(app, "/k1:1/k1:1" + pin, TEXT_INPUT_VIEW_KIND)
    var beta = control(app, "/k1:1/k1:2" + pin, TEXT_INPUT_VIEW_KIND)
    ref ui = app.component.ui
    if ui.controls[ui.index(alpha)].editor.text != "Alpha first" or ui.controls[ui.index(beta)].editor.text != "Beta first":
        raise Error("pins with local key 1 read the wrong group")
    var edit = Event(TextInputEvent("revised", 0, 1000000))
    edit.set_target(beta)
    if not app.dispatch(edit):
        raise Error("Beta pin rejected edit")
    ref groups = app.component.root.groups.entries
    if groups[0].value.drafts.entries[0].value.text != "Alpha first" or groups[1].value.drafts.entries[0].value.text != "revised":
        raise Error("pin wrote to the wrong group")
    if ui.controls[ui.index(alpha)].editor.text != "Alpha first" or ui.controls[ui.index(beta)].editor.text != "revised":
        raise Error("render diverged from live groups")
    print("PASS colliding local keys display and edit their own group")
