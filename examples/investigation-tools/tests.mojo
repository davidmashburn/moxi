from std.sys import argv
from moxi import ColumnView, Rect, Scene, TextInputState
from moxi.scene import SCENE_CLIP, SCENE_POP_CLIP, SCENE_LINE, SCENE_ROUNDED_RECT
from screen import InvestigationScreen, FIT_CANVAS_ID, RESIDUAL_CANVAS_ID, MEAN_ID, APPLY_ID, FIXTURE_BUTTON_ID
from model import Investigation, Fit, ModelKind, MembershipMode, FixtureState
from panel import panel_json, parse_panel, load_panel
from selection import investigation_from_selection


def check(condition: Bool, description: String) raises:
    if not condition:
        raise Error(description)


def near(actual: Float64, expected: Float64, description: String) raises:
    check(abs(actual - expected) < 1e-7, description)


def check_marks(scene: Scene, canvas: Int, count: Int, exact: Bool) raises:
    # Only count data inside the plot clip, never the legend swatches.
    var depth = 0
    var current = 0
    var blue = 0
    var green = 0
    var lines = 0
    var observed = Rect(0, 0, 0, 0)
    for cmd in scene.commands:
        if cmd.kind == SCENE_CLIP:
            if depth == 0:
                current = cmd.id
            depth += 1
        elif cmd.kind == SCENE_POP_CLIP:
            depth -= 1
        elif current == canvas and depth == 2:
            if cmd.kind == SCENE_LINE and cmd.stroke.green == Float32(0.82):
                lines += 1
            elif cmd.kind == SCENE_ROUNDED_RECT:
                if cmd.fill.blue == Float32(0.96) and cmd.fill.green == Float32(0.65):
                    blue += 1
                    observed = cmd.bounds
                elif cmd.fill.green == Float32(0.82) and cmd.fill.blue == Float32(0.58):
                    green += 1
                    var reference = cmd.bounds
                    check(blue == 1 and observed.width > reference.width and reference.width > 0, "Blue rim behind green reference")
                    check(abs(observed.x + observed.width/2 - reference.x - reference.width/2) < 0.01, "Same sample")
                    var dy = reference.y + reference.height/2 - observed.y - observed.height/2
                    check(abs(dy) < 0.01 if exact else dy > 0, "Prediction and zero track the edited mean")
    check(blue == count and green == Int(count == 1) and lines == count - 1, "Observed points and model or zero reference")


def check_plots() raises:
    var view = ColumnView(Rect(0, 0, 480, 320), 0, 0)
    view.add_canvas(FIT_CANVAS_ID, "Fit", 160)
    view.add_canvas(RESIDUAL_CANVAS_ID, "Residuals", 160)
    view.layout()
    var screen = InvestigationScreen()
    screen.model = investigation_from_selection("key,sample,reading\n318,2.0,72.0\n")
    screen.act(MEAN_ID)
    for exact in [True, False]:
        if not exact:
            screen.c0_input = TextInputState("66")
            screen.act(APPLY_ID)
        check(screen.refresh_plots(view)[0] == 2, "Rebuild both fitted plots")
        var scene = screen.retained_plot_scene()
        check_marks(scene, FIT_CANVAS_ID, 1, exact)
        check_marks(scene, RESIDUAL_CANVAS_ID, 1, exact)
        check(not screen.refresh_plots(view)[1], "Reuse unchanged plots")
    screen.act(FIXTURE_BUTTON_ID)
    check(screen.refresh_plots(view)[1] and len(screen.retained_plot_scene().commands) == 0, "Clear stale fit")
    screen.model = investigation_from_selection("key,sample,reading\n318,2.0,72.0\n429,3.0,80.0\n")
    screen.act(MEAN_ID)
    _ = screen.refresh_plots(view)
    var pair = screen.retained_plot_scene()
    check_marks(pair, FIT_CANVAS_ID, 2, False)
    check_marks(pair, RESIDUAL_CANVAS_ID, 2, False)


