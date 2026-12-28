"""Native Metal waveform editor with a measured spectrum and live audio."""

from std.time import sleep
from moxi import wavetable
from moxi.desktop import AcceleratedRenderer, AcceleratedWindow
from moxi import Rect, WindowConfig
from signal_playground_model import SignalPlayground


def main() raises:
    var model = SignalPlayground()
    var renderer = AcceleratedRenderer(1080, 760)
    var window = AcceleratedWindow()
    window.open(WindowConfig("Moxi Signal Playground", 1080.0, 760.0))
    if not renderer.is_ready() or not window.is_open():
        renderer.shutdown()
        raise Error("Moxi Metal window unavailable")
    var audio_started = False
    var previous_playing = False
    var previous_revision = -1
    var previous_width: Float32 = 0.0
    var previous_height: Float32 = 0.0
    while window.is_open():
        window.pump()
        var bounds = Rect(0.0, 0.0, window.config.width, window.config.height)
        var changed = model.pointer(bounds, window.pointer_position(), window.left_mouse_down())
        if model.revision != previous_revision:
            wavetable.publish(model.samples)
            previous_revision = model.revision
            changed = True
        if model.playing != previous_playing:
            if model.playing and not audio_started:
                audio_started = wavetable.start()
                if not audio_started:
                    model.playing = False
                    model.message = "Audio device unavailable. Waveform editing still works."
            var enabled = wavetable.enable(model.playing)
            if model.playing and not enabled:
                model.playing = False
                model.message = "Audio output could not start. Try Play again."
            previous_playing = model.playing
            changed = True
        if changed or previous_width != bounds.width or previous_height != bounds.height:
            var scene = model.scene(bounds)
            renderer.render_scene(scene)
            previous_width = bounds.width
            previous_height = bounds.height
        sleep(0.016)
    wavetable.stop()
    renderer.shutdown()
