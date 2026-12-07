from model import PrintSettings
from moxi import App, BUTTON_KIND, CHECKBOX_KIND, Event, LABEL_KIND, Rect, SemanticActionEvent, ACTION_PRESS
from moxi.authoring import HandlerHost, UI, deliver

comptime Trial = App[HandlerHost[PrintSettings]]


def find(app: Trial, kind: Int, label: String) -> Int:
    var ui = UI[PrintSettings]()
    app.component.root.render(ui)
    for item in ui.declarations:
        if item.kind == kind and item.label == label:
            for control in app.component.ui.controls:
                if control.active and control.path == item.path:
                    return control.id
    return -1


def press(mut app: Trial, target: Int) raises:
    if target < 0 or not app.dispatch(Event(SemanticActionEvent(target, ACTION_PRESS))):
        raise Error("expected an active control")


def main() raises:
    var app = Trial(HandlerHost(PrintSettings(False, 1)), Rect(0, 0, 480, 420))
    var add = find(app, BUTTON_KIND, "Add copy")
    var delayed = app.component.capture(add)
    press(app, find(app, CHECKBOX_KIND, "Two-sided"))
    if not app.component.root.duplex or not deliver(app, delayed):
        raise Error("changing duplex lost the queued command")
    if find(app, LABEL_KIND, "Copies: 2") < 0 or find(app, BUTTON_KIND, "Add copy") != add:
        raise Error("wrong copy count or command identity")
    print("PASS duplex toggle and queued copy command")
