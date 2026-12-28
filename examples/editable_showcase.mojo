"""Editable scene used by the Moxi Playground Run lesson.

Edit the full source draft in the Playground and click Run to rebuild the
``scene`` without replacing the window. The original file stays unchanged.
The host supplies the live entry point. Applications compose ``EditableShowcase`` directly as a Component.
"""

from moxi import Rect, Scene
from moxi import Component, ColumnView

from moxi_demo.editable_lesson import (
    EDITABLE_CANVAS_ID,
    EDITABLE_SCENE_BANNER,
    build_editable_column,
    editable_desktop_body,
    editable_showcase_scene,
)


struct EditableShowcase(Component):
    """A normal Moxi component with an embeddable scene."""

    def __init__(out self):
        pass

    def build(self, bounds: Rect) -> ColumnView:
        return build_editable_column(bounds, editable_desktop_body())

    def scene(self, bounds: Rect) -> Scene:
        _ = EDITABLE_CANVAS_ID
        return editable_showcase_scene(bounds, EDITABLE_SCENE_BANNER, 22)


def live_scene(bounds: Rect) -> Scene:
    return EditableShowcase().scene(bounds)
