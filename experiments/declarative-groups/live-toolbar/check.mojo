"""Use the same loader and native shortcut route through production HandlerHost."""
from std.sys import argv
from std.python import Python
from moxi import App, Rect
from moxi.authoring import HandlerHost, deliver, update_model
from moxi.event import Event, ActionEvent, KeyEvent, MOD_COMMAND, MOD_SHIFT
from toolbar import Toolbar, ActionKind, Shortcut, command_id, shortcut

comptime Trial = App[HandlerHost[Toolbar]]


def require(condition: Bool, message: String) raises:
    if not condition:
        raise Error(message)


def fixture(mut app: Trial, name: String) raises:
    var support = Python.import_module("check_support")
    support.write_fixture(app.component.root.source_path, name)
    update_model(app, Toolbar.reload)


def find(app: Trial, key: String) raises -> Int:
    for command in app.component.root.commands:
        if command.key == key:
            var id = command_id(app, command)
            if id >= 0:
                return id
    raise Error("Missing live command: " + key)


def main() raises:
    var args = argv()
    var app = Trial(HandlerHost(Toolbar(args[1])), Rect(0, 0, 760, 600))
    try:
        fixture(app, "initial")
        var apply_id = find(app, "primary")
        var revert_id = find(app, "secondary")
        var apply = app.component.capture(apply_id)
        var revert = app.component.capture(revert_id)
        var queued = app.component.queue(Event(ActionEvent(apply_id)))
        _ = shortcut(app, Event(KeyEvent(Shortcut.INCREMENT.key, MOD_COMMAND)))
        _ = shortcut(app, Event(KeyEvent(Shortcut.SAVE.key, MOD_COMMAND)))
        _ = shortcut(app, Event(KeyEvent(Shortcut.INCREMENT.key, MOD_COMMAND)))
        require(app.component.root.draft == 2 and app.component.root.saved == 1, "initial shortcuts failed")

        fixture(app, "rename-reorder")
        require(find(app, "primary") == apply_id and find(app, "secondary") == revert_id, "rename/reorder changed identity")
        require(app.component.root.commands[0].key == "secondary", "reorder did not render recipe order")
        require(deliver(app, revert), "reordered action rejected")
        require(app.component.root.draft == 1, "reordered action missed current model")
        _ = shortcut(app, Event(KeyEvent(Shortcut.INCREMENT.key, MOD_COMMAND)))
        require(shortcut(app, Event(KeyEvent(Shortcut.SAVE.key, MOD_COMMAND))), "renamed shortcut lost continuity")
        require(app.component.root.saved == 2, "renamed shortcut ran wrong action")
        print("PASS rename/reorder retain IDs; captured action and shortcuts use the current model")

        fixture(app, "shortcut-edit")
        require(find(app, "primary") == apply_id and find(app, "secondary") == revert_id, "shortcut edit changed command identity")
        _ = shortcut(app, Event(KeyEvent(Shortcut.INCREMENT.key, MOD_COMMAND)))
        _ = shortcut(app, Event(KeyEvent(Shortcut.SAVE.key, MOD_COMMAND)))
        require(app.component.root.draft == 2 and app.component.root.applied == 2, "edited shortcut retained its former action")
        _ = shortcut(app, Event(KeyEvent(Shortcut.INCREMENT.key, MOD_COMMAND)))
        _ = shortcut(app, Event(KeyEvent(Shortcut.REVERT.key, MOD_COMMAND)))
        require(app.component.root.saved == 3 and app.component.root.applied == 3, "reassigned shortcut failed to reach Apply")
        fixture(app, "rename-reorder")
        print("PASS saved shortcut reassignment takes effect atomically without remounting commands")

        var revision = app.component.root.revision
        fixture(app, "invalid")
        require(app.component.root.error != "" and app.component.root.revision == revision, "invalid recipe published")
        require(find(app, "primary") == apply_id and find(app, "secondary") == revert_id, "invalid edit displaced usable controls")
        require(deliver(app, apply), "last usable toolbar stopped working")
        require(app.component.root.commands[0].key == "secondary", "invalid recipe partially reordered controls")
        fixture(app, "invalid-shortcut")
        require(app.component.root.error != "" and app.component.root.revision == revision, "duplicate shortcut recipe published")
        print("PASS invalid syntax and duplicate shortcuts preserve the complete last usable recipe")

        fixture(app, "replacement")
        var replacement = find(app, "primary")
        require(app.component.root.error == "" and app.component.root.revision == revision + 1, "recovery failed")
        require(replacement != apply_id and find(app, "secondary") == revert_id, "replacement did not isolate identity change")
        require(not deliver(app, apply) and not deliver(app, queued), "replacement accepted retired click or capture")
        _ = shortcut(app, Event(KeyEvent(Shortcut.INCREMENT.key, MOD_COMMAND)))
        var applied_before = app.component.root.applied
        require(shortcut(app, Event(KeyEvent(Shortcut.SAVE.key, MOD_COMMAND))), "replacement shortcut unavailable")
        require(app.component.root.draft == app.component.root.saved and app.component.root.applied == applied_before, "replacement shortcut ran retired Apply")
        print("PASS valid edit recovers; replacement retires captured and queued input; shortcut follows replacement")

        fixture(app, "initial")
        require(find(app, "primary") != apply_id and not deliver(app, apply), "reintroducing command revived stale input")
        require(deliver(app, revert), "unaffected command lost continuity")
        require(not shortcut(app, Event(KeyEvent(Shortcut.SAVE.key))), "unmodified key triggered command")
        require(not shortcut(app, Event(KeyEvent(Shortcut.SAVE.key, MOD_COMMAND | MOD_SHIFT))), "extra modifiers triggered command")
        print("PASS removal/remount does not resurrect an old lifetime; modifier matching is exact")
    finally:
        var support = Python.import_module("check_support")
        support.write_fixture(app.component.root.source_path, "initial")
