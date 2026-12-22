"""S4 probe: one ordinary App model, two explicit presentation modes."""
from std.ffi import external_call
from std.sys.defines import get_defined_int
from std.collections import List
from std.sys import argv
from std.time import perf_counter_ns
from std.testing import assert_true, assert_equal
from moxi import App, Rect, Point, WindowConfig
from moxi.macos import MacOSRenderer
from moxi.native_instance import MacOSWindowInstance
from moxi.event import *
from moxi_spatial import (SpatialViewport,SpatialPoint,SpatialObject,SpatialClip,SpatialCommand,SpatialMetric,SpatialTiming,WorldPanel,PanelMode,PanelPhase,PanelResult)
from controls import Controls

struct Probe:
    var app: App[Controls]
    var mode: PanelMode
    var message: String
    var saved_level: Float32
    var dragging: Bool
    var frames: Int
    def __init__(out self):
        self.app = App[Controls](Controls(),Rect(0,0,400,240))
        self.mode = PanelMode.WORLD
        self.message = "Oblique ordinary controls. Text focus can be probed; use F6 for native editing."
        self.saved_level = 40
        self.dragging = False
        self.frames = 0
    def cancel(mut self,panel: WorldPanel):
        _ = panel.route(PanelPhase.CANCEL,0,0)
        var e = Event()
        e.kind = POINTER_CANCEL_KIND
        _ = self.app.dispatch(e)
        if self.dragging:
            _ = self.app.component.slider.set_value(self.saved_level)
            self.app.rebuild()
        self.dragging = False
    def event(mut self,panel: WorldPanel,event: Event) raises:
        var e = event
        if e.kind == WINDOW_RESIZED_KIND or e.kind == NONE_KIND:
            return
        if (e.kind == KEY_DOWN_KIND and e.key == KEY_F6) or (e.kind == POINTER_DOWN_KIND and e.position.y >= 60 and e.position.y <= 95):
            self.cancel(panel)
            self.mode = PanelMode.SCREEN if self.mode == PanelMode.WORLD else PanelMode.WORLD
            self.message = "Same text, button count and level. Screen route retains native text / semantic coordinates."
            return
        if e.kind == POINTER_CANCEL_KIND:
            self.cancel(panel)
            return
        if e.kind == KEY_DOWN_KIND and e.key == KEY_ESCAPE:
            if self.app.component.input.has_composition():
                self.app.component.input.clear_composition()
            else:
                self.cancel(panel)
                _ = self.app.dispatch(Event(FocusEvent(self.app.focus_id(),False)))
            self.message = "Cancelled; provisional slider value restored. Tab re-enters ordinary controls."
            return
        var pointer = e.kind == POINTER_DOWN_KIND or e.kind == POINTER_MOVE_KIND or e.kind == DRAG_UPDATE_KIND or e.kind == POINTER_UP_KIND or e.kind == DROP_KIND or e.kind == DRAG_BEGIN_KIND
        if pointer:
            if e.kind == DRAG_BEGIN_KIND:
                return
            if e.kind == POINTER_DOWN_KIND:
                self.saved_level = self.app.component.slider.value
            if self.mode == PanelMode.WORLD:
                var phase = PanelPhase.PROBE
                if e.kind == POINTER_DOWN_KIND:
                    phase = PanelPhase.DOWN
                elif e.kind == DRAG_UPDATE_KIND:
                    phase = PanelPhase.MOVE
                elif e.kind == POINTER_UP_KIND or e.kind == DROP_KIND:
                    phase = PanelPhase.UP
                var result = panel.route(phase,Float64(e.position.x),Float64(e.position.y))
                if result != PanelResult.HIT:
                    if self.dragging or self.app.pressed_id() != -1:
                        self.cancel(panel)
                    return
                e.position = Point(Float32(panel.local_x()),Float32(panel.local_y()))
            if e.kind == POINTER_DOWN_KIND:
                self.dragging = self.app.hit_test(e.position) == 3
            # AppKit can still deliver a drag after Escape or a mode switch.
            # Without a press App would retarget it to the hovered control.
            if e.kind == DRAG_UPDATE_KIND and self.app.pressed_id() == -1:
                return
            if e.kind == DROP_KIND:
                e.kind = POINTER_UP_KIND
            _ = self.app.dispatch(e)
            if e.kind == POINTER_UP_KIND:
                self.dragging = False
            return
        # World keyboard control is scoped; native composition is explicitly
        # unsupported there. Synthetic source-owner protocol is replayed below.
        var text_event = e.kind == TEXT_INPUT_KIND or e.kind == COMPOSITION_UPDATE_KIND or e.kind == COMPOSITION_END_KIND
        if self.mode == PanelMode.WORLD and self.app.focus_id() == 1 and text_event:
            self.message = "World text editing is experimental. Press F6 to edit this same field on screen."
            return
        _ = self.app.dispatch(e)


