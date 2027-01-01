"""Page-space layer scaling, grip selection and pointer ownership."""
from moxi.pixel_scale import ScaleAnchor
from moxi.pixel_tiles import MAX_SIDE
from moxi_vector.ink import InkSample
from moxi_vector.studio import PixelOrigin
from scale_handles import ScaleHandles, show_grip


def check_pins():
    var g = ScaleHandles()
    g.enabled = True
    var o = PixelOrigin(-120,40)
    for index in range(ScaleAnchor.COUNT):
        g.pin = ScaleAnchor(index)
        var col = index%3
        var row = index//3
        assert g.pin.x(201) == (201 if col == 2 else col*100)
        assert g.pin.y(101) == (101 if row == 2 else row*50)
        for size in [50,51]:
            assert g.pin.x(200) == g.pin.dx(200,size)+g.pin.x(size)
            assert g.pin.y(101) == g.pin.dy(101,size)+g.pin.y(size)
        var sx = -1 if col == 2 else 1
        var sy = -1 if row == 2 else 1
        var x = Float64(-120+col*50+(100 if sx > 0 else 0))
        var y = Float64(40+row*25+(50 if sy > 0 else 0))
        var start = InkSample(1,x,y)
        assert g.visible(sx,sy,200,100)
        assert not g.visible(col-1,row-1,200,100)
        if col != 1:
            assert not g.visible(-sx,0,200,100)
        if row != 1:
            assert not g.visible(0,-sy,200,100)
        for linked in [False,True]:
            assert not g.drag(start,2,o,200,100,100,50,linked,False,True,False,False)
            assert g.horizontal == sx and g.vertical == sy
            var dx = sx*(10 if linked and col == 1 else 20)
            var dy = sy*(5 if linked and row == 1 else 10)
            var end = InkSample(1,x+Float64(dx),y+Float64(dy))
            assert g.drag(end,2,o,200,100,100,50,linked,False,False,True,False)
            assert g.trial_width == (140 if not linked and col == 1 else 120)
            assert g.trial_height == (70 if not linked and row == 1 else 60)
        var edge = InkSample(2,x,Float64(65+row*25))
        assert not g.drag(edge,2,o,200,100,100,50,False,True,True,False,False)
        assert g.horizontal == sx and g.vertical == 0
        var pull = InkSample(2,x+Float64(sx*20),0)
        assert g.drag(pull,2,o,200,100,100,50,False,True,False,True,False)
        assert g.trial_width == (140 if col == 1 else 120) and g.trial_height == 50

    # Bottom right pinned. An indirect grab beyond that corner still
    # moves the free top left, and a cancelled drag leaves the pin intact.
    var indirect = InkSample(3,300,300)
    assert not g.drag(indirect,2,o,200,100,100,50,True,True,True,False,False)
    assert g.horizontal == -1 and g.vertical == -1
    assert not g.drag(InkSample(3,-1e12,-1e12),2,o,200,100,100,50,True,True,False,False,False)
    assert g.trial_width == MAX_SIDE and g.trial_height == MAX_SIDE//2
    assert not g.drag(indirect,2,o,200,100,100,50,True,True,False,True,True)
    assert not g.dragging and g.pin.index == 8


def main():
    check_pins()
    var g = ScaleHandles()
    var o = PixelOrigin(-120,40)
    # 100 x 50 frame at (-70,65), grabbed ten points inside its top edge.
    var top = InkSample(1,-20,70)
    var moved = InkSample(1,10,65)
    assert not g.drag(top,2,o,200,100,100,50,False,False,True,False,False)
    assert not g.dragging
    g.enabled = True
    assert not g.drag(top,2,o,200,100,100,50,False,False,True,False,False)
    assert g.dragging and g.horizontal == 0 and g.vertical == -1
    assert not g.drag(moved,2,o,200,100,100,50,False,False,False,False,False)
    assert g.trial_width == 100 and g.trial_height == 60
    assert g.drag(moved,2,o,200,100,100,50,False,False,False,True,False)
    assert not g.dragging
    assert not g.drag(top,2,o,200,100,100,50,True,False,True,False,False)
    assert g.drag(moved,2,o,200,100,100,50,True,False,False,True,False)
    assert g.trial_width == 120 and g.trial_height == 60

    # Touch can't steal the drag. A pen takes precedence even with a
    # reused pointer id, and cancel never commits the trial dimensions.
    var left = InkSample(2,-70,90)
    assert not g.drag(top,2,o,200,100,100,50,True,False,True,False,False)
    assert not g.drag(left,2,o,200,100,100,50,True,False,True,True,False)
    assert g.dragging and g.horizontal == 0
    assert not g.drag(left,2,o,200,100,100,50,True,False,False,True,False)
    var pen = InkSample(1,-70,90)
    assert not g.drag(pen,2,o,200,100,100,50,True,True,True,False,False)
    assert g.horizontal == -1 and g.vertical == 0
    assert not g.drag(moved,2,o,200,100,100,50,True,False,False,True,False)
    assert g.dragging
    assert not g.drag(moved,2,o,200,100,100,50,True,True,False,True,True)
    assert not g.dragging

    # An indirect corner grab is relative, including on a rounded slider
    # 57% preset where reconstructing the shorter side would add a pixel.
    var q = InkSample(3,4,100)
    assert not g.drag(q,2,o,201,104,115,59,True,False,True,False,False)
    assert g.horizontal == 1 and g.vertical == 1
    assert not g.drag(InkSample(3,44,121),2,o,201,104,115,59,True,False,False,False,False)
    assert g.trial_width == 195 and g.trial_height == 101
    assert not g.drag(q,2,o,201,104,115,59,True,False,False,True,False)
    assert g.trial_width == 115 and g.trial_height == 59

    assert not show_grip(0,1,87,100)
    assert show_grip(1,0,87,100)
    assert not show_grip(0,0,100,100)
    var base = PixelOrigin(0,0)
    var corner = InkSample(7,1,750)
    assert not g.drag(corner,1,base,1,999,1,500,True,True,True,False,False)
    assert g.drag(InkSample(7,1,760),1,base,1,999,1,500,True,True,False,True,False)
    assert g.trial_width == 1 and g.trial_height == 520
    assert not g.drag(corner,1,base,1,999,1,500,True,True,True,False,False)
    assert g.drag(InkSample(7,1,1e12),1,base,1,999,1,500,True,True,False,True,False)
    assert g.trial_width == (MAX_SIDE+499)//999 and g.trial_height == MAX_SIDE
    assert not g.drag(corner,1,base,1,999,1,500,False,True,True,False,False)
    assert g.drag(InkSample(7,1e12,-1e12),1,base,1,999,1,500,False,True,False,True,False)
    assert g.trial_width == MAX_SIDE and g.trial_height == 1
    assert not g.drag(corner,1,base,1,999,1,500,False,True,True,False,False)
    assert not g.drag(InkSample(7,1e13,0),1,base,1,999,1,500,False,True,False,True,False)
    assert not g.dragging
    print("Passed linked, independent and bounded resize handles, pen priority and cancel")
