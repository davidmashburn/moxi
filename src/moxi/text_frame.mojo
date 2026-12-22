"""Optional, immutable scene snapshot for a laid-out text input.

Keep shaping dependencies out of ordinary widgets and renderers. The primary
native text contract stays on the command. All geometry here is widget-local.
"""
from std.collections import Optional
from std.memory import ArcPointer, Pointer
from .geometry import Rect
from .scene import Scene


struct _TextLayers:
    var content: Scene
    var focused: Scene

    def __init__(out self):
        self.content = Scene()
        self.focused = Scene()


struct _TextFrame(ImplicitlyCopyable):
    var _layers: Optional[ArcPointer[_TextLayers]]

    def __init__(out self):
        self._layers = None

    def __init__(out self, var layers: _TextLayers):
        self._layers = Optional(ArcPointer(layers^))

    def active(self) -> Bool:
        return Bool(self._layers)

    def matches(self, other: Self) -> Bool:
        if not self._layers or not other._layers:
            return self.active() == other.active()
        return Pointer(to=self._layers.value()[]) == Pointer(to=other._layers.value()[])

    @staticmethod
    def _append_layer(mut scene: Scene, layer: Scene, id: Int, bounds: Rect):
        for item in layer.commands:
            var command = item
            command.id = id
            command.bounds.x += bounds.x
            command.bounds.y += bounds.y
            scene.append(command)

    def append_to(self, mut scene: Scene, id: Int, bounds: Rect, clip: Rect, focused: Bool):
        scene.push_clip(id, clip)
        Self._append_layer(scene, self._layers.value()[].content, id, bounds)
        if focused:
            Self._append_layer(scene, self._layers.value()[].focused, id, bounds)
        scene.pop_clip(id)
