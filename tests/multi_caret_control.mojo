"""Exercise the opt-in editor through App, retained paint and scene backends."""
from moxi import (
    App, ClickEvent, ColumnView, Component, CompositionEvent, Event, FocusEvent,
    FontCollection, KeyEvent, KEY_BACKSPACE, KEY_C, KEY_DELETE,
    KEY_DOWN, KEY_ESCAPE, KEY_HOME, KEY_LEFT, KEY_RIGHT, KEY_TAB, KEY_UP,
    KEY_V, KEY_X, KEY_Y, KEY_Z, MOD_COMMAND, MOD_CONTROL, MOD_OPTION,
    MOD_SHIFT, Point, PointerEvent, POINTER_DOWN_KIND, POINTER_UP_KIND, Rect,
    TestRenderer, TextInputEvent, scene_from_paint,
)
from moxi_demo import FormState
from moxi.multi_caret import TextAffinity, TextEditTarget, TextSelection
from moxi.multi_caret_control import KEY_D, MultiCaretControl, dispatch_captured
from moxi.scene import Scene, SCENE_RECT, SCENE_TEXT
from moxi.software import SoftwareSceneRenderer
from moxi.svg import SvgSceneRenderer


comptime TARGET = TextEditTarget(1, 2, 3, 4)
comptime BOUNDS = Rect(11, 17, 200, 110)


def check(value: Bool, message: String) raises:
    if not value:
        raise Error(message)


def point(control: MultiCaretControl, bounds: Rect, offset: Int) raises -> Point:
    var layout = control.fonts.paragraph(control.editor.text(), control.style, bounds.width - 8)
    var p = layout.caret(offset)
    return Point(bounds.x + 4 + p.x, bounds.y + 5 + p.y)


def key(code: Int, modifiers: Int = 0) -> Event:
    return Event(KeyEvent(code, modifiers))


def rectangles(scene: Scene) -> Int:
    var count = 0
    for command in scene.commands:
        if command.id == TARGET.view_id and command.kind == SCENE_RECT:
            count += 1
    return count


