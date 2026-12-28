"""Interactive line-fractal explorer, ported from Xilem's paint example."""

from moxi.desktop import AcceleratedCanvasPainter
from moxi import App, NONE_KIND, Rect, WindowConfig
from moxi_fractal import (
    FRACTAL_CANVAS_ID,
    FRACTAL_SCROLL_ID,
    FractalCanvasPainter,
    FractalState,
)
from moxi.desktop import DesktopClipboard, DesktopCanvasPainter, DesktopRenderer, DesktopWindow


def repaint[Painter: FractalCanvasPainter](
    mut app: App[FractalState],
    mut painter: Painter,
) raises:
    """Paint the component-owned canvas after the retained widget frame."""
    var canvas = app.view.bounds_for(FRACTAL_CANVAS_ID)
    var viewport = app.view.bounds_for(FRACTAL_SCROLL_ID)
    var clip = viewport.intersection(canvas)
    app.component.paint_canvas(painter, canvas, clip)


def run_loop[Painter: FractalCanvasPainter](
    mut app: App[FractalState],
    mut window: DesktopWindow,
    mut renderer: DesktopRenderer,
    mut painter: Painter,
) raises:
    """Run the shared interactive scenario with either canvas backend."""
    if app.component.advance_frame():
        app.rebuild()
    app.render(renderer)
    repaint(app, painter)
    window.present()

    var clipboard = DesktopClipboard()
    while window.is_open():
        window.wait_for_work(1.0 / 60.0)
        window.pump()
        var changed = app.tick(1.0 / 60.0)
        var event = window.poll_event()
        while event.kind != NONE_KIND:
            changed = app.dispatch_with_clipboard(event, clipboard) or changed
            event = window.poll_event()
        if app.component.advance_frame():
            app.rebuild()
            changed = True
        if changed:
            app.render(renderer)
            repaint(app, painter)
            window.present()


def main() raises:
    var window = DesktopWindow()
    var renderer = DesktopRenderer(present_on_end_frame=False)
    window.open(WindowConfig("Moxi Interactive Line Fractal", 1180.0, 900.0))
    var size = window.size()
    var app = App[FractalState](
        FractalState(),
        Rect(0.0, 0.0, size.width, size.height),
    )

    # Prefer Metal for the dense canvas while leaving controls, accessibility,
    # and the no-GPU fallback on the established AppKit host.
    var metal_painter = AcceleratedCanvasPainter()
    var initial_canvas = app.view.bounds_for(FRACTAL_CANVAS_ID)
    if metal_painter.is_ready() and metal_painter.attach_to_window(initial_canvas):
        run_loop(app, window, renderer, metal_painter)
        metal_painter.shutdown()
        return

    metal_painter.shutdown()
    var fallback_painter = DesktopCanvasPainter()
    run_loop(app, window, renderer, fallback_painter)
