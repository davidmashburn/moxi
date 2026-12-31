"""Hidden AppKit canvas client. Run with bash tests/multi_caret_appkit.sh."""
from std.ffi import external_call
from moxi import App, ColumnView, Component, Event, FontCollection, Rect, scene_from_paint
from moxi_demo import FormState
from moxi.macos import MacOSCanvasSceneRenderer, MacOSRenderer, MacOSWindow
from moxi.scene import SCENE_RECT, SCENE_TEXT
from moxi.multi_caret import TextEditTarget, TextSelection
from moxi.multi_caret_control import MultiCaretControl

comptime FIRST = TextEditTarget(1, 1, 3, 1)
comptime SECOND = TextEditTarget(1, 1, 4, 1)
comptime ORIGINAL = "a🙂bc"


def check(ok: Bool, message: String) raises:
    if not ok:
        raise Error(message)


struct Pair(Component):
    var first: MultiCaretControl
    var second: MultiCaretControl

    def __init__(out self, fonts: FontCollection) raises:
        self.first = MultiCaretControl(FIRST, ORIGINAL, fonts, family="Menlo")
        self.first.style.font_size = 20
        self.first.editor.select(TextSelection(3, 2))
        self.first.editor.add_selection(TextSelection(0, 0))
        self.second = MultiCaretControl(SECOND, "next", fonts, family="Menlo")

    def build(self, bounds: Rect) -> ColumnView:
        var view = ColumnView(bounds, 0, 0)
        view.add(self.first.node(60))
        view.add(self.second.node(60))
        view.layout()
        self.first.prepare(view)
        self.second.prepare(view)
        return view^

    def update(mut self, event: Event, view: ColumnView) -> Bool:
        return self.first.update(event, view) or self.second.update(event, view)


def project(mut app: App[Pair], mut renderer: MacOSRenderer, start: Int, length: Int) raises:
    var paint = app.paint()
    renderer.begin_frame()
    external_call["moxi_window_text_editor_key", NoneType](Int32(app.focus_id()))
    renderer.draw_text_input(paint.command(1))
    renderer.draw_text_input(paint.command(2))
    external_call["caret_primary", NoneType](Int32(start), Int32(length))


