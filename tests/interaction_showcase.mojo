"""Headless coverage for the live collection interaction showcase."""

from moxi import (
    ACTION_INCREMENT,
    ACTION_PRESS,
    ActionEvent,
    App,
    ClickEvent,
    COLUMN_SORT_DESCENDING,
    DRAG_BEGIN_KIND,
    DRAG_UPDATE_KIND,
    DROP_KIND,
    Event,
    KEY_DOWN,
    KEY_ENTER,
    KEY_ESCAPE,
    KeyEvent,
    POINTER_DOWN_KIND,
    POINTER_MOVE_KIND,
    POINTER_CANCEL_KIND,
    POINTER_UP_KIND,
    Point,
    PointerEvent,
    Rect,
    ScrollEvent,
    test_check,
)
from moxi import app_host
from moxi.hosted_component import HostedSceneComponent
from moxi_demo import (
    INTERACTION_SHOWCASE_CANVAS_ID,
    INTERACTION_SHOWCASE_DIALOG_ID,
    INTERACTION_SHOWCASE_MENU_ID,
    INTERACTION_SHOWCASE_MOVE_ID,
    INTERACTION_SHOWCASE_SCROLL_FORWARD_ID,
    INTERACTION_SHOWCASE_SELECT_NEXT_ID,
    INTERACTION_SHOWCASE_SORT_ID,
    INTERACTION_SHOWCASE_TREE_ID,
    InteractionShowcaseState,
)


def action(target: Int) -> Event:
    var event = Event(ActionEvent(ACTION_PRESS))
    event.set_target(target)
    return event


def test_phone_popup_layout() raises:
    for phone_width in range(2):
        var width: Float32 = 402.0 if phone_width == 0 else 320.0
        var state = InteractionShowcaseState()
        var view = state.build(Rect(0.0, 0.0, width, 812.0))
        var canvas = view.bounds_for(INTERACTION_SHOWCASE_CANVAS_ID)
        test_check(state.update(action(INTERACTION_SHOWCASE_DIALOG_ID), view))
        var dialog = state.popups.top_bounds()
        test_check(dialog.x >= 0.0 and dialog.x + dialog.width <= canvas.width)
        test_check(dialog.y >= 0.0 and dialog.y + dialog.height <= canvas.height)
        test_check(state.update(Event(KeyEvent(KEY_ESCAPE)), view))
        test_check(state.update(action(INTERACTION_SHOWCASE_MENU_ID), view))
        for index in range(state.popups.depth()):
            var entry = state.popups.entries[index]
            test_check(entry.bounds.x >= 0.0)
            test_check(entry.bounds.x + entry.bounds.width <= canvas.width)
            test_check(entry.bounds.y + entry.bounds.height <= canvas.height)
            test_check(entry.anchor.x >= 0.0)
            test_check(entry.anchor.x + entry.anchor.width <= canvas.width)
            # Every complete painted action row must fit inside its popup.
            test_check(36.0 + Float32(entry.action_count() - 1) * 28.0 + 24.0 <= entry.bounds.height)


def _hosted_tap(
    mut phone: HostedSceneComponent[InteractionShowcaseState], point: Point, pid: Int32
):
    phone.input(app_host.TOUCH_BEGIN, pid, point.x, point.y)
    phone.input(app_host.TOUCH_END, pid, point.x, point.y)


