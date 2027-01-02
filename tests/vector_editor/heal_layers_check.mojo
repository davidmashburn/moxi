"""Heal reads both the perimeter and the final tip from the selected layer."""
from moxi.pixel_heal import PixelHeal
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_tiles import PixelPlane, TILE_BYTES


def across(src: Int, dx: Int) raises:
    var dest = 1-src
    var planes = List[PixelPlane]()
    for i in range(2):
        planes.append(PixelPlane(66+dx if i == src else 96,24 if i == src else 48,32*TILE_BYTES))
    planes[src].begin()
    planes[dest].begin()
    for y in range(24):
        for x in range(48,66):
            planes[src].put(x+dx,y,0x404040FF)
        for x in range(48,80):
            planes[dest].put(x,y,0x808080FF)
    planes[src].put(63+dx,12,0x603050FF)
    planes[src].put(64+dx,12,0x603050FF)
    planes[src].put(65+dx,12,0x603050FF)
    planes[dest].put(64,12,0x00000080)
    assert planes[src].commit() and planes[dest].commit()
    # Pending source edits affect neither the lighting fit nor the detail.
    planes[src].begin()
    for y in range(24):
        for x in range(48,66):
            planes[src].put(x+dx,y,0xEEEEEEFF)
    var size = planes[src].payload_bytes()
    planes[dest].begin(selection=PixelMarquee(64,0,80,24,False,False))
    var heal = PixelHeal(13,255,dx,0)
    heal.draw_from(planes,dest,src,64.5,12.5)
    heal.finish_from(planes,dest,src)
    assert planes[dest].sample(63,12) == 0x808080FF
    assert planes[dest].sample(64,12) == 0xA0709080
    assert planes[dest].sample(65,12) == 0xA07090FF
    assert planes[dest].sample(66,12) == 0x808080FF
    assert planes[dest].commit()
    assert planes[dest].undo() and planes[dest].sample(64,12) == 0x00000080
    assert planes[dest].redo() and planes[dest].sample(64,12) == 0xA0709080
    assert planes[dest].undo()
    planes[dest].begin()
    heal = PixelHeal(13,255,dx,0)
    heal.draw_from(planes,dest,src,64.5,12.5)
    var failed = False
    try:
        heal.draw_from(planes,dest,src,100000,12.5)
    except:
        failed = True
    assert failed and len(planes) == 2 and not planes[dest].pending_count()
    assert planes[dest].sample(64,12) == 0x00000080 and planes[dest].redo()
    assert planes[src].sample(64+dx,12) == 0xEEEEEEFF and size == planes[src].payload_bytes()
    planes[src].cancel()
    assert planes[src].sample(64+dx,12) == 0x603050FF


def endpoint() raises:
    var planes = List[PixelPlane]()
    planes.append(PixelPlane(40,32,10*TILE_BYTES))
    planes.append(PixelPlane(96,64,10*TILE_BYTES))
    for i in range(2):
        planes[i].begin()
        for y in range(32):
            for x in range(40):
                planes[i].put(x+48*i,y+16*i,UInt32(0x404040FF if i else 0x606060FF))
        if i:
            planes[i].put(73,32,0x804020FF)
        assert planes[i].commit()
    planes[0].begin()
    var heal = PixelHeal(16,255,48,16)
    heal.draw_from(planes,0,1,16.5,16.5)
    heal.draw_from(planes,0,1,18.25,16.5)
    assert planes[0].sample(25,16) == 0x606060FF
    heal.finish_from(planes,0,1)
    assert planes[0].sample(25,16) == 0xA06040FF
    assert planes[0].commit()


def main() raises:
    for i in range(2):
        across(i,0)
        across(i,-47)
        across(i,65)
    endpoint()
    print("Passed separate Heal lighting, committed source, offsets, clipping, endpoint, history and rollback")
