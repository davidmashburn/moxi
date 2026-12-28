"""Normal native entry point. The replay only supplies native input callbacks."""
from std.os import getenv
from std.sys import argv
from std.sys.defines import get_defined_int
from moxi import App, Rect, WindowConfig
from moxi.desktop import DesktopWindow, DesktopRenderer, DesktopCanvasSceneRenderer, DesktopClipboard
from screen import InvestigationScreen
from selection import load_selection, SELECTION_OPTION
from runtime import render, dispatch_pending
from replay import replay, replay_selection, REOPEN_MODE
from layout_replay import replay_layout
from unicode_replay import replay_unicode


comptime SELECTION_REPLAY = "selection"
comptime REOPEN_SELECTION_REPLAY = "selection-reopen"


def main() raises:
    var screen = InvestigationScreen()
    var args = argv()
    if len(args) > 1:
        if len(args) != 3 or String(args[1]) != SELECTION_OPTION:
            raise Error("Usage: investigation [--selection PATH.selected.csv]")
        screen.model = load_selection(String(args[2]))
        screen.status = "Frozen workbench selection. Name and fit it directly. Collect or Live replaces these IDs."
    var config = WindowConfig("Moxi | Investigation tools", 1140, 860)
    config.set_min_size(980, 800)
    var window = DesktopWindow()
    window.open(config)
    var size = window.size()
    var app = App(screen^, Rect(0, 0, size.width, size.height))
    var renderer = DesktopRenderer(present_on_end_frame=False)
    var plots = DesktopCanvasSceneRenderer()
    var clipboard = DesktopClipboard()
    _ = render(app, window, renderer, plots)
    comptime if get_defined_int["MOXI_REPLAY", 0]():
        var selection = getenv("MOXI_I10_REPLAY", "")
        var mode: Int32 = 0
        if selection == SELECTION_REPLAY or selection == REOPEN_SELECTION_REPLAY:
            replay_selection(app, window, renderer, plots, selection == REOPEN_SELECTION_REPLAY)
            return
        if selection == "create":
            mode = 1
        elif selection == "reopen":
            mode = REOPEN_MODE
        elif selection == "invalid":
            mode = 3
        elif selection == "write-failure":
            mode = 4
        elif selection:
            raise Error("Unknown investigation replay mode")
        var unicode_case = getenv("MOXI_I10_UNICODE_CHECK", "")
        if unicode_case:
            if unicode_case != "live" and unicode_case != "frozen":
                raise Error("Unknown Unicode replay case")
            replay_unicode(app, window, renderer, plots, mode == REOPEN_MODE, unicode_case == "live")
            return
        var layout = getenv("MOXI_I10_LAYOUT_CHECK", "")
        if layout:
            if layout != "1":
                raise Error("Unknown layout replay case")
            replay_layout(app, window, renderer, plots, mode == REOPEN_MODE)
            return
        if mode:
            replay(app, window, renderer, plots, mode)
            return
    while window.is_open():
        window.wait_for_work(1.0 / 60.0)
        var changed = app.tick(1.0 / 60.0)
        changed = dispatch_pending(app, window, clipboard) or changed
        if changed:
            _ = render(app, window, renderer, plots)
