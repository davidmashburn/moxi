from keyed_scope import KeyedScope
from model import PrintSettings
from moxi.authoring import UI


def render_settings(mut ui: UI[PrintSettings], settings: PrintSettings):
    ui.label("Print settings")
    ui.checkbox("Two-sided", settings.duplex, PrintSettings.set_duplex)
    if settings.duplex:
        with KeyedScope(ui, "binding"):
            ui.checkbox("Flip on short edge", settings.short_edge, PrintSettings.set_short_edge)
    ui.label(String("Copies: ", settings.copies))
    ui.button("Add copy", PrintSettings.add_copy)