def main() raises:
    var args = argv()
    if len(args) == 3 and String(args[1]) == "--validate":
        var model = load_panel(String(args[2]))
        print(panel_json(model))
        return
    check_plots()
    # A disjoint subset in reverse sample order must not reuse the replay's
    # four members, infer x from CSV offsets, or collect all high readings.
    var pair = investigation_from_selection("key,sample,reading\n752,6.0,128.0\n429,3.0,80.0\n")
    check(pair.ids() == "[429,752]", "Resolve exported IDs in sample order")
    pair.fit_model(ModelKind.LINEAR)
    near(pair.fit.c0, 32, "two-point intercept")
    near(pair.fit.c1, 16, "two-point slope")
    var insufficient = False
    try:
        pair.fit_model(ModelKind.QUADRATIC)
    except:
        insufficient = True
    check(insufficient and pair.fit.kind == ModelKind.LINEAR and pair.fitted, "Preserve fit on insufficient selection")
    check(parse_panel(panel_json(pair)).ids() == pair.ids(), "Reopen noncontiguous pair")

    var model = Investigation()
    model.collect()
    check(model.ids() == "[318,429,530,641,752,863]", "I20 cohort membership")
    check(model.notebook.writes == 1, "I20 handler executed")
    model.fit_model(ModelKind.LINEAR)
    near(model.fit.c0, 100.0/3, "linear intercept")
    near(model.fit.c1, 16, "linear slope")
    near(model.sse(model.fit), 448.0/3, "linear SSE")
    near(model.residual(2, model.fit), 20.0/3, "residual sign and value")
    var constant = model.least_squares(ModelKind.MEAN)
    near(model.sse(constant), 13888.0/3, "mean SSE")
    model.fit_model(ModelKind.QUADRATIC)
    near(model.fit.c0, 68, "quadratic c0")
    near(model.fit.c1, -2, "quadratic c1")
    near(model.fit.c2, 2, "quadratic c2")
    near(model.sse(model.fit), 0, "quadratic error")
    model.fit.c0 += 1
    near(model.sse(model.fit), 6, "edited model error")
    model.name = "Warm \"α\" sensors"
    model.hypothesis = "Curvature ≠ causation"
    var json = panel_json(model)
    var restored = parse_panel(json)
    check(restored.name == model.name and restored.hypothesis == model.hypothesis, "Unicode JSON round-trip")
    check(restored.mode == MembershipMode.FROZEN and restored.fit.kind == ModelKind.QUADRATIC and restored.fixture == FixtureState.BASELINE, "parsed domain members")
    check(panel_json(restored) == json, "full saved configuration round-trip")
    near(restored.sse(restored.fit), 6, "restored coefficients control intended observations")
    model.set_fixture(FixtureState.CROSSING)
    check(not model.fitted and not model.contains(207), "frozen IDs and stale fit invalidation")
    model.mode = MembershipMode.LIVE
    model.collect()
    check(model.contains(207), "live rule crosses threshold")
    model.set_fixture(FixtureState.BASELINE)
    check(not model.contains(207), "live member leaves rule")
    model.notebook.rows[1].reading = 70
    model.collect()
    check(model.contains(207), "I20 inclusive boundary")
    model.members.clear()
    model.members.append(318)
    var failed = False
    try:
        model.fit_model(ModelKind.LINEAR)
    except:
        failed = True
    check(failed, "insufficient samples rejected")
    model.name = ""
    failed = False
    var writes = model.notebook.writes
    try:
        model.collect()
    except:
        failed = True
    check(failed and model.notebook.writes == writes, "empty name rejects before operation")
    var invalid_edit = Investigation()
    invalid_edit.collect()
    invalid_edit.set_mode(MembershipMode.LIVE)
    invalid_edit.fit_model(ModelKind.LINEAR)
    invalid_edit.name = ""
    failed = False
    try:
        invalid_edit.set_fixture(FixtureState.CROSSING)
    except:
        failed = True
    check(failed and invalid_edit.fixture == FixtureState.BASELINE and invalid_edit.notebook.rows[1].reading == 58 and invalid_edit.fitted, "failed live refresh preserves source and fit")
    failed = False
    try:
        invalid_edit.set_mode(MembershipMode.FROZEN)
    except:
        failed = True
    check(failed and invalid_edit.mode == MembershipMode.LIVE and invalid_edit.fitted, "failed mode edit preserves current model")
    print("PASS domain: I20 IDs, OLS coefficients, residuals, alternatives, edits, Unicode round-trip, live/frozen, boundary and invalid inputs")
