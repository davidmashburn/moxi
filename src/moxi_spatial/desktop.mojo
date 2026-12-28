"""Bind spatial content to desktop sessions without exposing native handles."""

from moxi.desktop import DesktopWindowInstance
from moxi import desktop_replay
from .spatial import SpatialViewport
from .panel import WorldPanel


def mount(view: SpatialViewport, owner: DesktopWindowInstance) -> Bool:
    return view.mount(owner.handle)


def render_panel(panel: WorldPanel, source: DesktopWindowInstance, slot: Int32) -> Bool:
    return panel.render(source.handle, slot)


def bind_text_geometry(panel: WorldPanel, source: DesktopWindowInstance, focused: Bool):
    panel.bind_text_geometry(source.handle, focused)


def check_projected_range(view: SpatialViewport, source: DesktopWindowInstance, visible: Bool):
    desktop_replay.editor_check_projected_range(view._handle, source.handle, Int32(visible))