def label(slot: Int32, var title: String, x: Float32, y: Float32, w: Float32, h: Float32,
          r: Float32, g: Float32, b: Float32, size: Float32):
    external_call["moxi_window_set_label_at", NoneType](
        slot, title.as_c_string_span().ptr(), x, y, w, h, r, g, b, Float32(1), size, Int(1)
    )


def hide_semantics():
    external_call["moxi_window_begin_accessibility", NoneType]()
    external_call["moxi_window_end_accessibility", NoneType]()


def draw(mut probe: Probe,window: MacOSWindowInstance,source: MacOSWindowInstance,view: SpatialViewport,panel: WorldPanel) raises:
    var renderer = MacOSRenderer()
    if probe.mode == PanelMode.WORLD:
        source.activate()
        _ = probe.app.resize(Rect(0,0,400,240))
        probe.app.rebuild()
        probe.app.render(renderer)
        window.activate()
        external_call["moxi_window_begin_frame", NoneType]()
        external_call["moxi_window_set_surface", NoneType](Float32(0.025), Float32(0.04), Float32(0.065), Float32(1))
        assert_true(panel.render(source.handle,0))
        source.activate()
        hide_semantics()
        window.activate()
        hide_semantics()
        panel.bind_text_geometry(source.handle, probe.app.focus_id() == 1)
    else:
        window.activate()
        WorldPanel.unbind_text_geometry()
        var x = Float32(panel.project_x(0,0))
        var y = Float32(panel.project_y(0,0))
        assert_true(x == x and y == y)
        _ = probe.app.resize(Rect(x,y,400,240))
        probe.app.rebuild()
        probe.app.render(renderer)
    var mode = "WORLD / perspective texture + depth + ray mapping" if probe.mode == PanelMode.WORLD else "PROJECTED SCREEN EDITOR / ordinary native coordinates"
    external_call["moxi_window_set_clip", NoneType](Int(0), Float32(0), Float32(0), Float32(0), Float32(0))
    label(40, "S4 / WORLD PANEL FEASIBILITY", 24, 18, 950, 40, 0.93, 0.96, 1, 27)
    label(41, mode, 26, 65, 940, 30, 0.40, 0.76, 1, 16)
    label(42, probe.message, 26, 560, 940, 54, 0.92, 0.76, 0.40, 15)
    label(43, "F6 / click mode title: switch  •  Tab: controls  •  Escape: cancel / leave controls", 26, 632, 940, 26, 0.75, 0.82, 0.9, 14)
    label(44, "Experimental copied-image Metal. Experimental range geometry; use screen mode for editing. VoiceOver paused.", 26, 665, 950, 25, 0.64, 0.72, 0.82, 13)
    external_call["moxi_window_end_frame", NoneType]()
    probe.frames += 1


def capture(window: MacOSWindowInstance,directory: String,name: String,outline_range: Bool = False) raises:
    window.activate()
    var path = directory+"/"+name+".png"
    if outline_range:
        external_call["moxi_text_replay_capture_text_range",NoneType](path.as_c_string_span().ptr(), Int32(3), Int32(2))
    else:
        assert_true(external_call["moxi_replay_capture", Int32](path.as_c_string_span().ptr()) != 0)


def drain(mut window: MacOSWindowInstance,mut probe: Probe,panel: WorldPanel) raises:
    var e = window.poll_event()
    while e.kind != NONE_KIND:
        probe.event(panel,e)
        e = window.poll_event()


def pointer(mut window: MacOSWindowInstance,mut probe: Probe,panel: WorldPanel,phase: Int32,x: Float64,y: Float64) raises:
    window.activate()
    var kind = POINTER_DOWN_KIND if phase == 0 else (DRAG_UPDATE_KIND if phase == 1 else POINTER_UP_KIND)
    external_call["moxi_replay_inject",NoneType](Int32(kind), Float32(panel.project_x(x,y)), Float32(panel.project_y(x,y)), Int32(0), Int32(0))
    drain(window,probe,panel)


