"""Single-line metrics in points, with ink measured from the alphabetic baseline."""
from moxi.scene_text import SceneTextStyle
from moxi.line_metrics import LineMetrics, measure_scene_line

comptime AxisLine = LineMetrics


def measure_axis_line(text: String, style: SceneTextStyle) -> AxisLine:
    return measure_scene_line(text, style)


struct AxisMeasurements:
    """Share resolved lines from the provisional fit pass with final placement."""
    var style: SceneTextStyle
    var lines: Dict[String, AxisLine]

    def __init__(out self, style: SceneTextStyle):
        self.style = style
        self.lines = Dict[String, AxisLine]()

    def remember(mut self, text: String):
        if text not in self.lines:
            self.lines[text] = measure_axis_line(text, self.style)

    def remember_all(mut self, labels: List[String]):
        for label in labels:
            self.remember(label)

    def line(self, text: String, style: SceneTextStyle) -> AxisLine:
        # Public scales and styles can change between fit and scene emission.
        if (style.family == self.style.family and style.fallback == self.style.fallback
            and style.size == self.style.size and style.weight == self.style.weight
            and style.italic == self.style.italic):
            var existing = self.lines.get(text)
            if existing:
                return existing.value()
        return measure_axis_line(text, style)
