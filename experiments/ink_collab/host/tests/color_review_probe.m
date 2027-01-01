// Both color replays use the real AppKit elements published by the host.
#import "macos_pointer_probe.m"

void color_review_probe(int check) {
    static MoxiAccessibilityElement *held;
    MoxiAccessibilityElement *current = nil;
    for (int i = 0; i < moxi_accessibility_count; ++i) {
        MoxiAccessibilityElement *element = (MoxiAccessibilityElement *)moxi_accessibility_elements[i];
        if (![element.accessibilityLabel isEqualToString:@"Accept"]) continue;
        assert(!current && element.accessibilityEnabled);
        assert(moxi_accessibility_actions[i] & MOXI_ACTION_PRESS);
        current = element;
    }
    assert(current);
    if (!check) {
        assert(!held);
        held = current;
        return;
    }
    assert(held);
    int queued = moxi_event_queue_count;
    BOOL accepted = [held accessibilityPerformPress];
    assert(!accepted);
    assert(moxi_event_queue_count == queued);
    assert(held != current);
    held = nil;
}
