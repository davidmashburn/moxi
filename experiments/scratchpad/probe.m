// Test-only callbacks, linked in place of the ordinary AppKit window object.
#import "../../tests/native_lifecycle_probe.m"

static void send_key(int code, unsigned short hardware, BOOL repeat, NSEventModifierFlags flags) {
    NSString *characters = [NSString stringWithFormat:@"%C", (unichar)code];
    NSEvent *event = [NSEvent keyEventWithType:NSEventTypeKeyDown
        location:NSZeroPoint modifierFlags:flags timestamp:0
        windowNumber:moxi_window.windowNumber context:nil characters:characters
        charactersIgnoringModifiers:characters isARepeat:repeat keyCode:hardware];
    [moxi_canvas keyDown:event];
}

void scratchpad_key(int code) {
    unsigned short hardware = code == '\t' ? 48 : code == '\r' ? 36 : 7;
    send_key(code, hardware, NO, 0);
}

void scratchpad_reset_keys(void) {
    // The first R focuses Reset. Every subsequent key would activate it
    // again if the native bridge discarded repeat or modifier information.
    send_key('r', 15, NO, 0);
    send_key('r', 15, YES, 0);
    send_key('\r', 36, YES, 0);
    send_key(' ', 49, YES, 0);
    send_key('r', 15, NO, NSEventModifierFlagOption);
    send_key('r', 15, NO, NSEventModifierFlagControl);
    send_key('r', 15, NO, NSEventModifierFlagCommand);
}
