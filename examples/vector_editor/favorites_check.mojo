"""Settings must round-trip independently of painting and document history."""
from brush_favorites import Favorite, supported, BYTES, BLOB_PRESET, checksum
from response_panel import Response


def rejected(data: List[UInt8]) raises:
    try:
        _ = Favorite.decode(data)
    except:
        return
    raise Error("Accepted an invalid favorite")


def main() raises:
    var r = Response()
    r.speed = -0.86
    r.minimum = 0.01
    r.angle = 90
    r.roundness = 5
    for tool in range(10):
        var item = Favorite(tool,0xff907f01,23.097631,0.66346952,r)
        if not supported(tool):
            var failed = False
            try:
                _ = item.encode()
            except:
                failed = True
            assert failed
            continue
        var data = item.encode()
        assert len(data) == BYTES
        var restored = Favorite.decode(data)
        assert not restored.response.steady
        item.response.steady = True
        var stabilized = Favorite.decode(item.encode())
        assert stabilized.response.steady and stabilized.encode() == item.encode()
        assert restored.tool == tool and restored.encode() == data
        for i in range(BYTES):
            var bad = data.copy()
            bad[i] ^= 1
            rejected(bad)
        for i in [0,1,2,3,4,14,22,30,38]:
            var malformed = data.copy()
            if i < 5:
                malformed[i] = 255 if i < 4 else 0
            else:
                malformed[i] = 255
                malformed[i+1] = 127
            var sum = checksum(malformed)
            for j in range(4):
                malformed[BYTES-4+j] = UInt8((sum >> UInt32(j*8)) & 255)
            rejected(malformed)
        data.append(0)
        rejected(data)
    rejected(List[UInt8]())
    print("Brush favorites round-trip, corrupt bytes, ranges, nonfinite values and tool eligibility passed")
