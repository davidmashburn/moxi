"""Headless second consumer: bind a saved panel, refit, or edit coefficients."""
from std.sys import argv
from model import Investigation, Fit
from panel import load_panel, save_panel, panel_json

comptime REFIT_OPTION = "--refit"
comptime COEFFICIENTS_OPTION = "--coefficients"


struct FixedPanel:
    var model: Investigation

    def __init__(out self, path: String) raises:
        self.model = load_panel(path)

    def reopen(mut self, path: String) raises:
        # Parse and validate a replacement before changing the existing binding.
        var replacement = load_panel(path)
        self.model = replacement^

    def refit(mut self) raises:
        var kind = self.model.fit.kind
        self.model.fit_model(kind)

    def coefficients(mut self, c0: Float64, c1: Float64, c2: Float64) raises:
        var replacement = Fit(self.model.fit.kind, c0, c1, c2)
        replacement.validate()
        self.model.fit = replacement

    def save(self, path: String) raises:
        save_panel(path, self.model)


def main() raises:
    var args = argv()
    if len(args) != 2 and len(args) != 3 and len(args) != 6:
        raise Error("Usage: fixed-panel PANEL.json [--refit | --coefficients C0 C1 C2]")
    var path = String(args[1])
    var panel = FixedPanel(path)
    if len(args) == 3 and String(args[2]) == REFIT_OPTION:
        panel.refit()
        panel.save(path)
    elif len(args) == 6 and String(args[2]) == COEFFICIENTS_OPTION:
        panel.coefficients(Float64(String(args[3])), Float64(String(args[4])), Float64(String(args[5])))
        panel.save(path)
    elif len(args) != 2:
        raise Error("Expected --refit or --coefficients C0 C1 C2")
    print(panel_json(panel.model))
    print("SSE", panel.model.sse(panel.model.fit))
