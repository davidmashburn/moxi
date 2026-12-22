"""Opt-in, single-writer text component for the scene renderer.

Link the existing HarfBuzz collection bridge and supply its fonts. Option-click
toggles a range, Shift-click extends the primary, Command/Control-D selects the
next occurrence, Option-Up/Down adds a caret, Escape keeps the primary. The
editor owns history. Do not also record its state in an enclosing App history.

The normal text command still describes only the primary to native services.
Pass the matching scene font family for the supplied collection. Retain
editor.capture() at the source for delayed input and use dispatch_captured().
For embedded fields, gate App.dispatch with field.accepts_captured(). The
standard wrapped AppKit editor sends explicit whole-value replacements. Use
the scene renderer and canvas input client for mirrored typing and carets.
An untagged TextInputEvent after a composition end is ordinary fresh typing.
"""
from std.collections import List, Optional
from .app_runtime import App
from .auto_history import history_command
from .column_view import ColumnView
from .component import Component
from .controls_text import TextInputControl, TextInputState
from .event import (
    CLICK_KIND, COMPOSITION_END_KIND, COMPOSITION_UPDATE_KIND, Event,
    KEY_A, KEY_BACKSPACE, KEY_DELETE, KEY_DOWN, KEY_END, KEY_ENTER, KEY_ESCAPE,
    KEY_HOME, KEY_LEFT, KEY_RIGHT, KEY_SPACE, KEY_UP, KEY_DOWN_KIND, MOD_COMMAND,
    MOD_CONTROL, MOD_OPTION, MOD_SHIFT, TEXT_INPUT_KIND,
)
from .font_collection import FontCollection, HarfBuzzParagraph
from .geometry import Point, Rect
from .history import HISTORY_REDO_ACTION, HISTORY_UNDO_ACTION
from .multi_caret import MultiCaretEditor, TextAffinity, TextEditCapture, TextEditTarget, TextSelection
from .scene_text import SceneTextStyle, SCENE_TEXT_DIRECTION_RTL, TEXT_ALIGN_END
from .text_shaping import TEXT_DIRECTION_RTL
from .style import Color, Style, default_multiline_style
from .text_boundary import previous_text_boundary
from .text_frame import _TextFrame, _TextLayers
from .view_node import ViewNode


comptime KEY_D = 100
comptime _INSET: Float32 = 4
comptime _PRIMARY_WIDTH: Float32 = 2
comptime _SECONDARY_WIDTH: Float32 = 1


def _caret(layout: HarfBuzzParagraph, text: String, span: TextSelection) -> Point:
    """The paragraph defaults to downstream. Recover the previous line edge."""
    var point = layout.caret(span.cursor)
    if span.affinity == TextAffinity.UPSTREAM and span.cursor > 0:
        var previous = previous_text_boundary(text, span.cursor)
        var rects = layout.selection_rects(previous, span.cursor)
        if len(rects) and rects[0].y < point.y:
            var rect = rects[0]
            var x = rect.x
            if layout.caret(previous).x <= rect.x:
                x += rect.width
            return Point(x, rect.y)
    return point


def _hit(layout: HarfBuzzParagraph, point: Point) -> TextSelection:
    var pos = layout.hit_test(point)
    var span = TextSelection(pos, pos)
    if point.y < layout.caret(pos).y:
        span.affinity = TextAffinity.UPSTREAM
    return span


