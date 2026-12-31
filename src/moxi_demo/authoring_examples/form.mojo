"""A form owns application values; the host retains its editor state."""
from moxi.view_node import RecipeRole
from moxi.authoring import HandlerHost, Screen, UI
from moxi.palette import light_tokens
from moxi.style import Theme
from moxi_demo.scenarios import (
    canonical_form_hint,
    canonical_form_submit_label,
    canonical_form_title,
)


struct Form(Screen):
    var name: String
    var submitted_name: String
    var submissions: Int

    def __init__(out self):
        self.name = ""
        self.submitted_name = ""
        self.submissions = 0

    def change_name(mut self, name: String):
        self.name = name

    def submit(mut self):
        # Empty names count too. Later edits leave this snapshot intact.
        self.submitted_name = self.name
        self.submissions += 1

    def render(self, mut ui: UI[Self]):
        ui.label(canonical_form_title())
        ui.label(canonical_form_hint())
        ui.text_input("Name", self.name, Self.change_name, hint="Enter your name")
        ui.button(canonical_form_submit_label(), Self.submit, role=RecipeRole.primary())
        var confirmation = String("Submissions: ", self.submissions)
        if self.submitted_name != "":
            confirmation = String("Submitted: ", self.submitted_name, " (", self.submissions, ")")
        ui.label(confirmation)


def make_form() -> HandlerHost[Form]:
    return HandlerHost(Form(), theme=Theme(light_tokens()))