def test_phone_popup_taps() raises:
    # This is examples/mobile/interaction/application.mojo's actual host type.
    var phone = HostedSceneComponent[InteractionShowcaseState]()
    phone.bounds = Rect(0.0, 0.0, 402.0, 812.0)
    phone.input(app_host.ACTION, INTERACTION_SHOWCASE_SELECT_NEXT_ID, 0.0, 0.0)
    var selected_key = phone.component.collection.focus_key
    phone.input(app_host.ACTION, INTERACTION_SHOWCASE_DIALOG_ID, 0.0, 0.0)
    var view = phone.component.build(phone.bounds)
    var canvas = view.bounds_for(INTERACTION_SHOWCASE_CANVAS_ID)
    var popup = phone.component.popups.top_bounds()
    # The reported screen tap (327, 476) is content (327, 414): top inset 62.
    var accept = Point(327.0, canvas.y + popup.y + 48.0)
    _hosted_tap(phone, accept, 31)
    test_check(not phone.component.popups.is_open())
    test_check(phone.component.status == "Activated popup action 210 by pointer.")
    test_check(phone.component.collection.focus_key == selected_key)

    phone.input(app_host.ACTION, INTERACTION_SHOWCASE_DIALOG_ID, 0.0, 0.0)
    popup = phone.component.popups.top_bounds()
    # The four-pixel gap and the frame padding are not painted action rows.
    _hosted_tap(phone, Point(canvas.x + popup.x + 20.0, canvas.y + popup.y + 62.0), 32)
    test_check(phone.component.popups.is_open())
    _hosted_tap(phone, Point(canvas.x + popup.x + 4.0, canvas.y + popup.y + 48.0), 33)
    test_check(phone.component.popups.is_open())
    _hosted_tap(phone, Point(canvas.x + popup.x + 20.0, canvas.y + popup.y + 76.0), 34)
    test_check(not phone.component.popups.is_open())
    test_check(phone.component.status == "Activated popup action 211 by pointer.")
    test_check(phone.component.collection.focus_key == selected_key)

    phone.input(app_host.ACTION, INTERACTION_SHOWCASE_MENU_ID, 0.0, 0.0)
    popup = phone.component.popups.top_bounds()
    # The bottom of the second nested row was outside the old 82px popup.
    _hosted_tap(phone, Point(canvas.x + popup.x + 20.0, canvas.y + popup.y + 86.0), 35)
    test_check(phone.component.popups.depth() == 1)
    test_check(phone.component.status == "Activated popup action 110 by pointer.")
    test_check(phone.component.collection.focus_key == selected_key)


def test_phone_popup_dismissal() raises:
    # Small moves finish as clicks; larger moves and cancellation finish with
    # pointer terminals. All three must consume the dismissed popup's stream.
    for scenario in range(6):
        var terminal = scenario % 3
        var wide = scenario >= 3
        var phone = HostedSceneComponent[InteractionShowcaseState]()
        var width: Float32 = 760.0 if wide else 402.0
        phone.bounds = Rect(0.0, 0.0, width, 812.0)
        phone.input(app_host.ACTION, INTERACTION_SHOWCASE_SELECT_NEXT_ID, 0.0, 0.0)
        var selected_key = phone.component.collection.focus_key
        var tree_expanded = phone.component.tree.is_expanded(10)
        phone.input(app_host.ACTION, INTERACTION_SHOWCASE_MENU_ID, 0.0, 0.0)
        var view = phone.component.build(phone.bounds)
        # Leave only the root menu so the outside down dismisses its last layer.
        test_check(phone.component.update(Event(KeyEvent(KEY_ESCAPE)), view))
        test_check(phone.component.popups.depth() == 1)
        var canvas = view.bounds_for(INTERACTION_SHOWCASE_CANVAS_ID)
        var row = Point(canvas.x + 30.0, canvas.y + 90.0)
        if wide:
            # Tree selection uses click rather than the table's pointer down.
            row = Point(canvas.x + canvas.width - 140.0, canvas.y + 66.0)
        var distance: Float32 = 20.0 if terminal == 2 else 2.0
        var moved = Point(row.x + distance, row.y)
        phone.input(app_host.TOUCH_BEGIN, 41, row.x, row.y)
        test_check(not phone.component.popups.is_open())
        phone.input(app_host.TOUCH_UPDATE, 41, moved.x, moved.y)
        phone.input(
            Int32(app_host.POINTER_CANCEL if terminal == 1 else app_host.TOUCH_END),
            41, moved.x, moved.y,
        )
        test_check(phone.component.collection.focus_key == selected_key)
        test_check(phone.component.tree.is_expanded(10) == tree_expanded)
        test_check(phone.component.dismissed_popup_pointer_id == -1)
        test_check(phone.pointer_capture.captured_target(41) == -1)
        # Reusing the same pointer id starts an independent row selection.
        _hosted_tap(phone, row, 41)
        if wide:
            test_check(phone.component.tree.is_expanded(10) != tree_expanded)
        else:
            test_check(phone.component.collection.focus_index() == 1)
        selected_key = phone.component.collection.focus_key
        phone.input(app_host.ACTION, INTERACTION_SHOWCASE_DIALOG_ID, 0.0, 0.0)
        view = phone.component.build(phone.bounds)
        test_check(phone.component.update(Event(KeyEvent(KEY_ENTER)), view))
        test_check(not phone.component.popups.is_open())
        test_check(phone.component.status == "Activated popup action 210.")
        test_check(phone.component.collection.focus_key == selected_key)

    # Keyboard handling stays available while a dismissed child menu still
    # owns its pointer stream and the parent menu remains open.
    var state = InteractionShowcaseState()
    var view = state.build(Rect(0.0, 0.0, 760.0, 812.0))
    var canvas = view.bounds_for(INTERACTION_SHOWCASE_CANVAS_ID)
    test_check(state.update(action(INTERACTION_SHOWCASE_MENU_ID), view))
    var outside = Point(canvas.x + 30.0, canvas.y + 90.0)
    test_check(state.update(Event(PointerEvent(POINTER_DOWN_KIND, outside, 42, 1)), view))
    test_check(state.popups.depth() == 1)
    test_check(state.dismissed_popup_pointer_id == 42)
    test_check(state.update(Event(KeyEvent(KEY_ESCAPE)), view))
    test_check(not state.popups.is_open())
    test_check(state.update(Event(PointerEvent(POINTER_CANCEL_KIND, outside, 42, 0)), view))
    test_check(state.dismissed_popup_pointer_id == -1)


