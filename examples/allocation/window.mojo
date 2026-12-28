from model import Branch, Workbench, positions
from moxi import App, ColumnView, Component, Event, LABEL_KIND, Rect, WindowConfig
from moxi.authoring import HandlerHost
from moxi.desktop import DesktopWindow, DesktopRenderer


@fieldwise_init
struct AllocationWindow(Component):
    var host: HandlerHost[Workbench]

    def build(self, bounds: Rect) -> ColumnView:
        var view = self.host.build(bounds)
        # Keep the full comparison in accessibility labels. Only shorten the
        # visible header and its three rows, never the editable decision text.
        if bounds.width < 720:
            ref model = self.host.root
            view.children[0].text = "Orchard Commons  /  Fictional allocation"
            view.children[1].text = String(model.supply) + " plots  /  Remaining plots become gardens"
            var goals = model.goals
            view.children[2].text = "Minimums: Fern " + String(goals.gardens) + " gardens / Ash " + String(goals.grove) + " grove / Pip " + String(goals.play) + " play"
            for i in range(3):
                var branch = Branch(i)
                var uses = model.allocation(branch)
                var counts = String(uses.gardens) + "/" + String(uses.grove) + "/" + String(uses.play)
                var outcomes = positions(uses, goals, " · ")
                view.children[3 + i].text = branch.name() + "  " + counts + " | " + outcomes
        # Reserve space for the largest page (ten labels, six controls)
        # so that promoting a decision does not move the preceding buttons.
        if bounds.height < 600:
            view.layout_spec.padding = 6
            var label_height = Float32(18)
            var control_height = Float32(25)
            var free = bounds.height - 2 * view.layout_spec.padding - 10 * label_height - 6 * control_height
            view.layout_spec.spacing = max(Float32(1), min(view.layout_spec.spacing, free / 15))
            for i in range(len(view.children)):
                ref node = view.children[i]
                node.preferred_height = label_height if node.kind == LABEL_KIND else control_height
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


comptime AllocationApp = App[AllocationWindow]


def open_window(mut window: DesktopWindow) raises -> AllocationApp:
    var config = WindowConfig("Orchard Commons | Plot allocation", 760, 690)
    config.set_min_size(420, 360)
    window.open(config)
    var size = window.size()
    return App(AllocationWindow(HandlerHost(Workbench())), Rect(0, 0, size.width, size.height))


def main() raises:
    var window = DesktopWindow()
    var app = open_window(window)
    var renderer = DesktopRenderer()
    app.run(window, renderer)
