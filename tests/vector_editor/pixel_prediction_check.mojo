"""Exact and adversarial samples for lossless opaque tile prediction."""
from moxi.pixel_tiles import PixelPlane, TILE_BYTES
from moxi_vector.pixel_prediction import predict_rgb, restore_rgb, MIN_RGB_BYTES, MAX_RGB_BYTES


def reject(data: List[UInt8], x: Int = 0, start: Int = 0) raises:
    var result = PixelPlane(127,64,TILE_BYTES)
    result.begin()
    var failed = False
    try:
        _ = restore_rgb(result,x,0,data,start)
    except:
        result.cancel()
        failed = True
    assert failed and result.payload_bytes() == 0


def check(source: PixelPlane) raises -> List[UInt8]:
    var key = source.stored_keys()[0]
    var data = List[UInt8]()
    assert predict_rgb(source,key,data,MAX_RGB_BYTES)
    var n = len(data)
    assert MIN_RGB_BYTES <= n <= MAX_RGB_BYTES
    var again = List[UInt8]()
    assert not predict_rgb(source,key,again,n-1)
    assert predict_rgb(source,key,again,n) and again == data
    var result = PixelPlane(128,128,TILE_BYTES)
    again = [1,2,3]
    again.extend(data.copy())
    again.append(255)
    result.begin()
    assert restore_rgb(result,64,64,again,3) == n+3
    result.install_initial()
    for y in range(64):
        for x in range(64):
            assert result.sample(64+x,64+y) == source.sample(x,y)
    return data^


def main() raises:
    var source = PixelPlane(64,64,2*TILE_BYTES)
    source.begin()
    for y in range(64):
        for x in range(64):
            source.put(x,y,UInt32(0x010101FF if y == 0 and x < 16 else 255))
    source.install_initial()
    var data = check(source)
    # The first group has sixteen +1 green deltas with two zero
    # chroma residuals. The group directly below it has sixteen -1s.
    assert len(data) == MIN_RGB_BYTES+6
    assert data[0] == 0x20 and data[1] == 0x10
    for i in range(2,6):
        assert data[i] == 0xAA
    assert data[12] == 0x10 and data[13] == 0x10
    assert data[14] == 0xFF and data[15] == 0xFF
    reject(data,1)
    reject(data,64)
    reject(data,start=-1)
    var bad = data.copy()
    bad[1] |= 32
    reject(bad)
    for i in range(3):
        bad[0] = 0
        bad[1] = 0
        bad[i//2] = UInt8(9 << (4*(i%2)))
        reject(bad)
    bad = data.copy()
    _ = bad.pop()
    reject(bad)
    bad = data.copy()
    bad[len(bad)-2] = 0x88
    bad[len(bad)-1] = 8
    reject(bad)

    var seed = 1
    for _ in range(8):
        var noisy = PixelPlane(64,64,TILE_BYTES)
        noisy.begin()
        for y in range(64):
            for x in range(64):
                seed = (1664525*seed+1013904223) & 0xFFFFFFFF
                noisy.put(x,y,UInt32(seed | 255))
        noisy.install_initial()
        _ = check(noisy)

    var edge = PixelPlane(63,64,TILE_BYTES)
    edge.begin()
    edge.put(0,0,255)
    edge.install_initial()
    assert not predict_rgb(edge,0,data,MAX_RGB_BYTES)
    source.begin()
    source.put(63,63,0xFFAA7700)
    assert source.commit()
    assert not predict_rgb(source,0,data,MAX_RGB_BYTES)
    print("Passed opaque tile prediction, exact limits, hidden RGB and invalid groups")
