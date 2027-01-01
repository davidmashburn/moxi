// Drive the ordinary NSView input methods using synthetic AppKit events.
#import "macos_pointer_probe.m"

void duet_drag(float x, float y) {
    NSPoint point = [moxi_canvas convertPoint:NSMakePoint(x, y) toView:nil];
    NSEvent *event = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDragged
        location:point modifierFlags:0 timestamp:0 windowNumber:moxi_window.windowNumber
        context:nil eventNumber:0 clickCount:1 pressure:1];
    [moxi_canvas mouseDragged:event];
}

void duet_check_queue(void) {
    assert(moxi_event_dropped_count == 0);
    assert(moxi_command_overflow_count == 0);
}

// Keep the real element that worked on the first proposal. A client
// holding this reference must not be able to approve the next one.
static MoxiAccessibilityElement *heldAccept;
void duet_hold_accept(int identifier) {
    heldAccept = (MoxiAccessibilityElement *)moxi_accessibility_element_for_id(identifier);
    assert(heldAccept && heldAccept.accessibilityEnabled);
}

void duet_check_retired(int identifier) {
    NSAccessibilityElement *current = moxi_accessibility_element_for_id(identifier);
    assert(current && current.accessibilityEnabled);
    assert(heldAccept && ![heldAccept accessibilityPerformPress]);
    heldAccept = nil;
}
