"""Saved-file reload uses the same scene adapter as the Playground editor."""

from std.tempfile import TemporaryDirectory
from moxi import Rect, test_check
from moxi.macos import MacOSFileWatcher, MacOSLiveScript


def main() raises:
    var source = "examples/editable_showcase.mojo"
    var watcher = MacOSFileWatcher()
    test_check(watcher.watch(source))
    test_check(not watcher.changed())
    var script = MacOSLiveScript()
    var bounds = Rect(24.0, 32.0, 640.0, 320.0)
    test_check(script.reload(source, watcher.last_mtime))
    test_check(script.render(bounds))
    with TemporaryDirectory() as root:
        var draft = root + "/draft.mojo"
        with open(source, "r") as original:
            with open(draft, "w") as file:
                file.write(original.read() + "\n# The host supplies def moxi_live_frame(...)\n")
        test_check(script.reload(draft, 0))
        test_check(script.render(bounds))
        with open(draft, "w") as file:
            file.write('''
def live_scene() -> Int:
    return 3

@export
def moxi_live_frame(x: Float32, y: Float32, w: Float32, h: Float32) abi("C") -> Int32:
    return Int32(live_scene())
''')
        test_check(script.reload(draft, 1))
        test_check(script.render(bounds))
        var invalid = root + "/missing_entry.mojo"
        with open(invalid, "w") as file:
            file.write("def unrelated() -> Int:\n    return 1\n")
        test_check(not script.reload(invalid, 0))
        test_check(script.render(bounds))
    script.clear()
    test_check(not script.render(bounds))
    print("Moxi live-reload contract passed")
