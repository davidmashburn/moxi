"""The normal event/render loop shared with native UI replay."""
from moxi import desktop_frame
from moxi import App
from moxi.event import NONE_KIND
from moxi.desktop import set_paint_cache
from moxi.desktop import DesktopWindow, DesktopRenderer, DesktopCanvasSceneRenderer, DesktopClipboard
from screen import InvestigationScreen, C0_ID, C1_ID, C2_ID


def render(mut app: App[InvestigationScreen], mut window: DesktopWindow, mut renderer: DesktopRenderer, mut plots: DesktopCanvasSceneRenderer) raises -> Int:
    app.render(renderer)
    var refresh = app.component.refresh_plots(app.view)
    if refresh[1]:
        set_paint_cache(app.component.model.fitted)
        plots.set_clip(app.root_bounds)
        plots.render_scene(app.component.retained_plot_scene())
    window.present()
    var coefficient_focus = app.focus_id() == C0_ID or app.focus_id() == C1_ID or app.focus_id() == C2_ID
    desktop_frame.scroll_editor(Int32(coefficient_focus))
    return refresh[0]


def dispatch_pending(mut app: App[InvestigationScreen], mut window: DesktopWindow, mut clipboard: DesktopClipboard) raises -> Bool:
    window.pump()
    var changed = False
    var event = window.poll_event()
    while event.kind != NONE_KIND:
        changed = app.dispatch_with_clipboard(event, clipboard) or changed
        event = window.poll_event()
    return changed
