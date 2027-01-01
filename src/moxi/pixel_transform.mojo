"""Whole-layer bounds, crops, scaling, flips, rotations, shears and perspective on a sparse pixel grid."""
from std.collections import Dict, List
from std.math import ceil, floor
from .pixel_marquee import PixelMarquee
from .pixel_mask import LayerMask
from .pixel_channel import SIDE, STRIDE
from .pixel_mask_transform import MaskSampler
from .pixel_rotation import PixelRotation
from .pixel_warp import PixelWarp, WarpCorners
from .pixel_warp_sampler import WarpSampler, MAX_FANOUT
from .pixel_scale import ScaleAnchor, PixelScaler, MAX_PERCENT, scaled
from .pixel_scale_gather import ScaleGather
from .pixel_tiles import PixelPlane, TILE_SIDE, MAX_SIDE, TileBounds


comptime FLIP_X = 0
comptime FLIP_Y = 1
comptime LEFT = 2
comptime RIGHT = 3
comptime CROP = 4
comptime SMOOTH = 5
comptime NEAREST = 6
comptime ROTATE = 7
comptime ROTATE_NEAREST = 8
comptime SHEAR_X = 9
comptime SHEAR_Y = 10
comptime SHEAR_X_NEAREST = 11
comptime SHEAR_Y_NEAREST = 12
comptime WARP = 13
comptime WARP_NEAREST = 14
comptime BOUNDARY = 15
comptime _PROJECTIONS = 64
comptime _STRIDE = MAX_SIDE//TILE_SIDE


def changes_bounds(kind: Int) -> Bool:
    return kind == CROP or kind == BOUNDARY


def is_warp(kind: Int) -> Bool:
    return kind == WARP or kind == WARP_NEAREST


def is_shear(kind: Int) -> Bool:
    return SHEAR_X <= kind <= SHEAR_Y_NEAREST


def crop_bounds(source: PixelPlane, selection: PixelMarquee) raises -> TileBounds:
    """Intersect the outward-rounded selection bounds with this layer."""
    if not selection.can_crop():
        raise Error("Crop requires one non-inverted selection")
    var box = selection.frame_bounds()
    return TileBounds(Int(floor(max(0.0,box[0]))),Int(floor(max(0.0,box[1]))),
                      Int(ceil(min(Float64(source.width),box[2]))),
                      Int(ceil(min(Float64(source.height),box[3]))))


struct PixelTrim(Movable):
    """Find a tight crop without visiting absent tiles or decoding colors."""
    var _keys: List[Int]
    var _cursor: Int
    var _area: TileBounds

    def __init__(out self, source: PixelPlane):
        self._keys = source.stored_keys()
        self._cursor = 0
        self._area = TileBounds(source.width,source.height,0,0)

    def advance(mut self, source: PixelPlane, tiles: Int) raises -> Bool:
        for _ in range(tiles):
            if self._cursor == len(self._keys):
                break
            source.include_visible(self._keys[self._cursor],self._area)
            self._cursor += 1
            if (not self._area.x and not self._area.y
                    and self._area.right == source.width and self._area.bottom == source.height):
                raise Error("No transparent margins to trim")
        return self._cursor == len(self._keys)

    def bounds(self) raises -> TileBounds:
        if self._cursor != len(self._keys):
            raise Error("Incomplete trim")
        if not self._area.right:
            raise Error("No visible pixels to trim")
        return self._area


