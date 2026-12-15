"""Real AppKit events and actual-window captures against the interactive host."""
from std.ffi import external_call
from std.python import Python
from std.sys import argv
from moxi import App, Rect, WindowConfig
from moxi.authoring import HandlerHost, deliver
from moxi.event import MOD_COMMAND, POINTER_DOWN_KIND, POINTER_UP_KIND
from moxi.macos import MacOSRenderer, MacOSWindow
from toolbar import Toolbar, Shortcut, command_id
from driver import Driver

comptime Trial = App[HandlerHost[Toolbar]]


def require(condition: Bool, message: String) raises:
    if not condition:
        raise Error(message)


def find(app: Trial, key: String) raises -> Int:
    for command in app.component.root.commands:
        if command.key == key:
            return command_id(app, command)
    raise Error("Missing command")


def settle(mut driver: Driver, mut app: Trial, mut window: MacOSWindow, mut renderer: MacOSRenderer) raises:
    var clock = Python.import_module("time")
    for _ in range(24):
        driver.step(app, window, renderer)
        clock.sleep(0.016)


def key(shortcut: Shortcut) raises:
    external_call["moxi_replay_key", NoneType](Int32(shortcut.key), Int32(MOD_COMMAND))


def click(app: Trial, key: String) raises:
    var target = find(app, key)
    for i in range(app.view.child_count()):
        var item = app.view.child(i)
        if item.id == target:
            var x = item.bounds.x + item.bounds.width / 2
            var y = item.bounds.y + item.bounds.height / 2
            external_call["moxi_replay_pointer", NoneType](Int32(POINTER_DOWN_KIND), x, y, Int32(0), Int32(1))
            external_call["moxi_replay_pointer", NoneType](Int32(POINTER_UP_KIND), x, y, Int32(0), Int32(1))
            return
    raise Error("Native button has no bounds")


def capture(directory: String, name: String) raises:
    var path = directory + "/" + name + ".png"
    var c_path = path.as_c_string_span()
    require(external_call["moxi_replay_capture", Int32](c_path.ptr()) == 1, "actual-window capture failed")


def main() raises:
    var args = argv()
    var support = Python.import_module("check_support")
    support.write_fixture(args[1], "initial")
    var window = MacOSWindow()
    var renderer = MacOSRenderer()
    window.open(WindowConfig("Moxi · live call-data toolbar · native check", 760, 600))
    var app = Trial(HandlerHost(Toolbar(args[1])), Rect(0, 0, 760, 600))
    var driver = Driver(window.clock_nanoseconds())
    settle(driver, app, window, renderer)
    var initial_id = find(app, "primary")
    var captured = app.component.capture(initial_id)
    click(app, "increment")
    key(Shortcut.SAVE)
    key(Shortcut.INCREMENT)
    settle(driver, app, window, renderer)
    require(app.component.root.draft == 2 and app.component.root.saved == 1, "native click/shortcut path failed")
    capture(args[2], "01-initial")

    support.write_fixture(args[1], "rename-reorder")
    settle(driver, app, window, renderer)
    require(find(app, "primary") == initial_id and app.component.root.commands[0].key == "secondary", "live rename/reorder did not preserve identity")
    key(Shortcut.SAVE)
    settle(driver, app, window, renderer)
    require(app.component.root.saved == 2, "shortcut continuity failed after live rename")
    capture(args[2], "02-renamed-reordered")
    print("PASS native mouse click and Command keys; live rename/reorder and shortcut continuity")

    support.write_fixture(args[1], "shortcut-edit")
    settle(driver, app, window, renderer)
    require(find(app, "primary") == initial_id, "live shortcut edit remounted the command")
    key(Shortcut.INCREMENT)
    key(Shortcut.SAVE)
    settle(driver, app, window, renderer)
    require(app.component.root.draft == 2 and app.component.root.applied == 2, "changed native shortcut retained its old binding")
    key(Shortcut.INCREMENT)
    key(Shortcut.REVERT)
    settle(driver, app, window, renderer)
    require(app.component.root.saved == 3 and app.component.root.applied == 3, "reassigned native shortcut failed to Apply")
    capture(args[2], "02b-edited-shortcuts")
    support.write_fixture(args[1], "rename-reorder")
    settle(driver, app, window, renderer)
    print("PASS native shortcut reassignment from saved data without remounting commands")

    var revision = app.component.root.revision
    support.write_fixture(args[1], "invalid")
    settle(driver, app, window, renderer)
    require(app.component.root.error != "" and app.component.root.revision == revision and find(app, "primary") == initial_id, "invalid live edit displaced the usable toolbar")
    key(Shortcut.INCREMENT)
    key(Shortcut.SAVE)
    settle(driver, app, window, renderer)
    require(app.component.root.saved == 4, "last usable toolbar failed during syntax error")
    capture(args[2], "03-invalid-last-usable")
    print("PASS native invalid-edit diagnostic and continued operation of the last usable toolbar")

    support.write_fixture(args[1], "replacement")
    settle(driver, app, window, renderer)
    require(app.component.root.error == "" and app.component.root.revision == revision + 1 and find(app, "primary") != initial_id, "live valid edit failed to recover and replace action")
    require(not deliver(app, captured), "native host accepted retired captured action")
    key(Shortcut.INCREMENT)
    key(Shortcut.SAVE)
    settle(driver, app, window, renderer)
    require(app.component.root.draft == 4 and app.component.root.saved == 4 and app.component.root.applied == 4 and app.component.root.reverted == 2, "rebound native shortcut invoked the wrong action")
    capture(args[2], "04-recovered-replacement")
    print("PASS native live recovery and action replacement; stale capture rejected; shortcut invokes Revert")
    window.close()
