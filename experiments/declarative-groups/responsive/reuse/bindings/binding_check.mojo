from moxi import Rect
from drawer_check import edit, require
from review import ReviewWorkspace, ACTIVE, REFERENCE, NEXT, PIN, UNPIN, DETAIL, CONTEXT
from review_check import QueueApp, editor, press, main as check_queue


def main() raises:
    # Reverse the original Atlas-pin/Beacon-active case. The two documents
    # start with distinct text so an incorrect read cannot pass through aliasing.
    var app = QueueApp(ReviewWorkspace(), Rect(0, 0, 1040, 610))
    press(app, NEXT)
    press(app, PIN)
    var held = editor(app, REFERENCE, CONTEXT)
    var packet = app.component.host.queue(edit(held, "!"))
    press(app, NEXT)
    var pin = editor(app, REFERENCE, CONTEXT)
    var active = editor(app, ACTIVE, DETAIL)
    var ui = app.component.host.ui
    require(ui.controls[ui.index(pin)].editor.text == "Confirm the figures." and ui.controls[ui.index(active)].editor.text == "Add an example.", "pinned display followed the active document")
    require(pin == held and app.component.host.accepts(packet) and app.update(packet.event), "surviving pin rejected input")
    require(app.component.host.root.beacon == "Confirm the figures.!" and app.component.host.root.atlas == "Add an example.", "pinned write reached the wrong document")

    # Pin Atlas, retire it, and pin Atlas again without changing documents.
    press(app, UNPIN)
    press(app, PIN)
    var first = editor(app, REFERENCE, CONTEXT)
    var retired = app.component.host.queue(edit(first, "stale"))
    press(app, UNPIN)
    press(app, PIN)
    require(editor(app, REFERENCE, CONTEXT) != first and not app.component.host.accepts(retired), "same-document repin revived old packet")
    require(app.component.host.root.atlas == "Add an example.", "rejected packet changed Atlas")
    check_queue()
    print("PASS both pin directions and stale input on same-document repin")
