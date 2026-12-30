"""A captured knob survives a collapsed viewport without editing the wave."""
from moxi import Point, Rect, test_check
from signal_playground_model import SignalPlayground


def main() raises:
    var model = SignalPlayground()
    var large = Rect(0, 0, 1080, 760)
    var small = Rect(0, 0, 1080, 370)
    _ = model.pointer(large, Point(260, 280), True)
    test_check(model.selected >= 0)
    var before = model.revision
    test_check(not model.pointer(small, Point(260, 215), True))
    test_check(model.revision == before)
    test_check(model.pointer(small, Point(260, 215), False))
    test_check(model.selected == -1)
