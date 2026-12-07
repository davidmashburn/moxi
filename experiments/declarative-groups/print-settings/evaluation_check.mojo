"""Can the conditional protect a lookup that only exists in duplex mode?"""
from model import PrintSettings
from moxi.authoring import UI
from nodes import Label, When, column


def binding_label(settings: PrintSettings) raises -> String:
    if not settings.duplex:
        raise Error("binding is unavailable for one-sided output")
    return "Short edge" if settings.short_edge else "Long edge"


def check(settings: PrintSettings) raises:
    var block_ui = UI[PrintSettings]()
    if settings.duplex:
        block_ui.label(binding_label(settings))

    var call_ui = UI[PrintSettings]()
    var lookup_failed = False
    try:
        column(call_ui, When("binding", settings.duplex,
            Label[PrintSettings](binding_label(settings)),
        ))
    except:
        lookup_failed = True
    if lookup_failed == settings.duplex or len(block_ui.declarations) != Int(settings.duplex):
        raise Error("unexpected branch evaluation")
    if settings.duplex and call_ui.declarations[len(call_ui.declarations) - 1].label != "Long edge":
        raise Error("visible binding was not rendered")


def main() raises:
    check(PrintSettings(False, 1, False))
    check(PrintSettings(True, 1, False))
    print("PASS ordinary if guarded the hidden lookup; the When argument evaluated before emit")
