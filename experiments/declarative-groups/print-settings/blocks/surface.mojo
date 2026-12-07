from model import PrintSettings
from moxi.authoring import UI


def render_settings(mut ui: UI[PrintSettings], settings: PrintSettings):
    ui.label("Print settings")
    ui.checkbox("Two-sided", settings.duplex, PrintSettings.set_duplex)
    if settings.duplex:
        ui.begin_scope("binding")
        ui.checkbox("Flip on short edge", settings.short_edge, PrintSettings.set_short_edge)
        ui.end_scope()
    ui.label(String("Copies: ", settings.copies))
    ui.button("Add copy", PrintSettings.add_copy)
