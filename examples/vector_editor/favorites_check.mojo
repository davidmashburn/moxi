"""Settings must round-trip independently of painting and document history."""
from brush_favorites import Favorite, ANGLE, INK, supported, BYTES, BLOB_PRESET, checksum, TAPER_BYTES, CURVE_BYTES, TIP_BYTES
import swatches as sw
from response_panel import Response


def rejected(data: List[UInt8]) raises:
    try:
        _ = Favorite.decode(data)
    except:
        return
    raise Error("Accepted an invalid favorite")


def swatch_records() raises:
    assert sw.key(0) == 4 and sw.key(sw.COUNT-1) == 15
    for slot in [-1,sw.COUNT]:
        var rejected_key = False
        try:
            _ = sw.key(slot)
        except:
            rejected_key = True
        assert rejected_key
    assert sw.decode(List[UInt8]()) == sw.EMPTY
    for color in [UInt32(0),UInt32(0xFFFFFFFF),UInt32(0x12853A60)]:
        var data = sw.encode(color)
        assert len(data) == 8 and sw.decode(data) == (color | 255)
        assert sw.encode(color | 255) == data
        for i in range(len(data)):
            var bad = data.copy()
            bad[i] ^= 1
            assert sw.decode(bad) == sw.DAMAGED
        data[0] += 1
        data[4] = ~data[0]
        assert sw.decode(data) == sw.DAMAGED
    var record = sw.encode(0x00FFFFFF)
    record.append(255)
    while len(record):
        if len(record) != 8:
            assert sw.decode(record) == sw.DAMAGED
        _ = record.pop()
    print("Swatch storage keys, versions, lengths, RGB and corrupt records passed")


def tips(item: Favorite) raises:
    for filtered in [False,True]:
        for level in [50,75]:
            var brush = item
            brush.response.midpoint = level
            brush.response.smooth_pressure = filtered
            var baseline = brush.encode()
            brush.response.taper.start_tip = 90
            var data = brush.encode()
            assert len(data) == TIP_BYTES and data[0] == 9 and data[43] == 90 and data[44] == 10
            assert Int(data[45]) == Int(item.response.steady)+2*Int(filtered)
            var saved = Favorite.decode(data)
            assert saved.response.taper.start_tip == 90 and saved.response.taper.end_tip == 10
            assert saved.response.taper.enabled() == item.response.taper.enabled()
            assert saved.encode() == data
            saved.response.taper.start_tip = 10
            assert saved.encode() == baseline
            for k in range(TIP_BYTES):
                var corrupt = data.copy()
                corrupt[k] ^= 1
                rejected(corrupt)
            for k in [40,41,42,43,44,45]:
                var bad = data.copy()
                bad[k] = 91
                if k == 45:
                    bad[k] = 4
                if k == 43:
                    bad[k] = 10  # Both default tips must use an earlier version.
                var sum = checksum(bad,TIP_BYTES)
                for j in range(4):
                    bad[TIP_BYTES-4+j] = UInt8((sum >> UInt32(j*8)) & 255)
                rejected(bad)
            data.append(0)
            rejected(data)
            _ = data.pop()
            while len(data):
                _ = data.pop()
                rejected(data)


def curves(item: Favorite) raises:
    tips(item)
    var original = item.encode()
    var setting = item
    for level in [10,50,75,90]:
        setting.response.midpoint = level
        setting.response.smooth_pressure = True
        var encoded = setting.encode()
        assert len(encoded) == CURVE_BYTES and Int(encoded[0]) == (8 if item.response.steady else 7)
        var saved = Favorite.decode(encoded)
        assert saved.response.midpoint == level and saved.response.smooth_pressure
        assert saved.response.steady == item.response.steady and saved.encode() == encoded
        saved.response.smooth_pressure = False
        saved.response.midpoint = 50
        assert saved.encode() == original
        for i in range(len(encoded)):
            var bad = encoded.copy()
            bad[i] ^= 1
            rejected(bad)
    setting = item
    for level in [10,25,49,51,75,90]:
        setting.response.midpoint = level
        var data = setting.encode()
        assert len(data) == CURVE_BYTES and Int(data[42]) == level
        assert Int(data[0]) == (6 if item.response.steady else 5)
        var restored = Favorite.decode(data)
        assert restored.response.midpoint == level
        assert restored.response.steady == item.response.steady
        assert restored.encode() == data
        restored.response.midpoint = 50
        assert restored.encode() == original
        for k in range(CURVE_BYTES):
            var broken = data.copy()
            broken[k] ^= 1
            rejected(broken)
        for value in [0,9,50,91,255]:
            var bad = data.copy()
            bad[42] = UInt8(value)
            var sum = checksum(bad,CURVE_BYTES)
            for j in range(4):
                bad[CURVE_BYTES-4+j] = UInt8((sum >> UInt32(j*8)) & 255)
            rejected(bad)
        data.append(0)
        rejected(data)
        while len(data) > 1:
            _ = data.pop()
            if len(data) < CURVE_BYTES:
                rejected(data)


