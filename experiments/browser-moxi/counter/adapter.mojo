"""A normal authoring Screen, without graph imports or custom input."""
from moxi import App, Event, Rect, Scene
from moxi.authoring import HandlerHost
from moxi.paint import scene_from_paint
from moxi_demo.authoring_examples.counter import Counter
from support import BrowserState, OK

comptime Model = HandlerHost[Counter]
comptime CAPABILITIES = 0

def accepts_input(sample: Int32) -> Bool:
    return sample == 1

def create_app(bounds: Rect, sample: Int32) raises -> App[Model]:
    return App(Model(Counter()), bounds)

def wants_animation(app: App[Model]) -> Bool:
    return False

def dispatch(mut state: BrowserState[Model], event: Event) -> Int32:
    state.handled = state.app.dispatch(event)
    return OK

def project(mut app: App[Model]) -> Scene:
    return scene_from_paint(app.paint())