def gestures_and_rendering(fonts: FontCollection) raises:
    var app = App(MultiCaretControl(TARGET, "abc abc", fonts), BOUNDS)
    check(app.focus_id() == TARGET.view_id, "initial keyboard focus")
    var a = point(app.component, BOUNDS, 0)
    var b = point(app.component, BOUNDS, 4)
    check(app.dispatch(Event(ClickEvent(a))), "position primary")
    var before = app.paint()
    check(before.command(1).cursor == 0, "primary hit at translated origin")
    var down = PointerEvent(POINTER_DOWN_KIND, b, 7, 1)
    var up = PointerEvent(POINTER_UP_KIND, b, 7, 0)
    down.set_modifiers(MOD_OPTION)
    up.set_modifiers(MOD_OPTION)
    check(app.dispatch(Event(down)), "press")
    check(app.component.editor.count() == 1, "press alone cannot toggle")
    check(app.dispatch(Event(up)), "release activates once")
    check(app.component.editor.count() == 2 and app.component.editor.cursor() == 4, "added")
    var pair = app.paint()
    check(pair.command(1).cursor == 4 and not pair.command(1).has_selection(), "primary projection")
    var scene = scene_from_paint(pair)
    check(rectangles(scene) == 2, "two local carets")
    var raster = SoftwareSceneRenderer(240, 160)
    raster.render_scene(scene)
    var main = raster.pixel(Int(b.x), Int(b.y))
    var secondary = raster.pixel(Int(a.x), Int(a.y))
    check(main.red != secondary.red or main.blue != secondary.blue, "distinct rasterized carets")
    var background = raster.pixel(Int(a.x) - 1, Int(a.y))
    check(main.red == app.component.style.text.red, "opaque primary")
    check(abs(secondary.red - (0.65 * main.red + 0.35 * background.red)) < 0.0001,
          "secondary blended over the field")
    check(raster.pixel(Int(b.x) - 1, Int(b.y)).red == background.red
          and raster.pixel(Int(b.x) + 1, Int(b.y)).red == main.red
          and raster.pixel(Int(b.x) + 2, Int(b.y)).red == background.red, "two pixel primary")
    check(raster.pixel(Int(a.x) + 1, Int(a.y)).red == background.red
          and secondary.red != background.red, "one pixel secondary")
    var svg = SvgSceneRenderer(240, 160)
    svg.render_scene(scene)
    check("abc abc" in svg.markup() and "clipPath" in svg.markup(), "clipped SVG text")
    check(app.paint().changed_count() == 0, "stable frame")
    check(app.dispatch(Event(ClickEvent(a, MOD_OPTION))), "remove secondary")
    var removed = app.paint()
    check(removed.command(1).cursor == 4 and removed.command(1).is_changed(), "secondary dirties paint")
    check(rectangles(scene_from_paint(removed)) == 1, "single caret after toggle")
    check(rectangles(scene_from_paint(pair)) == 2, "old frame immutable")
    check(not app.dispatch(Event(ClickEvent(b, MOD_OPTION))), "last caret protected")
    check(app.dispatch(Event(ClickEvent(a, MOD_OPTION))), "re-add")
    check(app.dispatch(key(KEY_RIGHT, MOD_SHIFT)), "extend both")
    var selected = app.paint()
    check(selected.command(1).selection_start == 0 and selected.command(1).selection_end == 1,
          "only primary selection exported")
    check(rectangles(scene_from_paint(selected)) == 4, "both highlights and both carets")
    check(not app.dispatch(key(KEY_C, MOD_COMMAND)) and app.clipboard_text() == "a\na", "copy in order")
    check(app.dispatch(key(KEY_X, MOD_COMMAND)) and app.component.editor.text() == "bc bc", "cut")
    check(app.dispatch(key(KEY_Z, MOD_COMMAND)) and app.component.editor.text() == "abc abc", "undo cut")
    app.set_clipboard("é🙂")
    check(app.dispatch(key(KEY_V, MOD_CONTROL)), "paste")
    check(app.component.editor.text() == "é🙂bc é🙂bc", "replace each in one revision")
    check(app.dispatch(key(KEY_Z, MOD_COMMAND)), "undo paste")
    check(app.component.editor.text() == "abc abc" and app.component.editor.count() == 2, "restored")
    check(not app.dispatch(key(KEY_Z, MOD_COMMAND)), "no focus or selection history")
    check(app.dispatch(key(KEY_Y, MOD_CONTROL)), "redo")
    check(app.dispatch(key(KEY_BACKSPACE)) and app.component.editor.text() == "ébc ébc", "delete emoji")
    check(app.dispatch(key(KEY_BACKSPACE)) and app.component.editor.text() == "bc bc", "delete accent")
    check(app.dispatch(key(KEY_DELETE)) and app.component.editor.text() == "c c", "forward delete")
    check(app.dispatch(key(KEY_ESCAPE)) and app.component.editor.count() == 1, "escape")
    print("gestures, retained scene, SVG, raster and clipboard passed")


def composition(fonts: FontCollection) raises:
    var app = App(MultiCaretControl(TARGET, "á|b", fonts), BOUNDS)
    check(app.dispatch(Event(ClickEvent(point(app.component, BOUNDS, 0), MOD_OPTION))), "second")
    check(app.dispatch(Event(CompositionEvent("ni", 1, 2))), "marked input")
    var old = app.component.editor.capture()
    var paint = app.paint()
    check(paint.command(1).composition == "ni" and paint.command(1).text == "á|b", "transient")
    var svg = SvgSceneRenderer()
    svg.render_scene(scene_from_paint(paint))
    check("niá|b" in svg.markup(), "marked only at primary")
    check(dispatch_captured(app, old, Event(TextInputEvent("你"))), "plain commit")
    check(app.component.editor.text() == "你á|b你", "mirror")
    check(not dispatch_captured(app, old, Event(TextInputEvent("again"))), "replay")
    check(app.dispatch(key(KEY_Z, MOD_COMMAND)) and app.component.editor.count() == 2, "undo IME")
    check(app.dispatch(Event(CompositionEvent("n"))), "native preview")
    check(app.dispatch(Event(TextInputEvent("", 1, 2))), "explicit replacement")
    check(app.component.editor.text() == "a|b" and app.component.editor.count() == 1, "once, exact scalar")
    check(app.dispatch(key(KEY_Z, MOD_COMMAND)), "undo native")
    check(app.dispatch(Event(CompositionEvent("ni"))), "start again")
    old = app.component.editor.capture()
    check(app.dispatch(Event(FocusEvent(TARGET.view_id, False))), "blur")
    check(app.focus_id() == -1 and rectangles(scene_from_paint(app.paint())) == 0, "hidden on blur")
    check(not app.dispatch(Event(TextInputEvent("late"))), "no focused recipient")
    check(app.dispatch(Event(FocusEvent(TARGET.view_id))), "refocus")
    check(not dispatch_captured(app, old, Event(TextInputEvent("late", 0, 1))), "stale on refocus")
    check(app.paint().command(1).composition == "", "cancelled preview")
    check(app.dispatch(Event(CompositionEvent("k"))), "start before key")
    check(app.dispatch(key(KEY_LEFT)), "move invalidates capture")
    check(not app.paint().command(1).composition, "stale mark hidden immediately")
    check(app.dispatch(Event(CompositionEvent("ka"))) and not app.paint().command(1).composition,
          "follow-up mark cannot revive the old capture")
    check(app.dispatch(Event(TextInputEvent("stale", 0, 1))) and app.component.editor.text() == "á|b",
          "queued native replacement after selection change")
    check(app.dispatch(Event(CompositionEvent("k"))), "start before mutation")
    app.component.editor.move_left()
    check(app.dispatch(Event(CompositionEvent("ka"))) and not app.paint().command(1).composition,
          "external mutation invalidates all updates until commit or end")
    check(app.dispatch(Event(TextInputEvent("late"))) and app.component.editor.text() == "á|b",
          "stale revision clears mark without committing")
    check(not app.dispatch(key(KEY_Z, MOD_COMMAND)), "cancellation creates no history")
    check(app.dispatch(Event(CompositionEvent("new"))), "fresh composition after stale commit")
    check(app.dispatch(key(KEY_RIGHT)), "invalidate again")
    check(app.dispatch(Event(CompositionEvent())), "end invalidated session")
    check(app.dispatch(Event(TextInputEvent("!"))) and "!" in app.component.editor.text(),
          "fresh input allowed")
    print("composition, explicit ranges, blur, stale delivery passed")


