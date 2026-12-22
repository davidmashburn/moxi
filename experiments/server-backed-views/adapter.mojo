"""Density adapter for the shared browser lifecycle."""
from moxi import App, Event, Rect, Scene
from moxi.event import (
    POINTER_DOWN_KIND, POINTER_MOVE_KIND, POINTER_UP_KIND, POINTER_CANCEL_KIND,
    SCROLL_KIND,
)
from moxi.paint import scene_from_paint
from support import BrowserState, OK, INVALID_INPUT, CAP_WHEEL
from app import Density, CANVAS

comptime Model = Density
comptime CAPABILITIES = CAP_WHEEL

def accepts_input(sample: Int32) -> Bool:
    return sample == 1

def create_app(bounds: Rect, sample: Int32) raises -> App[Model]:
    return App(Density(), bounds)

def wants_animation(app: App[Model]) -> Bool:
    return False

def dispatch(mut state: BrowserState[Model], event: Event) -> Int32:
    if (
        event.kind != POINTER_DOWN_KIND
        and event.kind != POINTER_MOVE_KIND
        and event.kind != POINTER_UP_KIND
        and event.kind != POINTER_CANCEL_KIND
        and event.kind != SCROLL_KIND
    ):
        return INVALID_INPUT
    if abs(event.position.x) > 100000 or abs(event.position.y) > 100000:
        return INVALID_INPUT
    state.handled = state.app.dispatch(event)
    return OK

def project(mut app: App[Model]) -> Scene:
    var scene = scene_from_paint(app.paint())
    var data = app.component.scene(app.view.bounds_for(CANVAS))
    for command in data.commands:
        scene.append(command)
    return scene^