def replay(mut window: MacOSWindowInstance,mut source: MacOSWindowInstance,mut probe: Probe,view: SpatialViewport,panel: WorldPanel,directory: String) raises:
    window.activate()
    external_call["moxi_text_replay_clear_events",NoneType]()
    var cold = perf_counter_ns()
    draw(probe,window,source,view,panel)
    print("COLD",Float64(perf_counter_ns()-cold)/1e6)
    source.activate()
    assert_equal(external_call["moxi_text_replay_has_accessibility", Int32](), Int32(0))
    window.activate()
    assert_equal(external_call["moxi_text_replay_has_accessibility", Int32](), Int32(0))
    capture(window,directory,"01-oblique")
    var bounds = probe.app.view.bounds_for(3)
    var slider_y = Float64(bounds.y+bounds.height/2)
    # Hover is routed to the slider, but does not start a gesture.
    external_call["moxi_replay_tracking",NoneType](
        Int32(1),Float32(panel.project_x(300,slider_y)),Float32(panel.project_y(300,slider_y))
    )
    drain(window,probe,panel)
    assert_equal(probe.app.hover_id(),3)
    assert_equal(probe.app.component.slider.value,Float32(40))
    pointer(window,probe,panel,0,100,slider_y)
    pointer(window,probe,panel,1,500,slider_y)
    assert_true(probe.dragging)
    assert_equal(probe.app.component.slider.value,Float32(100))
    probe.message = "Ray slider capture continues to local x=500, beyond the 400-point panel. Level = 100."
    draw(probe,window,source,view,panel)
    capture(window,directory,"02-capture-outside")
    pointer(window,probe,panel,2,500,slider_y)
    assert_true(not probe.dragging)
    var b = probe.app.view.bounds_for(2)
    # A revision change invalidates capture even on a still-visible button.
    pointer(window,probe,panel,0,100,Float64(b.y+10))
    assert_equal(probe.app.pressed_id(),2)
    assert_true(view.set_clip(SpatialClip(True,SpatialPoint(1,0,0),-3)))
    pointer(window,probe,panel,2,100,Float64(b.y+10))
    assert_equal(probe.app.pressed_id(),-1)
    assert_equal(probe.app.component.clicks,0)
    assert_true(view.set_clip(SpatialClip(False,SpatialPoint(1,0,0),0)))
    pointer(window,probe,panel,0,100,Float64(b.y+10))
    pointer(window,probe,panel,2,100,Float64(b.y+10))
    assert_equal(probe.app.component.clicks,1)
    b = probe.app.view.bounds_for(1)
    pointer(window,probe,panel,0,110,Float64(b.y+14))
    pointer(window,probe,panel,2,110,Float64(b.y+14))
    assert_equal(probe.app.focus_id(),1)
    draw(probe,window,source,view,panel)
    source.activate()
    var renderer = MacOSRenderer()
    probe.app.rebuild()
    probe.app.render(renderer)
    assert_equal(external_call["moxi_text_replay_visible_control_roles",Int32](),Int32(7))
    var identity = external_call["moxi_text_replay_editor_identity",UInt64]()
    var caret_x = external_call["moxi_text_replay_caret_position",Float64](Int32(0))
    var caret_y = external_call["moxi_text_replay_caret_position",Float64](Int32(1))
    var expected_x = panel.project_x(caret_x,caret_y)
    var expected_y = panel.project_y(caret_x,caret_y)
    assert_true(abs(expected_x-caret_x)>50)
    print("BASELINE_SOURCE_ONLY local_caret",caret_x,caret_y,"required_projected",expected_x,expected_y)
    external_call["moxi_text_replay_marked_text",NoneType]()
    # Drain source-owner protocol events directly to the ordinary runtime.
    var e = source.poll_event()
    while e.kind != NONE_KIND:
        if e.kind == COMPOSITION_UPDATE_KIND or e.kind == COMPOSITION_END_KIND:
            _ = probe.app.dispatch(e)
        e = source.poll_event()
    assert_true(not probe.app.component.input.has_composition())
    probe.message = "Projected native text range on oblique plane. F6 opens the supported screen editor."
    draw(probe,window,source,view,panel)
    source.activate()
    assert_equal(external_call["moxi_text_replay_editor_identity",UInt64](),identity)
    window.activate()
    external_call["moxi_text_replay_check_projected_range",NoneType](view._handle,source.handle,Int32(1))
    capture(window,directory,"03-projected-range",True)
    # Half-space clips the left side; foreground real scene geometry occludes right.
    assert_true(view.set_clip(SpatialClip(True,SpatialPoint(1,0,0),0)))
    draw(probe,window,source,view,panel)
    external_call["moxi_text_replay_check_projected_range",NoneType](view._handle,source.handle,Int32(0))
    var objects = List[SpatialObject]()
    objects.append(SpatialObject(91,SpatialPoint(.8,0,.8),0,.8,SpatialPoint(.9,.25,.18)))
    assert_true(view.replace_objects(objects))
    assert_true(panel.route(PanelPhase.DOWN,panel.project_x(50,100),panel.project_y(50,100)) == PanelResult.HIDDEN)
    assert_true(panel.route(PanelPhase.DOWN,panel.project_x(250,120),panel.project_y(250,120)) == PanelResult.HIDDEN)
    probe.message = "Clip removes left half; red scene geometry depth-occludes panel. Hidden click rejected."
    draw(probe,window,source,view,panel)
    capture(window,directory,"04-hidden-click")
    assert_true(view.set_clip(SpatialClip(False,SpatialPoint(1,0,0),0)))
    objects.clear()
    assert_true(view.replace_objects(objects))
    probe.event(panel,Event(KeyEvent(KEY_F6)))
    draw(probe,window,source,view,panel)
    window.activate()
    assert_equal(external_call["moxi_text_replay_visible_control_roles",Int32](),Int32(7))
    external_call["moxi_text_replay_marked_text",NoneType]()
    var insertion = String(" · native")
    external_call["moxi_text_replay_insert_text",NoneType](insertion.as_c_string_span().ptr())
    drain(window,probe,panel)
    assert_true("native" in probe.app.component.input.text)
    # Selection / clipboard command semantics use the ordinary App contract.
    _ = probe.app.dispatch(Event(KeyEvent(KEY_A,MOD_COMMAND)))
    assert_true(probe.app.component.input.has_selection())
    _ = probe.app.dispatch(Event(KeyEvent(KEY_C,MOD_COMMAND)))
    assert_equal(probe.app.clipboard,probe.app.component.input.text)
    _ = probe.app.dispatch(Event(KeyEvent(KEY_V,MOD_COMMAND)))
    assert_true("native" in probe.app.component.input.text)
    var old_text = probe.app.component.input.text
    _ = probe.app.dispatch(Event(KeyEvent(KEY_TAB)))
    assert_equal(probe.app.focus_id(),2)
    _ = probe.app.dispatch(Event(KeyEvent(KEY_ENTER)))
    assert_equal(probe.app.component.clicks,2)
    _ = probe.app.dispatch(Event(KeyEvent(KEY_TAB)))
    assert_equal(probe.app.focus_id(),3)
    _ = probe.app.dispatch(Event(KeyEvent(KEY_LEFT)))
    assert_equal(probe.app.component.slider.value,Float32(99))
    assert_equal(probe.app.component.input.text,old_text)
    _ = probe.app.dispatch(Event(FocusEvent(1)))
    probe.message = "Screen: same model; native insert / marked-text callbacks, selection, clipboard, Tab and arrows verified."
    draw(probe,window,source,view,panel)
    window.activate()
    external_call["moxi_text_replay_check_field_protocol",NoneType]()
    drain(window,probe,panel)
    assert_equal(probe.app.component.input.text,old_text)
    var screen_caret_x = external_call["moxi_text_replay_caret_position",Float64](Int32(0))
    var screen_caret_y = external_call["moxi_text_replay_caret_position",Float64](Int32(1))
    var screen_bounds = probe.app.view.bounds_for(1)
    assert_true(screen_caret_x >= Float64(screen_bounds.x) and screen_caret_x <= Float64(screen_bounds.x+screen_bounds.width))
    assert_true(screen_caret_y >= Float64(screen_bounds.y) and screen_caret_y <= Float64(screen_bounds.y+screen_bounds.height))
    print("SCREEN_CARET_PASS",screen_caret_x,screen_caret_y)
    capture(window,directory,"05-screen-editor",True)
    probe.event(panel,Event(KeyEvent(KEY_F6)))
    draw(probe,window,source,view,panel)
    pointer(window,probe,panel,0,100,slider_y)
    pointer(window,probe,panel,1,240,slider_y)
    probe.event(panel,Event(KeyEvent(KEY_ESCAPE)))
    pointer(window,probe,panel,2,240,slider_y)
    assert_equal(probe.app.component.slider.value,Float32(99))
    assert_true(not probe.dragging)
    probe.message = "PASS ray/capture/cancel, shared state, native screen contracts. Projected range verified. World editing experimental."
    draw(probe,window,source,view,panel)
    capture(window,directory,"06-cancel-recovery")
    var submissions = view.metric(SpatialMetric.SUBMISSIONS)
    for _ in range(100):
        assert_true(panel.route(PanelPhase.PROBE,panel.project_x(200,100),panel.project_y(200,100)) == PanelResult.HIT)
    assert_equal(view.metric(SpatialMetric.SUBMISSIONS),submissions)
    print("IDLE_REUSE 100 mappings zero submissions; frames",probe.frames)
    var target = view.metric(SpatialMetric.TARGET_ID)
    var geometry = view.metric(SpatialMetric.GEOMETRY_ID)
    var uploads = view.metric(SpatialMetric.UPLOADS)
    for _ in range(30):
        var start = perf_counter_ns()
        draw(probe,window,source,view,panel)
        print("WARM",Float64(perf_counter_ns()-start)/1e6,view.timing(SpatialTiming.TOTAL))
    assert_equal(view.metric(SpatialMetric.TARGET_ID),target)
    assert_equal(view.metric(SpatialMetric.GEOMETRY_ID),geometry)
    assert_equal(view.metric(SpatialMetric.UPLOADS),uploads)
    print("REUSE_PASS 30 draws stable target and geometry; zero scene uploads; panel snapshots/uploads 30")
    # The native drag continues until mouse-up even after a mode switch.
    pointer(window,probe,panel,0,100,slider_y)
    pointer(window,probe,panel,1,240,slider_y)
    assert_true(probe.app.component.slider.value != 99)
    probe.event(panel,Event(KeyEvent(KEY_F6)))
    draw(probe,window,source,view,panel)
    var screen_slider = probe.app.view.bounds_for(3)
    for kind in [DRAG_UPDATE_KIND, POINTER_UP_KIND, POINTER_MOVE_KIND]:
        external_call["moxi_replay_inject",NoneType](Int32(kind),screen_slider.x+40,screen_slider.y+12,Int32(0),Int32(0))
        drain(window,probe,panel)
        assert_equal(probe.app.pressed_id(),-1)
        assert_equal(probe.app.component.slider.value,Float32(99))
    assert_equal(probe.app.hover_id(),3)
    # A fresh screen press still owns the next drag.
    for kind in [POINTER_DOWN_KIND, DRAG_UPDATE_KIND, POINTER_UP_KIND]:
        var dx = 40 if kind == POINTER_DOWN_KIND else 300
        external_call["moxi_replay_inject",NoneType](Int32(kind),screen_slider.x+Float32(dx),screen_slider.y+12,Int32(0),Int32(0))
        drain(window,probe,panel)
        if kind == POINTER_DOWN_KIND:
            assert_true(probe.app.component.slider.value < 20)
    assert_true(probe.app.component.slider.value > 70 and probe.app.component.slider.value < 90)
    assert_equal(probe.app.pressed_id(),-1)
    print("PASS D08 ordinary component native replay; synthetic protocols only; world promotion rejected")