struct PixelTransform(Movable):
    """Build each occupied destination tile at most once, from committed
    pixels. The caller keeps the source stable until the job is discarded.
    """
    var kind: Int
    var result: PixelPlane
    var dx: Int
    var dy: Int
    var anchor: ScaleAnchor
    var _width: Int
    var _height: Int
    var _keys: List[Int]
    var _cursor: Int
    var _colors: List[Int]
    var _seen: Dict[Int,Bool]
    var _dest: List[Int]
    var _source_mask: LayerMask
    var _mask: Optional[MaskSampler]
    var _gather: Optional[ScaleGather]
    var _scheduled: Int
    var _projection: Int
    var _scale_limit: Int
    var _scale: Optional[PixelScaler]
    var degrees: Int
    var shear: Int
    var warp: Optional[WarpSampler]
    var _rotation: Optional[PixelRotation]
    var _failed: Bool

    def __init__(out self, source: PixelPlane, kind: Int, budget: Int,
                 box: TileBounds = TileBounds(0,0,0,0), width: Int = 0, height: Int = 0,
                 degrees: Int = 0, shear: Int = 0, frame: Optional[WarpCorners] = None) raises:
        if is_warp(kind) != Bool(frame) or (frame and degrees):
            raise Error("Choose four corners for a perspective transform")
        if not FLIP_X <= kind <= BOUNDARY or (kind != BOUNDARY and not source.tile_count()):
            raise Error("Choose a pixel layer with content to transform")
        self.kind = kind
        self.anchor = ScaleAnchor()
        self._width = source.width
        self._height = source.height
        var turn = kind == LEFT or kind == RIGHT
        # Use a whole-pixel center. A second turn reverses the half-pixel
        # tie exactly when one dimension is odd and the other is even.
        self.dx = source.width//2-source.height//2 if turn else 0
        self.dy = -self.dx
        self._gather = None
        self._scheduled = 0
        self._projection = 0
        self._scale_limit = 0
        self._scale = None
        self._failed = False
        self.degrees = degrees
        self.shear = shear
        self._rotation = None
        if is_shear(kind) != Bool(shear):
            raise Error("Choose a nonzero shear displacement for a shear transform")
        self.warp = None
        if frame:
            var geometry = PixelWarp(source.width,source.height,frame.value())
            self.dx = geometry.dx
            self.dy = geometry.dy
            self.result = PixelPlane(geometry.width,geometry.height,budget)
            self.warp = WarpSampler(geometry,kind == WARP_NEAREST,budget)
        elif kind == ROTATE or kind == ROTATE_NEAREST or is_shear(kind):
            var vertical = kind == SHEAR_Y or kind == SHEAR_Y_NEAREST
            var nearest = kind == ROTATE_NEAREST or kind == SHEAR_X_NEAREST or kind == SHEAR_Y_NEAREST
            var angle = PixelRotation(source.width,source.height,degrees,nearest,shear,vertical)
            self.dx = source.width//2-angle.width//2
            self.dy = source.height//2-angle.height//2
            self.result = PixelPlane(angle.width,angle.height,budget)
            self._rotation = angle^
        elif kind == SMOOTH or kind == NEAREST:
            self._scale = PixelScaler(source,width,height,kind == NEAREST)
            if kind == SMOOTH and (source.width > 5*width or source.height > 5*height):
                self._gather = ScaleGather()
            # Keep the old directory policy for existing journals. Only
            # newly admitted enlargements can spread a tile arbitrarily far.
            if width > scaled(source.width,MAX_PERCENT) or height > scaled(source.height,MAX_PERCENT):
                self._scale_limit = min(32768,max(8192,budget//2048))
            self.dx = self.anchor.dx(source.width,width)
            self.dy = self.anchor.dy(source.height,height)
            self.result = PixelPlane(width,height,budget)
        elif changes_bounds(kind):
            if kind == CROP:
                if not (0 <= box.x < box.right <= source.width and 0 <= box.y < box.bottom <= source.height):
                    raise Error("Crop must overlap the layer")
            elif not (-MAX_SIDE <= box.x <= MAX_SIDE and -MAX_SIDE <= box.y <= MAX_SIDE
                      and box.x < box.right <= box.x+MAX_SIDE and box.y < box.bottom <= box.y+MAX_SIDE):
                raise Error("Invalid layer bounds")
            if not box.x and not box.y and box.right == source.width and box.bottom == source.height:
                raise Error("Selection already covers the entire layer" if kind == CROP else
                            "Layer already has these bounds")
            self.dx = box.x
            self.dy = box.y
            self.result = PixelPlane(box.right-box.x,box.bottom-box.y,budget)
        else:
            self.result = PixelPlane(source.height if turn else source.width,
                                     source.width if turn else source.height,budget)
        self.result.install_effects(source.effects)
        self._source_mask = source.mask
        self._mask = None
        self._colors = List[Int]()
        if source.mask.present():
            # Mask exceptions need not overlap any stored RGBA tile.
            # Reuse the scheduler in two phases, installing the mask
            # first so RGBA allocation sees the remaining budget.
            comptime assert SIDE == TILE_SIDE and STRIDE == _STRIDE
            self._mask = MaskSampler(source.mask,self.result.width,self.result.height,
                                     budget-source.effects.payload_bytes())
            # Snapshot both key sets before the first batch. Crossing
            # from coverage to color must not rescan the entire layer.
            self._colors = source.stored_keys()
            self._keys = List[Int](capacity=source.mask.channel.tiles())
            for key in source.mask.channel._data.value()[]._tiles.keys():
                self._keys.append(key)
        else:
            self._keys = source.stored_keys()
        self._seen = Dict[Int,Bool]()
        self._dest = List[Int]()
        self._cursor = 0

    def pin(mut self, anchor: ScaleAnchor) raises:
        """Reposition a scale preview without resampling color or coverage."""
        if not self._scale or not anchor.valid():
            raise Error("Invalid scale anchor")
        self.anchor = anchor
        self.dx = anchor.dx(self._width,self.result.width)
        self.dy = anchor.dy(self._height,self.result.height)

    def _schedule(mut self, x: Int, y: Int):
        var u = self._width-1-x if self.kind == FLIP_X else x
        var v = self._height-1-y if self.kind == FLIP_Y else y
        if self.kind == LEFT:
            u = y
            v = self._width-1-x
        elif self.kind == RIGHT:
            u = self._height-1-y
            v = x
        elif changes_bounds(self.kind):
            u -= self.dx
            v -= self.dy
        self._queue(u//TILE_SIDE,v//TILE_SIDE)

    def _queue(mut self, col: Int, row: Int):
        var key = row*_STRIDE+col
        # A destination can be visited once per phase. Retag entries
        # in place so switching phases does not clear a large dictionary.
        var masking = Bool(self._mask)
        if self._seen.get(key,not masking) != masking:
            self._seen[key] = masking
            self._dest.append(key)

    def _scaled_tiles(mut self, box: TileBounds, available: Int) raises -> Int:
        # Map only stored source tiles. One cell of support covers the
        # linear kernel in either axis. Area reduction needs no extra cells.
        var w = self.result.width
        var h = self.result.height
        var l = max(0,box.x-1)*w//self._width
        var t = max(0,box.y-1)*h//self._height
        var r = (min(self._width,box.right+1)*w-1)//self._width
        var b = (min(self._height,box.bottom+1)*h-1)//self._height
        var cols = r//TILE_SIDE-l//TILE_SIDE+1
        var rows = b//TILE_SIDE-t//TILE_SIDE+1
        if self._scale_limit and cols*rows > self._scale_limit:
            raise Error("Scale covers too many tiles")
        var stop = min(cols*rows,self._projection+available)
        var used = stop-self._projection
        for i in range(self._projection,stop):
            self._queue(l//TILE_SIDE+i%cols,t//TILE_SIDE+i//cols)
            if self._scale_limit and len(self._seen) > self._scale_limit:
                raise Error("Scale covers too many tiles")
        self._projection = stop if stop < cols*rows else 0
        return used

    def _schedule_scale(mut self, source: PixelPlane) raises:
        # Each output gathers all its source pixels, including neighbors
        # whose keys the forward scan has not visited yet. Once every tile
        # is queued or finished in this phase the scan has no more work.
        var remaining = _PROJECTIONS
        var columns = (self.result.width+TILE_SIDE-1)//TILE_SIDE
        var rows = (self.result.height+TILE_SIDE-1)//TILE_SIDE
        while remaining and self._cursor < len(self._keys):
            var key = self._keys[self._cursor]
            var box = source._bounds(key) if self._mask else source.stored_bounds(key)
            remaining -= self._scaled_tiles(box,remaining)
            if not self._projection:
                self._cursor += 1
            if len(self._dest):
                self._scheduled += len(self._dest)
                if self._scheduled == columns*rows:
                    self._cursor = len(self._keys)
                    self._projection = 0
                return

    def advance(mut self, source: PixelPlane, tiles: Int) raises -> Bool:
        if self._failed:
            raise Error("Discard the failed pixel transform")
        # Any error can discard a whole pending batch. Never resume from
        # the middle of that batch and silently omit earlier tiles.
        self._failed = True
        if source.width != self._width or source.height != self._height:
            raise Error("Pixel layer changed during transform")
        if source.effects != self.result.effects:
            raise Error("Layer effects changed during transform")
        if source.mask != self._source_mask:
            raise Error("Layer mask changed during transform")
        if not self._mask and (self._scale or self._rotation or self.warp):
            self.result.begin()
        for _ in range(tiles):
            if self._scale and not len(self._dest):
                if self._cursor == len(self._keys):
                    break
                self._schedule_scale(source)
                if not len(self._dest):
                    continue
            elif not len(self._dest):
                if self._cursor == len(self._keys):
                    break
                var address = self._keys[self._cursor]
                var box = source._bounds(address) if self._mask else source.stored_bounds(address)
                self._cursor += 1
                if changes_bounds(self.kind):
                    box.x = max(box.x,self.dx)
                    box.y = max(box.y,self.dy)
                    box.right = min(box.right,self.dx+self.result.width)
                    box.bottom = min(box.bottom,self.dy+self.result.height)
                    if box.x >= box.right or box.y >= box.bottom:
                        continue
                if self._rotation or self.warp:
                    var area = (self.warp.value().geometry.project(box) if self.warp else
                                self._rotation.value().project(box))
                    if self.warp:
                        var cols = (area.right-1)//TILE_SIDE-area.x//TILE_SIDE+1
                        var rows = (area.bottom-1)//TILE_SIDE-area.y//TILE_SIDE+1
                        if cols*rows > MAX_FANOUT:
                            raise Error("Perspective stretches one tile too far")
                    for row in range(area.y//TILE_SIDE,(area.bottom-1)//TILE_SIDE+1):
                        for col in range(area.x//TILE_SIDE,(area.right-1)//TILE_SIDE+1):
                            self._queue(col,row)
                    if self.warp and len(self._seen) > self.warp.value().scheduling_limit:
                        raise Error("Perspective transform requires too many tiles")
                else:
                    # A rotated or cropped source spans at most four tiles.
                    self._schedule(box.x,box.y)
                    self._schedule(box.right-1,box.y)
                    self._schedule(box.x,box.bottom-1)
                    self._schedule(box.right-1,box.bottom-1)
                # An adjacent tile can map entirely into destinations that
                # were already gathered from both sides of a source seam.
                if not len(self._dest):
                    continue
            var key = self._dest[len(self._dest)-1]
            var x = key%_STRIDE*TILE_SIDE
            var y = key//_STRIDE*TILE_SIDE
            if self.warp:
                ref warp = self.warp.value()
                var width = min(TILE_SIDE,self.result.width-x)
                var bottom = min(y+TILE_SIDE,self.result.height)
                if self._mask:
                    ref coverage = self._mask.value()
                    for j in range(y,bottom):
                        warp.sample_row[True](source,x,j,width)
                        for i in range(width):
                            coverage._row[i] = warp.row[i]
                        coverage._write(x,j)
                else:
                    for j in range(y,bottom):
                        warp.sample_row[False](source,x,j,width)
                        self.result.put_run(x,j,warp.row,width)
            elif self._rotation:
                ref rotation = self._rotation.value()
                var width = min(TILE_SIDE,self.result.width-x)
                var bottom = min(y+TILE_SIDE,self.result.height)
                if self._mask:
                    ref coverage = self._mask.value()
                    rotation.gather[True](source,x,y)
                    for j in range(y,bottom):
                        rotation.sample_row[True](width)
                        for i in range(width):
                            coverage._row[i] = rotation.row[i]
                        coverage._write(x,j)
                else:
                    rotation.gather[False](source,x,y)
                    for j in range(y,bottom):
                        rotation.sample_row[False](width)
                        self.result.put_run(x,j,rotation.row,width)
            elif self._gather:
                ref gather = self._gather.value()
                var w = self.result.width
                var h = self.result.height
                # Leave the key queued across slices. A partial sum is
                # private scratch and must never appear as a preview tile.
                if self._mask:
                    if not gather.advance[True](source,self._keys,x,y,w,h,False):
                        continue
                    ref coverage = self._mask.value()
                    for j in range(min(TILE_SIDE,h-y)):
                        gather.row[True](j,coverage._row)
                        coverage._write(x,y+j)
                else:
                    if not gather.advance[False](source,self._keys,x,y,w,h,False):
                        continue
                    ref row = self._scale.value()._row
                    for j in range(min(TILE_SIDE,h-y)):
                        gather.row[False](j,row)
                        self.result.put_run(x,y+j,row,min(TILE_SIDE,w-x))
            elif self._mask:
                ref coverage = self._mask.value()
                if self._scale:
                    coverage.scale(x,y,self._width,self._height,self.kind == NEAREST)
                else:
                    coverage.axis(x,y,self.kind == LEFT or self.kind == RIGHT,
                                  self.kind == FLIP_X or self.kind == RIGHT,
                                  self.kind == FLIP_Y or self.kind == LEFT,
                                  self.dx if changes_bounds(self.kind) else 0,
                                  self.dy if changes_bounds(self.kind) else 0)
            elif self._scale:
                self._scale.value().tile(source,self.result,x,y)
            elif changes_bounds(self.kind):
                self.result.frame_tile(source,x,y,self.dx,self.dy)
            else:
                var swap_axes = self.kind == LEFT or self.kind == RIGHT
                var reverse_x = self.kind == FLIP_X or self.kind == RIGHT
                self.result.copy_axis_tile(source,x,y,swap_axes,reverse_x)
            _ = self._dest.pop()
        if self._mask:
            if self._cursor == len(self._keys) and not len(self._dest):
                self.result.install_mask(self._mask.take().finish())
                self._scheduled = 0
                swap(self._keys,self._colors)
                self._cursor = 0
            self._failed = False
            return False
        # Publish into the private result in bounded batches. Avoid a
        # final pass over all output pixels when the preview becomes ready.
        if self._scale or self._rotation or self.warp:
            if self.result.pending_count():
                self.result.install_initial()
            else:
                self.result.cancel()
        self._failed = False
        return self._cursor == len(self._keys) and not len(self._dest)

    def finish(deinit self) raises -> PixelPlane:
        if (self._failed or self._mask or self._cursor != len(self._keys) or len(self._dest)
                or (self.kind < CROP and not self.result.tile_count())):
            raise Error("Incomplete pixel transform")
        return self.result^
