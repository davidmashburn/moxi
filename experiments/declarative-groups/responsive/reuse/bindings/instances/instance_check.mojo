from std.sys import argv
from moxi import Event, Rect, TextInputEvent
from moxi.authoring import deliver
from fixture import ShelfApp, app_at, editor, press, require
from shelf import SWITCH, CLOSE, OPEN, REPLACE, REMEMBER, MARK


def insertion(target: Int) -> Event:
    var event = Event(TextInputEvent("!"))
    event.set_target(target)
    return event


def pages(app: ShelfApp, atlas: String, beacon: String) raises:
    var root = app.component.root
    require(root.west.atlas == atlas and root.west.beacon == beacon,
            "West contains [" + root.west.atlas + "] [" + root.west.beacon + "]")
    require(root.east.atlas == "East Atlas." and root.east.beacon == "East Beacon.", "East was modified")


def check_switch() raises:
    var app = app_at(Rect(0, 0, 600, 780))
    var target = editor(app, "West Atlas")
    var packet = app.component.queue(insertion(target))
    press(app, REMEMBER)
    var old_y = app.view.bounds_for(target).y
    press(app, SWITCH)
    require(app.view.bounds_for(target).y > old_y and editor(app, "West Atlas") == target, "switch did not move the same editor")
    require(deliver(app, packet), "live packet rejected")
    press(app, MARK)
    require(app.component.root.mark_applied, "live page reference rejected")
    pages(app, "West Atlas.!", "Marked.")
    print("switch: packet and saved reference edited West after reorder")


def check_replacement(separate_frames: Bool, slot_reused: Bool) raises:
    var app = app_at(Rect(0, 0, 600, 780))
    var saved_id = editor(app, "West Atlas")
    var packet = app.component.queue(insertion(saved_id))
    press(app, REMEMBER)
    if separate_frames:
        press(app, CLOSE)
        require(not deliver(app, packet), "packet accepted while closed")
        press(app, MARK)
        require(not app.component.root.mark_applied, "remembered page accepted while closed")
        pages(app, "West Atlas.", "West Beacon.")
        press(app, OPEN)
    else:
        press(app, REPLACE)
    var new_id = editor(app, "New West Atlas")
    var accepted = deliver(app, packet)
    var aliases = slot_reused and not separate_frames
    require((new_id == saved_id) == aliases and accepted == aliases, "unexpected packet lifetime")
    press(app, MARK)
    require(app.component.root.mark_applied == slot_reused, "unexpected page reference lifetime")
    # A reused control also retains the caret from the shorter "West Atlas.".
    pages(app, "New West At!las." if aliases else "New West Atlas.",
          "Marked." if slot_reused else "New West Beacon.")
    print("close/reopen" if separate_frames else "atomic replacement",
          "old packet accepted:", accepted, "saved reference applied:", app.component.root.mark_applied)
    # Fresh input and a newly captured reference must work on the replacement.
    require(deliver(app, app.component.queue(insertion(new_id))), "fresh packet rejected")
    press(app, REMEMBER)
    press(app, MARK)
    pages(app, "New West At!!las." if aliases else "New West Atlas.!", "Marked.")


def main() raises:
    var args = argv()
    require(len(args) == 2 and (args[1] == "reuse" or args[1] == "retire"), "expected lifetime expectation")
    check_switch()
    check_replacement(True, args[1] == "reuse")
    check_replacement(False, args[1] == "reuse")
