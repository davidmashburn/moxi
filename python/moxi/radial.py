"""Pointer interaction for a circular control drawn in a Moxi canvas."""

from math import atan2, hypot, remainder, tau

from .component import EventKind


class ClickableRadialControl:
    """Drag to turn by signed radians. An optional click callback activates the dial.

    Pass positions and centers in the same coordinate system. The owner routes a
    press to one dial and keeps routing to it until release or cancellation.
    Callbacks return whether the owning component needs to rebuild.
    """

    def __init__(self, on_turn, on_click=None):
        self.on_turn = on_turn
        self.on_click = on_click
        self.cancel()

    def cancel(self):
        self.origin = None
        self.last_angle = None
        self.dragging = False

    def handle(self, kind, point, center, radius):
        dx, dy = point.x - center.x, point.y - center.y
        distance = hypot(dx, dy)
        angle = atan2(dy, dx) if distance > radius * 0.12 else None
        if kind is EventKind.POINTER_DOWN:
            self.cancel()
            if radius > 0 and distance <= radius:
                self.origin = point
                self.last_angle = angle
            return False
        if kind in (EventKind.WINDOW_RESIZED, EventKind.POINTER_CANCEL):
            self.cancel()
            return False
        if self.origin is None:
            return False
        finish = kind in (EventKind.DROP, EventKind.POINTER_UP, EventKind.CLICK)
        if not finish and kind not in (EventKind.DRAG_BEGIN, EventKind.DRAG_UPDATE,
                                       EventKind.POINTER_MOVE):
            return False
        if kind in (EventKind.DRAG_BEGIN, EventKind.DRAG_UPDATE, EventKind.DROP) or (
                hypot(point.x - self.origin.x, point.y - self.origin.y) >= 4):
            self.dragging = True
        if self.dragging:
            delta = (remainder(angle - self.last_angle, tau)
                     if angle is not None and self.last_angle is not None else 0)
            self.last_angle = angle
            changed = bool(delta and self.on_turn(delta))
        else:
            changed = bool(finish and distance <= radius and self.on_click and self.on_click())
        if finish:
            self.cancel()
        return changed
