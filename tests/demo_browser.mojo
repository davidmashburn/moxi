"""Headless contract test for the wxPython-style demo browser."""

from moxi.scene import SCENE_BITMAP

from moxi_fractal import FRACTAL_CANVAS_ID, FRACTAL_SCROLL_ID
from moxi import (
    ACTION_PRESS,
    App,
    ClickEvent,
    DRAG_BEGIN_KIND,
    DRAG_UPDATE_KIND,
    DROP_KIND,
    Event,
    KEY_BACKSPACE,
    KEY_ESCAPE,
    KeyEvent,
    MOD_SHIFT,
    PANEL_KIND,
    PointerEvent,
    POINTER_DOWN_KIND,
    POINTER_MOVE_KIND,
    POINTER_UP_KIND,
    Point,
    Rect,
    ScrollEvent,
    SCROLLBAR_KIND,
    SCENE_ROUNDED_RECT,
    TextInputEvent,
    ActionEvent,
    test_check,
)
from moxi_demo import LIVE_SCRIPT_CANVAS_ID, WX_TITLE_ID
from moxi_demo.demo_browser import DEMO_STORY_CODE_ID, DEMO_STORY_CODE_HINT_ID
from moxi_demo import (
    CAPABILITY_WALKTHROUGH_AGENT_RESET_ID,
    CAPABILITY_WALKTHROUGH_APPROVE_ID,
    CAPABILITY_WALKTHROUGH_NEXT_ID,
    CAPABILITY_WALKTHROUGH_STATUS_ID,
    CapabilityWalkthroughState,
    INTERACTION_SHOWCASE_CANVAS_ID,
    INTERACTION_SHOWCASE_DIALOG_ID,
    INTERACTION_SHOWCASE_MENU_ID,
    INTERACTION_SHOWCASE_MOVE_ID,
    INTERACTION_SHOWCASE_RESET_ID,
    INTERACTION_SHOWCASE_SELECT_NEXT_ID,
    INTERACTION_SHOWCASE_SORT_ID,
    INTERACTION_SHOWCASE_TREE_ID,
    DEMO_CATEGORY_ALL,
    DEMO_CATEGORY_BUTTON_BASE,
    DEMO_CATEGORY_PLOTTING,
    DEMO_CAPABILITY_WALKTHROUGH_ID,
    DEMO_COUNTER_ID,
    DEMO_COUNTER_ID_OFFSET,
    DEMO_RESET_BUTTON_ID,
    DEMO_CLEAR_SEARCH_ID,
    DEMO_CONTENT_PORTAL_ID,
    DEMO_ENTRY_VIEW_BASE,
    DEMO_EMPTY_CLEAR_ID,
    DEMO_STORY_SPLIT_ID,
    DEMO_STORY_CODE_TEXT_ID,
    DEMO_FRACTAL_ID,
    DEMO_FRACTAL_ID_OFFSET,
    DEMO_HEADER_KICKER_ID,
    DEMO_INTERACTION_ID,
    DEMO_INTERACTION_ID_OFFSET,
    DEMO_LIVE_SCRIPT_ID,
    DEMO_LIVE_SCRIPT_ID_OFFSET,
    DEMO_THEME_SHOWCASE_ID,
    DEMO_THEME_SHOWCASE_ID_OFFSET,
    DEMO_THEME_SHOWCASE_SLOT_ID,
    DEMO_NAV_FILTER_LABEL_ID,
    DEMO_PLOT_ID,
    DEMO_FORMULA_EDITOR_ID,
    DEMO_PLOT_GALLERY_ID,
    DEMO_PLOT_SVG_ID,
    DEMO_NAV_PORTAL_ID,
    DEMO_NAV_TREE_ID,
    DEMO_RUN_BUTTON_ID,
    DEMO_SEARCH_ID,
    DEMO_SHOWCASE_ID_OFFSET,
    DEMO_SOURCE_TEXT_ID,
    DEMO_TAB_DEMO,
    DEMO_TAB_DEMO_ID,
    DEMO_TAB_SOURCE,
    DEMO_TAB_SOURCE_ID,
    DEMO_WX_STYLE_ID,
    DEMO_WX_STYLE_ID_OFFSET,
    DEMO_CAPABILITY_WALKTHROUGH_ID_OFFSET,
    DemoBrowserState,
    DemoCatalog,
    SHOWCASE_CANVAS_ID,
    SHOWCASE_PLOT_CLEAR_SELECTION_ID,
    SHOWCASE_PLOT_STREAM_ID,
    SHOWCASE_PLOT_TOGGLE_MARKS_ID,
    SHOWCASE_PLOT,
)
from moxi_demo.wxstyle import WX_PANEL_ID
from moxi_demo.demo_browser import (
    DEMO_CATEGORY_ROW_TWO_ID, DEMO_STORY_PREVIEW_ID,
)


def action(target: Int) -> Event:
    var event = Event(ActionEvent(ACTION_PRESS))
    event.set_target(target)
    return event


