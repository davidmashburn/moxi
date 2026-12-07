"""A command key is local to the section in which the command is mounted."""
from keyed_scope import KeyedScope
from nodes import Button
from moxi import ACTION_PRESS, App, BUTTON_KIND, Event, Rect, SemanticActionEvent
from moxi.authoring import HandlerHost, Screen, UI, deliver, update_model


comptime TOOLBAR = "toolbar"
comptime FOOTER = "footer"
comptime ADD_COPY = "add-copy"


@fieldwise_init
struct Placement[typed: Bool](Screen):
    var toolbar: Bool
    var footer: Bool
    var copies: Int

    def add_copy(mut self):
        self.copies += 1

    def move_to_footer(mut self):
        self.toolbar = False
        self.footer = True

    def show_both(mut self):
        self.toolbar = True
        self.footer = True

    def render(self, mut ui: UI[Self]):
        comptime if Self.typed:
            var button = Button("Add copy", Self.add_copy)
            if self.toolbar:
                with KeyedScope(ui, TOOLBAR):
                    with KeyedScope(ui, ADD_COPY):
                        button.emit(ui)
            if self.footer:
                with KeyedScope(ui, FOOTER):
                    with KeyedScope(ui, ADD_COPY):
                        button.emit(ui)
        else:
            if self.toolbar:
                self.mount(ui, TOOLBAR)
            if self.footer:
                self.mount(ui, FOOTER)

    def mount(self, mut ui: UI[Self], parent: String):
        with KeyedScope(ui, parent):
            with KeyedScope(ui, ADD_COPY):
                ui.button("Add copy", Self.add_copy)


def button_id[typed: Bool](app: App[HandlerHost[Placement[typed]]], parent: String) raises -> Int:
    var path = String("/k", parent.byte_length(), ":", parent, "/k8:add-copy/p0")
    for control in app.component.ui.controls:
        if control.active and control.kind == BUTTON_KIND and control.path == path:
            return control.id
    raise Error("missing button in " + parent)


def check[typed: Bool](overlap: Bool) raises:
    comptime Model = Placement[typed]
    var app = App(HandlerHost(Model(True, False, 0)), Rect(0, 0, 480, 420))
    var toolbar = button_id(app, TOOLBAR)
    var old_command = app.component.capture(toolbar)
    var old_press = app.component.queue(Event(SemanticActionEvent(toolbar, ACTION_PRESS)))
    if overlap:
        update_model(app, Model.show_both)
        var footer = button_id(app, FOOTER)
        if footer == toolbar or toolbar != button_id(app, TOOLBAR):
            raise Error("showing both merged or replaced a live presentation")
        var footer_command = app.component.capture(footer)
        var footer_press = app.component.queue(Event(SemanticActionEvent(footer, ACTION_PRESS)))
        update_model(app, Model.move_to_footer)
        if footer != button_id(app, FOOTER) or not deliver(app, footer_command) or not deliver(app, footer_press):
            raise Error("removing the toolbar retired the existing footer")
    else:
        update_model(app, Model.move_to_footer)
    var moved = button_id(app, FOOTER)
    if moved == toolbar or deliver(app, old_command) or deliver(app, old_press):
        raise Error("retired toolbar input reached a live command")
    if not deliver(app, app.component.capture(moved)) or app.component.root.copies != 1 + 2 * Int(overlap):
        raise Error("unexpected number of Add copy actions")
    update_model(app, Model.show_both)
    if button_id(app, TOOLBAR) == toolbar or deliver(app, old_command) or deliver(app, old_press):
        raise Error("restoring the toolbar revived old input")


def main() raises:
    check[False](False)
    check[False](True)
    check[True](False)
    check[True](True)
    print("PASS both surfaces retire source input on reparent and preserve an already-mounted destination")
