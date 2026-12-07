from keyed_scope import KeyedScope
from model import PrintSettings
from moxi.authoring import UI
from evaluation_check import binding_label


def settings_branch(mut ui: UI[PrintSettings], settings: PrintSettings) raises:
    with KeyedScope(ui, "options"):
        if not settings.duplex:
            return
        with KeyedScope(ui, "binding"):
            ui.label(binding_label(settings))


def failing_branch(mut ui: UI[PrintSettings]) raises:
    with KeyedScope(ui, "outer"):
        with KeyedScope(ui, "inner"):
            raise Error("failed inside inner")


def main() raises:
    var hidden = UI[PrintSettings]()
    settings_branch(hidden, PrintSettings(False, 1, False))
    if len(hidden.frames) != 1 or len(hidden.declarations) != 1:
        raise Error("hidden lookup ran or early return leaked the scope")
    var ui = UI[PrintSettings]()
    settings_branch(ui, PrintSettings(True, 1, False))
    if ui.declarations[len(ui.declarations) - 1].path != "/k7:options/k7:binding/p0":
        raise Error("early return or nested scope lost its parent")
    try:
        failing_branch(ui)
    except error:
        if String(error) != "failed inside inner":
            raise Error("wrong error from inner scope")
    else:
        raise Error("scope swallowed the inner error")
    ui.label("After")
    if len(ui.frames) != 1 or ui.declarations[len(ui.declarations) - 1].path != "/p0":
        raise Error("scope leaked into the next sibling")
    print("PASS keyed scopes nest, skip hidden lookups and unwind on return and error")
