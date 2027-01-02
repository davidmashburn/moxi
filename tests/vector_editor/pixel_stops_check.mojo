"""Interval edits, relative opacity and reversal in the portable gradient editor."""
from moxi.pixel_gradient import GradientRamp, LINEAR, MAX_INNER_STOPS
from pixel_stops import StopEditor


def main() raises:
    var editor = StopEditor()
    editor.remove()
    editor.move(100)
    assert not len(editor.stops(False,255))
    editor.add(0xF02010FF)
    assert editor.at(0) == 50
    editor.move(30)
    editor.opacity[0] = 25
    editor.add(0x1050F0FF)
    assert editor.at(1) == 65 and editor.selected == 1
    editor.move(0)
    assert editor.at(1) == 31
    editor.selected = 0
    editor.move(100)
    assert editor.at(0) == 30
    editor.add(0x40C020FF)
    assert editor.selected == 2 and editor.at(2) == 65
    editor.move(110)
    assert editor.at(2) == 99
    editor.opacity[2] = 0
    var reversed = editor.stops(True,150)
    assert len(reversed) == 3 and reversed[0].percent == 1 and reversed[0].rgba == 0x40C02000
    assert reversed[1].percent == 69 and reversed[1].rgba == 0x1050F096
    assert reversed[2].percent == 70 and reversed[2].rgba == 0xF0201026
    editor.selected = 0
    editor.remove()
    assert editor.at(0) == 31 and editor.colors[0] == 0x1050F0FF and editor.opacity[0] == 100
    editor.selected = 1
    editor.add(0x234567FF)
    assert editor.selected == 1 and editor.at(1) == 65 and editor.at(2) == 99
    assert editor.opacity[2] == 0 and editor.colors[2] == 0x40C020FF
    for _ in range(MAX_INNER_STOPS):
        editor.add(0x123456FF)
    assert editor.count == MAX_INNER_STOPS
    for reverse in [False,True]:
        var stops = editor.stops(reverse,255)
        var ramp = GradientRamp(0.5,0,100.5,0,0,0,shape=LINEAR,stops=stops)
        for stop in stops:
            assert ramp.sample(stop.percent,0) == stop.rgba
    for _ in range(MAX_INNER_STOPS):
        editor.remove()
    assert not editor.count and editor.selected == 0
    print("Passed gradient stop insertion, movement, opacity, reversal, limits and deletion")
