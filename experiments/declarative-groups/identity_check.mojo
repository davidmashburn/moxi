"""Characterize a live command replacement with and without semantic keys."""
from moxi import App, BUTTON_KIND, Rect
from moxi.authoring import HandlerHost, Screen, UI, deliver, update_model


struct Toolbar(Screen):
    var scoped: Bool
    var alternate: Bool
    var applied: Int
    var reverted: Int

    def __init__(out self, scoped: Bool):
        self.scoped = scoped
        self.alternate = False
        self.applied = 0
        self.reverted = 0

    def apply(mut self):
        self.applied += 1

    def revert(mut self):
        self.reverted += 1

    def replace_command(mut self):
        self.alternate = True

    def render(self, mut ui: UI[Self]):
        if self.scoped:
            ui.begin_scope("revert" if self.alternate else "apply")
        if self.alternate:
            ui.button("Revert", Self.revert)
        else:
            ui.button("Apply", Self.apply)
        if self.scoped:
            ui.end_scope()


def check(scoped: Bool) raises:
    var app = App(HandlerHost(Toolbar(scoped)), Rect(0, 0, 600, 1100))
    for item in app.component.ui.controls:
        if item.kind == BUTTON_KIND:
            var action = app.component.capture(item.id)
            update_model(app, Toolbar.replace_command)
            var accepted = deliver(app, action)
            if accepted == scoped or app.component.root.reverted != 0:
                raise Error("unexpected delivery for replaced command")
            if app.component.root.applied != Int(not scoped):
                raise Error("unexpected original action count")
            return
    raise Error("missing toolbar action")


def main() raises:
    check(False)
    check(True)
    print("PASS positional slot retained the captured Apply action after replacement; semantic key retired it")
