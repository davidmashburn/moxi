"""Page-space layer scaling, grip selection and pointer ownership."""
from moxi.pixel_tiles import MAX_SIDE
from moxi_vector.ink import InkSample
from moxi_vector.studio import PixelOrigin
from scale_handles import ScaleHandles, show_grip


def main():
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
