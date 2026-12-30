"""Paint a frozen layer mask while retaining only changed tiles for Undo."""
from .pixel_channel import (
    ChannelRef, PixelChannel, SIDE, STRIDE, MAX_CHANNEL_TILES, _MaskTile, _SharedTile,
)
from .pixel_lasso import MaskRow
from .pixel_mask import LayerMask


comptime _UNIT = SIDE*SIDE//8


def painted(value: UInt8, weight: UInt8, reveal: Bool) -> UInt8:
    """Blend towards white or black once, with the strongest dab in this stroke."""
    var next = Int(value)*(255-Int(weight))
    if reveal:
        next += 255*Int(weight)
    return UInt8((next+127)//255)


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
