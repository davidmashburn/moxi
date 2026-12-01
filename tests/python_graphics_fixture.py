from moxi import PlotSpec
from moxi.component import ColumnView, Component, Node, NodeKind, PlotSnapshot, Point, Rect
from moxi.drawing import Color, Scene


class GraphicsFixture(Component):
    def __init__(self):
        self.spec = PlotSpec("Native samples")
        self.spec.add_scatter("samples", "time", "reading")
        self.spec.add_hover()
        self.spec.add_pan_zoom()
        self.spec.add_click_select()
        self.spec.add_keyboard()
        self.data = {"time": [0.0, 1.0, 2.0], "reading": [1.0, 3.0, 2.0],
                     "group": ["a", "b", "a"], "enabled": [True, False, True]}
        self.view = None
        self.removed = False

    def build(self, bounds):
        if self.view is None:
            view = ColumnView(bounds)
            scene = Scene().rect(Rect(4, 6, 30, 20), Color(1, 0, 0))
            scene.text("Drawing", Rect(40, 5, 100, 24), font_size=18)
            view.add_canvas(11, scene, height=100)
            view.add_plot(12, self.spec, self.data, height=260)
            self.view = view
        return self.view

    def mutate_same_view(self):
        self.view._nodes[0] = Node(11, NodeKind.CANVAS, height=100,
                                  scene=Scene().rect(Rect(14, 16, 30, 20), Color(0, 1, 0)))
        self.data["reading"][0] = 8.0

    def remove_plot(self):
        self.view._nodes = self.view._nodes[:1]

    def invalidate_plot(self):
        self.saved_reading = self.data.pop("reading")

    def recover_plot(self):
        self.data["reading"] = self.saved_reading
        self.data["reading"][0] = 9.0


class ScrollableGraphicsFixture(GraphicsFixture):
    def build(self, bounds):
        view = ColumnView(bounds)
        view.add_plot(12, self.spec, self.data, height=220)
        view.add_canvas(11, Scene().rect(Rect(4, 6, 30, 20), Color(1, 0, 0)), height=500)
        return view


class SnapshotGraphicsFixture(GraphicsFixture):
    def __init__(self):
        super().__init__()
        self.snapshot = PlotSnapshot(self.spec, self.data)

    def build(self, bounds):
        view = ColumnView(bounds)
        view.add_plot(12, self.snapshot, height=260)
        return view

    def poison_original_inputs(self):
        self.spec.title = "changed after preparation"
        self.data["reading"] = [object()]
