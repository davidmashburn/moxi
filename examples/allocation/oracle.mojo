"""Check the facilitator's static alternatives against headless app output."""
from std.collections import List

from model import Workbench
from moxi import ACTION_PRESS, App, Event, Rect, SemanticActionEvent, TextInputEvent
from moxi.authoring import HandlerHost

comptime AllocationApp = App[HandlerHost[Workbench]]
comptime COLUMN_SEPARATOR = "    |    "
comptime ITEM_SEPARATOR = "   /   "


def read_table() raises -> List[String]:
    var table: String
    with open("examples/allocation/static-table.md", "r") as file:
        table = file.read()
    var rows = List[String]()
    var branches = List[String](["Orchard", "Glade", "Commons"])
    for line in table.split("\n"):
        if not line.startswith("|"):
            continue
        var cells = line.split("|")
        if len(cells) != 9:
            raise Error("Expected seven static-table columns: " + line)
        var branch = cells[1].strip()
        if branch == "Branch" or branch == "---":
            continue
        if branch != branches[len(rows) % len(branches)]:
            raise Error("Unexpected branch order in static table: " + line)
        var counts = (
            cells[2].strip() + " gardens" + ITEM_SEPARATOR
            + cells[3].strip() + " grove" + ITEM_SEPARATOR
            + cells[4].strip() + " play"
        )
        var outcomes = (
            "Fern " + cells[5].strip().lower() + ITEM_SEPARATOR
            + "Ash " + cells[6].strip().lower() + ITEM_SEPARATOR
            + "Pip " + cells[7].strip().lower()
        )
        rows.append(branch + COLUMN_SEPARATOR + counts + COLUMN_SEPARATOR + outcomes)
    if len(rows) != 6:
        raise Error("Expected three opening rows and three proposal rows")
    return rows^


def find(app: AllocationApp, label: String, enabled: Bool = True) -> Int:
    var snapshot = app.accessibility()
    for node in snapshot.nodes:
        if node.label == label and node.enabled == enabled:
            return node.id
    return -1


def expect(app: AllocationApp, label: String, enabled: Bool = True) raises -> Int:
    var id = find(app, label, enabled)
    if id < 0:
        raise Error("Missing label or unexpected enabled state: " + label)
    return id


def press(mut app: AllocationApp, label: String) raises:
    var id = expect(app, label)
    if not app.dispatch(Event(SemanticActionEvent(id, ACTION_PRESS))):
        raise Error("Action was not handled: " + label)


def main() raises:
    var rows = read_table()
    var app = App(HandlerHost(Workbench()), Rect(0, 0, 760, 690))
    for i in range(3):
        _ = expect(app, rows[i])
    _ = expect(app, "No allocation promoted.")

    press(app, "Fern: set garden minimum to 5")
    press(app, "All branches: set supply to 13")
    press(app, "Commons: move one play plot to grove")
    for i in range(3, 6):
        _ = expect(app, rows[i])

    press(app, "Review a proposal")
    press(app, "Review Glade next")
    press(app, "Review Commons next")
    _ = expect(app, "Promote Commons", False)
    var reason = String("Keep five garden and grove plots; revisit play space.")
    var edit = Event(TextInputEvent(reason))
    edit.target = expect(app, "Decision reason")
    if not app.dispatch(edit):
        raise Error("Decision reason edit was not handled")
    press(app, "Promote Commons")

    var commons = rows[5].split(COLUMN_SEPARATOR)
    var frozen_counts = commons[0] + COLUMN_SEPARATOR + commons[1]
    var frozen_outcomes = String(commons[2])
    _ = expect(app, frozen_counts)
    _ = expect(app, frozen_outcomes)
    _ = expect(app, reason)

    press(app, "Edit assumptions")
    press(app, "Fern: set garden minimum to 6")
    press(app, "Commons: restore the play plot")
    var revised = (
        "Commons" + COLUMN_SEPARATOR
        + "5 gardens   /   4 grove   /   4 play" + COLUMN_SEPARATOR
        + "Fern short 1   /   Ash short 1   /   Pip met"
    )
    _ = expect(app, revised)
    _ = expect(app, frozen_counts)
    _ = expect(app, frozen_outcomes)
    _ = expect(app, reason)

    press(app, "Review a proposal")
    press(app, "Undo promotion")
    _ = expect(app, revised)
    _ = expect(app, "No allocation promoted.")
    _ = expect(app, "Undo promotion", False)
    if (
        find(app, frozen_counts) >= 0
        or find(app, frozen_outcomes) >= 0
        or find(app, reason) >= 0
    ):
        raise Error("Undo left promoted contents visible")
    print("PASS allocation oracle: six static rows, 18 owner outcomes, promotion, edit, undo")
