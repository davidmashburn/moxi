from view_nodes import Button, DraftRows, Label, Section, When
from trial import Group
from moxi.authoring import UI
from moxi_demo.authoring_examples.shared import Document


def render_group(mut ui: UI[Group, Document], group: Group, document: Document, drafts_key: Int):
    var revert = Button("Revert group", on_click=Group.revert_group)
    var view = Section(
        "group",
        Label(group.name),
        Button("Reverse drafts", on_click=Group.reverse_drafts),
        revert,
        Button("Toggle details", on_click=Group.toggle_details),
        Button("Toggle dirty only", on_click=Group.toggle_filter),
        Button("Pin next", on_click=Group.pin_next),
        Section("pinned", DraftRows(key=drafts_key, include=Group.pinned_draft)),
        When(group.expanded, Section("details", DraftRows(key=drafts_key, include=Group.visible_draft), revert)),
    )
    view.emit(ui, group, document)
