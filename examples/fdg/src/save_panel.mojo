"""App-owned native Save dialog; layout and scene modules stay portable."""
from moxi.window_services import choose_save_path

def choose_export_path() raises -> String:
    return choose_save_path("Export graph (SVG, PNG or PDF)",
                            "moxi-fdg.svg", "svg,png,pdf")