struct WithNeighbor(Component):
    var field: MultiCaretControl

    def __init__(out self, fonts: FontCollection) raises:
        self.field = MultiCaretControl(TARGET, "abcdabcdabcd", fonts)
        self.field.style.font_size = 20

    def build(self, bounds: Rect) -> ColumnView:
        var view = ColumnView(bounds, 0, 0)
        view.add(self.field.node(90))
        view.add_button(5, "Next", 28)
        view.layout()
        self.field.prepare(view)
        return view^

    def update(mut self, event: Event, view: ColumnView) -> Bool:
        return self.field.update(event, view)


def navigation(fonts: FontCollection) raises:
    var app = App(WithNeighbor(fonts), Rect(0, 0, 49, 140))
    check(app.dispatch(Event(ClickEvent(Point(44, 6)))), "hit end of first wrap")
    var edge = app.component.field.editor.primary()
    check(edge.cursor == 4 and edge.affinity == TextAffinity.UPSTREAM, "upstream wrap hit")
    var wrap_scene = scene_from_paint(app.paint())
    var found = False
    for item in wrap_scene.commands:
        if item.id == 3 and item.kind == SCENE_RECT:
            found = item.bounds.x == 44 and item.bounds.y == 4
    check(found, "caret drawn at clicked edge, not next line")
    check(app.dispatch(key(KEY_HOME)), "home")
    check(app.dispatch(key(KEY_RIGHT)), "offset one")
    check(app.dispatch(key(KEY_DOWN, MOD_OPTION)), "add below")
    check(app.focus_id() == 3 and app.component.field.editor.cursor() == 5, "wrap, not button")
    check(app.dispatch(key(KEY_DOWN, MOD_OPTION)) and app.component.field.editor.cursor() == 9, "next wrap")
    check(app.component.field.editor.count() == 3, "three lines")
    check(not app.dispatch(key(KEY_DOWN, MOD_OPTION)), "last line")
    check(app.dispatch(key(KEY_ESCAPE)), "collapse to primary")
    check(app.dispatch(key(KEY_UP, MOD_OPTION)) and app.component.field.editor.cursor() == 5, "add above")
    check(app.dispatch(key(KEY_TAB)) and app.focus_id() == 5, "ordinary tab still navigates")
    check(not app.dispatch(Event(TextInputEvent("wrong"))), "other focus")
    check(app.resize(Rect(0, 0, 220, 140)), "reflow")
    check(app.dispatch(key(KEY_TAB, MOD_SHIFT)) and app.focus_id() == 3, "return")
    check(not app.dispatch(key(KEY_UP, MOD_OPTION)), "layout refreshed")
    var rtl = App(MultiCaretControl(TARGET, "אבגד", fonts), BOUNDS)
    var first = point(rtl.component, BOUNDS, 0)
    var last = point(rtl.component, BOUNDS, 4)
    check(first.x > last.x, "RTL visual order")
    var svg = SvgSceneRenderer()
    svg.render_scene(scene_from_paint(rtl.paint()))
    check('direction="rtl"' in svg.markup(), "RTL scene direction")
    check(rtl.dispatch(Event(ClickEvent(first))) and rtl.component.editor.cursor() == 0, "RTL hit")
    check(rtl.dispatch(Event(ClickEvent(last, MOD_OPTION))), "RTL secondary")
    check(rtl.dispatch(Event(TextInputEvent("!"))) and rtl.component.editor.text() == "!אבגד!", "RTL edit")
    print("wrapped navigation, neighboring focus, reflow and RTL passed")


