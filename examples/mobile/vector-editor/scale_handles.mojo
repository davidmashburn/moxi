"""Whole-layer resize gestures. All distances except hit radii are in page pixels."""
from std.math import floor, isfinite
from moxi import app_host as h
from moxi.pixel_scale import ScaleAnchor
from moxi.pixel_tiles import MAX_SIDE
from moxi_vector.ink import InkSample
from moxi_vector.studio import PixelOrigin


comptime _HIT = 22


def show_grip(horizontal: Int, vertical: Int, width: Float64, height: Float64) -> Bool:
    # Always keep corners. Add side grips when their touch targets fit.
    if not horizontal:
        return vertical != 0 and width >= 4*_HIT
    return vertical != 0 or height >= 4*_HIT


def _size(current: Int, change: Float64) -> Int:
    return Int(floor(max(1.0,min(Float64(MAX_SIDE),Float64(current)+change))+0.5))


struct ScaleHandles(ImplicitlyCopyable):
    var enabled: Bool
    var pin: ScaleAnchor
    var dragging: Bool
    var horizontal: Int
    var vertical: Int
    var trial_width: Int
    var trial_height: Int
    var _anchor: InkSample
    var _pen: Bool

    def __init__(out self):
        self.pin = ScaleAnchor()
        self.enabled = False
        self.dragging = False
        self.horizontal = 0
        self.vertical = 0
        self.trial_width = 0
        self.trial_height = 0
        self._anchor = InkSample(0,0,0)
        self._pen = False

    def visible(self, i: Int, j: Int, width: Float64, height: Float64) -> Bool:
        # Omit handles that would pull against a fixed edge.
        if (i != 0 and i == self.pin.horizontal()) or (j != 0 and j == self.pin.vertical()):
            return False
        return show_grip(i,j,width,height)

    def _pick(mut self, point: InkSample, zoom: Float64, origin: PixelOrigin,
              width: Int, height: Int, w: Int, h: Int):
        # Match PixelTransform's whole-pixel center even on odd dimensions.
        var x = point.x-Float64(origin.x+self.pin.dx(width,w))-Float64(w)*0.5
        var y = point.y-Float64(origin.y+self.pin.dy(height,h))-Float64(h)*0.5
        # Indirect drags reach the free corner, even through a covered grip.
        self.horizontal = -self.pin.horizontal() if self.pin.horizontal() else -1 if x < 0 else 1
        self.vertical = -self.pin.vertical() if self.pin.vertical() else -1 if y < 0 else 1
        var nearest = Float64(_HIT*_HIT)
        for i in range(-1,2):
            for j in range(-1,2):
                if not self.visible(i,j,Float64(w)*zoom,Float64(h)*zoom):
                    continue
                var dx = (x-Float64(i*w)*0.5)*zoom
                var dy = (y-Float64(j*h)*0.5)*zoom
                var distance = dx*dx+dy*dy
                if distance < nearest:
                    self.horizontal = i
                    self.vertical = j
                    nearest = distance

    def _resize(mut self, point: InkSample, width: Int, height: Int, w: Int, h: Int, linked: Bool):
        # A grip travels half the size change on centered axes, all of it
        # on pinned axes. Project linked motion in the pointer's frame.
        var fx = Float64(1.0 if self.pin.horizontal() else 0.5)
        var fy = Float64(1.0 if self.pin.vertical() else 0.5)
        var dx = Float64(self.horizontal)*(point.x-self._anchor.x)
        var dy = Float64(self.vertical)*(point.y-self._anchor.y)
        if not linked:
            self.trial_width = _size(w,dx/fx)
            self.trial_height = _size(h,dy/fy)
            return
        # Project motion onto the source aspect ratio, using only the
        # grabbed axes. Round the longer side first, even on 1:N layers.
        var a = fx*Float64(width if self.horizontal else 0)
        var b = fy*Float64(height if self.vertical else 0)
        var amount = (a*dx+b*dy)/(a*a+b*b)
        var side = max(width,height)
        var before = w if width >= height else h
        var after = _size(before,amount*Float64(side))
        self.trial_width = w
        self.trial_height = h
        if after != before:
            self.trial_width = max(1,(width*after+side//2)//side)
            self.trial_height = max(1,(height*after+side//2)//side)

    def drag(mut self, point: InkSample, zoom: Float64, origin: PixelOrigin,
             width: Int, height: Int, w: Int, h: Int, linked: Bool,
             pen: Bool, begin: Bool, end: Bool, cancel: Bool) -> Bool:
        """Return true once on changed release. Never resample during motion."""
        if begin:
            if (not self.enabled or cancel or not point.valid() or not isfinite(zoom) or zoom <= 0
                    or (self.dragging and (self._pen or not pen))):
                return False
            self._pick(point,zoom,origin,width,height,w,h)
            self._anchor = point
            self._pen = pen
            self.dragging = True
        if not self.dragging or self._pen != pen or point.id != self._anchor.id:
            return False
        if cancel or not point.valid():
            self.dragging = False
            return False
        self._resize(point,width,height,w,h,linked)
        if not end:
            return False
        self.dragging = False
        return self.trial_width != w or self.trial_height != h

    def overlay(self, x: Float32, y: Float32, scale: Float32, width: Int, height: Int,
                target_width: Int, target_height: Int, left: Float32, top: Float32,
                right: Float32, bottom: Float32, light: UInt32, dark: UInt32, accent: UInt32):
        var w = self.trial_width if self.dragging else target_width
        var rows = self.trial_height if self.dragging else target_height
        var x0 = x+Float32(self.pin.dx(width,w))*scale
        var y0 = y+Float32(self.pin.dy(height,rows))*scale
        var dx = Float32(w)*scale
        var dy = Float32(rows)*scale
        var x1 = x0+dx
        var y1 = y0+dy
        # Only submit visible segments. A zoomed frame can span millions
        # of screen points even when its corners are completely off page.
        if x1 < left-10 or x0 > right+10 or y1 < top-10 or y0 > bottom+10:
            return
        for i in range(2):
            var ink = light if i else dark
            var stroke = Float32(1 if i else 3)
            for j in range(2):
                var u = x1 if j else x0
                var v = y1 if j else y0
                if left-2 <= u <= right+2 and y0 < bottom and y1 > top:
                    h.line(u,max(top,y0),u,min(bottom,y1),stroke,ink)
                if top-2 <= v <= bottom+2 and x0 < right and x1 > left:
                    h.line(max(left,x0),v,min(right,x1),v,stroke,ink)
        if self.pin.index != ScaleAnchor.CENTER:
            # Avoid a half-pixel jump when a centered axis changes parity.
            var px = x+Float32(self.pin.x(width))*scale
            var py = y+Float32(self.pin.y(height))*scale
            if left-8 <= px <= right+8 and top-8 <= py <= bottom+8:
                h.rect(px-8,py-8,16,16,2,dark)
                h.rect(px-6,py-6,12,12,1,accent)
                h.line(px-4,py,px+4,py,2,light)
                h.line(px,py-4,px,py+4,2,light)
        for i in range(-1,2):
            for j in range(-1,2):
                if not self.visible(i,j,Float64(w)*Float64(scale),Float64(rows)*Float64(scale)):
                    continue
                var u = x0+Float32(i+1)*dx/2
                var v = y0+Float32(j+1)*dy/2
                if not (left-10 <= u <= right+10 and top-10 <= v <= bottom+10):
                    continue
                var active = self.dragging and self.horizontal == i and self.vertical == j
                var r = Float32(10 if active else 7)
                h.ellipse(u-r,v-r,2*r,2*r,dark)
                h.ellipse(u-r+2,v-r+2,2*r-4,2*r-4,accent if active else light)
