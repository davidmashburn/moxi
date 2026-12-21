"""Shared animation & invalidation lesson for desktop and portable hosts."""

from moxi.animation import Animation, EASE_IN_OUT
from moxi.component import Component
from moxi.controls_basic import ButtonControl
from moxi.event import CLICK_KIND, Event, FRAME_TICK_KIND, KEY_DOWN_KIND, KEY_ENTER, KEY_SPACE
from moxi.geometry import Rect
from moxi.hosted_component import FrameAnimatable, HostedComponentState
from moxi.style import default_panel_style, default_surface_style
from moxi.column_view import ColumnView


comptime ANIMATION_PROGRESS_ID = 1
comptime ANIMATION_RESET_ID = 2
comptime ANIMATION_STATUS_ID = 3


struct AnimationDemo(HostedComponentState, FrameAnimatable):
    """A component rebuilt whenever its frame clock advances."""

    var animation: Animation
    var frame_count: Int

    def __init__(out self) raises:
        self.animation = Animation(0.0, 1.0, 1.0, EASE_IN_OUT)
        self.frame_count = 0

    def build(self, bounds: Rect) -> ColumnView:
        var root = ColumnView(bounds, 24.0, 12.0)
        root.set_surface_style(default_surface_style())
        root.set_panel(
            0,
            Rect(
                bounds.x + 16.0,
                bounds.y + 16.0,
                bounds.width - 32.0,
                bounds.height - 32.0,
            ),
            default_panel_style(),
        )
        root.add_label(10, "Animation & invalidation", 34.0)
        root.add_progress(
            ANIMATION_PROGRESS_ID,
            String("Frame ", self.frame_count),
            self.animation.progress(),
            36.0,
        )
        root.add(ButtonControl(ANIMATION_RESET_ID, "Restart animation", 36.0).node())
        root.set_intrinsic_width(ANIMATION_RESET_ID)
        root.add_label(
            ANIMATION_STATUS_ID,
            String(
                "Animation value: ",
                self.animation.value(),
                " · rebuilt frames: ",
                self.frame_count,
            ),
            28.0,
        )
        root.layout()
        return root^

    def _apply_frame_tick(mut self, dt: Float32) -> Bool:
        if self.animation.finished():
            self.animation.restart()
        _ = self.animation.advance(dt)
        self.frame_count += 1
        return True

    def update(mut self, event: Event, view: ColumnView) -> Bool:
        if event.kind == FRAME_TICK_KIND:
            if event.delta_seconds <= 0.0:
                return True
            return self._apply_frame_tick(event.delta_seconds)
        if event.target == ANIMATION_RESET_ID and (
            event.kind == CLICK_KIND
            or (
                event.kind == KEY_DOWN_KIND
                and (event.key == KEY_ENTER or event.key == KEY_SPACE)
            )
        ):
            self.animation.restart()
            self.frame_count = 0
            return True
        return False

    def advance_frame(mut self, dt: Float32) -> Bool:
        if dt <= 0.0:
            return True
        return self._apply_frame_tick(dt)