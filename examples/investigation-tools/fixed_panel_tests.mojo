"""Synthetic disk fixture and transactional replacement checks, without a screen."""
from std.sys import argv
from model import ModelKind
from panel import panel_json, save_panel
from selection import load_selection
from fixed_panel import FixedPanel


def check(condition: Bool, message: String) raises:
    if not condition:
        raise Error(message)


def near(actual: Float64, expected: Float64) raises:
    check(abs(actual - expected) < 1e-7, "Unexpected coefficient or SSE")


def main() raises:
    var args = argv()
    check(len(args) == 3, "Expected create or reject and fixture directory")
    var root = String(args[2])
    var path = root + "/panel.json"
    if String(args[1]) == "create":
        var model = load_selection(root + "/sensors.csv.selected.csv")
        model.name = "Filtered α"
        model.fit_model(ModelKind.LINEAR)
        check(model.ids() == "[318,530,641,863]", "Original four-key sample-axis binding")
        near(model.fit.c0, 34)
        near(model.fit.c1, 16)
        near(model.sse(model.fit), 144)
        save_panel(path, model)
        print("PASS control: four-key selection saved; 34 + 16x; SSE 144")
        return
    check(String(args[1]) == "reject", "Unknown test mode")
    var panel = FixedPanel(path)
    var before = panel_json(panel.model)
    var rejected = False
    try:
        panel.reopen(root + "/wrong-target.json")
    except:
        rejected = True
    check(rejected and panel_json(panel.model) == before, "Mismatched target preserves current binding and coefficients")
    rejected = False
    try:
        panel.coefficients(35, 16, 1)
    except:
        rejected = True
    check(rejected and panel_json(panel.model) == before, "Invalid coefficient edit preserves current binding")
    panel.refit()
    check(panel.model.ids() == "[318,530,641,863]", "Rejection did not replace cohort keys")
    near(panel.model.fit.c0, 34)
    near(panel.model.fit.c1, 16)
    near(panel.model.sse(panel.model.fit), 144)
    check(panel.model.notebook.writes == 0, "Refit did not recollect or import a CSV")
    print("PASS replacement: wrong target and invalid edit preserve binding; refit uses original keys")
