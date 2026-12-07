from model import PrintSettings
from moxi.authoring import UI
from nodes import Button, Checkbox, Label, When, column


def render_settings(mut ui: UI[PrintSettings], settings: PrintSettings):
    column(ui,
        Label[PrintSettings]("Print settings"),
        Checkbox("Two-sided", settings.duplex, PrintSettings.set_duplex),
        When("binding", settings.duplex,
            Checkbox("Flip on short edge", settings.short_edge, PrintSettings.set_short_edge),
        ),
        Label[PrintSettings](String("Copies: ", settings.copies)),
        Button("Add copy", PrintSettings.add_copy),
    )
