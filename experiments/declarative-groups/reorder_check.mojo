"""Compare a queued press and a captured command when two buttons swap."""
from keyed_scope import KeyedScope
from moxi import App, BUTTON_KIND, Event, Rect, SemanticActionEvent, ACTION_PRESS
from moxi.authoring import HandlerHost, Screen, UI, deliver, update_model


comptime PREVIEW_KEY = "preview"


@fieldwise_init
struct Commands(Screen):
    var keyed: Bool
    var reversed: Bool
    var copies: Int
    var previews: Int

    def add_copy(mut self):
        self.copies += 1

    def preview(mut self):
        self.previews += 1

    def swap(mut self):
        self.reversed = not self.reversed

    def command(self, mut ui: UI[Self], key: String, label: String, action: def(mut Self) thin -> None):
        if self.keyed:
            with KeyedScope(ui, key):
                ui.button(label, action)
        else:
            ui.button(label, action)

    def render(self, mut ui: UI[Self]):
        if self.reversed:
            self.command(ui, PREVIEW_KEY, "Preview", Self.preview)
        self.command(ui, "copies", "Add copy", Self.add_copy)
        if not self.reversed:
            self.command(ui, PREVIEW_KEY, "Preview", Self.preview)


def check(keyed: Bool) raises:
    var app = App(HandlerHost(Commands(keyed, False, 0, 0)), Rect(0, 0, 480, 420))
    var ui = UI[Commands]()
    app.component.root.render(ui)
    var target = -1
    for declaration in ui.declarations:
        if declaration.kind == BUTTON_KIND and declaration.label == "Add copy":
            for control in app.component.ui.controls:
                if control.active and control.path == declaration.path:
                    target = control.id
    if target < 0:
        raise Error("missing Add copy")
    var captured = app.component.capture(target)
    var queued = app.component.queue(Event(SemanticActionEvent(target, ACTION_PRESS)))
    update_model(app, Commands.swap)
    if not deliver(app, queued):
        raise Error("queued press unexpectedly rejected")
    if app.component.root.copies != Int(keyed) or app.component.root.previews != Int(not keyed):
        raise Error("queued press reached an unexpected action")
    if not deliver(app, captured) or app.component.root.copies != Int(keyed) + 1:
        raise Error("captured Add copy reached an unexpected action")


def main() raises:
    check(False)
    check(True)
    print("PASS positional reorder redirected the queued press; keyed reorder preserved both deliveries")
