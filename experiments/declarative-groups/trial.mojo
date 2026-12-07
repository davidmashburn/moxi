"""Shared model and action routes for all authoring surfaces."""
from moxi.authoring import Action, Keyed, Pane, Screen, UI
from moxi_demo.authoring_examples.shared import Document, Draft
from surface import render_group

comptime GROUPS = 1
comptime DRAFTS = 2


struct Group(Pane):
    comptime Context = Document
    var expanded: Bool
    var dirty_only: Bool
    var pinned_key: Int
    var name: String
    var drafts: Keyed[Draft]

    def __init__(out self, name: String):
        self.expanded = True
        self.dirty_only = False
        self.pinned_key = 1
        self.name = name
        self.drafts = Keyed[Draft]()
        _ = self.drafts.append(Draft(name + " first"))
        _ = self.drafts.append(Draft(name + " second"))

    def toggle_details(mut self, mut document: Document):
        self.expanded = not self.expanded

    def toggle_filter(mut self, mut document: Document):
        self.dirty_only = not self.dirty_only

    def pin_next(mut self, mut document: Document):
        var count = len(self.drafts.entries)
        if count == 0:
            return
        for i in range(count):
            if self.drafts.entries[i].key == self.pinned_key:
                self.pinned_key = self.drafts.entries[(i + 1) % count].key
                return
        self.pinned_key = self.drafts.entries[0].key

    def pinned_draft(self, key: Int, draft: Draft, document: Document) -> Bool:
        return key == self.pinned_key

    def visible_draft(self, key: Int, draft: Draft, document: Document) -> Bool:
        return not self.dirty_only or draft.is_dirty(document)

    def route_draft(mut self, mut document: Document, key: Int, action: Action[Draft, Document]):
        self.drafts.route(document, key, action)

    def reverse_drafts(mut self, mut document: Document):
        self.drafts.entries.reverse()

    def revert_group(mut self, mut document: Document):
        for ref entry in self.drafts.entries:
            entry.value.revert(document)

    def render(self, mut ui: UI[Self, Document], document: Document):
        render_group(ui, self, document, DRAFTS)


struct Workspace(Screen):
    var groups: Keyed[Group]
    var document: Document

    def __init__(out self):
        self.groups = Keyed[Group]()
        self.document = Document()
        _ = self.groups.append(Group("Alpha"))
        _ = self.groups.append(Group("Beta"))

    def reverse_groups(mut self):
        self.groups.entries.reverse()

    def route_groups(mut self, key: Int, action: Action[Keyed[Group], Document]):
        if key == GROUPS:
            action(self.groups, self.document)

    def render(self, mut ui: UI[Self]):
        ui.button("Reverse groups", Self.reverse_groups)
        ui.child(self.groups, self.document, Self.route_groups, key=GROUPS)
