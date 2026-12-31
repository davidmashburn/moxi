"""Paint a frozen layer mask while retaining only changed tiles for Undo."""
from .pixel_channel import (
    ChannelRef, PixelChannel, SIDE, STRIDE, MAX_CHANNEL_TILES, _MaskTile, _SharedTile,
)
from .pixel_flow import NO_BUILDUP, deposit
from .pixel_lasso import MaskRow
from .pixel_mask import LayerMask, _copy_tile


comptime _UNIT = SIDE*SIDE//8


def painted(value: UInt8, weight: UInt8, reveal: Bool) -> UInt8:
    """Blend towards white or black once, with the coverage of the stroke."""
    var next = Int(value)*(255-Int(weight))
    if reveal:
        next += 255*Int(weight)
    return UInt8((next+127)//255)


struct MaskInk(Movable):
    """Accumulate stroke opacity in a sparse channel, then freeze for replay.

    Keep the same channel on screen while a long stroke is encoded. This
    avoids a second copy or flashing back to the old mask after pen-up.
    """
    var reveal: Bool
    var _live: Optional[PixelChannel]
    var sealed: ChannelRef
    var _limit: Int

    def __init__(out self, mask: LayerMask, reveal: Bool, available: Int) raises:
        if not mask.enabled or not mask.present():
            raise Error("Enable a layer mask to paint it")
        self.reveal = reveal
        self._live = PixelChannel(mask.channel._data.value()[],False)
        self.sealed = ChannelRef()
        self._limit = min(MAX_CHANNEL_TILES,max(0,available)//_UNIT)

    def payload_bytes(self) -> Int:
        if self._live:
            return self._live.value().units*_UNIT
        return self.sealed.storage_units()*_UNIT

    def seal(mut self) -> ChannelRef:
        if self._live:
            self.sealed = ChannelRef(self._live.take())
        return self.sealed

    def add(mut self, mask: LayerMask, x: Int, y: Int, bits: UInt64, alpha: UInt8,
            weights: List[UInt8], level: Int, selected: MaskRow, first: Int, end: Int,
            mut row: List[UInt32], flow: Int = NO_BUILDUP) raises -> Bool:
        if not self._live:
            raise Error("Mask stroke already finished")
        ref stroke = self._live.value()
        var n = min(SIDE,stroke.width-x)
        var base = MaskRow(0)
        var prior = MaskRow(0)
        if flow != NO_BUILDUP:
            stroke._hard_row(x,y,n,prior,False)
        mask.channel._row(x+first,y,0,end-first,base)
        var any = False
        for i in range(n):
            row[i] = 0
            if not (bits & (UInt64(1) << UInt64(i))):
                continue
            var clip = level if level >= 0 else Int(selected[i-first])
            if flow != NO_BUILDUP:
                var limit = UInt8((clip*Int(alpha)+127)//255)
                var next = deposit(prior[i],weights[i],flow,limit)
                # A near-white mask may need several reveal dabs before
                # the first visible change. Retain that partial progress.
                if next > prior[i] and painted(base[i-first],limit,self.reveal) != base[i-first]:
                    row[i] = UInt32(next)
                    any = True
                continue
            var amount = (Int(weights[i])*clip+127)//255
            var weight = UInt8((amount*Int(alpha)+127)//255)
            # No journal or memory charge for painting white on white.
            if painted(base[i-first],weight,self.reveal) != base[i-first]:
                row[i] = UInt32(weight)
                any = True
        if not any:
            return False
        var key = (y//SIDE)*STRIDE+x//SIDE
        var before = stroke._tiles[key][].total if key in stroke._tiles else 0
        if not stroke.try_row(x,y,row,self._limit):
            raise Error("Mask brush preview exceeds memory budget")
        return stroke._tiles[key][].total != before

    def project(self, mask: LayerMask, x: Int, y: Int, source: List[UInt8],
                mut dest: List[UInt8]) raises:
        if self._live:
            self._project(mask,self._live.value(),x,y,source,dest)
        else:
            self._project(mask,self.sealed._data.value()[],x,y,source,dest)

    def _project(self, mask: LayerMask, stroke: PixelChannel, x: Int, y: Int,
                 source: List[UInt8], mut dest: List[UInt8]) raises:
        var key = (y//SIDE)*STRIDE+x//SIDE
        if key not in stroke._tiles:
            mask.project_tile(x,y,source,dest)
            return
        _copy_tile(source,dest)
        var n = min(SIDE,stroke.width-x)
        var before = MaskRow(0)
        var opacity = MaskRow(0)
        for j in range(min(SIDE,stroke.height-y)):
            mask.channel._row(x,y+j,0,n,before)
            stroke._hard_row(x,y+j,n,opacity,False)
            for i in range(n):
                var at = (j*SIDE+i)*4+3
                var value = painted(before[i],opacity[i],self.reveal)
                dest[at] = UInt8((Int(source[at])*Int(value)+127)//255)


@fieldwise_init
struct _Entry(Movable):
    var key: Int
    var tile: _SharedTile


struct MaskDelta(Movable):
    """A reversible tile exchange. Empty entries restore the implicit default."""
    var _entries: List[_Entry]
    var _units: Int
    var _replaced: Int

    def __init__(out self):
        self._entries = List[_Entry]()
        self._units = 0
        self._replaced = 0

    def payload_bytes(self) -> Int:
        return self._units*_UNIT

    def count(self) -> Int:
        return len(self._entries)

    def exchange(mut self, mut mask: LayerMask):
        # The owner has checked geometry, linear history order and admission.
        # Copy just the directory. Existing tiles are never mutated, even
        # when an earlier mask has become a selection or another layer.
        ref source = mask.channel._data.value()[]
        var dest = PixelChannel(source,mask.channel.base)
        dest._tiles = source._tiles.copy()
        dest.units = source.units+self._units-self._replaced
        assert 0 <= dest.units <= MAX_CHANNEL_TILES
        var missing = _MaskTile()
        missing.bits = List[UInt64]()
        var empty = _SharedTile(missing^)
        for i in range(len(self._entries)):
            ref entry = self._entries[i]
            var old = dest._tiles.pop(entry.key,empty.copy())
            if entry.tile[].total:
                dest._tiles[entry.key] = entry.tile.copy()
            entry.tile = old^
        swap(self._units,self._replaced)
        mask.channel = ChannelRef(dest^)


struct MaskPaint(Movable):
    """Build a delta from a sparse stroke in layer coordinates, in tile batches.

    The stroke stores absolute opacity over zero, including selection and
    brush opacity. A tile can promote, compact or disappear entirely.
    """
    var _source: LayerMask
    var _stroke: ChannelRef
    var _reveal: Bool
    var _keys: List[Int]
    var _at: Int
    var _delta: MaskDelta
    var _budget: Int
    var _failed: Bool

    def __init__(out self, source: LayerMask, stroke: ChannelRef, reveal: Bool, budget: Int) raises:
        if not source.enabled or not stroke.active() or stroke.base or budget < 0:
            raise Error("Expected an enabled mask and a finite brush stroke")
        ref data = stroke._data.value()[]
        if not source.fits(data.width,data.height):
            raise Error("Brush and mask dimensions differ")
        self._source = source
        self._stroke = stroke
        self._reveal = reveal
        self._keys = List[Int](capacity=stroke.tiles())
        for key in data._tiles.keys():
            self._keys.append(key)
        self._at = 0
        self._delta = MaskDelta()
        self._budget = budget
        self._failed = False

    def _tile(mut self, key: Int) raises:
        var x = (key%STRIDE)*SIDE
        var y = (key//STRIDE)*SIDE
        ref original = self._source.channel._data.value()[]
        var w = min(SIDE,original.width-x)
        var h = min(SIDE,original.height-y)
        var base = UInt8(255) if self._source.channel.base else UInt8(0)
        var before = MaskRow(0)
        var weight = MaskRow(0)
        var tile = _MaskTile()
        tile.bits = List[UInt64]()
        tile.samples = List[UInt8](length=SIDE*SIDE,fill=0)
        var changed = False
        for j in range(h):
            self._source.channel._row(x,y+j,0,w,before)
            self._stroke._row(x,y+j,0,w,weight)
            for i in range(w):
                var value = painted(before[i],weight[i],self._reveal)
                changed |= value != before[i]
                tile.raise_sample(j*SIDE+i,value ^ base)
        if not changed:
            return
        if tile.total:
            _ = tile.compact()
        else:
            tile.samples = List[UInt8]()
        self._delta._units += tile.units()
        if self._delta.payload_bytes() > self._budget:
            raise Error("Not enough memory for the painted mask")
        if key in original._tiles:
            self._delta._replaced += original._tiles[key][].units()
        self._delta._entries.append(_Entry(key,_SharedTile(tile^)))

    def advance(mut self, tiles: Int) raises -> Bool:
        if self._failed:
            raise Error("Discard the failed mask stroke")
        self._failed = True
        for _ in range(tiles):
            if self._at == len(self._keys):
                break
            self._tile(self._keys[self._at])
            self._at += 1
        var done = self._at == len(self._keys)
        # Check the net total, independent of whether deleted tiles were
        # visited before or after added ones at the channel limit.
        var size = self._source.channel.storage_units()+self._delta._units-self._delta._replaced
        if done and size > MAX_CHANNEL_TILES:
            raise Error("Painted mask exceeds memory limit")
        self._failed = False
        return done

    def finish(deinit self, current: LayerMask) raises -> MaskDelta:
        if self._failed or self._at != len(self._keys) or current != self._source:
            raise Error("Incomplete or stale mask stroke")
        return self._delta^
