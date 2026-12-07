"""Responsive layout over real HandlerHost declarations and editor state."""
from moxi import App, ColumnView, Component, Event, Rect, TEXT_INPUT_VIEW_KIND
from moxi.authoring import HandlerHost, QueuedEvent, Screen, UI

comptime NAV_SCOPE = "navigation"
comptime MASTER_SCOPE = "drafts"
comptime PRIMARY_SCOPE = "primary-editor"
comptime DUPLICATE_SCOPE = "duplicate-editor"
comptime PRIMARY_LABEL = "Primary editor"
comptime DUPLICATE_LABEL = "Duplicate editor"
comptime SWITCH_LABEL = "Switch pane"
comptime MOVE_LABEL = "Move editor"
comptime DUPLICATE_ACTION_LABEL = "Toggle duplicate"
comptime ATLAS_LABEL = "Atlas notes"
comptime BEACON_LABEL = "Beacon notes"
comptime BREAKPOINT: Float32 = 760
comptime HEADER_ID = 100000
comptime STATUS_ID = 100001
comptime NAV_ID = 100002
comptime BODY_ID = 100003
comptime MASTER_ID = 100004
comptime DETAIL_ID = 100005
comptime FOOTER_ID = 100006


struct PaneChoice(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime MASTER = Self(0)
    comptime DETAIL = Self(1)
    def __init__(out self, value: Int):
        self.value = value
    def __eq__(self, other: Self) -> Bool:
        return self.value == other.value
    def __ne__(self, other: Self) -> Bool:
        return self.value != other.value


struct DraftKey(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime ATLAS = Self(0)
    comptime BEACON = Self(1)
    def __init__(out self, value: Int):
        self.value = value
    def __eq__(self, other: Self) -> Bool:
        return self.value == other.value
    def __ne__(self, other: Self) -> Bool:
        return self.value != other.value


def scope_path(scope: String) -> String:
    return "/k" + String(scope.byte_length()) + ":" + scope


struct Workspace(Screen):
    var atlas: String
    var beacon: String
    var selected: DraftKey
    var narrow_pane: PaneChoice
    var primary_pane: PaneChoice
    var duplicated: Bool

    def __init__(out self):
        self.atlas = "Atlas: keep the editor, change its place."
        self.beacon = "Beacon: a different document owns a new editor."
        self.selected = DraftKey.ATLAS
        self.narrow_pane = PaneChoice.DETAIL
        self.primary_pane = PaneChoice.DETAIL
        self.duplicated = False

    def text(self) -> String:
        return self.atlas if self.selected == DraftKey.ATLAS else self.beacon

    def set_text(mut self, text: String):
        if self.selected == DraftKey.ATLAS:
            self.atlas = text
        else:
            self.beacon = text

    def switch_pane(mut self):
        self.narrow_pane = PaneChoice.MASTER if self.narrow_pane == PaneChoice.DETAIL else PaneChoice.DETAIL

    def move_editor(mut self):
        self.primary_pane = PaneChoice.MASTER if self.primary_pane == PaneChoice.DETAIL else PaneChoice.DETAIL

    def toggle_duplicate(mut self):
        self.duplicated = not self.duplicated

    def select_atlas(mut self):
        self.selected = DraftKey.ATLAS
        self.narrow_pane = PaneChoice.DETAIL

    def select_beacon(mut self):
        self.selected = DraftKey.BEACON
        self.narrow_pane = PaneChoice.DETAIL

    def render(self, mut ui: UI[Self]):
        ui.begin_scope(NAV_SCOPE)
        ui.button(SWITCH_LABEL, Self.switch_pane)
        ui.button(MOVE_LABEL, Self.move_editor)
        ui.button(DUPLICATE_ACTION_LABEL, Self.toggle_duplicate)
        ui.end_scope()
        ui.begin_scope(MASTER_SCOPE)
        ui.label("DRAFTS")
        ui.button(ATLAS_LABEL, Self.select_atlas)
        ui.button(BEACON_LABEL, Self.select_beacon)
        ui.label("Choose a draft to open its detail.")
        ui.end_scope()
        # Layout never enters these paths. A document change does.
        ui.begin_scope(PRIMARY_SCOPE)
        ui.begin_scope(String(self.selected.value))
        ui.text_input(PRIMARY_LABEL, self.text(), Self.set_text)
        ui.label("Same editor after resize or move.")
        ui.end_scope()
        ui.end_scope()
        if self.duplicated:
            ui.begin_scope(DUPLICATE_SCOPE)
            ui.begin_scope(String(self.selected.value))
            ui.text_input(DUPLICATE_LABEL, self.text(), Self.set_text)
            ui.label("Shared text; own caret and IME.")
            ui.end_scope()
            ui.end_scope()


struct ResponsiveWorkspace(Component):
    """Experimental presentation adapter, not a new public authoring API.

    Hidden declarations stay mounted in HandlerHost. Only visible nodes enter
    the published view; App consequently drops focus when an editor is hidden.
    """
    var host: HandlerHost[Workspace]

    def __init__(out self):
        self.host = HandlerHost(Workspace())

    def is_in_scope(self, id: Int, scope: String) -> Bool:
        var index = self.host.ui.index(id)
        return index >= 0 and scope_path(scope) in self.host.ui.controls[index].path

    def editor_id(self, scope: String) -> Int:
        for control in self.host.ui.controls:
            if control.kind == TEXT_INPUT_VIEW_KIND and scope_path(scope) in control.path:
                return control.id
        return -1

    def build(self, bounds: Rect) -> ColumnView:
        var wide = bounds.width >= BREAKPOINT
        var model = self.host.root
        var show_master = wide or model.narrow_pane == PaneChoice.MASTER
        var show_detail = wide or model.narrow_pane == PaneChoice.DETAIL
        var view = ColumnView(bounds, 20, 12)
        view.add_label(HEADER_ID, "Moxi / a responsive workspace", 30)
        view.add_label(STATUS_ID, String("Wide / adjacent panes" if wide else "Narrow / one pane", "   |   ", ATLAS_LABEL if model.selected == DraftKey.ATLAS else BEACON_LABEL), 26)
        _ = view.add_row(NAV_ID, 0, 40, 0, 8)
        var body_height = max(Float32(330), bounds.height - 220)
        if wide:
            _ = view.add_row(BODY_ID, 0, body_height, 0, 18)
            _ = view.add_column_to(BODY_ID, MASTER_ID, body_height, 14, 12)
            view.set_fixed_width(MASTER_ID, 290)
            _ = view.add_column_to(BODY_ID, DETAIL_ID, body_height, 14, 12)
        else:
            _ = view.add_column(MASTER_ID if show_master else DETAIL_ID, body_height, 14, 12)
        var source = self.host.build(bounds)
        for i in range(source.child_count()):
            var node = source.child(i)
            if self.is_in_scope(node.id, NAV_SCOPE):
                view.add_to(NAV_ID, node)
            elif self.is_in_scope(node.id, MASTER_SCOPE):
                if show_master:
                    view.add_to(MASTER_ID, node)
            elif self.is_in_scope(node.id, PRIMARY_SCOPE):
                if wide:
                    view.add_to(MASTER_ID if model.primary_pane == PaneChoice.MASTER else DETAIL_ID, node)
                elif show_detail:
                    view.add_to(DETAIL_ID, node)
            elif self.is_in_scope(node.id, DUPLICATE_SCOPE):
                if wide:
                    view.add_to(DETAIL_ID if model.primary_pane == PaneChoice.MASTER else MASTER_ID, node)
                elif show_detail:
                    view.add_to(DETAIL_ID, node)
        view.add_label(FOOTER_ID, "Resize to move. Switch pane to hide.", 24)
        view.layout()
        return view^

    def update(mut self, event: Event, view: ColumnView) -> Bool:
        return self.host.update(event, view)

    def clipboard_copy(mut self, target: Int, view: ColumnView) -> String:
        return self.host.clipboard_copy(target, view)

    def clipboard_cut(mut self, target: Int, view: ColumnView) -> String:
        return self.host.clipboard_cut(target, view)

    def clipboard_paste(mut self, target: Int, text: String, view: ColumnView) -> Bool:
        return self.host.clipboard_paste(target, text, view)


def deliver_visible(mut app: App[ResponsiveWorkspace], packet: QueuedEvent) -> Bool:
    """Embedded hosts also need a presentation gate before App changes focus."""
    if not app.component.host.accepts(packet):
        return False
    for i in range(app.view.child_count()):
        if app.view.child(i).id == packet.event.target:
            return app.update(packet.event)
    return False