def main() raises:
    var catalog = DemoCatalog()
    test_check(catalog.count() == 28)
    test_check(catalog.visible_count("plot", DEMO_CATEGORY_ALL) == 4)
    test_check(catalog.visible_count("PLOT", DEMO_CATEGORY_ALL) == 4)
    test_check(catalog.visible_count("", DEMO_CATEGORY_PLOTTING) == 4)
    test_check(catalog.entry(0).source == "src/moxi_demo/hello.mojo")
    # The browser's source panels must teach Component construction directly;
    # a mode selector is not a substitute for the example's build code.
    for index in range(catalog.count()):
        test_check("SHOWCASE_" not in catalog.entry(index).source_excerpt)
    test_check("struct HelloWindow(HostedComponentState)" in catalog.entry(0).source_excerpt)
    test_check("def build" in catalog.entry(0).source_excerpt)
    var walkthrough_index = catalog.index_for_id(DEMO_CAPABILITY_WALKTHROUGH_ID)
    test_check(walkthrough_index >= 0)
    test_check("CapabilityBus" in catalog.entry(walkthrough_index).source_excerpt)
    test_check("invoke_handler" in catalog.entry(walkthrough_index).source_excerpt)
    test_check("issue_approval" in catalog.entry(walkthrough_index).source_excerpt)
    var plot_index = catalog.index_for_id(DEMO_PLOT_ID)
    test_check(plot_index >= 0)
    test_check(catalog.entry(plot_index).id == DEMO_PLOT_ID)
    test_check(catalog.index_for_id(DEMO_INTERACTION_ID) >= 0)

    var app = App[DemoBrowserState](
        DemoBrowserState(),
        Rect(0.0, 0.0, 1180.0, 760.0),
    )
    test_check(app.view.is_valid())
    test_check(app.view.has_panel)
    test_check(app.view.panel.style.corner_radius == 18.0)
    test_check(app.view.bounds_for(DEMO_SEARCH_ID).width > 0.0)
    test_check(app.view.bounds_for(DEMO_ENTRY_VIEW_BASE + DEMO_COUNTER_ID).width > 0.0)
    test_check(app.view.bounds_for(DEMO_CLEAR_SEARCH_ID).width == 0.0)
    test_check(app.view.bounds_for(DEMO_NAV_TREE_ID).height > 0.0)
    test_check(app.view.bounds_for(DEMO_HEADER_KICKER_ID).height > 0.0)
    test_check(app.view.bounds_for(DEMO_STORY_PREVIEW_ID).height > 0.0)
    test_check(app.view.bounds_for(DEMO_CATEGORY_ROW_TWO_ID).height == 0.0)
    test_check(app.dispatch(action(DEMO_NAV_FILTER_LABEL_ID)))
    test_check(app.view.bounds_for(DEMO_CATEGORY_ROW_TWO_ID).height > 0.0)
    test_check(app.dispatch(action(DEMO_NAV_FILTER_LABEL_ID)))
    test_check(app.accessibility().count() > 12)
    test_check(app.view.scroll_max_offset(DEMO_CATEGORY_ROW_TWO_ID) == 0.0)

    # Preview chrome fits ordinary components at both split-pane widths.
    # Each demo keeps any scroll containers it intentionally owns internally.
    var preview_app = App[DemoBrowserState](
        DemoBrowserState(), Rect(0.0, 0.0, 1180.0, 760.0),
    )
    for width_index in range(2):
        var width: Float32 = 1180.0 if width_index == 0 else 900.0
        _ = preview_app.resize(Rect(0.0, 0.0, width, 760.0))
        for entry_index in range(catalog.count()):
            var entry = catalog.entry(entry_index)
            if not entry.in_process:
                continue
            preview_app.component.selected_id = entry.id
            preview_app.component.tab = DEMO_TAB_DEMO
            preview_app.rebuild()
            test_check(preview_app.view.scroll_max_offset(DEMO_CATEGORY_ROW_TWO_ID) == 0.0)
            test_check(preview_app.view.scroll_max_offset(DEMO_STORY_PREVIEW_ID) == 0.0)
            if entry.id == DEMO_WX_STYLE_ID:
                test_check(preview_app.view.scroll_max_offset(DEMO_WX_STYLE_ID_OFFSET + WX_PANEL_ID) == 0.0)
            var preview_commands = preview_app.paint()
            for command_index in range(preview_commands.count()):
                var command = preview_commands.command(command_index)
                if command.kind == SCROLLBAR_KIND:
                    test_check(command.id != DEMO_STORY_PREVIEW_ID)
                    test_check(command.id != DEMO_CATEGORY_ROW_TWO_ID)
                    if entry.id == DEMO_FRACTAL_ID and command.id == DEMO_FRACTAL_ID_OFFSET + FRACTAL_SCROLL_ID:
                        var canvas = preview_app.component.selected_surface_bounds(preview_app.view)
                        test_check(canvas.x + canvas.width <= command.bounds.x)

    # Custom scenes retain full canvas geometry but inherit every viewport
    # clip, including when wheel scrolling moves the canvas off screen.
    preview_app.component.selected_id = DEMO_FRACTAL_ID
    preview_app.component.tab = DEMO_TAB_DEMO
    _ = preview_app.resize(Rect(0.0, 0.0, 1180.0, 760.0))
    preview_app.rebuild()
    var clip_commands = preview_app.paint()
    var surface = preview_app.component.selected_surface_bounds(preview_app.view)
    var surface_clip = preview_app.component.selected_surface_clip(preview_app.view, clip_commands.commands)
    var fractal_portal = preview_app.view.bounds_for(DEMO_FRACTAL_ID_OFFSET + FRACTAL_SCROLL_ID)
    test_check(surface_clip.height > 0.0 and surface_clip.height < surface.height)
    test_check(surface_clip.y >= fractal_portal.y)
    test_check(surface_clip.y + surface_clip.height <= fractal_portal.y + fractal_portal.height)
    var canvas_scroll = surface.y - fractal_portal.y + 20
    test_check(preview_app.dispatch(Event(ScrollEvent(
        Point(fractal_portal.x + 1.0, fractal_portal.y + 1.0), Point(0.0, canvas_scroll),
    ))))
    clip_commands = preview_app.paint()
    surface = preview_app.component.selected_surface_bounds(preview_app.view)
    surface_clip = preview_app.component.selected_surface_clip(preview_app.view, clip_commands.commands)
    test_check(surface.y < fractal_portal.y)
    test_check(surface_clip.y >= fractal_portal.y)
    test_check(surface_clip.height > 0.0 and surface_clip.height < surface.height)
    test_check(preview_app.dispatch(Event(ScrollEvent(
        Point(fractal_portal.x + 1.0, fractal_portal.y + 1.0), Point(0.0, 100000.0),
    ))))
    clip_commands = preview_app.paint()
    surface_clip = preview_app.component.selected_surface_clip(preview_app.view, clip_commands.commands)
    surface = preview_app.component.selected_surface_bounds(preview_app.view)
    test_check(surface_clip.height == surface.intersection(fractal_portal).height)

    # The catalog is a real collapsible tree entrypoint, and its existing
    # portal remains wheel-scrollable when expanded.
    test_check(app.dispatch(action(DEMO_NAV_TREE_ID)))
    test_check(not app.component.nav_tree_expanded)
    test_check(app.dispatch(action(DEMO_NAV_TREE_ID)))
    test_check(app.component.nav_tree_expanded)
    var nav_bounds = app.view.bounds_for(DEMO_NAV_PORTAL_ID)
    test_check(nav_bounds.height > 0.0)
    var nav_scroll = Event(
        ScrollEvent(
            Point(nav_bounds.x + 2.0, nav_bounds.y + 2.0),
            Point(0.0, 180.0),
        )
    )
    test_check(app.dispatch(nav_scroll))
    test_check(app.view.scroll_offset_for(DEMO_NAV_PORTAL_ID) > 0.0)
    var nav_track = app.scrollbar_track_for(DEMO_NAV_PORTAL_ID)
    var nav_thumb = app.scrollbar_state_for(DEMO_NAV_PORTAL_ID).geometry(nav_track)
    var nav_thumb_point = Point(nav_thumb.thumb.x + 4.0, nav_thumb.thumb.y + 2.0)
    test_check(app.dispatch(Event(PointerEvent(
        POINTER_DOWN_KIND,
        nav_thumb_point,
        7,
        1,
    ))))
    test_check(app.dispatch(Event(PointerEvent(
        DRAG_BEGIN_KIND,
        nav_thumb_point,
        7,
        1,
    ))))
    test_check(app.dispatch(Event(PointerEvent(
        DRAG_UPDATE_KIND,
        Point(nav_thumb_point.x, nav_track.y + nav_track.height - 2.0),
        7,
        1,
    ))))
    test_check(app.view.scroll_offset_for(DEMO_NAV_PORTAL_ID) == app.view.scroll_max_offset(DEMO_NAV_PORTAL_ID))
    test_check(app.dispatch(Event(PointerEvent(
        DROP_KIND,
        Point(nav_thumb_point.x, nav_track.y + nav_track.height - 2.0),
        7,
        0,
    ))))
    var browser_commands = app.paint()
    var nav_scrollbar_count = 0
    for index in range(browser_commands.count()):
        var command = browser_commands.command(index)
        if (
            command.kind == SCROLLBAR_KIND
            and command.id == DEMO_NAV_PORTAL_ID
        ):
            nav_scrollbar_count += 1
            test_check(command.scrollbar_visible)
    test_check(nav_scrollbar_count == 1)

    # Filtering and category changes rebuild the catalog; the retained portal
    # offset must follow the new result set instead of leaving its first item
    # clipped off-screen.
    var filter_app = App[DemoBrowserState](
        DemoBrowserState(),
        Rect(0.0, 0.0, 1180.0, 760.0),
    )
    var filter_nav_bounds = filter_app.view.bounds_for(DEMO_NAV_PORTAL_ID)
    test_check(
        filter_app.dispatch(
            Event(
                ScrollEvent(
                    Point(filter_nav_bounds.x + 2.0, filter_nav_bounds.y + 2.0),
                    Point(0.0, 180.0),
                )
            )
        )
    )
    test_check(filter_app.view.scroll_offset_for(DEMO_NAV_PORTAL_ID) > 0.0)
    test_check(filter_app.dispatch(Event(TextInputEvent("plot"))))
    test_check(filter_app.component.selected_id == DEMO_PLOT_ID)
    test_check(filter_app.component.status == "Selected Plot Scene.")
    test_check(filter_app.view.scroll_offset_for(DEMO_NAV_PORTAL_ID) == 0.0)
    test_check(
        filter_app.dispatch(
            action(DEMO_CATEGORY_BUTTON_BASE + DEMO_CATEGORY_PLOTTING)
        )
    )
    test_check(filter_app.view.scroll_offset_for(DEMO_NAV_PORTAL_ID) == 0.0)

    test_check(not app.view.is_focusable(DEMO_RUN_BUTTON_ID))
    test_check(app.component.tab == DEMO_TAB_DEMO)
    test_check(app.component.take_pending_task().count_codepoints() == 0)

    var formula_app = App[DemoBrowserState](DemoBrowserState(), Rect(0, 0, 1180, 760))
    test_check(formula_app.dispatch(Event(TextInputEvent("formula"))))
    test_check(formula_app.component.selected_id == DEMO_FORMULA_EDITOR_ID)
    test_check(formula_app.dispatch(action(DEMO_RUN_BUTTON_ID)))
    test_check(formula_app.component.take_pending_task() == "formula-editor-demo")
    test_check(formula_app.component.take_pending_task() == "")

    # The walkthrough itself uses typed handlers behind the capability bus.
    var walkthrough_app = App[CapabilityWalkthroughState](
        CapabilityWalkthroughState(),
        Rect(0.0, 0.0, 860.0, 640.0),
    )
    test_check(
        walkthrough_app.view.bounds_for(CAPABILITY_WALKTHROUGH_NEXT_ID).width
        > 0.0
    )
    test_check(walkthrough_app.dispatch(action(CAPABILITY_WALKTHROUGH_NEXT_ID)))
    test_check(walkthrough_app.component.step == 1)
    test_check(
        walkthrough_app.dispatch(
            action(CAPABILITY_WALKTHROUGH_AGENT_RESET_ID)
        )
    )
    test_check(
        walkthrough_app.component.pending_agent_reset_request_id.count_codepoints()
        > 0
    )
    test_check(walkthrough_app.dispatch(action(CAPABILITY_WALKTHROUGH_APPROVE_ID)))
    test_check(walkthrough_app.component.step == 0)

    # The same component is mounted in the Storybook-style browser surface.
    test_check(
        app.dispatch(action(DEMO_ENTRY_VIEW_BASE + DEMO_CAPABILITY_WALKTHROUGH_ID))
    )
    test_check(app.component.tab == DEMO_TAB_DEMO)
    test_check(
        app.view.bounds_for(
            DEMO_CAPABILITY_WALKTHROUGH_ID_OFFSET
            + CAPABILITY_WALKTHROUGH_STATUS_ID
        ).width > 0.0
    )
    test_check(
        app.dispatch(
            action(
                DEMO_CAPABILITY_WALKTHROUGH_ID_OFFSET
                + CAPABILITY_WALKTHROUGH_NEXT_ID
            )
        )
    )
    test_check(app.component.capability_walkthrough.component.step == 1)

    # The editable page is a normal component shell with a live module canvas.
    test_check(app.dispatch(action(DEMO_ENTRY_VIEW_BASE + DEMO_LIVE_SCRIPT_ID)))
    test_check(app.component.tab == DEMO_TAB_DEMO)
    test_check(app.component.has_live_script())
    test_check(
        app.view.bounds_for(
            DEMO_LIVE_SCRIPT_ID_OFFSET + LIVE_SCRIPT_CANVAS_ID
        ).width > 0.0
    )

    # Plot pages are real component-owned canvases, not static preview cards.
    test_check(app.dispatch(action(DEMO_ENTRY_VIEW_BASE + DEMO_PLOT_ID)))
    test_check(app.component.tab == DEMO_TAB_DEMO)
    test_check(app.component.showcase.component.mode == SHOWCASE_PLOT)
    test_check(
        app.view.bounds_for(
            DEMO_SHOWCASE_ID_OFFSET + SHOWCASE_CANVAS_ID
        ).width > 0.0
    )
    test_check(app.component.selected_scene(app.view).count() > 0)

    # The plot canvas owns a retained PlotView. Pointer input reaches the
    # runtime, and the surrounding component exposes its state reactively.
    var plot_canvas = app.view.bounds_for(
        DEMO_SHOWCASE_ID_OFFSET + SHOWCASE_CANVAS_ID
    )
    var plot_target = app.component.showcase.component.plot_view.runtime.plot.screen_point(
        app.component.showcase.component.plot_view.runtime.plot.series[0].points[0]
    )
    test_check(app.dispatch(Event(PointerEvent(POINTER_MOVE_KIND, plot_target))))
    test_check(app.component.showcase.component.plot_view.runtime.hovered.found())
    # A native click arrives as pointer-down/pointer-up; App synthesizes the
    # in-bounds click while the plot's pan gesture is armed. It must still
    # select the point rather than being mistaken for a drag completion.
    test_check(app.dispatch(Event(PointerEvent(POINTER_DOWN_KIND, plot_target))))
    test_check(app.dispatch(Event(PointerEvent(POINTER_UP_KIND, plot_target))))
    test_check(app.component.showcase.component.plot_view.selected_count() == 1)
    app.component.showcase.component.plot_view.clear_selection()
    test_check(app.dispatch(Event(ClickEvent(plot_target))))
    test_check(app.component.showcase.component.plot_view.selected_count() == 1)
    var zoom_before = app.component.showcase.component.plot_view.runtime.plot.x_scale.data_max
    var scroll = Event(ScrollEvent(Point(0.0, 10.0)))
    scroll.position = plot_target
    test_check(app.dispatch(scroll))
    test_check(
        app.component.showcase.component.plot_view.runtime.plot.x_scale.data_max
        != zoom_before
    )
    test_check(app.view.scroll_offset_for(DEMO_CONTENT_PORTAL_ID) == 0.0)

    var pan_start = Point(
        plot_canvas.x + plot_canvas.width * 0.5,
        plot_canvas.y + plot_canvas.height * 0.5,
    )
    var pan_end = Point(pan_start.x + 28.0, pan_start.y + 16.0)
    var plot_x_min_before = app.component.showcase.component.plot_view.runtime.plot.x_scale.data_min
    test_check(app.dispatch(Event(PointerEvent(POINTER_DOWN_KIND, pan_start))))
    test_check(app.dispatch(Event(PointerEvent(DRAG_BEGIN_KIND, pan_start))))
    test_check(app.dispatch(Event(PointerEvent(DRAG_UPDATE_KIND, pan_end))))
    test_check(app.dispatch(Event(PointerEvent(DROP_KIND, pan_end))))
    test_check(
        app.component.showcase.component.plot_view.runtime.plot.x_scale.data_min
        != plot_x_min_before
    )

    # Shift-drag is delivered through App's pointer lifecycle as an interval
    # brush, including the synthesized in-bounds release click.
    var brush_down = Event(
        PointerEvent(POINTER_DOWN_KIND, Point(plot_canvas.x, plot_canvas.y))
    )
    brush_down.modifiers = MOD_SHIFT
    test_check(app.dispatch(brush_down))
    var brush_end = Point(
        plot_canvas.x + plot_canvas.width - 1.0,
        plot_canvas.y + plot_canvas.height - 1.0,
    )
    test_check(app.dispatch(Event(PointerEvent(POINTER_MOVE_KIND, brush_end))))
    test_check(app.dispatch(Event(PointerEvent(POINTER_UP_KIND, brush_end))))
    test_check(app.component.showcase.component.plot_view.selected_count() > 0)

    var clear_action = action(
        DEMO_SHOWCASE_ID_OFFSET + SHOWCASE_PLOT_CLEAR_SELECTION_ID
    )
    test_check(app.dispatch(clear_action))
    test_check(app.component.showcase.component.plot_view.selected_count() == 0)

    var marks_action = action(
        DEMO_SHOWCASE_ID_OFFSET + SHOWCASE_PLOT_TOGGLE_MARKS_ID
    )
    test_check(app.dispatch(marks_action))
    test_check(not app.component.showcase.component.plot_points_visible)
    test_check(not app.component.showcase.component.plot_view.runtime.plot.series[1].visible)
    test_check(app.dispatch(marks_action))
    test_check(app.component.showcase.component.plot_points_visible)

    var stream_action = action(
        DEMO_SHOWCASE_ID_OFFSET + SHOWCASE_PLOT_STREAM_ID
    )
    test_check(app.dispatch(stream_action))
    var rows_before_stream = app.component.showcase.component.plot_data.row_count()
    test_check(app.tick(0.25))
    test_check(
        app.component.showcase.component.plot_data.row_count()
        == rows_before_stream + 1
    )
    test_check(app.component.showcase.component.plot_update_count == 1)
    test_check(app.component.showcase.component.plot_view.reactive_dirty())
    test_check(app.component.selected_scene(app.view).count() > 0)
    test_check(not app.component.showcase.component.plot_view.reactive_dirty())
    test_check(app.dispatch(stream_action))

    # The interaction lab mounts as a real child component and exposes the
    # state/scene primitives through the same browser route as every other
    # in-process example.
    test_check(app.dispatch(action(DEMO_ENTRY_VIEW_BASE + DEMO_INTERACTION_ID)))
    test_check(app.component.tab == DEMO_TAB_DEMO)
    var interaction_canvas = app.view.bounds_for(
        DEMO_INTERACTION_ID_OFFSET + INTERACTION_SHOWCASE_CANVAS_ID
    )
    test_check(interaction_canvas.width > 0.0)
    test_check(app.component.selected_scene(app.view).count() > 20)
    test_check(
        app.dispatch(
            Event(
                ScrollEvent(
                    Point(
                        interaction_canvas.x + interaction_canvas.width * 0.5,
                        interaction_canvas.y + interaction_canvas.height * 0.5,
                    ),
                    Point(0.0, 32.0),
                )
            )
        )
    )
    test_check(app.component.interaction.component.scrollbar.offset == 32.0)
    test_check(app.view.scroll_offset_for(DEMO_CONTENT_PORTAL_ID) == 0.0)
    test_check(
        app.dispatch(
            action(
                DEMO_INTERACTION_ID_OFFSET + INTERACTION_SHOWCASE_SELECT_NEXT_ID
            )
        )
    )
    test_check(
        app.component.interaction.component.collection.focus_index() == 2
    )
    test_check(
        app.dispatch(
            action(DEMO_INTERACTION_ID_OFFSET + INTERACTION_SHOWCASE_MOVE_ID)
        )
    )
    test_check(app.component.interaction.component.collection.key_at(4) == 114)
    test_check(
        app.dispatch(
            action(DEMO_INTERACTION_ID_OFFSET + INTERACTION_SHOWCASE_SORT_ID)
        )
    )
    test_check(app.component.interaction.component.collection.key_at(7) == 114)
    test_check(
        app.dispatch(
            action(DEMO_INTERACTION_ID_OFFSET + INTERACTION_SHOWCASE_TREE_ID)
        )
    )
    test_check(
        not app.component.interaction.component.tree.is_expanded(10)
    )
    test_check(
        app.dispatch(
            action(DEMO_INTERACTION_ID_OFFSET + INTERACTION_SHOWCASE_MENU_ID)
        )
    )
    test_check(app.component.interaction.component.popups.depth() == 2)
    test_check(app.dispatch(Event(KeyEvent(KEY_ESCAPE))))
    test_check(app.component.interaction.component.popups.depth() == 1)
    test_check(app.dispatch(Event(KeyEvent(KEY_ESCAPE))))
    test_check(app.component.interaction.component.popups.depth() == 0)
    test_check(
        app.dispatch(
            action(DEMO_INTERACTION_ID_OFFSET + INTERACTION_SHOWCASE_DIALOG_ID)
        )
    )
    test_check(app.component.interaction.component.popups.traps_focus())
    test_check(app.dispatch(Event(KeyEvent(KEY_ESCAPE))))
    test_check(app.component.interaction.component.popups.depth() == 0)

    # Pointer routing reaches the canvas, where the state machine owns the
    # gesture and applies the resulting stable-key command to the collection.
    test_check(
        app.dispatch(
            action(
                DEMO_INTERACTION_ID_OFFSET + INTERACTION_SHOWCASE_RESET_ID
            )
        )
    )
    interaction_canvas = app.view.bounds_for(
        DEMO_INTERACTION_ID_OFFSET + INTERACTION_SHOWCASE_CANVAS_ID
    )
    var down_point = Point(
        interaction_canvas.x + 30.0,
        interaction_canvas.y + 16.0 + 34.0 + 32.0 + 10.0,
    )
    var down = Event(PointerEvent(POINTER_DOWN_KIND, down_point, 4, 1))
    test_check(app.dispatch(down))
    var move_point = Point(
        interaction_canvas.x + 30.0,
        interaction_canvas.y + 16.0 + 34.0 + 64.0 + 10.0,
    )
    var move = Event(PointerEvent(POINTER_MOVE_KIND, move_point, 4, 1))
    test_check(app.dispatch(move))
    var up = Event(PointerEvent(POINTER_UP_KIND, move_point, 4, 0))
    test_check(app.dispatch(up))
    test_check(app.component.interaction.component.collection.key_at(2) == 107)

    # Scene popups are not view-tree children, so an AppKit click must still
    # reach the scene when the native hit-test reports its canvas/portal.
    test_check(
        app.dispatch(
            action(DEMO_INTERACTION_ID_OFFSET + INTERACTION_SHOWCASE_MENU_ID)
        )
    )
    test_check(app.component.interaction.component.popups.depth() == 2)
    var nested_popup = app.component.interaction.component.popups.top_bounds()
    var nested_popup_point = Point(
        interaction_canvas.x + nested_popup.x + 20.0,
        interaction_canvas.y + nested_popup.y + 48.0,
    )
    test_check(
        app.dispatch(Event(PointerEvent(POINTER_DOWN_KIND, nested_popup_point)))
    )
    test_check(
        app.dispatch(Event(PointerEvent(POINTER_UP_KIND, nested_popup_point)))
    )
    test_check(app.component.interaction.component.popups.depth() == 1)
    var outside_popup_point = Point(
        interaction_canvas.x + 80.0,
        interaction_canvas.y + 90.0,
    )
    test_check(
        app.dispatch(Event(PointerEvent(POINTER_DOWN_KIND, outside_popup_point)))
    )
    test_check(app.component.interaction.component.popups.depth() == 0)
    test_check(
        app.dispatch(Event(PointerEvent(POINTER_UP_KIND, outside_popup_point)))
    )
    test_check(
        app.component.interaction.component.collection.focus_key == 107
    )

    test_check(
        app.dispatch(
            action(DEMO_INTERACTION_ID_OFFSET + INTERACTION_SHOWCASE_RESET_ID)
        )
    )
    interaction_canvas = app.view.bounds_for(
        DEMO_INTERACTION_ID_OFFSET + INTERACTION_SHOWCASE_CANVAS_ID
    )
    var native_down = Event(PointerEvent(
        POINTER_DOWN_KIND,
        Point(interaction_canvas.x + 30.0, interaction_canvas.y + 90.0),
        9,
        1,
    ))
    test_check(app.dispatch(native_down))
    test_check(
        app.dispatch(
            Event(
                PointerEvent(
                    DRAG_BEGIN_KIND,
                    Point(interaction_canvas.x + 30.0, interaction_canvas.y + 90.0),
                    9,
                    1,
                )
            )
        )
    )
    test_check(
        app.dispatch(
            Event(
                PointerEvent(
                    DRAG_UPDATE_KIND,
                    Point(interaction_canvas.x + 30.0, interaction_canvas.y + 122.0),
                    9,
                    1,
                )
            )
        )
    )
    test_check(
        app.dispatch(
            Event(
                PointerEvent(
                    DROP_KIND,
                    Point(interaction_canvas.x + 30.0, interaction_canvas.y + 122.0),
                    9,
                    0,
                )
            )
        )
    )
    test_check(app.component.interaction.component.collection.key_at(2) == 107)

    # The line-fractal page is embedded through the same Component contract.
    test_check(app.dispatch(action(DEMO_ENTRY_VIEW_BASE + DEMO_FRACTAL_ID)))
    test_check(app.component.tab == DEMO_TAB_DEMO)
    var fractal_scene_before = app.component.selected_scene(app.view)
    var fractal_handle_count = 0
    for index in range(fractal_scene_before.count()):
        if fractal_scene_before.command(index).kind == SCENE_ROUNDED_RECT:
            fractal_handle_count += 1
    test_check(fractal_handle_count > 0)
    test_check(app.component.fractal.component.rendered_segment_count() > 0)
    while not app.component.fractal.component.render_complete():
        _ = app.tick(1.0 / 60.0)
    var fractal_scene_after = app.component.selected_scene(app.view)
    var bitmap_count = 0
    for index in range(fractal_scene_after.count()):
        if fractal_scene_after.command(index).kind == SCENE_BITMAP:
            bitmap_count += 1
    test_check(bitmap_count == 1)
    test_check(app.component.fractal.component.cursor.emitted == 1024)

    _ = app.resize(Rect(0, 0, 850, 620))
    var fractal_canvas = app.component.selected_surface_bounds(app.view)
    var narrow_scene = app.component.selected_scene(app.view)
    var held = Point(-1, -1)
    for i in range(narrow_scene.count()):
        var mark = narrow_scene.command(i)
        if mark.kind == SCENE_ROUNDED_RECT and mark.id == FRACTAL_CANVAS_ID + 20000 + 4:
            held = Point(mark.bounds.x + mark.bounds.width / 2, mark.bounds.y + mark.bounds.height / 2)
    test_check(fractal_canvas.contains(held))
    var endpoint = app.component.fractal.component.geometry.baseline_end
    var generator = app.component.fractal.component.geometry.generator_points[1]
    test_check(fractal_canvas.contains(Point(held.x + endpoint.x - generator.x, held.y + endpoint.y - generator.y)))
    var moved = Point(held.x, held.y + 8.0)
    test_check(app.dispatch(Event(PointerEvent(POINTER_DOWN_KIND, held))))
    test_check(app.dispatch(Event(PointerEvent(POINTER_MOVE_KIND, moved))))
    test_check(app.component.fractal.component.cursor.emitted.is_zero())
    test_check(app.tick(1.0 / 60.0))
    test_check(app.component.fractal.component.dragging)
    test_check(not app.component.fractal.component.cursor.emitted.is_zero())
    test_check(app.dispatch(Event(PointerEvent(POINTER_UP_KIND, moved))))
    test_check(app.component.fractal.component.geometry.generator_points[1].y == generator.y + 8)
    _ = app.resize(Rect(0, 0, 1180, 760))

    test_check(app.dispatch(action(DEMO_ENTRY_VIEW_BASE + DEMO_WX_STYLE_ID)))
    test_check(app.component.tab == DEMO_TAB_DEMO)
    test_check(app.view.bounds_for(DEMO_WX_STYLE_ID_OFFSET + WX_TITLE_ID).width > 0.0)

    # The token/recipe showcase is mounted through the same typed component
    # slot as the rest of the in-process catalog.
    test_check(app.dispatch(action(DEMO_ENTRY_VIEW_BASE + DEMO_THEME_SHOWCASE_ID)))
    test_check(app.component.tab == DEMO_TAB_DEMO)
    test_check(app.view.bounds_for(DEMO_STORY_SPLIT_ID).width > 0.0)
    test_check(app.view.bounds_for(DEMO_STORY_CODE_TEXT_ID).width > 0.0)
    # Every retained preview stacks above source at narrow widths, not only
    # authoring lessons. Resizing back restores the side-by-side workbench.
    _ = app.resize(Rect(0.0, 0.0, 900.0, 760.0))
    var narrow_preview = app.view.bounds_for(DEMO_STORY_PREVIEW_ID)
    var narrow_code = app.view.bounds_for(DEMO_STORY_CODE_TEXT_ID)
    test_check(narrow_code.y >= narrow_preview.y + narrow_preview.height)
    test_check(narrow_preview.width > 300.0)
    _ = app.resize(Rect(0.0, 0.0, 1180.0, 760.0))
    var wide_preview = app.view.bounds_for(DEMO_STORY_PREVIEW_ID)
    var wide_code = app.view.bounds_for(DEMO_STORY_CODE_TEXT_ID)
    test_check(wide_code.x >= wide_preview.x + wide_preview.width)
    var code_pane = app.view.bounds_for(DEMO_STORY_CODE_ID)
    var measured_hint_found = False
    for node_index in range(app.view.child_count()):
        var measured_node = app.view.child(node_index)
        if measured_node.id == DEMO_STORY_CODE_HINT_ID:
            measured_hint_found = True
            test_check(abs(measured_node.preferred_width - (code_pane.width - 16.0)) < 0.1)
    test_check(measured_hint_found)
    var copied_catalog = app.component.catalog.copy()
    copied_catalog.entries[0].name = "Independent copy"
    test_check(app.component.catalog.entry(0).name != "Independent copy")
    var theme_index = catalog.index_for_id(DEMO_THEME_SHOWCASE_ID)
    test_check("ThemeShowcaseState" in catalog.entry(theme_index).source_excerpt)
    var usage_code_found = False
    for index in range(app.view.child_count()):
        var node = app.view.child(index)
        if node.id == DEMO_STORY_CODE_TEXT_ID:
            usage_code_found = True
            test_check(node.text == catalog.entry(theme_index).source_excerpt)
            test_check(not node.enabled)
            test_check(node.style.fill.red < 0.1)
    test_check(usage_code_found)
    test_check(app.view.bounds_for(DEMO_THEME_SHOWCASE_ID_OFFSET + 3101).width > 0.0)
    test_check(
        app.dispatch(
            action(DEMO_THEME_SHOWCASE_ID_OFFSET + 11)
        )
    )
    test_check(app.component.theme_showcase.component.theme_mode == 1)
    test_check(app.component.clipboard_paste(DEMO_THEME_SHOWCASE_ID_OFFSET + 3101, "墨", app.view))
    test_check(app.component.theme_showcase.component.input.text == "墨")
    var theme_frame = app.paint()
    var theme_surface_found = False
    for index in range(theme_frame.count()):
        var command = theme_frame.command(index)
        if (
            command.kind == PANEL_KIND
            and command.id == DEMO_THEME_SHOWCASE_SLOT_ID
        ):
            theme_surface_found = True
            test_check(command.style.fill.red > 0.9)
            test_check(command.style.fill.green > 0.9)
            test_check(command.style.fill.blue > 0.9)
    test_check(theme_surface_found)
    test_check(app.dispatch(action(DEMO_ENTRY_VIEW_BASE + DEMO_COUNTER_ID)))
    test_check(app.component.selected_id == DEMO_COUNTER_ID)
    test_check(app.component.tab == DEMO_TAB_DEMO)
    var increment = app.view.bounds_for(DEMO_COUNTER_ID_OFFSET + 11)
    test_check(increment.width > 0.0)
    var increment_point = Point(increment.x + 1.0, increment.y + 1.0)
    test_check(app.dispatch(Event(PointerEvent(POINTER_DOWN_KIND, increment_point))))
    test_check(app.dispatch(Event(PointerEvent(POINTER_UP_KIND, increment_point))))
    test_check(app.component.counter.component.root.count == 1)

    # A page keeps its model while hidden, but Reset retires its controls and
    # captures. Other pages and the launcher's own state keep their lifetime.
    var captured_increment = app.component.counter.component.capture(11)
    test_check(app.dispatch(action(DEMO_ENTRY_VIEW_BASE + DEMO_THEME_SHOWCASE_ID)))
    test_check(not app.dispatch(action(DEMO_COUNTER_ID_OFFSET + 11)))
    test_check(app.dispatch(action(DEMO_ENTRY_VIEW_BASE + DEMO_COUNTER_ID)))
    test_check(app.component.tab == DEMO_TAB_DEMO)
    test_check(app.component.counter.component.root.count == 1)
    test_check(app.dispatch(action(DEMO_RESET_BUTTON_ID)))
    test_check(app.component.counter.component.root.count == 0)
    test_check(app.component.selected_id == DEMO_COUNTER_ID)
    test_check(app.component.theme_showcase.component.theme_mode == 1)
    test_check(not app.component.clipboard_paste(DEMO_THEME_SHOWCASE_ID_OFFSET + 3101, "墨", app.view))
    test_check(app.component.theme_showcase.component.input.text == "墨")
    test_check(not app.component.counter.component.deliver_action(captured_increment))
    test_check(not app.dispatch(action(DEMO_COUNTER_ID_OFFSET + 11)))
    var replacement_increment = app.component.counter.component.ui.controls[2].id
    test_check(replacement_increment > 11)
    test_check(app.dispatch(action(DEMO_COUNTER_ID_OFFSET + replacement_increment)))
    test_check(app.component.counter.component.root.count == 1)

    test_check(app.dispatch(action(DEMO_TAB_SOURCE_ID)))
    test_check(app.component.tab == DEMO_TAB_SOURCE)
    test_check(app.view.bounds_for(DEMO_SOURCE_TEXT_ID).height > 0.0)

    # The search field is the first focusable control, so committed text is
    # routed through the same focus path used by the native AppKit window.
    test_check(app.dispatch(Event(TextInputEvent("plot"))))
    test_check(app.component.search.text == "plot")
    test_check(app.component.visible_count() == 4)
    test_check(app.component.selected_id == DEMO_PLOT_ID)
    test_check(app.view.bounds_for(DEMO_ENTRY_VIEW_BASE + DEMO_PLOT_ID).width > 0.0)
    test_check(app.view.bounds_for(DEMO_ENTRY_VIEW_BASE + DEMO_PLOT_GALLERY_ID).width > 0.0)
    test_check(app.view.bounds_for(DEMO_ENTRY_VIEW_BASE + DEMO_PLOT_SVG_ID).width > 0.0)
    test_check(app.dispatch(action(DEMO_NAV_FILTER_LABEL_ID)))
    test_check(app.dispatch(action(DEMO_CATEGORY_BUTTON_BASE + DEMO_CATEGORY_PLOTTING)))
    test_check(not app.component.filters_expanded)
    test_check(app.component.category == DEMO_CATEGORY_PLOTTING)

    # A clear action restores the catalog and the escape key provides the
    # native keyboard equivalent while the search field is focused.
    test_check(app.dispatch(action(DEMO_CLEAR_SEARCH_ID)))
    test_check(app.component.search.text.count_codepoints() == 0)
    test_check(app.component.visible_count() == 4)
    test_check(app.dispatch(Event(TextInputEvent("no-such-example"))))
    test_check(app.component.visible_count() == 0)
    test_check(app.component.selected_id == -1)
    test_check(app.view.bounds_for(DEMO_EMPTY_CLEAR_ID).width > 0.0)
    test_check(app.dispatch(action(DEMO_EMPTY_CLEAR_ID)))
    test_check(app.component.visible_count() == 4)
    test_check(app.dispatch(Event(TextInputEvent("plot"))))
    test_check(app.dispatch(Event(TextInputEvent("zzzzz"))))
    test_check(app.component.selected_id == -1)
    for _ in range(5):
        test_check(app.dispatch(Event(KeyEvent(KEY_BACKSPACE))))
    test_check(app.component.search.text == "plot")
    test_check(app.component.selected_id == DEMO_PLOT_ID)
    test_check(app.component.status != "No examples match.")
    var escape = Event(KeyEvent(KEY_ESCAPE))
    test_check(app.dispatch(escape))
    test_check(app.component.search.text.count_codepoints() == 0)

    # Host task state remains observable without disabling an in-process page.
    app.component.set_task_result("plot-demo", True)
    test_check(app.component.task_running)
    test_check(app.component.active_task == "plot-demo")
    app.rebuild()
    test_check(app.view.is_focusable(DEMO_TAB_DEMO_ID))
    app.component.set_task_completion("plot-demo", 0)
    test_check(not app.component.task_running)
    test_check(app.component.active_task.count_codepoints() == 0)
    app.rebuild()
    test_check(app.view.is_focusable(DEMO_TAB_DEMO_ID))
    print("Moxi demo-browser test passed")