def main() raises:
    var source = MacOSWindowInstance()
    var config = WindowConfig("D08 component texture owner",400,240)
    config.resizable = False
    source.open(config,80,600)
    source.hide()
    var window = MacOSWindowInstance()
    config = WindowConfig("Moxi · S4 world panel experiment",1000,710)
    config.resizable = False
    window.open(config,40,850)
    var view = SpatialViewport()
    var objects = List[SpatialObject]()
    assert_true(view.replace_objects(objects))
    assert_true(view.viewport(30,110,940,420,1))
    var camera = view.camera()
    camera.yaw = 0.55
    camera.pitch = 0.22
    camera.distance = 6
    assert_true(view.set_camera(camera))
    assert_true(view.mount(window.handle))
    var panel = WorldPanel(view)
    assert_true(panel.configure(SpatialPoint(-2,1.2,0),SpatialPoint(4,0,0),SpatialPoint(0,-2.4,0)))
    var probe = Probe()
    var args = argv()
    if len(args)>=3 and args[1]=="--replay":
        comptime if get_defined_int["MOXI_REPLAY", 0]():
            replay(window,source,probe,view,panel,args[2])
        else:
            raise Error("Build with replay support to run --replay")
    else:
        draw(probe,window,source,view,panel)
        while window.is_open():
            var e = window.poll_event()
            if e.kind != NONE_KIND:
                probe.event(panel,e)
                draw(probe,window,source,view,panel)
            else:
                window.wait(0.05)
    view.close()
    source.close()
    window.close()
