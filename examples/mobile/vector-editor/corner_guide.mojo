"""One screen-sized grip shared by the single- and multi-corner tools."""
from moxi import app_host as h
from moxi_vector.corners import CornerGrip


def draw_grip(grip: CornerGrip, size: Int, x: Float32, y: Float32, scale: Float32):
    var r = Float32(grip.reach(size,Float64(scale)))*scale
    var cx = x+Float32(grip.x)*scale
    var cy = y+Float32(grip.y)*scale
    var nx = Float32(grip.nx)
    var ny = Float32(grip.ny)
    var gx = cx+nx*r
    var gy = cy+ny*r
    h.line(cx+nx*5,cy+ny*5,gx,gy,3,0xFFFFFFFF)
    h.line(cx+nx*5,cy+ny*5,gx,gy,1,0x225DD8FF)
    h.ellipse(cx-5,cy-5,10,10,0xFFFFFFFF)
    h.ellipse(cx-3,cy-3,6,6,0x225DD8FF)
    h.ellipse(gx-9,gy-9,18,18,0xFFFFFFFF)
    h.ellipse(gx-7,gy-7,14,14,0x225DD8FF)
