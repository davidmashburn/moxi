"""The demo browser catalog: `DemoEntry` metadata and the `DemoCatalog` registry."""


from std.collections import List


from .scenarios import SCENARIO_NONE, canonical_scenarios
from .catalog_types import (
    DEMO_NOT_IMPLEMENTED_ID,
    DEMO_PAGE_NOT_IMPLEMENTED,
    DEMO_EDITORS_ID,
    DEMO_PAGE_EDITORS,
    DEMO_SHARED_ID,
    DEMO_PAGE_SHARED,
    DEMO_WORKSPACE_ID,
    DEMO_PAGE_WORKSPACE,
    _contains_insensitive,
    DEMO_ALIGNMENT_ID,
    DEMO_ANIMATION_ID,
    DEMO_CAPABILITY_WALKTHROUGH_ID,
    DEMO_CATEGORY_ALL,
    DEMO_CATEGORY_COMPONENTS,
    DEMO_CATEGORY_LAYOUT,
    DEMO_CATEGORY_PLOTTING,
    DEMO_CATEGORY_RENDERING,
    DEMO_CATEGORY_START,
    DEMO_CATEGORY_TEXT,
    DEMO_COMPOSED_ID,
    DEMO_CORETEXT_ID,
    DEMO_COUNTER_ID,
    DEMO_FORM_ID,
    DEMO_FORMULA_EDITOR_ID,
    DEMO_FRACTAL_ID,
    DEMO_HARFBUZZ_ID,
    DEMO_HELLO_COMPONENT_ID,
    DEMO_HELLO_WINDOW_ID,
    DEMO_INTERACTION_ID,
    DEMO_LIVE_SCRIPT_ID,
    DEMO_METAL_SCENE_ID,
    DEMO_METAL_WINDOW_ID,
    DEMO_NESTED_ID,
    DEMO_PAGE_ALIGNMENT,
    DEMO_PAGE_CAPABILITY_WALKTHROUGH,
    DEMO_PAGE_COMPOSED,
    DEMO_PAGE_COUNTER,
    DEMO_PAGE_FORM,
    DEMO_PAGE_FRACTAL,
    DEMO_PAGE_INTERACTION,
    DEMO_PAGE_LIVE_SCRIPT,
    DEMO_PAGE_NESTED,
    DEMO_PAGE_ROW,
    DEMO_PAGE_STATIC,
    DEMO_PAGE_SHOWCASE,
    DEMO_PAGE_THEME_SHOWCASE,
    DEMO_PAGE_WRAPPED,
    DEMO_PAGE_WX_STYLE,
    DEMO_PLOT_GALLERY_ID,
    DEMO_PLOT_ID,
    DEMO_PLOT_SVG_ID,
    DEMO_ROW_ID,
    DEMO_THEME_SHOWCASE_ID,
    DEMO_WRAPPED_ID,
    DEMO_WX_STYLE_ID,
)


struct DemoEntry(ImplicitlyCopyable):
    """Metadata for one runnable example in the browser catalog."""

    var id: Int
    var name: String
    var category: Int
    var summary: String
    var source: String
    var task: String
    var page_kind: Int
    var in_process: Bool
    var source_excerpt: String

    def __init__(
        out self,
        id: Int,
        name: String,
        category: Int,
        summary: String,
        source: String,
        task: String,
        page_kind: Int,
        in_process: Bool,
        source_excerpt: String,
    ):
        self.id = id
        self.name = name
        self.category = category
        self.summary = summary
        self.source = source
        self.task = task
        self.page_kind = page_kind
        self.in_process = in_process
        self.source_excerpt = source_excerpt

    def command(self) -> String:
        """Return the checked-in command that runs this entry."""
        return String("pixi run ", self.task)


