"""Interval edits, relative opacity and reversal in the portable gradient editor."""
from moxi.pixel_gradient import GradientRamp, LINEAR, MAX_INNER_STOPS
from moxi_vector.ink import InkSample
from pixel_stops import GradientHandles, StopEditor


def handles():
    var tool = GradientHandles()
    tool.axis.end = InkSample(0,100,0)
    tool.editor.add(0xEE0000FF)
    tool.editor.add(0xDD9900FF)
    # Keep the offset of a grab near the dot and ignore perpendicular
    # motion. Other touch ids cannot release or cancel the drag.
    assert not tool.drag(InkSample(1,54,4),2,False,True,False,False)
    assert tool.holding_stop() and tool.editor.selected == 0
    assert not tool.drag(InkSample(1,75,25),2,False,False,False,False)
    assert tool.editor.at(0) == 71
    assert not tool.drag(InkSample(2,0,0),2,False,False,True,True)
    assert tool.drag(InkSample(1,99,25),2,False,False,True,False)
    assert tool.editor.at(0) == 74 and not tool.dragging()
    assert not tool.drag(InkSample(1,75,0),1,False,True,False,False)
    assert not tool.drag(InkSample(1,95,0),1,False,False,False,False)
    assert tool.editor.at(1) == 95
    # Pen takeover rolls back touch edits before re-testing the axis.
    assert not tool.drag(InkSample(1,100,0),1,True,True,False,False)
    assert tool.editor.at(1) == 75 and tool.editor.selected == 0
    assert not tool.drag(InkSample(1,75,0),1,False,True,False,False)
    assert tool.drag(InkSample(1,200,0),1,True,False,True,False)
    assert tool.axis.end.x == 200
    assert not tool.drag(InkSample(1,200,0),1,False,True,False,False)
    assert not tool.drag(InkSample(1,40,0),1,False,False,False,False)
    assert not tool.drag(InkSample(1,50,0),1,True,True,False,False,True)
    assert tool.holding_stop() and tool.axis.end.x == 200
    assert not tool.drag(InkSample(1,10,0),1,True,False,False,False,True)
    assert tool.editor.at(1) == 95
    assert not tool.drag(InkSample(1,0,0),1,True,False,True,True,True)
    assert tool.editor.at(1) == 75 and not tool.dragging()
    assert not tool.drag(InkSample(3,50,0),1,True,True,False,False,True)
    assert tool.drag(InkSample(3,0,0),1,True,False,True,False,True)
    assert tool.editor.at(1) == 99
    for fade in [False,True]:
        var offset = Float64(0 if fade else 16)
        assert not tool.drag(InkSample(1,148,offset),1,False,True,False,False,False,fade)
        assert not tool.holding_stop()
        assert tool.drag(InkSample(1,168,offset),1,False,False,True,False,False,fade)
        assert tool.axis.start.x == 20
        tool.axis.start.x = 0
        tool.axis.end.x = 200
    tool.axis.end = InkSample(0,30,40)
    assert not tool.drag(InkSample(1,22.2,29.6),1,True,True,False,False)
    assert tool.drag(InkSample(1,17.2,20.85),1,True,False,True,False)
    assert tool.editor.at(0) == 54
    assert not tool.drag(InkSample(1,16.2,21.6),1,True,True,True,False)
    assert not tool.drag(InkSample(1,16.2,21.6),1,True,True,False,False)
    assert not tool.drag(InkSample(1,1e13,20),1,True,False,True,False)
    assert tool.editor.at(0) == 54 and not tool.dragging()


def main() raises:
    handles()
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
