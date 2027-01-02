"""Read-only layer coverage. Retain the straight source RGBA unchanged."""
from .pixel_channel import ChannelRef, SIDE, STRIDE
from .pixel_lasso import MaskRow, MASK_SPAN
from .pixel_marquee import PixelMarquee


def _masked(alpha: UInt32, weight: UInt8) -> UInt32:
    return (alpha*UInt32(weight)+127)//255


struct LayerMask(ImplicitlyCopyable, Equatable):
    """One immutable channel in layer coordinates. The layer owns its offset."""
    var channel: ChannelRef
    var enabled: Bool

    def __init__(out self):
        self.channel = ChannelRef()
        self.enabled = False

    def __init__(out self, channel: ChannelRef, enabled: Bool = True) raises:
        if not channel.active():
            raise Error("Missing mask channel")
        self.channel = channel
        self.enabled = enabled

    def __eq__(self, other: Self) -> Bool:
        return self.enabled == other.enabled and self.channel == other.channel

    def present(self) -> Bool:
        return self.channel.active()

    def inverted(self) -> Self:
        var result = self
        if self.present():
            result.channel.base = not self.channel.base
        return result

    def fits(self, width: Int, height: Int) -> Bool:
        if not self.present():
            return not self.enabled
        ref data = self.channel._data.value()[]
        return data.width == width and data.height == height

    def payload_bytes(self) -> Int:
        return self.channel.storage_units()*(SIDE*SIDE//8)

    def selection(self, x: Int, y: Int) raises -> PixelMarquee:
        if not self.present():
            raise Error("No layer mask to select")
        return PixelMarquee.from_snapshot(self.channel,x,y)

    def project_span(self, x: Int, y: Int, count: Int, mut colors: List[UInt32]) raises:
        """Apply to packed straight RGBA for an export row, including gaps."""
        if not self.enabled:
            return
        if not self.present() or not 0 <= count <= len(colors):
            raise Error("Invalid mask span")
        ref data = self.channel._data.value()[]
        if not 0 <= x <= data.width-count or not 0 <= y < data.height:
            raise Error("Mask span outside layer")
        var row = MaskRow(0)
        for start in range(0,count,MASK_SPAN):
            var n = min(count-start,MASK_SPAN)
            data._hard_row(x+start,y,n,row,self.channel.base)
            for i in range(n):
                var rgb = colors[start+i] & 0xFFFFFF00
                colors[start+i] = rgb | _masked(colors[start+i] & 255,row[i])

    def project_tile(self, x: Int, y: Int, source: List[UInt8], mut dest: List[UInt8]) raises:
        """Copy a zero-padded tile to screen scratch. Bypassed masks pass it through."""
        comptime assert SIDE == MASK_SPAN
        if x < 0 or y < 0 or x%SIDE or y%SIDE or len(source) != SIDE*SIDE*4:
            raise Error("Invalid mask tile")
        if self.enabled and (not self.present() or x >= self.channel._data.value()[].width
                             or y >= self.channel._data.value()[].height):
            raise Error("Mask tile outside layer")
        if not self.enabled:
            _copy_tile(source,dest)
            return
        ref data = self.channel._data.value()[]
        var key = (y//SIDE)*STRIDE+x//SIDE
        if key not in data._tiles:
            if self.channel.base:
                _copy_tile(source,dest)
            else:
                dest.resize(len(source),fill=0)
                var rgb = SIMD[DType.uint8,16](255)
                comptime for i in range(4):
                    rgb[i*4+3] = 0
                for i in range(0,SIDE*SIDE*4,16):
                    var raw = source.unsafe_ptr().unsafe_load[width=16](i)
                    dest.unsafe_ptr().unsafe_store[width=16](i,raw & rgb)
            return
        dest.resize(len(source),fill=0)
        ref tile = data._tiles[key][]
        if len(tile.samples):
            if len(tile.samples) != SIDE*SIDE:
                raise Error("Invalid mask sample count")
            var flip = UInt8(255) if self.channel.base else UInt8(0)
            _soft_tile(source,dest,tile.samples,flip)
        else:
            # Each bit selects one alpha byte. RGB lanes always pass through.
            var test = SIMD[DType.uint8,32](0)
            comptime for p in range(8):
                test[4*p+3] = UInt8(1 << p)
            for j in range(SIDE):
                var clear = tile.bits[j] if self.channel.base else ~tile.bits[j]
                for x in range(0,SIDE,8):
                    var bits = UInt8((clear >> UInt64(x)) & 255)
                    var at = (j*SIDE+x)*4
                    var raw = source.unsafe_ptr().unsafe_load[width=32](at)
                    var result = (test & bits).eq(0).select(raw,0)
                    dest.unsafe_ptr().unsafe_store[width=32](at,result)


def _soft_tile(source: List[UInt8], mut dest: List[UInt8], samples: List[UInt8], flip: UInt8):
    """Copy a full tile, scaling only its alpha bytes by fractional coverage."""
    comptime assert SIDE%8 == 0
    for i in range(0,SIDE*SIDE,8):
        var rgba = source.unsafe_ptr().unsafe_load[width=32](4*i)
        var weights = samples.unsafe_ptr().unsafe_load[width=8](i) ^ flip
        var alpha = SIMD[DType.uint8,8](0)
        comptime for p in range(8):
            alpha[p] = rgba[4*p+3]
        # Exact rounded division by 255 for products from 0 to 65,025.
        # Including both biases the largest intermediate is 65,407.
        var biased = alpha.cast[DType.uint16]()*weights.cast[DType.uint16]()+128
        var scaled = ((biased+(biased >> 8)) >> 8).cast[DType.uint8]()
        comptime for p in range(8):
            rgba[4*p+3] = scaled[p]
        dest.unsafe_ptr().unsafe_store[width=32](4*i,rgba)


def _copy_tile(source: List[UInt8], mut dest: List[UInt8]) raises:
    if len(source) != SIDE*SIDE*4:
        raise Error("Invalid mask preview tile")
    dest.resize(len(source),fill=0)
    # Both buffers are a whole RGBA tile with no partial vector.
    for i in range(0,SIDE*SIDE*4,16):
        dest.unsafe_ptr().unsafe_store[width=16](i,source.unsafe_ptr().unsafe_load[width=16](i))
