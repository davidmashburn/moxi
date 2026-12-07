from trial import Group
from moxi.authoring import UI
from moxi_demo.authoring_examples.shared import Document, Draft


struct Section[origin: MutOrigin]:
    var ui: Pointer[UI[Group, Document], Self.origin]
    var key: String

    def __init__(out self, ref[Self.origin] ui: UI[Group, Document], key: String):
        self.ui = Pointer(to=ui)
        self.key = key

    def __enter__(self):
        self.ui[].begin_scope(self.key)

    def __exit__(self):
        self.ui[].end_scope()


def revert_button(mut ui: UI[Group, Document]):
    ui.button("Revert group", Group.revert_group)


def draft_rows(
    mut ui: UI[Group, Document], group: Group, document: Document, key: Int,
    include: def(Group, Int, Draft, Document) thin -> Bool,
):
    with Section(ui, String(key)):
        for entry in group.drafts.entries:
            if include(group, entry.key, entry.value, document):
                ui.child(entry.value, document, Group.route_draft, key=entry.key)


def render_group(mut ui: UI[Group, Document], group: Group, document: Document, drafts_key: Int):
    with Section(ui, "group"):
        ui.label(group.name)
        ui.button("Reverse drafts", Group.reverse_drafts)
        revert_button(ui)
        ui.button("Toggle details", Group.toggle_details)
        ui.button("Toggle dirty only", Group.toggle_filter)
        ui.button("Pin next", Group.pin_next)
        with Section(ui, "pinned"):
            draft_rows(ui, group, document, drafts_key, Group.pinned_draft)
        if group.expanded:
            with Section(ui, "details"):
                draft_rows(ui, group, document, drafts_key, Group.visible_draft)
                revert_button(ui)