def main() raises:
    test_phone_popup_layout()
    test_phone_popup_taps()
    test_phone_popup_dismissal()
    var app = App[InteractionShowcaseState](InteractionShowcaseState(), Rect(0, 0, 760, 680))
    _ = app.runtime.set_focus(INTERACTION_SHOWCASE_CANVAS_ID)
    test_check(app.dispatch(Event(KeyEvent(KEY_DOWN))))
    test_check(app.focus_id() == INTERACTION_SHOWCASE_CANVAS_ID)
    test_check(app.component.collection.focus_index() == 2)
    var component = InteractionShowcaseState()
    var view = component.build(Rect(0.0, 0.0, 760.0, 680.0))
    var canvas = view.bounds_for(INTERACTION_SHOWCASE_CANVAS_ID)
    test_check(view.is_valid())
    test_check(component.collection.item_count() == 10)
    test_check(len(component.columns) == 3)
    test_check(component.tree.selection.item_count() == 3)
    test_check(component.scrollbar.can_scroll())
    test_check(component.scene(canvas, INTERACTION_SHOWCASE_CANVAS_ID).count() > 20)

    var increment = Event(ActionEvent(ACTION_INCREMENT))
    increment.set_target(INTERACTION_SHOWCASE_SELECT_NEXT_ID)
    test_check(not component.update(increment, view))
    test_check(component.update(action(INTERACTION_SHOWCASE_SELECT_NEXT_ID), view))
    test_check(component.collection.focus_index() == 2)
    test_check(component.update(action(INTERACTION_SHOWCASE_MOVE_ID), view))
    test_check(component.collection.key_at(4) == 114)
    test_check(component.update(action(INTERACTION_SHOWCASE_SORT_ID), view))
    test_check(component.columns[0].sort_order == COLUMN_SORT_DESCENDING)
    test_check(component.collection.key_at(7) == 114)
    test_check(component.update(action(INTERACTION_SHOWCASE_SCROLL_FORWARD_ID), view))
    test_check(component.scrollbar.offset == 32.0)
    test_check(component.update(action(INTERACTION_SHOWCASE_TREE_ID), view))
    test_check(not component.tree.is_expanded(10))

    test_check(component.update(action(INTERACTION_SHOWCASE_MENU_ID), view))
    test_check(component.popups.depth() == 2)
    test_check(component.update(Event(KeyEvent(KEY_ESCAPE)), view))
    test_check(component.popups.depth() == 1)
    test_check(component.update(Event(KeyEvent(KEY_ESCAPE)), view))
    test_check(component.popups.depth() == 0)

    test_check(component.update(action(INTERACTION_SHOWCASE_DIALOG_ID), view))
    test_check(component.popups.traps_focus())
    var dialog_offset = component.scrollbar.offset
    test_check(component.update(Event(ScrollEvent(
        Point(canvas.x + 40.0, canvas.y + 70.0),
        Point(0.0, 32.0),
    )), view))
    test_check(component.scrollbar.offset == dialog_offset)
    test_check(component.update(Event(KeyEvent(KEY_ESCAPE)), view))
    test_check(component.popups.depth() == 0)

    # The renderer-independent scrollbar policy also owns track clicks and
    # thumb drags when the scene is hosted by a real canvas node.
    component.reset()
    view = component.build(Rect(0.0, 0.0, 760.0, 680.0))
    canvas = view.bounds_for(INTERACTION_SHOWCASE_CANVAS_ID)
    var track_x = canvas.x + canvas.width - 232.0
    var thumb_down = Event(PointerEvent(
        POINTER_DOWN_KIND,
        Point(track_x + 5.0, canvas.y + 90.0),
        5,
        1,
    ))
    thumb_down.set_target(INTERACTION_SHOWCASE_CANVAS_ID)
    test_check(component.update(thumb_down, view))
    var thumb_move = Event(PointerEvent(
        POINTER_MOVE_KIND,
        Point(track_x + 5.0, canvas.y + 150.0),
        5,
        1,
    ))
    thumb_move.set_target(INTERACTION_SHOWCASE_CANVAS_ID)
    test_check(component.update(thumb_move, view))
    test_check(component.scrollbar.offset > 0.0)
    var thumb_up = Event(PointerEvent(
        POINTER_UP_KIND,
        Point(track_x + 5.0, canvas.y + 150.0),
        5,
        0,
    ))
    thumb_up.set_target(INTERACTION_SHOWCASE_CANVAS_ID)
    test_check(component.update(thumb_up, view))
    test_check(component.scrollbar_pointer_id == -1)

    component.reset()
    view = component.build(Rect(0.0, 0.0, 760.0, 680.0))
    canvas = view.bounds_for(INTERACTION_SHOWCASE_CANVAS_ID)
    var native_thumb_down = Event(PointerEvent(
        POINTER_DOWN_KIND,
        Point(track_x + 5.0, canvas.y + 90.0),
        7,
        1,
    ))
    native_thumb_down.set_target(INTERACTION_SHOWCASE_CANVAS_ID)
    test_check(component.update(native_thumb_down, view))
    var native_thumb_begin = Event(PointerEvent(
        DRAG_BEGIN_KIND,
        Point(track_x + 5.0, canvas.y + 90.0),
        7,
        1,
    ))
    native_thumb_begin.set_target(INTERACTION_SHOWCASE_CANVAS_ID)
    test_check(component.update(native_thumb_begin, view))
    var native_thumb_move = Event(PointerEvent(
        DRAG_UPDATE_KIND,
        Point(track_x + 5.0, canvas.y + 150.0),
        7,
        1,
    ))
    native_thumb_move.set_target(INTERACTION_SHOWCASE_CANVAS_ID)
    test_check(component.update(native_thumb_move, view))
    test_check(component.scrollbar.offset > 0.0)
    var native_thumb_drop = Event(PointerEvent(
        DROP_KIND,
        Point(track_x + 5.0, canvas.y + 150.0),
        7,
        0,
    ))
    native_thumb_drop.set_target(INTERACTION_SHOWCASE_CANVAS_ID)
    test_check(component.update(native_thumb_drop, view))
    test_check(component.scrollbar_pointer_id == -1)

    component.reset()
    view = component.build(Rect(0.0, 0.0, 760.0, 680.0))
    canvas = view.bounds_for(INTERACTION_SHOWCASE_CANVAS_ID)
    var track_click = Event(PointerEvent(
        POINTER_DOWN_KIND,
        Point(track_x + 5.0, canvas.y + 230.0),
        6,
        1,
    ))
    track_click.set_target(INTERACTION_SHOWCASE_CANVAS_ID)
    test_check(component.update(track_click, view))
    test_check(component.scrollbar.offset == component.scrollbar.max_offset())

    component.reset()
    view = component.build(Rect(0.0, 0.0, 760.0, 680.0))
    canvas = view.bounds_for(INTERACTION_SHOWCASE_CANVAS_ID)
    var wheel = Event(ScrollEvent(
        Point(canvas.x + 40.0, canvas.y + 70.0),
        Point(0.0, 32.0),
    ))
    test_check(component.update(wheel, view))
    test_check(component.scrollbar.offset == 32.0)

    # Tree rows and popup actions use the same canvas hit route as the table.
    component.reset()
    view = component.build(Rect(0.0, 0.0, 760.0, 680.0))
    canvas = view.bounds_for(INTERACTION_SHOWCASE_CANVAS_ID)
    var tree_click = Event(ClickEvent(
        Point(canvas.x + canvas.width - 180.0, canvas.y + 66.0)
    ))
    tree_click.set_target(INTERACTION_SHOWCASE_CANVAS_ID)
    test_check(component.update(tree_click, view))
    test_check(not component.tree.is_expanded(10))
    test_check(component.tree.selection.focus_key == 10)

    test_check(component.update(action(INTERACTION_SHOWCASE_MENU_ID), view))
    var popup = component.popups.top_bounds()
    var popup_click = Event(ClickEvent(
        Point(canvas.x + popup.x + 20.0, canvas.y + popup.y + 48.0)
    ))
    popup_click.set_target(INTERACTION_SHOWCASE_CANVAS_ID)
    test_check(component.update(popup_click, view))
    test_check(component.popups.depth() == 1)

    component.reset()
    view = component.build(Rect(0.0, 0.0, 760.0, 680.0))
    canvas = view.bounds_for(INTERACTION_SHOWCASE_CANVAS_ID)
    var down = Event(PointerEvent(
        POINTER_DOWN_KIND,
        Point(canvas.x + 30.0, canvas.y + 90.0),
        4,
        1,
    ))
    down.set_target(INTERACTION_SHOWCASE_CANVAS_ID)
    test_check(component.update(down, view))
    var move = Event(PointerEvent(
        POINTER_MOVE_KIND,
        Point(canvas.x + 30.0, canvas.y + 122.0),
        4,
        1,
    ))
    move.set_target(INTERACTION_SHOWCASE_CANVAS_ID)
    test_check(component.update(move, view))
    test_check(component.reorder.is_dragging())
    var up = Event(PointerEvent(
        POINTER_UP_KIND,
        Point(canvas.x + 30.0, canvas.y + 122.0),
        4,
        0,
    ))
    up.set_target(INTERACTION_SHOWCASE_CANVAS_ID)
    test_check(component.update(up, view))
    test_check(component.collection.key_at(2) == 107)

    component.reset()
    view = component.build(Rect(0.0, 0.0, 760.0, 680.0))
    canvas = view.bounds_for(INTERACTION_SHOWCASE_CANVAS_ID)
    var native_down = Event(PointerEvent(
        POINTER_DOWN_KIND,
        Point(canvas.x + 30.0, canvas.y + 90.0),
        8,
        1,
    ))
    native_down.set_target(INTERACTION_SHOWCASE_CANVAS_ID)
    test_check(component.update(native_down, view))
    var native_begin = Event(PointerEvent(
        DRAG_BEGIN_KIND,
        Point(canvas.x + 30.0, canvas.y + 90.0),
        8,
        1,
    ))
    native_begin.set_target(INTERACTION_SHOWCASE_CANVAS_ID)
    test_check(component.update(native_begin, view))
    var native_move = Event(PointerEvent(
        DRAG_UPDATE_KIND,
        Point(canvas.x + 30.0, canvas.y + 122.0),
        8,
        1,
    ))
    native_move.set_target(INTERACTION_SHOWCASE_CANVAS_ID)
    test_check(component.update(native_move, view))
    test_check(component.reorder.is_dragging())
    var native_drop = Event(PointerEvent(
        DROP_KIND,
        Point(canvas.x + 30.0, canvas.y + 122.0),
        8,
        0,
    ))
    native_drop.set_target(INTERACTION_SHOWCASE_CANVAS_ID)
    test_check(component.update(native_drop, view))
    test_check(component.collection.key_at(2) == 107)
    test_check(component.scene(canvas, INTERACTION_SHOWCASE_CANVAS_ID).count() > 20)

    # An open scene popup owns the pointer stream: clicking its modal outside
    # area must not move focus to the underlying canvas or leave it pressed.
    var popup_app = App[InteractionShowcaseState](
        InteractionShowcaseState(),
        Rect(0.0, 0.0, 760.0, 680.0),
    )
    var focus_before_popup = popup_app.focus_id()
    test_check(popup_app.dispatch(action(INTERACTION_SHOWCASE_DIALOG_ID)))
    var popup_canvas = popup_app.view.bounds_for(INTERACTION_SHOWCASE_CANVAS_ID)
    var outside_popup = Point(popup_canvas.x + 20.0, popup_canvas.y + 20.0)
    test_check(popup_app.dispatch(Event(PointerEvent(
        POINTER_DOWN_KIND,
        outside_popup,
        12,
        1,
    ))))
    test_check(popup_app.focus_id() == focus_before_popup)
    test_check(popup_app.dispatch(Event(PointerEvent(
        POINTER_UP_KIND,
        outside_popup,
        12,
        0,
    ))))
    test_check(popup_app.focus_id() == focus_before_popup)
    test_check(popup_app.pressed_id() == -1)
    test_check(popup_app.component.popups.is_open())
    test_check(popup_app.dispatch(Event(KeyEvent(KEY_ESCAPE))))
    test_check(not popup_app.component.popups.is_open())
    print("Moxi interaction-showcase test passed")
