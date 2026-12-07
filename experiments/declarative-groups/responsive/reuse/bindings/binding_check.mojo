from moxi import Rect
from moxi.authoring import QueuedEvent
from drawer_check import edit, require
from review import ReviewWorkspace, ACTIVE, REFERENCE, NEXT, PIN, UNPIN, DETAIL, CONTEXT
from review_check import QueueApp, editor, press, main as check_queue


def deliver(mut app: QueueApp, packet: QueuedEvent) -> Bool:
    # The responsive component embeds HandlerHost. Apply its session/target
    # gate before dispatch, as the direct HandlerHost App delivery path does.
    return app.component.host.accepts(packet) and app.update(packet.event)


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
    require(pin == held and deliver(app, packet), "surviving pin rejected input")
    require(app.component.host.root.beacon == "Confirm the figures.!" and app.component.host.root.atlas == "Add an example.", "pinned write reached the wrong document")

    # Pin Atlas, retire it, and pin Atlas again without changing documents.
    press(app, UNPIN)
    press(app, PIN)
    var first = editor(app, REFERENCE, CONTEXT)
    var retired = app.component.host.queue(edit(first, "stale"))
    press(app, UNPIN)
    press(app, PIN)
    var fresh = editor(app, REFERENCE, CONTEXT)
    require(fresh != first and not deliver(app, retired), "same-document repin revived old packet")
    require(app.component.host.root.atlas == "Add an example." and app.component.host.root.beacon == "Confirm the figures.!", "rejected packet changed a document")

    var replacement = app.component.host.queue(edit(fresh, "?"))
    press(app, NEXT)
    require(deliver(app, replacement), "current Atlas pin rejected queued input")
    var atlas = app.component.host.root.atlas
    var beacon = app.component.host.root.beacon
    require(atlas == "Add an example.?" and beacon == "Confirm the figures.!",
            "Atlas pin delivered: Atlas=[" + atlas + "] Beacon=[" + beacon + "]")
    check_queue()
    print("PASS both pin directions and stale input on same-document repin")
