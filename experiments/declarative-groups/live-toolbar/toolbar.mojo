"""Live recipe model, shared by the native window and headless delivery checks."""
from std.collections import List
from std.python import Python
from moxi import App, BUTTON_KIND
from moxi.authoring import HandlerHost, Screen, UI, deliver
from moxi.event import Event, KEY_DOWN_KIND, MOD_COMMAND


struct ActionKind(ImplicitlyCopyable):
    var wire: String
    comptime APPLY = Self("apply")
    comptime REVERT = Self("revert")
    comptime INCREMENT = Self("increment")

    def __init__(out self, wire: String):
        self.wire = wire

    @staticmethod
    def parse(wire: String) raises -> Self:
        if wire == Self.APPLY.wire:
            return Self.APPLY
        if wire == Self.REVERT.wire:
            return Self.REVERT
        if wire == Self.INCREMENT.wire:
            return Self.INCREMENT
        raise Error("Unknown action")


struct Shortcut(ImplicitlyCopyable):
    var key: Int
    var wire: String
    comptime SAVE = Self(115, "cmd+s")
    comptime REVERT = Self(114, "cmd+r")
    comptime INCREMENT = Self(107, "cmd+k")

    def __init__(out self, key: Int, wire: String):
        self.key = key
        self.wire = wire

    @staticmethod
    def parse(wire: String) raises -> Self:
        if wire == Self.SAVE.wire:
            return Self.SAVE
        if wire == Self.REVERT.wire:
            return Self.REVERT
        if wire == Self.INCREMENT.wire:
            return Self.INCREMENT
        raise Error("Unknown shortcut")


struct Command(ImplicitlyCopyable):
    var key: String
    var text: String
    var action: ActionKind
    var shortcut: Shortcut

    def __init__(out self, key: String, text: String, action: ActionKind, shortcut: Shortcut):
        self.key = key
        self.text = text
        self.action = action
        self.shortcut = shortcut

    def identity(self) -> String:
        # Semantic command changes retire the old HandlerHost target. A label,
        # order or shortcut edit leaves the command's identity unchanged.
        return self.key + ":" + self.action.wire


struct Toolbar(Screen):
    var source_path: String
    var fingerprint: String
    var commands: List[Command]
    var revision: Int
    var error: String
    var draft: Int
    var saved: Int
    var applied: Int
    var reverted: Int
    var incremented: Int
    var last_action: String

    def __init__(out self, source_path: String):
        self.source_path = source_path
        self.fingerprint = ""
        self.commands = List[Command]()
        self.revision = 0
        self.error = ""
        self.draft = 0
        self.saved = 0
        self.applied = 0
        self.reverted = 0
        self.incremented = 0
        self.last_action = "Waiting for an action"
        self.reload()

    def __init__(out self, *, copy: Self):
        self.source_path = copy.source_path
        self.fingerprint = copy.fingerprint
        self.commands = copy.commands.copy()
        self.revision = copy.revision
        self.error = copy.error
        self.draft = copy.draft
        self.saved = copy.saved
        self.applied = copy.applied
        self.reverted = copy.reverted
        self.incremented = copy.incremented
        self.last_action = copy.last_action

    def reload(mut self):
        try:
            var loader = Python.import_module("recipe_loader")
            var result = loader.inspect(self.source_path)
            var fingerprint = String(result["fingerprint"])
            if fingerprint == self.fingerprint:
                return
            var error = String(result["error"])
            if error != "":
                self.fingerprint = fingerprint
                self.error = error
                return
            var candidate = List[Command]()
            var values = result["commands"]
            for i in range(len(values)):
                candidate.append(Command(String(values[i]["key"]), String(values[i]["text"]), ActionKind.parse(String(values[i]["action"])), Shortcut.parse(String(values[i]["shortcut"]))))
            # Publication follows all validation and conversion. No partial
            # recipe, shortcut map, or identity set can become visible.
            self.commands = candidate^
            self.fingerprint = fingerprint
            self.error = ""
            self.revision += 1
        except e:
            self.error = String("Loader failure: ", e)

    def apply(mut self):
        self.saved = self.draft
        self.applied += 1
        self.last_action = "Applied the current draft"

    def revert(mut self):
        self.draft = self.saved
        self.reverted += 1
        self.last_action = "Reverted to the current saved value"

    def increment(mut self):
        self.draft += 1
        self.incremented += 1
        self.last_action = "Incremented the draft"

    def render(self, mut ui: UI[Self]):
        ui.label("Live call-data toolbar")
        ui.label("Edit toolbar.calls while this window stays open.")
        ui.label("Recipe revision " + String(self.revision) + " | draft " + String(self.draft) + " | saved " + String(self.saved))
        if self.error != "":
            ui.label("Invalid edit — keeping the last usable toolbar")
            ui.label(self.error)
        else:
            ui.label("Recipe accepted | checking the file four times per second")
        ui.begin_scope("toolbar")
        for command in self.commands:
            ui.begin_scope(command.identity())
            var label = command.text + " [" + command.shortcut.wire + "]"
            if command.action.wire == ActionKind.APPLY.wire:
                ui.button(label, Self.apply)
            elif command.action.wire == ActionKind.REVERT.wire:
                ui.button(label, Self.revert)
            elif command.action.wire == ActionKind.INCREMENT.wire:
                ui.button(label, Self.increment)
            ui.end_scope()
        ui.end_scope()
        ui.label(self.last_action)
        ui.label("Applied " + String(self.applied) + " | reverted " + String(self.reverted) + " | increments " + String(self.incremented))
        ui.label("Rename and reorder retain commands; replacing an action retires it.")


def command_id(app: App[HandlerHost[Toolbar]], command: Command) -> Int:
    var needle = ":" + command.identity() + "/p0"
    for control in app.component.ui.controls:
        if control.active and control.kind == BUTTON_KIND and control.path.endswith(needle):
            return control.id
    return -1


def shortcut(mut app: App[HandlerHost[Toolbar]], event: Event) -> Bool:
    if event.kind != KEY_DOWN_KIND or event.modifiers != MOD_COMMAND:
        return False
    for command in app.component.root.commands:
        if command.shortcut.key == event.key:
            var target = command_id(app, command)
            if target >= 0:
                return deliver(app, app.component.capture(target))
    return False