struct DemoCatalog(ImplicitlyCopyable):
    """Static, inspectable inventory shared by browser and contract tests."""

    var entries: List[DemoEntry]

    def __init__(out self):
        self.entries = List[DemoEntry](capacity=28)
        self.entries.append(DemoEntry(
            DEMO_HELLO_WINDOW_ID,
            "Hello Window",
            DEMO_CATEGORY_START,
            "Resize the content area and read the bounds passed to build.",
            "src/moxi_demo/hello.mojo",
            "hello-window-demo",
            DEMO_PAGE_SHOWCASE,
            True,
            "struct HelloWindow(HostedComponentState):\n# …\n    def build(self, bounds: Rect) -> ColumnView:\n        var theme = Theme(light_tokens())\n        var view = ColumnView(bounds, 24.0, 8.0)\n        view.set_theme(theme)\n# …\n        # An embedded preview supplies its own bounds, even in a larger window.\n        view.add(LabelControl(2, String(Int(bounds.width), \" × \", Int(bounds.height), \" pt\"),\n            24.0, theme.label).node())\n# …\n        view.layout()\n        return view^",
        ))
        self.entries.append(DemoEntry(
            DEMO_HELLO_COMPONENT_ID,
            "Hello Component",
            DEMO_CATEGORY_START,
            "Build two greetings and map each local label into a different ID range.",
            "src/moxi_demo/hello.mojo",
            "component-demo",
            DEMO_PAGE_SHOWCASE,
            True,
            "struct HelloComponent(HostedComponentState):\n# …\n    def build(self, bounds: Rect) -> ColumnView:\n# …\n        var row = Rect(0.0, 0.0, bounds.width - 40.0, 60.0)\n        # Both greetings use local label 1. The offsets keep the mounted IDs\n        # distinct. These stateless children need no event routing.\n        view.add_component_view_to(-1, 2, Greeting(\"Ada\").build(row), 100, row.height)\n        view.add_component_view_to(-1, 3, Greeting(\"Lin\").build(row), 200, row.height)\n        view.layout()\n        return view^",
        ))
        self.entries.append(DemoEntry(
            DEMO_EDITORS_ID,
            "Editors",
            DEMO_CATEGORY_START,
            "Pin the first draft, reverse the list, then edit either copy.",
            "src/moxi_demo/authoring_examples/editors.mojo",
            "authoring-editors",
            DEMO_PAGE_EDITORS,
            True,
            "def pin_first(mut self):\n    if len(self.editors.entries):\n        self.pinned = self.editors.entries[0].key\n# …\ndef render_pin(self, mut ui: UI[Self]):\n    if self.pinned:\n        # Give the second field its own focus and selection. Both fields\n        # still route edits to the same model key after a reversal.\n        with KeyedScope(ui, \"pin\"):\n            for entry in self.editors.entries:\n                if entry.key == self.pinned.value():\n                    ui.label(\"Pinned draft\")\n                    ui.child(entry.value, None, Self.route_pin, key=entry.key)",
        ))
        self.entries.append(DemoEntry(
            DEMO_COUNTER_ID,
            "Counter",
            DEMO_CATEGORY_COMPONENTS,
            "Follow an Increment press from a bound method to the next count label.",
            "src/moxi_demo/authoring_examples/counter.mojo",
            "counter-demo",
            DEMO_PAGE_COUNTER,
            True,
            "struct Counter(Screen):\n    var count: Int\n# …\n    def increment(mut self):\n        self.count += 1\n\n    def render(self, mut ui: UI[Self]):\n        ui.label(\"Running total\")\n        ui.label(\"Count: \" + String(self.count))\n        ui.button(\"Increment\", Self.increment, role=RecipeRole.primary())",
        ))
        self.entries.append(DemoEntry(
            DEMO_FORM_ID,
            "Form",
            DEMO_CATEGORY_COMPONENTS,
            "Submit a name, then edit it again. The confirmation keeps the submitted value.",
            "src/moxi_demo/authoring_examples/form.mojo",
            "form-demo",
            DEMO_PAGE_FORM,
            True,
            "def change_name(mut self, name: String):\n    self.name = name\n\ndef submit(mut self):\n    # Empty names count too. Later edits leave this snapshot intact.\n    self.submitted_name = self.name\n    self.submissions += 1\n# …\n    ui.text_input(\"Name\", self.name, Self.change_name, hint=\"Enter your name\")\n    ui.button(canonical_form_submit_label(), Self.submit, role=RecipeRole.primary())",
        ))
        self.entries.append(DemoEntry(
            DEMO_SHARED_ID,
            "Shared document",
            DEMO_CATEGORY_COMPONENTS,
            "Apply one draft, then revert the other to the new shared title.",
            "src/moxi_demo/authoring_examples/shared.mojo",
            "authoring-shared",
            DEMO_PAGE_SHARED,
            True,
            "def is_dirty(self, document: Document) -> Bool:\n    # Applying a sibling can make this untouched draft dirty. Applying\n    # this draft next overwrites the saved title, even in that case.\n    return self.text != document.title\n\ndef apply(mut self, mut document: Document):\n    document.title = self.text\n\ndef revert(mut self, document: Document):\n    self.text = document.title",
        ))
        self.entries.append(DemoEntry(
            DEMO_WORKSPACE_ID,
            "Workspace",
            DEMO_CATEGORY_COMPONENTS,
            "Reverse groups, close the first one and check which drafts survive.",
            "src/moxi_demo/authoring_examples/workspace.mojo",
            "authoring-workspace",
            DEMO_PAGE_WORKSPACE,
            True,
            "def reverse_groups(mut self):\n    self.groups.entries.reverse()\n\ndef close_first_group(mut self):\n    if len(self.groups.entries) > 0:\n        self.groups.remove(self.groups.entries[0].key)\n# …\ndef route_groups(mut self, key: Int, action: Action[Keyed[Group], Document]):\n    if key == GROUPS:\n        action(self.groups, self.document)\n# …\n    ui.child(self.groups, self.document, Self.route_groups, key=GROUPS)",
        ))
        self.entries.append(DemoEntry(
            DEMO_NESTED_ID,
            "Nested Containers",
            DEMO_CATEGORY_COMPONENTS,
            "Type a name in the column, then select a button in the separate row.",
            "src/moxi_demo/nested.mojo",
            "nested-demo",
            DEMO_PAGE_NESTED,
            True,
            "var content = root.add_column(CONTENT_CONTAINER_ID, 150.0, 8.0, 6.0)\nroot.add_label_to(content, 11, \"Nested containers\", 28.0)\nvar input = TextInputControl(\n    NESTED_INPUT_ID,\n    self.input.text,\n    self.input.cursor,\n    self.input.anchor,\n    40.0,\n)\n# …\nroot.add_to(content, input.node())\n# …\nvar actions = root.add_row(ACTIONS_CONTAINER_ID, 0.0, 48.0, 8.0, 8.0)\n# …\nroot.add_button_to(actions, FIRST_ACTION_ID, first_text, 32.0)\nroot.add_button_to(actions, SECOND_ACTION_ID, second_text, 32.0)",
        ))
        self.entries.append(DemoEntry(
            DEMO_COMPOSED_ID,
            "Composed Components",
            DEMO_CATEGORY_COMPONENTS,
            "Mount a typed counter slot and route events back to its local controls.",
            "src/moxi_demo/composed.mojo",
            "composed-demo",
            DEMO_PAGE_COMPOSED,
            True,
            "    root.add_component_view_to(\n        -1,\n        COMPOSED_COUNTER_SLOT_ID,\n        self.counter.build(self.child_bounds(bounds)),\n        self.counter.id_offset,\n    )\n# …\ndef update(mut self, event: Event, view: ColumnView) -> Bool:\n    \"\"\"Give targeted events to the child while preserving parent ownership.\"\"\"\n    return self.counter.route(event, view)",
        ))
        self.entries.append(DemoEntry(
            DEMO_WX_STYLE_ID,
            "wxPython-style Showcase",
            DEMO_CATEGORY_COMPONENTS,
            "Request an agent reset and see why approval is a separate action.",
            "src/moxi_demo/wxstyle.mojo",
            "wx-style-demo",
            DEMO_PAGE_WX_STYLE,
            True,
            "var agent_reset = ButtonControl(WX_AGENT_RESET_BUTTON_ID, \"Agent reset\", 32.0)\nroot.add_to(approvals, agent_reset.node())\nroot.set_action(WX_AGENT_RESET_BUTTON_ID, WX_AGENT_RESET_ACTION)\nvar approve_reset = ButtonControl(WX_APPROVE_RESET_ID, \"Approve reset\", 32.0)\nroot.add_to(approvals, approve_reset.node())\nroot.set_action(WX_APPROVE_RESET_ID, WX_APPROVE_RESET_ACTION)\nroot.set_enabled(\n    WX_APPROVE_RESET_ID,\n    self.pending_agent_reset_request_id.count_codepoints() > 0,\n)",
        ))
        self.entries.append(DemoEntry(
            DEMO_THEME_SHOWCASE_ID,
            "Theme & Recipe Showcase",
            DEMO_CATEGORY_COMPONENTS,
            "Switch palettes while keeping the same text and control values.",
            "src/moxi_demo/theme_showcase.mojo",
            "theme-showcase-demo",
            DEMO_PAGE_THEME_SHOWCASE,
            True,
            "struct ThemeShowcaseState(HostedComponentState):\n# …\n    def current_tokens(self) -> ThemeTokens:\n        if self.theme_mode == THEME_LIGHT:\n            return light_tokens()\n        if self.theme_mode == THEME_ZINC:\n            return zinc_tokens()\n        if self.theme_mode == THEME_EMERALD:\n            return emerald_tokens()\n        return dark_tokens()\n# …\n    def build(self, bounds: Rect) -> ColumnView:\n        var tokens = self.current_tokens()\n        var theme = theme_from_tokens(tokens)",
        ))
        self.entries.append(DemoEntry(
            DEMO_INTERACTION_ID,
            "Collection & Interaction Lab",
            DEMO_CATEGORY_COMPONENTS,
            "Move a selected record by key, sort the table and open nested menus.",
            "src/moxi_demo/interaction_showcase.mojo",
            "interaction-showcase-demo",
            DEMO_PAGE_INTERACTION,
            True,
            "def _move_selected(mut self) -> Bool:\n    var source = self._selected_index()\n    var count = self.collection.item_count()\n# …\n    var key = self.collection.key_at(source)\n    self.reorder.reset()\n    if not self.reorder.begin(key, source, Point(0.0, 0.0), 1):\n        return False\n# …\n    var command = self.reorder.drop(1, destination)\n    if not command.changed:\n        return False\n    var applied = self.collection.reorder(\n        command.from_index,\n        command.to_index,\n    )",
        ))
        self.entries.append(DemoEntry(
            DEMO_LIVE_SCRIPT_ID,
            "Editable Live Component",
            DEMO_CATEGORY_COMPONENTS,
            "Change the line count and Run in the desktop playground. Portable builds share the scene and require a rebuild.",
            "examples/editable_showcase.mojo",
            "live-script-demo",
            DEMO_PAGE_LIVE_SCRIPT,
            True,
            "struct EditableShowcase(Component):\n# …\n    def build(self, bounds: Rect) -> ColumnView:\n        return build_editable_column(bounds, editable_desktop_body())\n\n    def scene(self, bounds: Rect) -> Scene:\n        _ = EDITABLE_CANVAS_ID\n        return editable_showcase_scene(bounds, EDITABLE_SCENE_BANNER, 22)",
        ))
        self.entries.append(DemoEntry(
            DEMO_CAPABILITY_WALKTHROUGH_ID,
            "Capability Bus Walkthrough",
            DEMO_CATEGORY_COMPONENTS,
            "Follow a reset request through approval, execution and replay protection.",
            "src/moxi_demo/capability_walkthrough.mojo",
            "capability-bus-demo",
            DEMO_PAGE_CAPABILITY_WALKTHROUGH,
            True,
            "var bus: CapabilityBus\n# …\n    var approval = self.bus.issue_approval(\n        invocation,\n        \"capability-walkthrough-confirmation\",\n    )\n    invocation.set_approval(approval)\n    var handler = self.reset_handler\n    var result = self.bus.invoke_handler(handler, invocation)\n    self.set_result_status(result)\n    if result.completed() and not result.replayed:\n        self.step = 0\n        self.pending_agent_reset_request_id = \"\"",
        ))
        self.entries.append(DemoEntry(
            DEMO_NOT_IMPLEMENTED_ID,
            "Not implemented pattern",
            DEMO_CATEGORY_COMPONENTS,
            "Swap one placeholder for a working counter, then hide and restore its state.",
            "src/moxi_demo/not_implemented_demo.mojo",
            "not-implemented-demo",
            DEMO_PAGE_NOT_IMPLEMENTED,
            True,
            "if event.is_activation() and event.target == PATTERN_HOST_BUTTON_ID:\n    self.host_clicks += 1\n    return True\nif event.is_activation() and event.target == PATTERN_REPLACE_BUTTON_ID:\n    self.show_implemented_counter = not self.show_implemented_counter\n    return True\nif self.show_implemented_counter:\n    return self.counter.route(event, view)\nreturn False",
        ))
        self.entries.append(DemoEntry(
            DEMO_ROW_ID,
            "Row Layout",
            DEMO_CATEGORY_LAYOUT,
            "Lay out two buttons with a fixed spacer and room to shrink.",
            "src/moxi_demo/row.mojo",
            "row-demo",
            DEMO_PAGE_ROW,
            True,
            "var previous = ButtonControl(PREVIOUS_BUTTON_ID, previous_text, 44.0)\nrow.add(previous.node())\nrow.add_spacer(2, 32.0)\nvar next = ButtonControl(NEXT_BUTTON_ID, next_text, 44.0)\nrow.add(next.node())\n# Share the remaining width after padding, two gaps and the fixed spacer.\nvar width = min(Float32(140), max(Float32(0), (bounds.width - 112) / 2))\nrow.set_preferred_width(PREVIOUS_BUTTON_ID, width)\nrow.set_preferred_width(NEXT_BUTTON_ID, width)\nrow.layout()\nreturn row^",
        ))
        self.entries.append(DemoEntry(
            DEMO_ALIGNMENT_ID,
            "Alignment",
            DEMO_CATEGORY_LAYOUT,
            "Move the column contents horizontally while keeping them vertically centered.",
            "src/moxi_demo/alignment.mojo",
            "alignment-demo",
            DEMO_PAGE_ALIGNMENT,
            True,
            "column.set_main_alignment(JUSTIFY_CENTER)\n# Hold vertical centering fixed so the selected horizontal alignment\n# can be compared at the same window size.\nvar alignment = ALIGN_CENTER\nif self.selected == START_BUTTON_ID:\n    alignment = ALIGN_START\nelif self.selected == END_BUTTON_ID:\n    alignment = ALIGN_END\ncolumn.set_cross_alignment(alignment)\ncolumn.layout()\nreturn column^",
        ))
        self.entries.append(DemoEntry(
            DEMO_WRAPPED_ID,
            "Wrapped Text",
            DEMO_CATEGORY_LAYOUT,
            "Narrow the text area to see the estimated wrapped height grow.",
            "src/moxi_demo/wrapped.mojo",
            "wrapped-text-demo",
            DEMO_PAGE_WRAPPED,
            True,
            "var body_width = bounds.width - 64.0\nif body_width < 0.0:\n    body_width = 0.0\ncolumn.set_preferred_width(WRAPPED_BODY_ID, body_width)\ncolumn.set_wrap(WRAPPED_BODY_ID)\ncolumn.set_intrinsic_height(WRAPPED_BODY_ID)\ncolumn.layout()\nreturn column^",
        ))
        self.entries.append(DemoEntry(
            DEMO_ANIMATION_ID,
            "Animation & Invalidation",
            DEMO_CATEGORY_LAYOUT,
            "Follow the frame clock through an eased animation and restart it.",
            "src/moxi_demo/animation_demo.mojo",
            "animation-demo",
            DEMO_PAGE_SHOWCASE,
            True,
            "def _apply_frame_tick(mut self, dt: Float32) -> Bool:\n    if self.animation.finished():\n        self.animation.restart()\n    _ = self.animation.advance(dt)\n    self.frame_count += 1\n    return True\n# …\n    if event.kind == FRAME_TICK_KIND:\n        if event.delta_seconds <= 0.0:\n            return True\n        return self._apply_frame_tick(event.delta_seconds)",
        ))
        self.entries.append(DemoEntry(
            DEMO_PLOT_ID,
            "Plot Scene",
            DEMO_CATEGORY_PLOTTING,
            "Select points in the preview. The hosted lesson draws a static plot.",
            "src/moxi_demo/plot_catalog.mojo",
            "plot-demo",
            DEMO_PAGE_SHOWCASE,
            True,
            "def build(self, bounds: Rect) -> ColumnView:\n    return build_plot_scene_column(bounds)\n\ndef scene(mut self, bounds: Rect, canvas_id: Int) -> Scene:\n    _ = canvas_id\n    return plot_scene_for_bounds(bounds)\n\ndef update(mut self, event: Event, view: ColumnView) -> Bool:\n    _ = event\n    _ = view\n    return False",
        ))
        self.entries.append(DemoEntry(
            DEMO_PLOT_GALLERY_ID,
            "Plot Gallery",
            DEMO_CATEGORY_PLOTTING,
            "Explore one telemetry chart here or six panels in the hosted gallery.",
            "src/moxi_demo/plot_catalog.mojo",
            "plot-gallery",
            DEMO_PAGE_SHOWCASE,
            True,
            "if self.panel == PlotGalleryPanel.TELEMETRY:\n    self.telemetry.set_bounds(_plot_gallery_canvas_local(canvas))\n    var changed = self.telemetry.dispatch(local_event)\n    if changed:\n        self.link_ready = False\n    return changed\nif self.panel == PlotGalleryPanel.LINKED:\n    if not self.link_ready:\n        apply_linked_selection(\n            self.telemetry, self.linked, self.data\n        )\n        self.link_ready = True\n    self.linked.set_bounds(_plot_gallery_canvas_local(canvas))\n    return self.linked.dispatch(local_event)",
        ))
        self.entries.append(DemoEntry(
            DEMO_PLOT_SVG_ID,
            "Plot SVG Export",
            DEMO_CATEGORY_PLOTTING,
            "Preview the scene here. The hosted lesson can export it as SVG.",
            "src/moxi_demo/plot_catalog.mojo",
            "plot-svg",
            DEMO_PAGE_SHOWCASE,
            True,
            "    var renderer_scene = plot_svg_scene_for_bounds(canvas)\n    var renderer = SvgSceneRenderer(\n        Int(canvas.width), Int(canvas.height)\n    )\n    renderer.render_scene(renderer_scene)\n    self.export_markup = renderer.markup()\n# …\nif not offer_hosted_file_export(\n    \"moxi-plot-export.svg\",\n    \"image/svg+xml\",\n    self.export_markup,\n):\n    self.export_status_line = \"Export already in progress\"\n    return True\nreturn True",
        ))
        self.entries.append(DemoEntry(
            DEMO_FRACTAL_ID,
            "Interactive Line Fractal",
            DEMO_CATEGORY_PLOTTING,
            "Drag the generator and watch the plot refine in time-bounded batches.",
            "src/moxi_fractal/fractal.mojo",
            "interactive-fractal-demo",
            DEMO_PAGE_FRACTAL,
            True,
            "def advance_frame(mut self, nanoseconds: Int = 4_000_000) -> Bool:\n    \"\"\"Use the frame's time allowance instead of throttling leaf count.\"\"\"\n    if self.cursor.finished:\n        return False\n    var started = perf_counter_ns()\n    var changed = False\n    while True:\n        changed = self.advance_render(64) or changed\n        if self.cursor.finished or perf_counter_ns() - started >= max(nanoseconds, 0):\n            break\n    return changed",
        ))
        self.entries.append(DemoEntry(
            DEMO_METAL_SCENE_ID,
            "Metal Scene",
            DEMO_CATEGORY_RENDERING,
            "Preview vector lines here. The hosted lesson reports Metal metrics when available.",
            "src/moxi_demo/metal_catalog.mojo",
            "metal-demo",
            DEMO_PAGE_SHOWCASE,
            True,
            "presenter.present(scene, bounds, fill)\nvar ready, frames, vertices, checksum = presenter.metrics()\nif ready != 0:\n    self.metrics_note = (\n        \"Metal ready · frames \"\n        + String(frames)\n        + \" · vertices \"\n        + String(vertices)\n        + \" · checksum \"\n        + String(checksum)\n    )\nelse:\n    self.metrics_note = \"Metal unavailable (vector fallback)\"",
        ))
        self.entries.append(DemoEntry(
            DEMO_METAL_WINDOW_ID,
            "Metal Window",
            DEMO_CATEGORY_RENDERING,
            "Preview a line scene here. Drop ripples in the hosted Metal window.",
            "src/moxi_demo/ripple_app.mojo",
            "metal-window-demo",
            DEMO_PAGE_SHOWCASE,
            True,
            "def frame[C: Canvas](mut self, mut canvas: C, bounds: Rect, dt: Float32) -> Bool:\n    self.bounds = Self.tank_bounds(bounds)\n    var basin = self.tank.basin(self.bounds)\n    var down = self.touch_id != NO_TOUCH\n    if basin.width > 1 and basin.height > 1:\n        self.tank.advance(self.bounds, self.pointer, down, dt)\n    self.draw(canvas, bounds)\n    return down or self.tank.active()",
        ))
        self.entries.append(DemoEntry(
            DEMO_CORETEXT_ID,
            "CoreText Shaping",
            DEMO_CATEGORY_TEXT,
            "See a portable width estimate here. The hosted lesson uses CoreText when available.",
            "src/moxi_demo/text_shaping_inspection.mojo",
            "text-demo",
            DEMO_PAGE_SHOWCASE,
            True,
            "var sample = canonical_text_coretext_fixture()\nvar inspection = inspect_system_text(\n    sample,\n    default_label_style(),\n    0.0,\n    CORETEXT_LESSON_DIRECTION,\n)\n# …\ncolumn.add_label(\n    SHAPING_DETAIL_ID,\n    format_coretext_lesson_summary(inspection[0], inspection[1]),\n    0.0,\n)\n# …\ncolumn.add_label(4, sample, 0.0)",
        ))
        self.entries.append(DemoEntry(
            DEMO_HARFBUZZ_ID,
            "HarfBuzz Shaping",
            DEMO_CATEGORY_TEXT,
            "See portable glyph counts here. The hosted lesson uses HarfBuzz when available.",
            "src/moxi_demo/text_shaping_inspection.mojo",
            "harfbuzz-demo",
            DEMO_PAGE_SHOWCASE,
            True,
            "var sample = harfbuzz_lesson_sample()\nvar inspection = inspect_harfbuzz_sample(sample)\n# …\ncolumn.add_label(\n    SHAPING_DETAIL_ID,\n    format_harfbuzz_lesson_summary(inspection[0], inspection[1]),\n    0.0,\n)\n# …\ncolumn.add_label(4, sample, 0.0)",
        ))

        self.entries.append(DemoEntry(
            DEMO_FORMULA_EDITOR_ID,
            "Formula Editor",
            DEMO_CATEGORY_TEXT,
            "Edit either axis label and correct invalid notation without losing the other draft.",
            "src/moxi_demo/formula_catalog.mojo",
            "formula-editor-demo",
            DEMO_PAGE_STATIC,
            False,
            "def build(self, bounds: Rect) -> ColumnView:\n    comptime if not HAS_MATH_TYPESETTING:\n        var column = ColumnView(bounds, 18, 8)\n        column.add_label(1, \"Plot axis labels · source editor\", 32)\n        column.add_label(2, \"X axis\" if self.x_source.valid else \"Check X axis notation\", 22)\n        column.add_text_input(X_SOURCE, self.x_source.raw, 44)\n        column.set_accessibility_label(X_SOURCE, \"X axis notation\")\n        column.add_label(3, \"Y axis\" if self.y_source.valid else \"Check Y axis notation\", 22)\n        column.add_text_input(Y_SOURCE, self.y_source.raw, 44)\n        column.set_accessibility_label(Y_SOURCE, \"Y axis notation\")",
        ))

    def __init__(out self, *, copy: Self):
        # Component state is value-copyable; copies own independent metadata.
        self.entries = copy.entries.copy()

    def count(self) -> Int:
        return len(self.entries)

    def entry(self, index: Int) -> DemoEntry:
        return self.entries[index]

    def scenario_id_for(self, index: Int) -> Int:
        """Return the canonical scenario id backing a catalog entry."""
        if index < 0 or index >= len(self.entries):
            return SCENARIO_NONE
        var item = self.entries[index]
        var registry = canonical_scenarios()
        for scenario_index in range(registry.count()):
            var scenario = registry.entry(scenario_index)
            # Tasks identify runnable scenarios; source may point to a shared
            # lesson model instead of the standalone entrypoint.
            if scenario.task == item.task:
                return scenario.id
        return SCENARIO_NONE

    def index_for_id(self, id: Int) -> Int:
        for index in range(len(self.entries)):
            if self.entries[index].id == id:
                return index
        return -1

    def matches(self, index: Int, query: String, category: Int) -> Bool:
        var item = self.entries[index]
        if category != DEMO_CATEGORY_ALL and item.category != category:
            return False
        return (
            _contains_insensitive(item.name, query)
            or _contains_insensitive(item.summary, query)
            or _contains_insensitive(item.source, query)
            or _contains_insensitive(item.task, query)
        )

    def visible_count(self, query: String, category: Int) -> Int:
        var result = 0
        for index in range(len(self.entries)):
            if self.matches(index, query, category):
                result += 1
        return result

