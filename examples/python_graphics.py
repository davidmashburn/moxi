"""A Python-owned native canvas and interactive plot. Run with python."""

import moxi
from moxi.component import ColumnView, Component, Node, NodeKind, PlotSnapshot, Rect
from moxi.drawing import Color, Scene


class LatencyMonitor(Component):
    def __init__(self):
        self.samples = (12, 14, 13, 19, 26, 21, 15, 12, 16, 14, 10, 11)
        spec = moxi.PlotSpec("Request latency")
        spec.add_line("Latency", "sample", "ms")
        spec.add_hover()
        spec.add_pan_zoom()
        self.chart = PlotSnapshot(spec, {"sample": range(len(self.samples)), "ms": self.samples})

    def build(self, bounds):
        view = ColumnView(bounds, padding=20, spacing=10)
        view.add(Node(1, NodeKind.LABEL, "Last 12 requests"))
        scene = Scene()
        scene.rounded_rect(Rect(0, 0, max(0, bounds.width - 40), 50), Color(0.10, 0.16, 0.22), 6)
        for index, value in enumerate(self.samples):
            color = Color(1.0, 0.62, 0.30) if value > 20 else Color(0.24, 0.79, 0.73)
            scene.rect(Rect(12 + index * 14, 38 - value, 10, value), color)
        scene.text(f"Latest   {self.samples[-1]} ms", Rect(190, 10, 150, 28), Color(0.94, 0.96, 0.98))
        view.add_canvas(2, scene, height=50, label="Recent latency samples")
        view.add_plot(3, self.chart, height=max(160, bounds.height - 150))
        return view


def create_component():
    return LatencyMonitor()


if __name__ == "__main__":
    moxi.run(create_component(), title="Request latency", width=680, height=440)
