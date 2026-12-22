"""Replay the notebook's assay scene through an AppKit PlotView."""
from std.os import abort, getenv
from moxi.event import (
    DRAG_BEGIN_KIND, DRAG_UPDATE_KIND, DROP_KIND, FOCUS_KIND, NONE_KIND,
    POINTER_CANCEL_KIND, POINTER_DOWN_KIND, POINTER_UP_KIND,
)
from std.ffi import external_call
from std.sys import argv
from moxi import App, PlotSelection, Point, Rect, WindowConfig
from moxi.macos import MacOSCanvasSceneRenderer, MacOSRenderer, MacOSWindow
from moxi_plot import PlotDataTable, PlotView, altair_plot_theme
from linked import assay_spec, configure_assay


def drain(mut app: App[PlotView], mut window: MacOSWindow) raises -> String:
    var trace = String()
    window.pump()
    var event = window.poll_event()
    while event.kind != NONE_KIND:
        # Record what actually reached dispatch, including AppKit's drag/drop.
        if event.kind == POINTER_DOWN_KIND:
            trace += "down "
        elif event.kind == POINTER_UP_KIND:
            trace += "up "
        elif event.kind == DRAG_BEGIN_KIND:
            trace += "begin "
        elif event.kind == DRAG_UPDATE_KIND:
            trace += "drag "
        elif event.kind == DROP_KIND:
            trace += "drop "
        elif event.kind == POINTER_CANCEL_KIND:
            trace += "cancel "
        _ = app.dispatch(event)
        event = window.poll_event()
    return trace^


@fieldwise_init
struct Checkpoint(ImplicitlyCopyable):
    var name: String
    var at: Point
    var down: Bool
    var up: Bool
    var shift: Bool
    var count: Int


