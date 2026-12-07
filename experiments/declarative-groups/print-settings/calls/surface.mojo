from model import PrintSettings
from moxi.authoring import UI
from nodes import Button, Checkbox, Label, column


def render_settings(mut ui: UI[PrintSettings], settings: PrintSettings):
    column(ui,
        Label[PrintSettings]("Print settings"),
        Checkbox("Two-sided", settings.duplex, PrintSettings.set_duplex),
        Label[PrintSettings](String("Copies: ", settings.copies)),
        Button("Add copy", PrintSettings.add_copy),
    )
