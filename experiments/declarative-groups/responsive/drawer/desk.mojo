from moxi import ColumnView, Component, Event, Rect
from moxi.authoring import HandlerHost, Screen, UI
from workspace import Workspace, PaneChoice, BREAKPOINT, MASTER_SCOPE, ATLAS_LABEL, BEACON_LABEL, scope_path
from drawer_surface import declare_editors, destination

comptime NAV = "drawer-navigation"
comptime PIN = "Pin copy"
comptime UNPIN = "Unpin copy"
comptime CLOSE = "Close drawer"
comptime OPEN = "Open drawer"
comptime TITLE = 100000
comptime NAV_ROW = 100001
comptime BODY = 100002
comptime MASTER = 100003
comptime DETAIL = 100004
comptime DRAWER = 100005
comptime PINNED = 100006
comptime EDGE = 100007
comptime PIN_NAV = "pin-action"


@fieldwise_init
struct Desk(Screen):
    var draft: Workspace

    def edit(mut self, value: String):
        self.draft.set_text(value)

    def toggle_pin(mut self):
        self.draft.toggle_duplicate()

    def toggle_drawer(mut self):
        self.draft.switch_pane()

    def select_atlas(mut self):
        self.draft.select_atlas()

    def select_beacon(mut self):
        self.draft.select_beacon()

    def render(self, mut ui: UI[Self]):
        ui.begin_scope(PIN_NAV)
        ui.button(UNPIN if self.draft.duplicated else PIN, Self.toggle_pin)
        ui.end_scope()
        ui.begin_scope(NAV)
        ui.button(CLOSE if self.draft.narrow_pane == PaneChoice.DETAIL else OPEN, Self.toggle_drawer)
        ui.end_scope()
        ui.begin_scope(MASTER_SCOPE)
        ui.label("Drafts")
        ui.button(ATLAS_LABEL, Self.select_atlas)
        ui.button(BEACON_LABEL, Self.select_beacon)
        ui.end_scope()
        declare_editors(ui, self)


struct DrawerWorkspace(Component):
    var host: HandlerHost[Desk]

    def __init__(out self):
        self.host = HandlerHost(Desk(Workspace()))

    def build(self, bounds: Rect) -> ColumnView:
        var wide = bounds.width >= BREAKPOINT
        var opened = self.host.root.draft.narrow_pane == PaneChoice.DETAIL
        var visible = wide or opened
        var pinned = self.host.root.draft.duplicated
        var view = ColumnView(bounds, 16, 10)
        view.add_label(TITLE, "Draft workspace", 32)
        _ = view.add_row(NAV_ROW, 0, 40, 0, 8)
        var available = max(Float32(260), bounds.height - 156)
        if wide:
            _ = view.add_row(BODY, 0, available, 0, 10)
            _ = view.add_column_to(BODY, MASTER, available, 8, 8)
            view.set_fixed_width(MASTER, 140)
        else:
            _ = view.add_column(MASTER, available - 146 if opened else available, 8, 8)
        if visible:
            var panel = DETAIL if wide else DRAWER
            if not wide:
                view.add_label(EDGE, "Editor drawer", 22)
                _ = view.add_row(BODY, 0, 112, 0, 8)
            _ = view.add_column_to(BODY, panel, 112, 8, 8)
            if pinned:
                _ = view.add_column_to(BODY, PINNED, 112, 8, 8)
        var source = self.host.build(bounds)
        for i in range(source.child_count()):
            var node = source.child(i)
            var index = self.host.ui.index(node.id)
            if index < 0:
                continue
            var path = self.host.ui.controls[index].path
            if path.startswith(scope_path(PIN_NAV) + "/") or (not wide and path.startswith(scope_path(NAV) + "/")):
                view.add_to(NAV_ROW, node)
            elif path.startswith(scope_path(MASTER_SCOPE) + "/"):
                view.add_to(MASTER, node)
            elif visible:
                var parent = destination(path, wide)
                if parent >= 0:
                    view.add_to(parent, node)
        view.layout()
        return view^

    def update(mut self, event: Event, view: ColumnView) -> Bool:
        return self.host.update(event, view)