def occurrences_and_fallback(fonts: FontCollection) raises:
    var app = App(MultiCaretControl(TARGET, "ab ab ab", fonts), BOUNDS)
    check(app.dispatch(key(KEY_HOME)), "home")
    check(app.dispatch(key(KEY_RIGHT, MOD_SHIFT)), "select a")
    check(app.dispatch(key(KEY_RIGHT, MOD_SHIFT)), "select ab")
    check(app.dispatch(key(KEY_D, MOD_COMMAND)), "add next")
    check(app.dispatch(key(KEY_D, MOD_CONTROL)), "third")
    check(not app.dispatch(key(KEY_D, MOD_COMMAND)), "exhausted")
    check(app.component.editor.count() == 3 and app.component.editor.cursor() == 8, "occurrence primary")
    check(app.dispatch(Event(TextInputEvent("x"))) and app.component.editor.text() == "x x x", "replace")
    check(app.dispatch(key(KEY_Z, MOD_COMMAND)), "undo occurrences")
    check(app.dispatch(key(KEY_LEFT, MOD_SHIFT)), "shrink")
    check(app.dispatch(key(KEY_LEFT, MOD_SHIFT)), "collapse")
    check(app.dispatch(Event(ClickEvent(point(app.component, BOUNDS, 1), MOD_SHIFT))), "extend through middle")
    check(app.component.editor.count() == 2 and app.component.editor.primary() == TextSelection(6, 1),
          "overlap normalized with reverse primary")
    check(app.dispatch(Event(TextInputEvent("!"))) and app.component.editor.text() == "!a!ab",
          "overlap edited once")
    check(app.dispatch(Event(TextInputEvent("\u202e"))), "insert unsupported bidi control")
    var fallback = app.component.editor.text()
    app.set_clipboard("hidden")
    check(not app.dispatch(key(KEY_V, MOD_COMMAND)), "no paste into invisible ranges")
    check(not app.dispatch(Event(TextInputEvent("hidden"))), "no hidden multi-edit")
    check(app.component.editor.text() == fallback, "fallback preserves text")
    check(app.dispatch(key(KEY_ESCAPE)) and app.component.editor.count() == 1, "recover primary")
    check(app.dispatch(key(KEY_Z, MOD_COMMAND)) and app.component.editor.text() == "!a!ab", "recover layout")
    var single = App(FormState(), Rect(0, 0, 520, 320))
    var opted = App(MultiCaretControl(TARGET, "", fonts), BOUNDS)
    for event in [Event(TextInputEvent("á🙂xy")), key(KEY_LEFT), key(KEY_LEFT, MOD_SHIFT),
                  Event(TextInputEvent("z")), key(KEY_LEFT), key(KEY_BACKSPACE), key(KEY_DELETE)]:
        check(single.dispatch(event) == opted.dispatch(event), "single dispatch parity")
        check(single.component.input.text == opted.component.editor.text(), "single text parity")
        check(single.component.input.cursor == opted.component.editor.cursor(), "single cursor parity")
        check(single.component.input.anchor == opted.component.editor.anchor(), "single anchor parity")
    var renderer = TestRenderer()
    opted.render(renderer)
    check(renderer.command(1).text == single.component.input.text, "renderer primary value")
    check(not single.dispatch(key(KEY_D, MOD_COMMAND)), "legacy shortcut unchanged")
    print("next occurrence and single-caret parity passed")


def main() raises:
    var fonts = FontCollection()
    fonts.add_file("tests/fixtures/fonts/MoxiTestPrimary.ttf")
    fonts.add_file("tests/fixtures/fonts/MoxiTestFallback.ttf")
    gestures_and_rendering(fonts)
    composition(fonts)
    navigation(fonts)
    occurrences_and_fallback(fonts)
