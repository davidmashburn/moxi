// Each trial process owns exactly one NSWindow. Keep the backend's
// vertical placement and arrange the two views on the current display.
#ifdef INK_REPLAY
#import "tests/macos_pointer_probe.m"
#else
#import "../../../native/macos_window.m"
#endif

void trial_place_artist(int member) {
    NSScreen *screen = moxi_window.screen;
    if (!screen) return;
    NSRect visible = screen.visibleFrame;
    NSRect frame = moxi_window.frame;
    CGFloat spare = NSWidth(visible) - NSWidth(frame);
    if (spare <= 0) return;
    CGFloat gap = 12;
    CGFloat offset = MIN(spare, NSWidth(frame) + gap) / 2;
    CGFloat center = NSMidX(visible) + (member == 1 ? -offset : offset);
    frame.origin.x = round(center - NSWidth(frame) / 2);
    [moxi_window setFrameOrigin:frame.origin];
#ifdef INK_REPLAY
    NSRect placed = moxi_window.frame;
    assert(fabs(NSMidX(placed) - center) <= 1);
    assert(NSMinX(placed) >= NSMinX(visible) - 1);
    assert(NSMaxX(placed) <= NSMaxX(visible) + 1);
#endif
}
