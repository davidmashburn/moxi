// Replay pointer input through the NSView that backs the instrumented window.
#import "../../../../native/tests/macos_scratchpad_probe.m"

void trial_pointer(float x, float y, int down) {
    NSPoint point = [moxi_canvas convertPoint:NSMakePoint(x, y) toView:nil];
    NSEvent *event = [NSEvent mouseEventWithType:down ? NSEventTypeLeftMouseDown : NSEventTypeLeftMouseUp
        location:point modifierFlags:0 timestamp:0 windowNumber:moxi_window.windowNumber
        context:nil eventNumber:0 clickCount:1 pressure:1];
    if (down) [moxi_canvas mouseDown:event];
    else [moxi_canvas mouseUp:event];
}
