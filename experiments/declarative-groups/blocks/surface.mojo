from keyed_scope import KeyedScope
from trial import Group
from moxi.authoring import UI
from moxi_demo.authoring_examples.shared import Document, Draft


def revert_button(mut ui: UI[Group, Document]):
    ui.button("Revert group", Group.revert_group)


def draft_rows(
    mut ui: UI[Group, Document], group: Group, document: Document, key: Int,
    include: def(Group, Int, Draft, Document) thin -> Bool,
):
    with KeyedScope(ui, String(key)):
        for entry in group.drafts.entries:
            if include(group, entry.key, entry.value, document):
                ui.child(entry.value, document, Group.route_draft, key=entry.key)


def render_group(mut ui: UI[Group, Document], group: Group, document: Document, drafts_key: Int):
    with KeyedScope(ui, "group"):
        ui.label(group.name)
        ui.button("Reverse drafts", Group.reverse_drafts)
        revert_button(ui)
        ui.button("Toggle details", Group.toggle_details)
        ui.button("Toggle dirty only", Group.toggle_filter)
        ui.button("Pin next", Group.pin_next)
        with KeyedScope(ui, "pinned"):
            draft_rows(ui, group, document, drafts_key, Group.pinned_draft)
        if group.expanded:
            with KeyedScope(ui, "details"):
                draft_rows(ui, group, document, drafts_key, Group.visible_draft)
                revert_button(ui)
