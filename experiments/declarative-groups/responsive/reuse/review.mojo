from moxi import ColumnView, Component, Event, Rect
from moxi.authoring import HandlerHost, Screen, UI
from workspace import BREAKPOINT, DraftKey, scope_path
from review_surface import declare_notes, destination

comptime TOOLBAR = "review-actions"
comptime ACTIVE = "active-review"
comptime REFERENCE = "pinned-review"
comptime NEXT = "Next review"
comptime PIN = "Pin this review"
comptime UNPIN = "Unpin review"
comptime TITLE = 110000
comptime ACTIONS = 110001
comptime BODY = 110002
comptime CONTEXT = 110003
comptime DETAIL = 110004
comptime DRAWER = 110005
comptime REQUEST = 110006
comptime REQUEST_TEXT = 110007


def name(key: DraftKey) -> String:
    return "Atlas" if key == DraftKey.ATLAS else "Beacon"


struct ReviewQueue(Screen):
    var atlas: String
    var beacon: String
    var selected: DraftKey
    var held: DraftKey
    var pinned: Bool

    def __init__(out self):
        self.atlas = "Add an example."
        self.beacon = "Confirm the figures."
        self.selected = DraftKey.ATLAS
        self.held = DraftKey.ATLAS
        self.pinned = False

    def note(self, key: DraftKey) -> String:
        return self.atlas if key == DraftKey.ATLAS else self.beacon

    def save(mut self, var key: DraftKey, value: String):
        if key == DraftKey.ATLAS:
            self.atlas = value
        else:
            self.beacon = value

    def edit_active(mut self, value: String):
        self.save(self.selected, value)

    def edit_held(mut self, value: String):
        self.save(self.held, value)

    def advance(mut self):
        self.selected = DraftKey.BEACON if self.selected == DraftKey.ATLAS else DraftKey.ATLAS

    def toggle_pin(mut self):
        self.pinned = not self.pinned
        if self.pinned:
            self.held = self.selected

    def render(self, mut ui: UI[Self]):
        ui.begin_scope(TOOLBAR)
        ui.button(NEXT, Self.advance)
        ui.button(UNPIN if self.pinned else PIN, Self.toggle_pin)
        ui.end_scope()
        declare_notes(ui, self)


struct ReviewWorkspace(Component):
    var host: HandlerHost[ReviewQueue]

    def __init__(out self):
        self.host = HandlerHost(ReviewQueue())

    def build(self, bounds: Rect) -> ColumnView:
        var wide = bounds.width >= BREAKPOINT
        var view = ColumnView(bounds, 16, 10)
        view.add_label(TITLE, "Review queue", 32)
        _ = view.add_row(ACTIONS, 0, 40, 0, 8)
        if wide:
            _ = view.add_row(BODY, 0, 234, 0, 16)
            _ = view.add_column_to(BODY, DETAIL, 234, 8, 8)
            _ = view.add_column_to(BODY, CONTEXT, 234, 8, 8)
        else:
            _ = view.add_column(CONTEXT, 160, 8, 8)
            _ = view.add_column(DRAWER, 234, 8, 8)
        view.add_label_to(CONTEXT, REQUEST, name(self.host.root.selected) + " review request", 28)
        view.add_label_to(CONTEXT, REQUEST_TEXT, "Check the worked example." if self.host.root.selected == DraftKey.ATLAS else "Verify the totals in the table.", 24)
        var source = self.host.build(bounds)
        for i in range(source.child_count()):
            var node = source.child(i)
            var index = self.host.ui.index(node.id)
            if index >= 0:
                var path = self.host.ui.controls[index].path
                var parent = ACTIONS if path.startswith(scope_path(TOOLBAR) + "/") else destination(path, wide)
                if parent >= 0:
                    view.add_to(parent, node)
        view.layout()
        return view^

    def update(mut self, event: Event, view: ColumnView) -> Bool:
        return self.host.update(event, view)
