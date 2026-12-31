"""Smoke test compiled against the installed distributable package."""

from moxi import test_check
from moxi_plot import PlotDataTable, PlotSpec
from moxi_plot.plot_spec import plot_from_spec
from moxi_plot.plot_spec_types import PlotLayoutVersion
from moxi_plot.plot_marks import PLOT_PIE
from moxi_plot.plot_point import PlotGlyphKind
from moxi import ScenePathStorage
from moxi import (
    App,
    BACKEND_MACOS_APPKIT,
    CanvasSceneRenderer,
    CheckboxControl,
    Color,
    ColumnView,
    Component,
    ComponentSlot,
    Event,
    CapabilityBus,
    CapabilityDescriptor,
    CapabilityInvocation,
    CALLER_AGENT,
    Rect,
    ROLE_CONTAINER,
    ROLE_BUTTON,
    ROLE_CHECKBOX,
    ROLE_TEXT_INPUT,
    TestRenderer,
    Scene,
    SoftwareSceneRenderer,
    backend_capabilities,
    TextInputState,
    make_row,
    measure_text,
    measure_text_wrapped,
    moxi_version,
)


struct InstalledForm(Component):
    var title: String

    def __init__(out self):
        self.title = "Installed form"

    def build(self, bounds: Rect) -> ColumnView:
        var column = ColumnView(bounds, 8.0, 4.0)
        column.add_label(1, self.title, 24.0)
        column.add_text_input(2, "Name", 32.0)
        column.add(CheckboxControl(3, "Subscribe", True, 24.0).node())
        column.add_button(4, "Submit", 32.0)
        column.layout()
        return column^

    def update(mut self, event: Event, view: ColumnView) -> Bool:
        return False


def main() raises:
    test_check(moxi_version() == "0.6.0")

    var installed_plot_table = PlotDataTable()
    var installed_plot_spec = PlotSpec()
    test_check(installed_plot_table.row_count() == 0)
    test_check(installed_plot_spec.valid)
    _ = installed_plot_table.append_with_key(17, 0, 2)
    _ = installed_plot_table.append_with_key(41, 1, 3)
    _ = installed_plot_spec.add_catalog_mark(PLOT_PIE, "Installed specialized pie")
    installed_plot_spec.layers[0].layout_version = PlotLayoutVersion.SPECIALIZED
    test_check(installed_plot_spec.validate_data(installed_plot_table))
    var installed_plot = plot_from_spec(installed_plot_spec, installed_plot_table, Rect(0,0,640,480))
    test_check(installed_plot.series[0].points[0].glyph.value == PlotGlyphKind.POLYGON.value)
    test_check(len(installed_plot.series[0].points[0].vertices) > 16)
    test_check(installed_plot.series[0].points[0].source_keys[0] == 17)
    var installed_scene = installed_plot.build_scene()
    var extended_found = False
    for i in range(installed_scene.count()):
        extended_found = extended_found or installed_scene.command(i).typed_path.storage.value == ScenePathStorage.EXTENDED.value
    test_check(extended_found)

    var editing = TextInputState("package")
    test_check(editing.select_all())
    test_check(editing.selected_text() == "package")
    test_check(editing.copy_selection())

    var row = make_row(Rect(0.0, 0.0, 240.0, 80.0), 8.0, 4.0)
    row.add_button(1, "Installed", 32.0)
    row.layout()
    test_check(row.child(0).bounds.width == 224.0)

    var bounds = Rect(0.0, 0.0, 320.0, 220.0)
    var form = App[InstalledForm](InstalledForm(), bounds)
    var semantics = form.accessibility()
    test_check(semantics.node(1).id == 2)
    test_check(semantics.node(1).role == ROLE_TEXT_INPUT)
    test_check(semantics.node(2).role == ROLE_CHECKBOX)
    test_check(semantics.node(3).role == ROLE_BUTTON)
    test_check(measure_text("package", form.view.child(0).style).width > 0.0)
    var wrapped = measure_text_wrapped(
        "package consumer wrapping",
        form.view.child(0).style,
        80.0,
    )
    test_check(wrapped.line_count > 1)

    var checkbox = CheckboxControl(90, "Installed checkbox", True, 24.0)
    test_check(checkbox.node().semantics.role == ROLE_CHECKBOX)
    var caps = backend_capabilities(BACKEND_MACOS_APPKIT)
    test_check(caps.text_shaping)
    var bus = CapabilityBus()
    _ = bus.register(CapabilityDescriptor("package.read", "Read package state"))
    var request = CapabilityInvocation("package-1", "package.read", CALLER_AGENT)
    var authorization = bus.authorize(request)
    test_check(authorization.ok())
    test_check(not authorization.executed)

    var composed = ColumnView(bounds, 0.0, 0.0)
    var slot = ComponentSlot(InstalledForm(), 10, 1000)
    slot.mount(composed, -1, bounds)
    test_check(composed.child(0).semantics.role == ROLE_CONTAINER)
    test_check(composed.child(1).id == slot.namespaced_id(1))

    var renderer = TestRenderer()
    form.render(renderer)
    # The surface and four controls each emit one command.
    test_check(renderer.count() == 5)

    var scene = Scene()
    scene.append_rect(1, Rect(0.0, 0.0, 8.0, 8.0), Color(1.0, 0.0, 0.0, 1.0))
    var software = SoftwareSceneRenderer(12, 12)
    software.render_scene(scene)
    test_check(software.pixel(2, 2).red > 0.5)
    var canvas = CanvasSceneRenderer(12, 12)
    canvas.render_scene(scene)
    test_check(canvas.pixel(2, 2).red > 0.5)
    print("Moxi package consumer passed")
