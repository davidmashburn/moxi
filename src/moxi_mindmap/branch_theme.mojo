"""Optional branch-and-underline presentation. Units in the file are millipoints."""
from std.collections import Dict, List
from moxi import Rect, Point
from moxi.style import Color, default_panel_style
from moxi.measure import measure_text_wrapped, TextMeasurement
from .codec import unescape
from .model import Arrangement, Side, MindMapDocument, MAX_BYTES, MAX_TOPICS

comptime THEME_FORMAT = "MOXI-BRANCH-THEME"
comptime THEME_VERSION = "1"

@fieldwise_init
struct BranchPlacement(ImplicitlyCopyable):
    var parent: Int
    var slot: Int
    var side: Side
    var ink: Color
    var bounds: Rect
    var inset_x: Float32
    var baseline: Float32
    var label: String

def ink(rgb: Int) raises -> Color:
    if rgb < 0 or rgb > 0xffffff:
        raise Error("Invalid branch theme RGB")
    return Color(Float32(rgb >> 16) / 255, Float32((rgb >> 8) & 255) / 255, Float32(rgb & 255) / 255, 1)

def unit(field: String) raises -> Float32:
    return Float32(Int(field)) / 1000

def estimate_label(text: String, family: String, size: Float32, width: Float32) -> TextMeasurement:
    var font = default_panel_style()
    font.font_size = size
    return measure_text_wrapped(text, font, width)

struct BranchTheme(ImplicitlyCopyable):
    var measure_label: def(String, String, Float32, Float32) thin -> TextMeasurement
    var enabled: Bool
    var placements: Dict[Int, BranchPlacement]
    var branch_colors: List[Color]
    var family: String
    var topic_size: Float32
    var root_size: Float32
    var stroke: Float32
    var root_fill: Color
    var root_stroke: Color
    var text: Color

    def __init__(out self):
        self.measure_label = estimate_label
        self.enabled = False
        self.placements = Dict[Int, BranchPlacement]()
        self.branch_colors = [Color(0, 0, 1, 1), Color(0, 0.55, 0.55, 1), Color(0.65, 0, 0.5, 1)]
        self.family = "system-ui"
        self.topic_size = 9
        self.root_size = 15
        self.stroke = 0.65
        self.root_fill = Color(0.8, 1, 1, 1)
        self.root_stroke = Color(0.5, 0.5, 0.5, 1)
        self.text = Color(0, 0, 0, 1)

    def __init__(out self, *, copy: Self):
        self.measure_label = copy.measure_label
        self.enabled = copy.enabled
        self.placements = copy.placements.copy()
        self.branch_colors = copy.branch_colors.copy()
        self.family = copy.family
        self.topic_size = copy.topic_size
        self.root_size = copy.root_size
        self.stroke = copy.stroke
        self.root_fill = copy.root_fill
        self.root_stroke = copy.root_stroke
        self.text = copy.text

    @staticmethod
    def load(path: String) raises -> Self:
        var result = Self()
        with open(path, "r") as source:
            var data = source.read(MAX_BYTES + 1)
            if data.byte_length() > MAX_BYTES:
                raise Error("Branch theme exceeds size limit")
            var lines = data.split("\n")
            if len(lines) > MAX_TOPICS + 2:
                raise Error("Too many branch placements")
            var head = lines[0].split("\t")
            if len(head) != 9 or String(head[0]) != THEME_FORMAT or String(head[1]) != THEME_VERSION:
                raise Error("Invalid branch theme header")
            result.family = String(head[2])
            result.topic_size = unit(String(head[3]))
            result.root_size = unit(String(head[4]))
            result.stroke = unit(String(head[5]))
            result.root_fill = ink(Int(head[6]))
            result.root_stroke = ink(Int(head[7]))
            result.text = ink(Int(head[8]))
            if min(result.topic_size, min(result.root_size, result.stroke)) <= 0:
                raise Error("Invalid theme font or stroke size")
            for i in range(1, len(lines)):
                if String(lines[i]) == "" and i == len(lines) - 1:
                    continue
                var fields = lines[i].split("\t")
                if len(fields) != 12:
                    raise Error("Invalid branch placement")
                var id = Int(fields[0])
                var bounds = Rect(unit(String(fields[5])), unit(String(fields[6])), unit(String(fields[7])), unit(String(fields[8])))
                if id in result.placements or min(bounds.width, bounds.height) <= 0:
                    raise Error("Invalid bounds or repeated branch ID")
                var side = Side(Int(fields[3]))
                if side != Side.LEFT and side != Side.RIGHT:
                    raise Error("Invalid placement side")
                result.placements[id] = BranchPlacement(Int(fields[1]), Int(fields[2]), side, ink(Int(fields[4])), bounds, unit(String(fields[9])), unit(String(fields[10])), unescape(String(fields[11])))
        for id in result.placements:
            var p = result.placements[id]
            if p.parent in result.placements and result.placements[p.parent].parent < 0 and 0 <= p.slot < len(result.placements):
                while len(result.branch_colors) <= p.slot:
                    result.branch_colors.append(result.root_stroke)
                result.branch_colors[p.slot] = p.ink
        result.enabled = True
        return result^

    @no_inline
    def editor_offset(self, id: Int, root: Int, text: String) raises -> Point:
        if id in self.placements:
            var spec = self.placements[id]
            if spec.label == text or id == root:
                var size = self.root_size if id == root else self.topic_size
                return Point(spec.inset_x, spec.baseline - size)
        return Point(self.root_size, 2) if id == root else Point(1, 0.5)

    def matches_structure(self, doc: MindMapDocument) raises -> Bool:
        if len(self.placements) != len(doc.topics) or doc.arrangement != Arrangement.TWO_SIDED:
            return False
        for topic in doc.topics:
            if topic.id not in self.placements:
                return False
            ref p = self.placements[topic.id]
            if topic.parent != p.parent or topic.spacing or (topic.parent == doc.root and topic.side != p.side):
                return False
            for slot in range(len(topic.children)):
                var id = topic.children[slot]
                if id not in self.placements or self.placements[id].slot != slot:
                    return False
        return True