def main() raises:
    external_call["caret_setup", NoneType]()
    var host = MacOSWindow()
    var fonts = FontCollection()
    fonts.add_file("/System/Library/Fonts/Menlo.ttc")
    fonts.add_file("tests/fixtures/fonts/MoxiTestFallback.ttf")
    var app = App(Pair(fonts), Rect(0, 0, 240, 120))
    var renderer = MacOSRenderer(present_on_end_frame=False)
    project(app, renderer, 3, 1)
    print("primary reverse selection after emoji exposed as UTF16 (3,1)")

    external_call["caret_editor_insert", NoneType]()
    var replacement = host.poll_event()
    check(replacement.target == FIRST.view_id and replacement.replacement_start == 0
          and replacement.replacement_end == 4 and replacement.text == "a🙂!c",
          "wrapped NSTextView reports an addressed full-value edit")
    check(app.dispatch(replacement) and app.component.first.editor.text() == "a🙂!c"
          and app.component.first.editor.count() == 1, "apply native value exactly once")
    external_call["caret_undo", NoneType]()
    check(app.dispatch(host.poll_event()) and app.component.first.editor.count() == 2,
          "undo restores both carets")
    project(app, renderer, 3, 1)
    print("wrapped NSTextView replaced the value once, undo restored both carets")

    external_call["caret_mark", NoneType]()
    var mark = host.poll_event()
    var normal = App(FormState(), Rect(0, 0, 520, 320))
    check(normal.dispatch(mark) and app.dispatch(mark), "mark delivery")
    var marked = app.paint().command(1)
    check(marked.composition == "🙂a" and marked.composition_selection_start == 1
          and marked.composition_selection_end == 2
          and normal.component.input.composition_selection_start == 1
          and normal.component.input.composition_selection_end == 2, "UTF16 to codepoints")
    var preview = fonts.paragraph("a🙂🙂ac", app.component.first.style, 232)
    var expected = preview.selection_rects(3, 4)[0]
    var anchored = False
    var highlights = 0
    var underlined: Float32 = 0
    for command in scene_from_paint(app.paint()).commands:
        if command.id == FIRST.view_id and command.kind == SCENE_TEXT:
            anchored = command.text_style.anchored
        if command.id == FIRST.view_id and command.kind == SCENE_RECT:
            if command.bounds.height == 1:
                underlined += command.bounds.width
            elif command.bounds.width > 2:
                highlights += 1
                check(command.bounds.x == expected.x + 4 and command.bounds.width == expected.width,
                      "highlight only the selected clause")
    check(anchored, "use baseline placement so the native text box cannot clip glyphs")
    check(highlights == 1 and underlined == preview.caret(4).x - preview.caret(2).x,
          "underline entire mark, highlight one clause")
    print("marked underline width:", underlined, "selected clause width:", expected.width)
    external_call["caret_cancel", NoneType]()
    var cancel = host.poll_event()
    check(normal.dispatch(cancel) and app.dispatch(cancel), "unmark")
    check(not app.paint().command(1).composition and not normal.component.input.has_composition(),
          "both previews cancelled")
    print("UTF16 marked selection (2,1) -> [1,2) and cancellation match FormState")

    var single = App(MultiCaretControl(FIRST, "", fonts), Rect(0, 0, 240, 120))
    check(normal.dispatch(mark) and single.dispatch(mark), "start at left edge")
    external_call["caret_left", NoneType]()
    var left = host.poll_event()
    check(not normal.dispatch(left) and not single.dispatch(left), "left at start")
    check(single.paint().command(1).composition == normal.component.input.composition,
          "boundary key retains preview")
    external_call["caret_commit", NoneType]()
    var valid = host.poll_event()
    check(normal.dispatch(valid) and single.dispatch(valid)
          and single.component.editor.text() == "!" and normal.component.input.text == "!", "live commit")
    print("boundary movement and valid commit match FormState")

    external_call["caret_replace", NoneType]()
    check(app.dispatch(host.poll_event()) and app.component.first.editor.text() == "axbc"
          and app.component.first.editor.count() == 1, "replace one emoji once")
    external_call["caret_undo", NoneType]()
    check(app.dispatch(host.poll_event()) and app.component.first.editor.text() == ORIGINAL
          and app.component.first.editor.primary() == TextSelection(3, 2)
          and app.component.first.editor.count() == 2, "undo explicit native edit")
    external_call["caret_mark", NoneType]()
    check(app.dispatch(host.poll_event()), "mark before commit")
    external_call["caret_commit", NoneType]()
    check(app.dispatch(host.poll_event()) and app.component.first.editor.text() == "!a🙂!c",
          "mirrored commit")
    external_call["caret_undo", NoneType]()
    check(app.dispatch(host.poll_event()) and app.component.first.editor.text() == ORIGINAL,
          "undo mirrored edit")
    print("explicit emoji replacement, mirrored commit and single-step undo passed")

    external_call["caret_mark", NoneType]()
    check(app.dispatch(host.poll_event()), "mark before tab")
    var old = app.component.first.editor.capture()
    external_call["caret_commit", NoneType]()
    var delayed = host.poll_event()
    check(app.component.first.accepts_captured(app.focus_id(), old, delayed), "live capture")
    external_call["caret_tab", NoneType]()
    check(app.dispatch(host.poll_event()) and app.focus_id() == SECOND.view_id, "switch field")
    project(app, renderer, 4, 0)
    check(not app.component.first.accepts_captured(app.focus_id(), old, delayed)
          and not app.component.second.accepts_captured(app.focus_id(), old, delayed)
          and not app.paint().command(1).composition,
          "blur invalidates capture")
    external_call["caret_mark", NoneType]()
    check(app.dispatch(host.poll_event()) and app.paint().command(2).composition == "🙂a",
          "mark belongs to second field")
    external_call["caret_cancel", NoneType]()
    check(app.dispatch(host.poll_event()) and not app.paint().command(2).composition,
          "cancel second field")
    external_call["caret_commit", NoneType]()
    check(app.dispatch(host.poll_event()) and app.component.second.editor.text() == "next!",
          "fresh typing in second")
    external_call["caret_undo", NoneType]()
    check(app.dispatch(host.poll_event()) and app.component.second.editor.text() == "next",
          "undo belongs to second field")
    external_call["caret_tab", NoneType]()
    check(app.dispatch(host.poll_event()) and app.focus_id() == FIRST.view_id, "refocus")
    project(app, renderer, 3, 1)
    check(not app.component.first.accepts_captured(app.focus_id(), old, delayed), "stale on refocus")
    check(app.component.first.editor.text() == ORIGINAL, "first field unchanged")
    print("two-field blur, captured commit rejection and independent typing passed")

    external_call["caret_mark", NoneType]()
    check(app.dispatch(host.poll_event()), "preview")
    external_call["caret_left", NoneType]()
    check(app.dispatch(host.poll_event()), "invalidate preview")
    external_call["caret_mark", NoneType]()
    check(app.dispatch(host.poll_event()), "consume follow-up mark")
    var revived = Bool(app.paint().command(1).composition)
    external_call["caret_commit", NoneType]()
    check(app.dispatch(host.poll_event()), "consume stale commit")
    print("revived preview:", revived, "text after stale commit:", app.component.first.editor.text())
    check(not revived and app.component.first.editor.text() == ORIGINAL, "stale composition revived")
    external_call["caret_undo", NoneType]()
    check(not app.dispatch(host.poll_event()), "no cancellation history")

    # Move before the emoji so both raster samples use the matched Menlo face.
    external_call["caret_left", NoneType]()
    check(app.dispatch(host.poll_event()) and app.component.first.editor.cursor() == 1, "move before emoji")
    project(app, renderer, 1, 0)
    print("final Left matched canvas and wrapped UTF16 (1,0)")
    external_call["caret_editor_selection", NoneType]()
    # Separate scene rendering from the native editor's primary-only projection.
    renderer.begin_frame()
    var canvas = MacOSCanvasSceneRenderer()
    canvas.render_scene(scene_from_paint(app.paint()))
    ref field = app.component.first
    var layout = fonts.paragraph(ORIGINAL, field.style, 232)
    external_call["caret_pixels", NoneType](Int32(layout.caret(field.editor.cursor()).x + 4), Int32(4))