def main() raises:
    var args = argv()
    if len(args) < 23 or (len(args) - 5) % 2:
        raise Error("expected fixture, width, height, label size, and at least nine samples as x/y pairs")
    var width = Float32(Float64(String(args[2])))
    var height = Float32(Float64(String(args[3])))
    var label_size = Float32(Float64(String(args[4])))
    var data = PlotDataTable()
    for i in range((len(args) - 5) // 2):
        var x = Float32(Float64(String(args[5 + 2*i])))
        var y = Float32(Float64(String(args[6 + 2*i])))
        _ = data.append_with_key(i, x, y)
    var theme = altair_plot_theme()
    var labels = theme.label_style.value()
    labels.size = label_size
    theme.label_style = labels
    var bounds = Rect(0, 0, width, height)
    var app = App(PlotView(assay_spec(theme, 0), data, bounds, theme=theme), bounds)
    configure_assay(app.component.runtime, PlotSelection())
    var window = MacOSWindow()
    window.open(WindowConfig("Moxi | Assay response by dose", width, height))
    var renderer = MacOSRenderer(present_on_end_frame=False, canvas_placeholders=False)
    var canvas = MacOSCanvasSceneRenderer()
    canvas.set_clip(bounds)
    _ = drain(app, window)
    var cancel_return = getenv("MOXI_CANCEL_RETURN", "") == "1"
    var first = app.component.runtime.plot.screen_point(app.component.runtime.plot.series[0].points[3])
    var second = app.component.runtime.plot.screen_point(app.component.runtime.plot.series[0].points[4])
    var blank = Point(width / 2, height / 2)
    var steps: List[Checkpoint] = [
        Checkpoint("initial", first, False, False, False, 1),
        Checkpoint("held", first, True, False, False, 1),
        Checkpoint("selected", first, False, True, False, 1),
        Checkpoint("enlarged-hit", Point(first.x + 5, first.y), True, True, False, 1),
        Checkpoint("near-miss", Point(second.x + 5, second.y), True, True, False, 1),
        Checkpoint("replace", second, True, True, False, 1),
        Checkpoint("title-click", Point(width / 2, 10), True, True, False, 1),
        Checkpoint("background", blank, True, True, False, 1),
    ]
    if String(args[1]) == "overlap":
        var lower = app.component.runtime.plot.screen_point(app.component.runtime.plot.series[0].points[7])
        var upper = app.component.runtime.plot.screen_point(app.component.runtime.plot.series[0].points[8])
        var shared = Point((lower.x + upper.x) / 2, (lower.y + upper.y) / 2)
        steps.append(Checkpoint("shared", shared, True, True, False, 1))
        steps.append(Checkpoint("add-lower", Point(lower.x - 2, lower.y), True, True, True, 1))
        steps.append(Checkpoint("shift-background", blank, True, True, True, 1))
        steps.append(Checkpoint("remove-upper", Point(upper.x + 4, upper.y), True, True, True, 1))
        steps.append(Checkpoint("shared-again", shared, True, True, False, 1))
    steps.append(Checkpoint("double-first", first, True, True, False, 1))
    steps.append(Checkpoint("double-second", first, True, True, False, 2))
    steps.append(Checkpoint("after-double", second, True, True, False, 1))
    steps.append(Checkpoint("between-press", first, True, False, False, 1))
    steps.append(Checkpoint("between-release", second, False, True, False, 1))
    steps.append(Checkpoint("to-blank-press", first, True, False, False, 1))
    steps.append(Checkpoint("to-blank-release", blank, False, True, False, 1))
    steps.append(Checkpoint("return-press", second, True, False, False, 1))
    steps.append(Checkpoint("return-away", blank, False, False, False, 1))
    steps.append(Checkpoint("return-release", second, False, True, False, 1))
    steps.append(Checkpoint("shift-drag-press", first, True, False, True, 1))
    steps.append(Checkpoint("shift-drag-blank", blank, False, True, True, 1))
    steps.append(Checkpoint("from-blank-press", blank, True, False, False, 1))
    steps.append(Checkpoint("from-blank-release", first, False, True, False, 1))
    var frame = app.component.runtime.plot.plot_area
    var right = frame.x + frame.width
    var bottom = frame.y + frame.height
    var middle_x = frame.x + frame.width / 2
    var middle_y = frame.y + frame.height / 2
    var boundary: List[Tuple[String, Point]] = [
        ("left-inside", Point(frame.x + 0.25, middle_y)),
        ("left-outside", Point(frame.x - 0.25, middle_y)),
        ("right-inside", Point(right + 0.75, middle_y)),
        ("right-outside", Point(right + 1.25, middle_y)),
        ("top-inside", Point(middle_x, frame.y + 0.25)),
        ("top-outside", Point(middle_x, frame.y - 0.25)),
        ("bottom-inside", Point(middle_x, bottom + 0.75)),
        ("bottom-outside", Point(middle_x, bottom + 1.25)),
        ("corner-inside", Point(right + 0.75, bottom + 0.75)),
        ("corner-outside", Point(right + 1.25, bottom + 1.25)),
    ]
    for edge in boundary:
        steps.append(Checkpoint(String("select-before-", edge[0]), first, True, True, False, 1))
        steps.append(Checkpoint(edge[0], edge[1], True, True, False, 1))
    steps.append(Checkpoint("select-before-leaving", first, True, True, False, 1))
    steps.append(Checkpoint("leave-surface-press", second, True, False, False, 1))
    steps.append(Checkpoint("leave-surface-release", Point(width + 3, middle_y), False, True, False, 1))
    steps.append(Checkpoint("reenter-surface-press", Point(width + 3, middle_y), True, False, False, 1))
    steps.append(Checkpoint("reenter-surface-release", second, False, True, False, 1))
    # The first return drag immediately follows a text-selecting drag. This
    # second one begins with a real background click to clear any text range.
    steps.append(Checkpoint("clear-before-clean-return", blank, True, True, False, 1))
    steps.append(Checkpoint("clean-return-press", second, True, False, False, 1))
    steps.append(Checkpoint("clean-return-away", blank, False, False, False, 1))
    steps.append(Checkpoint("clean-return-release", second, False, True, False, 1))
    var held = False
    var last = first
    for step in steps:
        var trace = String()
        if held and (step.at.x != last.x or step.at.y != last.y):
            external_call["moxi_replay_pointer", NoneType](Int32(DRAG_UPDATE_KIND), step.at.x, step.at.y, Int32(step.shift), Int32(1))
            trace += drain(app, window)
        last = step.at
        if step.down:
            held = True
            external_call["moxi_replay_pointer", NoneType](Int32(POINTER_DOWN_KIND), step.at.x, step.at.y, Int32(step.shift), Int32(step.count))
            trace += drain(app, window)
        if cancel_return and step.name == "return-away":
            # The replay host routes focus loss through windowDidResignKey.
            # Still send the physical return and up. The host should ignore
            # both after dispatching pointer cancellation.
            external_call["moxi_replay_inject", NoneType](
                Int32(FOCUS_KIND), step.at.x, step.at.y, Int32(0), Int32(0)
            )
            trace += drain(app, window)
        if step.up:
            held = False
            external_call["moxi_replay_pointer", NoneType](Int32(POINTER_UP_KIND), step.at.x, step.at.y, Int32(step.shift), Int32(step.count))
            trace += drain(app, window)
        app.render(renderer)
        canvas.render_scene(app.component.build_scene())
        window.present()
        var filename = String("moxi-", step.name, ".png")
        var capture_dir = getenv("MOXI_COHORT_CAPTURE", "")
        if capture_dir:
            var destination = capture_dir + "/" + filename
            if not external_call["moxi_replay_capture", Int32](destination.as_c_string_span().ptr()):
                abort("Frame capture failed")
        var selection = app.component.runtime.selection()
        var keys = String("[")
        for i in range(selection.count()):
            if i:
                keys += ","
            keys += String(selection.key_at(i))
        print(step.name, step.at.x, step.at.y, Int(step.down), Int(step.up), Int(step.shift), step.count, keys + "]", trace)