def reseal(mut data: List[UInt8]):
    var sum = checksum(data,len(data))
    for j in range(4):
        data[len(data)-4+j] = UInt8((sum >> UInt32(j*8)) & 255)


def angle_settings() raises:
    for version in range(1,10):
        # The original encoder wrote the same fields for every pen.
        var r = Response()
        r.steady = version%2 == 0
        if version >= 3:
            r.taper.start = 17
        if version >= 5:
            r.midpoint = 61
        r.smooth_pressure = version >= 7
        if version == 9:
            r.taper.end_tip = 32
        var old = Favorite(INK,0xA03080FF,17,0.3,r).encode()
        assert Int(old[0]) == version
        old[1] = UInt8(ANGLE)
        reseal(old)
        var item = Favorite.decode(old)
        assert item.tool == ANGLE and item.response.angle == -30 and item.response.roundness == 20
        assert item.response.taper.start == r.taper.start and item.response.taper.end_tip == r.taper.end_tip
        assert item.response.midpoint == r.midpoint and item.response.steady == r.steady
        assert item.response.smooth_pressure == r.smooth_pressure
        old[3] = 0
        reseal(old)
        rejected(old)
        for angle in [-90,-30,0,90]:
            for percent in [5,20,100]:
                item.response.angle = angle
                item.response.roundness = percent
                var data = item.encode()
                assert data[0] == 10 and len(data) == TIP_BYTES
                var restored = Favorite.decode(data)
                assert restored.response.angle == angle and restored.response.roundness == percent
                assert restored.encode() == data
                for k in range(len(data)):
                    var corrupt = data.copy()
                    corrupt[k] ^= 1
                    rejected(corrupt)
                for k in [1,2,3,40,41,42,43,44,45]:
                    var bad = data.copy()
                    bad[k] = UInt8(INK) if k == 1 else UInt8(255)
                    reseal(bad)
                    rejected(bad)
                while len(data):
                    _ = data.pop()
                    rejected(data)
    print("Angle favorites, legacy widths across versions 1 through 9 and malformed records passed")


def main() raises:
    swatch_records()
    angle_settings()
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
        if tool == ANGLE:
            continue  # Tested separately with the full v10 layout.
        var data = item.encode()
        curves(item)
        assert len(data) == BYTES
        var restored = Favorite.decode(data)
        assert not restored.response.steady
        item.response.steady = True
        var stabilized = Favorite.decode(item.encode())
        assert stabilized.response.steady and stabilized.encode() == item.encode()
        assert restored.tool == tool and restored.encode() == data
        assert not restored.response.taper.enabled()
        for steady in [False,True]:
            item.response.steady = steady
            item.response.taper.start = 50
            item.response.taper.end = 13
            curves(item)
            var extended = item.encode()
            assert len(extended) == TAPER_BYTES
            var decoded = Favorite.decode(extended)
            assert decoded.response.steady == steady and decoded.response.taper.start == 50
            assert decoded.response.taper.end == 13 and decoded.encode() == extended
            for k in range(TAPER_BYTES):
                var broken = extended.copy()
                broken[k] ^= 1
                rejected(broken)
            for k in [0,40,41]:
                var invalid = extended.copy()
                invalid[k] = 51
                var sum = checksum(invalid,TAPER_BYTES)
                for j in range(4):
                    invalid[TAPER_BYTES-4+j] = UInt8((sum >> UInt32(j*8)) & 255)
                rejected(invalid)
            while len(extended):
                _ = extended.pop()
                rejected(extended)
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
