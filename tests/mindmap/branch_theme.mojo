from std.collections import List
from moxi_mindmap.branch_theme import BranchTheme
from moxi_mindmap.application import MindMapApp
from moxi_canvas import ObjectKind
from moxi_mindmap.codec import decode
from moxi_mindmap.layout import MapLayout

def main() raises:
    var layout = MapLayout()
    layout.theme = BranchTheme.load("examples/19-days/19-days.theme")
    with open("examples/19-days/19-days.moxi", "r") as source:
        var doc = decode(source.read())
        var app = MindMapApp(doc)
        app.layout.theme = layout.theme
        app.sync()
        if app.app.component.document.objects[1].kind != ObjectKind.LABEL:
            raise Error("Compact label was projected as a full-size card")
        layout.compute(doc)
        if not layout.theme.matches_structure(doc) or layout.visible != 44:
            raise Error("Source fixture and native theme disagree")
        for topic in doc.topics:
            var rendered = layout.boxes[topic.id]
            var authored = layout.theme.placements[topic.id].bounds
            if rendered.x != authored.x or rendered.y != authored.y or rendered.width != authored.width or rendered.height != authored.height:
                raise Error("Lost authored geometry")
        var root = layout.boxes[doc.root]
        var branch = doc.topics[doc.at(doc.root)].children[0]
        var child = doc.topics[doc.at(branch)].children[0]
        var original_label = doc.topics[doc.at(branch)].text
        doc.topics[doc.at(branch)].text = original_label + " extended"
        layout.compute(doc)
        var original_branch = layout.theme.placements[branch].bounds
        var growth = layout.boxes[branch].width - original_branch.width
        var unrelated = doc.children(doc.root)[1]
        if growth <= 0 or abs(layout.boxes[child].x - layout.theme.placements[child].bounds.x + growth) > 0.01:
            raise Error("Widening a left label should shift its descendants outward")
        if layout.boxes[unrelated].x != layout.theme.placements[unrelated].bounds.x or layout.boxes[unrelated].y != layout.theme.placements[unrelated].bounds.y:
            raise Error("Renaming a label disrupted an unrelated branch")
        doc.topics[doc.at(branch)].text = original_label
        doc.topics[doc.at(branch)].folded = True
        layout.compute(doc)
        if child in layout.boxes or layout.boxes[branch].y != layout.theme.placements[branch].bounds.y:
            raise Error("Folding moved anchored labels or retained hidden branches")
        doc.topics[doc.at(branch)].folded = False
        var destination = doc.topics[doc.at(doc.root)].children[4]
        doc.move(List[Int]([child]), destination, 0)
        layout.compute(doc)
        if layout.boxes[child].x <= layout.boxes[destination].x or layout.boxes[doc.root].x != root.x:
            raise Error("Moved descendant stayed at authored position or map origin jumped")
        var new = doc.create(child, 0, "New editable topic")
        layout.compute(doc)
        if not layout.boxes[new].width > 0 or layout.boxes[new].x < layout.boxes[child].x:
            raise Error("New topic did not inherit the branch layout")
    print("44 reference bounds, stable fold, opposite-side move, fixed root, and new topic passed")