struct MultiCaretControl(Component):
    var id: Int
    var editor: MultiCaretEditor
    var fonts: FontCollection
    var style: Style
    var family: String
    var _marked: TextInputState
    var _capture: Optional[TextEditCapture]

    def __init__(
        out self, target: TextEditTarget, text: String, fonts: FontCollection,
        *, family: String = "system-ui", history_limit: Optional[Int] = None,
    ) raises:
        self.id = target.view_id
        self.editor = MultiCaretEditor(target, text, history_limit=history_limit)
        self.fonts = fonts
        self.style = default_multiline_style()
        self.family = family
        self._marked = TextInputState()
        self._capture = None

    def node(self, height: Float32) -> ViewNode:
        var field = TextInputControl(
            self.id, self.editor.text(), self.editor.cursor(), self.editor.anchor(),
            height, self.style,
        )
        if self._capture and self._capture.value() == self.editor.capture():
            field.set_composition(
                self._marked.composition, self._marked.composition_selection_start,
                self._marked.composition_selection_end,
            )
        var node = field.node()
        node.set_wrap_text()
        return node^

    def build(self, bounds: Rect) -> ColumnView:
        var view = ColumnView(bounds, 0, 0)
        view.add(self.node(bounds.height))
        view.layout()
        self.prepare(view)
        return view^

    def prepare(self, mut view: ColumnView):
        """For embedding, call after layout, when wrap width is final."""
        for i in range(view.child_count()):
            if view.children[i].id == self.id:
                try:
                    var frame = self._frame(view.children[i])
                    view.children[i]._text_frame = frame
                except:
                    # Unsupported paragraph (e.g. bidi control). Keep the
                    # ordinary primary text command, never stale geometry.
                    view.children[i]._text_frame = _TextFrame()
                return

    def _has_frame(self, view: ColumnView) -> Bool:
        for i in range(view.child_count()):
            if view.children[i].id == self.id:
                return view.children[i]._text_frame.active()
        return False

    def _layout(self, text: String, width: Float32) raises -> HarfBuzzParagraph:
        return self.fonts.paragraph(text, self.style, max(Float32(1), width - 2 * _INSET))

    def _frame(self, node: ViewNode) raises -> _TextFrame:
        var layers = _TextLayers()
        var text = node.text
        var primary = self.editor.primary()
        var delta = 0
        if node.composition:
            text = String(node.text[codepoint=:primary.start()], node.composition,
                          node.text[codepoint=primary.end():])
            delta = node.composition.count_codepoints() - (primary.end() - primary.start())
        var layout = self._layout(text, node.bounds.width)
        var shaped = layout.shaped()
        var height = shaped.measurement.size.height / Float32(max(1, shaped.measurement.line_count))
        # The line bounds end at the baseline, not the bottom of a text box.
        var style = SceneTextStyle(self.family, self.style.font_size, anchored=True)
        if shaped.direction == TEXT_DIRECTION_RTL:
            style.direction = SCENE_TEXT_DIRECTION_RTL
            style.align = TEXT_ALIGN_END
        # Reconstruct logical line slices, including runs in visual RTL order.
        var i = 0
        while i < shaped.glyph_count():
            var line = shaped.glyph(i).line
            var baseline = shaped.glyph(i).y - Float32(line) * height
            var start = shaped.glyph(i).cluster
            var end = layout.cluster_end(i)
            while i < shaped.glyph_count() and shaped.glyph(i).line == line:
                start = min(start, shaped.glyph(i).cluster)
                end = max(end, layout.cluster_end(i))
                i += 1
            layers.content.append_text_styled(
                self.id, String(text[codepoint=start:end]),
                Rect(_INSET, _INSET + Float32(line) * height, max(Float32(1), node.bounds.width - 2 * _INSET), baseline),
                self.style.text, style,
            )
        for index in range(self.editor.count()):
            var span = self.editor.selection(index)
            var main = index == self.editor.primary_index()
            var tint = Color(0.2, 0.5, 0.95, Float32(0.29) if main else Float32(0.15))
            var ink = self.style.text
            var width = _PRIMARY_WIDTH if main else _SECONDARY_WIDTH
            if not main:
                ink.alpha *= 0.65
            if node.composition:
                if main:
                    # Underline all marked text, highlight only the selected clause.
                    var start = primary.start()
                    var marked = layout.selection_rects(start, start + node.composition.count_codepoints())
                    for rect in marked:
                        layers.focused.append_rect(
                            self.id, Rect(_INSET + rect.x, _INSET + rect.y + rect.height - 1, rect.width, 1), ink,
                        )
                    span = TextSelection(
                        start + node.composition_selection_start,
                        start + node.composition_selection_end,
                    )
                elif span.start() >= primary.end():
                    span.anchor += delta
                    span.cursor += delta
            if span.start() != span.end():
                var rects = layout.selection_rects(span.start(), span.end())
                for rect in rects:
                    layers.focused.append_rect(
                        self.id, Rect(_INSET + rect.x, _INSET + rect.y, rect.width, rect.height), tint,
                    )
            var point = _caret(layout, text, span)
            layers.focused.append_rect(
                self.id, Rect(_INSET + point.x, _INSET + point.y, width, height), ink,
            )
        return _TextFrame(layers^)

    def _click(mut self, event: Event, bounds: Rect) raises -> Bool:
        var layout = self._layout(self.editor.text(), bounds.width)
        var hit = _hit(layout, Point(
            event.position.x - bounds.x - _INSET, event.position.y - bounds.y - _INSET,
        ))
        if event.modifiers & MOD_OPTION:
            for i in range(self.editor.count()):
                var span = self.editor.selection(i)
                if span.start() <= hit.cursor and hit.cursor <= span.end():
                    return self.editor.remove_selection(i)
            self.editor.add_selection(hit, True)
        elif event.modifiers & MOD_SHIFT:
            var spans = List[TextSelection]()
            for i in range(self.editor.count()):
                var span = self.editor.selection(i)
                if i == self.editor.primary_index():
                    span.cursor = hit.cursor
                    span.affinity = hit.affinity
                spans.append(span)
            return self.editor.move_selections(spans)
        else:
            self.editor.select(hit)
        return True

    def _vertical(mut self, event: Event, bounds: Rect) raises -> Bool:
        var text = self.editor.text()
        var layout = self._layout(text, bounds.width)
        var metrics = layout.shaped().measurement
        var height = metrics.size.height / Float32(max(1, metrics.line_count))
        var adding = (event.modifiers & MOD_OPTION) != 0
        var moved = List[TextSelection]()
        for i in range(self.editor.count()):
            if adding and i != self.editor.primary_index():
                continue
            var span = self.editor.selection(i)
            var point = _caret(layout, text, span)
            var y = point.y + (height if event.key == KEY_DOWN else -height) + height / 2
            if y < 0 or y >= metrics.size.height:
                if adding:
                    return False
                moved.append(span)
                continue
            var hit = _hit(layout, Point(point.x, y))
            if adding:
                self.editor.add_selection(hit, True)
                return True
            if event.modifiers & MOD_SHIFT:
                hit.anchor = span.anchor
            moved.append(hit)
        return self.editor.move_selections(moved)

    def _key(mut self, event: Event, bounds: Rect) raises -> Bool:
        var command = history_command(event)
        if command == HISTORY_UNDO_ACTION:
            return self.editor.undo()
        if command == HISTORY_REDO_ACTION:
            return self.editor.redo()
        var key = event.key
        var extend = (event.modifiers & MOD_SHIFT) != 0
        if event.modifiers == MOD_CONTROL or event.modifiers == MOD_COMMAND:
            if key == KEY_D:
                return self.editor.add_next_occurrence()
            if key == KEY_A:
                var end = self.editor.text().count_codepoints()
                self.editor.select(TextSelection(0, end))
                return True
        if key == KEY_ESCAPE:
            if self.editor.count() == 1 and not self._capture:
                return False
            self.editor.keep_primary()
        elif key == KEY_LEFT or key == KEY_RIGHT:
            var before = self.editor.capture()
            if key == KEY_LEFT:
                self.editor.move_left(extend)
            else:
                self.editor.move_right(extend)
            return before != self.editor.capture()
        elif key == KEY_DOWN or key == KEY_UP:
            return self._vertical(event, bounds)
        elif key == KEY_BACKSPACE:
            return self.editor.delete_backward()
        elif key == KEY_DELETE:
            return self.editor.delete_forward()
        elif key == KEY_SPACE and not (event.modifiers & MOD_COMMAND):
            return self.editor.insert_text(" ")
        elif key == KEY_ENTER and not (event.modifiers & MOD_COMMAND):
            return self.editor.insert_text("\n")
        elif key == KEY_HOME or key == KEY_END:
            var pos = 0 if key == KEY_HOME else self.editor.text().count_codepoints()
            self.editor.select(TextSelection(self.editor.primary().anchor if extend else pos, pos))
        else:
            return False
        return True

    def _cancel(mut self):
        self._marked.clear_composition()
        self._capture = None
        self.editor.cancel_capture()

    def accepts_captured(self, focus_id: Int, capture: TextEditCapture, event: Event) -> Bool:
        """For embedded fields, check immediately before dispatching delayed text."""
        return (
            event.kind == TEXT_INPUT_KIND and focus_id == self.id
            and (event.target == -1 or event.target == self.id)
            and capture == self.editor.capture()
        )

    def _deliver(mut self, capture: TextEditCapture, event: Event) raises -> Bool:
        """Validate delayed text against the original target and revision."""
        var marked = Bool(self._capture)
        var changed: Bool
        if event.replacement_start != -1 or event.replacement_end != -1:
            changed = self.editor.replace_text_range(
                capture, event.text, event.replacement_start, event.replacement_end,
            )
        else:
            changed = self.editor.commit_text(capture, event.text)
        if marked:
            self._cancel()
        return changed or marked

    def update(mut self, event: Event, view: ColumnView) -> Bool:
        if event.target != self.id:
            return False
        if event.kind == COMPOSITION_END_KIND:
            var marked = Bool(self._capture)
            self._cancel()
            return marked
        # A failed layout leaves only the primary visible. Do not create or
        # edit hidden ranges. Escape and history can still recover the field.
        if not self._has_frame(view):
            if event.kind == KEY_DOWN_KIND and event.key == KEY_D:
                return False
            var recovery = event.kind == KEY_DOWN_KIND and (
                event.key == KEY_ESCAPE or history_command(event) in (
                    HISTORY_UNDO_ACTION, HISTORY_REDO_ACTION,
                )
            )
            if self.editor.count() > 1 and not recovery:
                return False
        if event.kind == COMPOSITION_UPDATE_KIND:
            if not self._capture:
                self._capture = self.editor.capture()
            if self._capture.value() != self.editor.capture():
                # Follow-up marks still belong to the invalidated session.
                # Keep its capture until the matching commit or end arrives.
                self._marked.clear_composition()
                return True
            self._marked.set_composition(event.text, event.selection_start, event.selection_end)
            return True
        try:
            if event.kind == TEXT_INPUT_KIND:
                var capture = self._capture.value() if self._capture else self.editor.capture()
                if capture != self.editor.capture():
                    self._cancel()
                    return True
                return self._deliver(capture, event)
            var changed = False
            if event.kind == CLICK_KIND:
                changed = self._click(event, view.bounds_for(self.id))
            elif event.kind == KEY_DOWN_KIND:
                changed = self._key(event, view.bounds_for(self.id))
            if changed and self._capture:
                # Hide the invalid preview immediately. Until end-of-composition
                # a queued commit still belongs to the original generation.
                self._marked.clear_composition()
            return changed
        except:
            return False

    def clipboard_copy(mut self, target: Int, view: ColumnView) -> String:
        var copied = String()
        if target == self.id and (self.editor.count() == 1 or self._has_frame(view)):
            var text = self.editor.text()
            for i in range(self.editor.count()):
                var span = self.editor.selection(i)
                if span.start() < span.end():
                    if copied:
                        copied += "\n"
                    copied += text[codepoint=span.start():span.end()]
        return copied^

    def clipboard_cut(mut self, target: Int, view: ColumnView) -> String:
        var copied = self.clipboard_copy(target, view)
        try:
            if copied and self.editor.delete_selections():
                self._marked.clear_composition()
                return copied^
        except:
            pass
        return ""

    def clipboard_paste(mut self, target: Int, text: String, view: ColumnView) -> Bool:
        try:
            if target != self.id or (self.editor.count() > 1 and not self._has_frame(view)):
                return False
            if self.editor.insert_text(text):
                self._marked.clear_composition()
                return True
        except:
            pass
        return False


def dispatch_captured(mut app: App[MultiCaretControl], capture: TextEditCapture, event: Event) -> Bool:
    """Revalidate a delayed commit before routing it through normal App dispatch."""
    return app.component.accepts_captured(app.focus_id(), capture, event) and app.dispatch(event)
