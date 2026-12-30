"""Editable component catalog lesson for portable hosts (shared scene module)."""

from moxi import ColumnView, Rect, Scene
from moxi.event import Event
from moxi.hosted_component import HostedSceneState

from .editable_lesson import (
    EDITABLE_CANVAS_ID,
    EDITABLE_SCENE_BANNER,
    build_editable_column,
    editable_portable_body,
    editable_showcase_scene,
)


struct EditableHostedDemo(HostedSceneState):
    """Same layout and scene as ``examples/editable_showcase.mojo`` via ``editable_lesson``."""

    def __init__(out self) raises:
        pass

    def build(self, bounds: Rect) -> ColumnView:
        return build_editable_column(bounds, editable_portable_body())

    def scene(mut self, bounds: Rect, canvas_id: Int) -> Scene:
        if canvas_id != EDITABLE_CANVAS_ID:
            return Scene()
        return editable_showcase_scene(bounds, EDITABLE_SCENE_BANNER)

    def update(mut self, event: Event, view: ColumnView) -> Bool:
        _ = event
        _ = view
        return False