"""Drive the Data Workbench through AppKit in a private working directory."""
from std.sys import argv
from std.os import getenv
from moxi import desktop_replay
from moxi import App, NONE_KIND, Point, Rect, WindowConfig
from moxi.event import POINTER_DOWN_KIND, POINTER_UP_KIND
from moxi.desktop import set_paint_cache
from moxi.desktop import DesktopWindow, DesktopRenderer, DesktopCanvasSceneRenderer, DesktopClipboard
from moxi_demo.data_workbench import (
    DataWorkbenchState, DATA_WORKBENCH_IMPORT_PATH_ID, DATA_WORKBENCH_IMPORT_ID,
    DATA_WORKBENCH_FILTER_FIELD_ID, DATA_WORKBENCH_THRESHOLD_ID, DATA_WORKBENCH_SORT_ID,
    DATA_WORKBENCH_TABLE_ROW_BASE, DATA_WORKBENCH_EXPORT_CSV_ID,
)
from data_workbench import render_frame


def check(condition: Bool, message: String) raises:
    if not condition:
        raise Error(message)


struct WorkbenchReplay:
    var window: DesktopWindow
    var app: App[DataWorkbenchState]
    var renderer: DesktopRenderer
    var plots: DesktopCanvasSceneRenderer
    var clipboard: DesktopClipboard

    def __init__(out self) raises:
        self.window = DesktopWindow()
        self.renderer = DesktopRenderer(present_on_end_frame=False)
        self.plots = DesktopCanvasSceneRenderer()
        self.clipboard = DesktopClipboard()
        var config = WindowConfig("Moxi · Data Workbench", 1180, 820)
        config.set_min_size(980, 720)
        self.window.open(config)
        set_paint_cache(True)
        var size = self.window.size()
        self.app = App(DataWorkbenchState(), Rect(0, 0, size.width, size.height))
        self.drain()

    def drain(mut self) raises:
        self.window.pump()
        var event = self.window.poll_event()
        while event.kind != NONE_KIND:
            _ = self.app.dispatch_with_clipboard(event, self.clipboard)
            event = self.window.poll_event()
        render_frame(self.app, self.renderer, self.plots, False)
        self.window.present()

    def click(mut self, id: Int) raises:
        var bounds = self.app.view.bounds_for(id)
        var x = bounds.x + bounds.width / 2
        var y = bounds.y + bounds.height / 2
        check(self.app.hit_test(Point(x, y)) == id, String("Missing workbench target ", id))
        for kind in [POINTER_DOWN_KIND, POINTER_UP_KIND]:
            desktop_replay.pointer(Int32(kind), x, y, Int32(0), Int32(1))
            self.drain()

    def edit(mut self, id: Int, value: String) raises:
        self.click(id)
        desktop_replay.select_all()
        self.drain()
        var text = value
        desktop_replay.insert_text(text)
        self.drain()

    def select(mut self, key: Int) raises:
        var source = self.app.component.data.source_index_for_key(key)
        self.click(DATA_WORKBENCH_TABLE_ROW_BASE + source)
        check(self.app.component.data.is_selected_key(key), String("Failed to select ", key))


def main() raises:
    var ui = WorkbenchReplay()
    ui.edit(DATA_WORKBENCH_IMPORT_PATH_ID, "missing.csv")
    ui.click(DATA_WORKBENCH_IMPORT_ID)
    check(ui.app.component.status_text().startswith("Import error"), "Missing CSV rejected")
    ui.edit(DATA_WORKBENCH_IMPORT_PATH_ID, "sensors.csv")
    check(ui.app.component.import_path_input.text == "sensors.csv", "Local import path")
    ui.click(DATA_WORKBENCH_IMPORT_ID)
    check(ui.app.component.total_row_count() == 8, ui.app.component.status_text())
    var args = argv()
    var hidden = len(args) == 2 and String(args[1]) == "--hidden"
    check(len(args) == 1 or hidden, "Usage: workbench-replay [--hidden]")
    if hidden:
        ui.select(207)
    ui.click(DATA_WORKBENCH_FILTER_FIELD_ID)
    ui.edit(DATA_WORKBENCH_THRESHOLD_ID, "69")
    check(ui.app.component.visible_row_count() == 6 and ui.app.component.hidden_selected_row_count() == Int(hidden), ui.app.component.status_text())
    ui.click(DATA_WORKBENCH_SORT_ID)
    check(ui.app.component.data.visible_key_at(0) == 863, "Descending by reading")
    for key in [863, 641, 530, 318]:
        ui.select(key)
    ui.edit(DATA_WORKBENCH_THRESHOLD_ID, "oops")
    check(ui.app.component.status_text().startswith("Filter error"), "Invalid threshold rejected")
    check(ui.app.component.visible_row_count() == 6, "Keep last valid filter")
    ui.edit(DATA_WORKBENCH_THRESHOLD_ID, "69")
    check(ui.app.component.status_text().startswith("Filter reading"), "Corrected threshold")
    ui.click(DATA_WORKBENCH_EXPORT_CSV_ID)
    check(ui.app.component.selected_row_count() == 4 + Int(hidden), "Selected key count")
    print(ui.app.component.status_text())
    var folder = getenv("MOXI_COHORT_CAPTURE", "")
    if folder and not hidden:
        var path = folder + "/workbench-export.png"
        check(desktop_replay.capture(path), "Workbench capture")
