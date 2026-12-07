from model import PrintSettings
from moxi.authoring import UI


def render_settings(mut ui: UI[PrintSettings], settings: PrintSettings):
    ui.label("Print settings")
    ui.checkbox("Two-sided", settings.duplex, PrintSettings.set_duplex)
    ui.label(String("Copies: ", settings.copies))
    ui.button("Add copy", PrintSettings.add_copy)
