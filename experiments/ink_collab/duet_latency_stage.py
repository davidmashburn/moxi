"""Instrument a temporary 285208cc Duet export, never the current view."""

from pathlib import Path
import sys

dest = Path(sys.argv[1]).resolve()
if (dest / "duet_latency_stage.py").exists() or (dest / "../../.git").exists():
    raise SystemExit("Expected a disposable archive")


def replace_once(text, old, new):
    if text.count(old) != 1:
        raise ValueError(old)
    return text.replace(old, new)


path = dest / "marks.mojo"
marks = replace_once(path.read_text(), "    var _doc: Doc", "    var _doc: Doc\n    var revision: Int")
marks = replace_once(marks, "        self._doc = Doc(", "        self.revision = 0\n        self._doc = Doc(")
for mutator in ("self._doc.array_push(", "self._doc.apply_update(", "undo_local(self._doc)", "redo_local(self._doc)"):
    marks = replace_once(marks, "        " + mutator, "        self.revision += 1\n        " + mutator)
path.write_text(marks)

path = dest / "duet_view.mojo"
view = path.read_text()
cache = """comptime FRESH = 0
comptime GEOMETRY = 1
comptime REVISION = 2


@no_inline
def _same_picture(a: Studio, b: Studio) -> Bool:
    if len(a.marks) != len(b.marks):
        return False
    for i in range(len(a.marks)):
        ref left = a.marks[i]
        ref right = b.marks[i]
        if left.color != right.color or len(left.points) != len(right.points):
            return False
        for j in range(len(left.points)):
            var p = left.points[j]
            var q = right.points[j]
            if p.x != q.x or p.y != q.y or p.width != q.width:
                return False
    return True


struct _Page(Movable):
    var book: Studio
    var raster: RasterImage
    var revision: Int

    def __init__(out self):
        self.book = Studio()
        self.raster = RasterImage()
        self.revision = -1

    @no_inline
    def prepare(mut self, app: Duet, artist: Int, mode: Int) raises -> Bool:
        var revision = app._artists[artist].strokes.revision
        if mode == REVISION and self.revision == revision:
            return True
        var projected = app.picture(artist)
        if mode == GEOMETRY and not self.raster.is_empty() and _same_picture(projected, self.book):
            return True
        self.book = projected^
        self.raster = RasterImage()
        self.revision = -1
        return False


struct DuetView:
    var pages: List[_Page]
    var mode: Int
    var renders: Int"""
view = replace_once(view, "struct DuetView:", cache)
view = replace_once(view, "        self.input = Panel()", """        self.mode = FRESH
        self.renders = 0
        self.pages = [_Page(), _Page()]
        self.input = Panel()""")
view = replace_once(view, "        var book = app.picture(artist)", """        ref page = self.pages[artist]
        var reuse = page.prepare(app, artist, self.mode)
        ref book = page.book""")
view = replace_once(view, "            packet.scene.append_bitmap(id, paper, _bitmap(book))", """            if self.mode == FRESH:
                packet.scene.append_bitmap(id, paper, _bitmap(book))
                self.renders += 1
            else:
                if not reuse:
                    page.raster = _bitmap(book)
                    page.revision = app._artists[artist].strokes.revision
                    self.renders += 1
                packet.scene.append_bitmap(id, paper, page.raster)""")
view = replace_once(view, "    def _pane(self,", "    def _pane(mut self,")
path.write_text(view)
