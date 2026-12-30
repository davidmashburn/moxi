"""The canvas draws and picks the same set of control points."""
from moxi import app_host as h
from moxi_vector.anchor_set import AnchorSet
from moxi_vector.handle_pull import Grip

comptime GUIDE = UInt32(0x6333D8FF)
comptime WHITE = UInt32(0xFFFFFFFF)
comptime MAX_GUIDES = 64


def guides[draw: Bool](draft: AnchorSet, scale: Float64,
           x: Float64, y: Float64) -> Grip:
    # In drawing mode x and y are the translated screen origin.
    # In pick mode they are the pointer in the path's own coordinates.
    var result = Grip(-1,False)
    var best = Float64(16*16)
    var stride = max(1,(draft.count+255)//256)
    var every = stride*max(1,(draft.count+stride*MAX_GUIDES-1)//(stride*MAX_GUIDES))
    var skip = max(1,(draft.path.count()-draft.count+255)//256)
    var selected = 0
    var other = 0
    for i in range(draft.path.count()):
        var on = draft.chosen[i]
        var k = draft.path._knots[i]
        if not draw and (selected%stride == 0 if on else other%skip == 0):
            # A tap on a displayed square still toggles the anchor.
            var radius = Float64(4 if on else 2)
            var inner = Float64(3 if on else 2)
            var dx = max(Float64(0),abs(k.x-x)*scale-inner)
            var dy = max(Float64(0),abs(k.y-y)*scale-inner)
            if dx*dx+dy*dy <= radius*radius:
                return Grip(-1,False)
        if not on:
            other += 1
            continue
        selected += 1
        if (selected-1)%every:
            continue
        for side in range(2):
            var incoming = side == 0
            if not draft.path.uses_handle(i,incoming):
                continue
            var u = k.in_x if incoming else k.out_x
            var v = k.in_y if incoming else k.out_y
            if ((u-k.x)**2+(v-k.y)**2)*scale*scale < 100:
                continue
            comptime if draw:
                var cx = Float32(x+scale*k.x)
                var cy = Float32(y+scale*k.y)
                var hx = Float32(x+scale*u)
                var hy = Float32(y+scale*v)
                h.line(cx,cy,hx,hy,3,WHITE)
                h.line(cx,cy,hx,hy,1.5,GUIDE)
                h.ellipse(hx-7,hy-7,14,14,WHITE)
                h.ellipse(hx-5,hy-5,10,10,GUIDE)
            else:
                var distance = ((u-x)**2+(v-y)**2)*scale*scale
                if distance <= best:
                    result = Grip(i,incoming)
                    best = distance
    return result
