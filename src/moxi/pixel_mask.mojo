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
        ref data = self.channel._data.value()[]
        var region = PixelMarquee(Float64(x),Float64(y),Float64(x)+Float64(data.width),
                                  Float64(y)+Float64(data.height),False,False)
        region.channel = self.channel
        return region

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
        _copy_tile(source,dest)
        if not self.enabled:
            return
        ref data = self.channel._data.value()[]
        var key = (y//SIDE)*STRIDE+x//SIDE
        if key not in data._tiles:
            if not self.channel.base:
                for i in range(3,len(dest),4):
                    dest[i] = 0
            return
        ref tile = data._tiles[key][]
        if len(tile.samples):
            var flip = UInt8(255) if self.channel.base else UInt8(0)
            for i in range(SIDE*SIDE):
                var at = 4*i+3
                dest[at] = UInt8(_masked(UInt32(source[at]),tile.samples[i] ^ flip))
        else:
            for j in range(SIDE):
                var bits = tile.bits[j] if self.channel.base else ~tile.bits[j]
                if bits:
                    for i in range(SIDE):
                        if (bits >> UInt64(i)) & 1:
                            dest[4*(j*SIDE+i)+3] = 0


def _copy_tile(source: List[UInt8], mut dest: List[UInt8]) raises:
    if len(source) != SIDE*SIDE*4:
        raise Error("Invalid mask preview tile")
    dest.resize(len(source),fill=0)
    # Both buffers are a whole RGBA tile with no partial vector.
    for i in range(0,SIDE*SIDE*4,16):
        dest.unsafe_ptr().unsafe_store[width=16](i,source.unsafe_ptr().unsafe_load[width=16](i))
