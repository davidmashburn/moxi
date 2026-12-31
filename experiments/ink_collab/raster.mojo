"""Opposite delivery orders on one transparent RGBA tile."""

from moxi.canvas_renderer import CanvasSceneRenderer
from moxi.geometry import Point
from moxi.pixel_tiles import TILE_SIDE, TILE_BYTES
from moxi.raster import RasterImage
from moxi.scene import Scene
from moxi.style import Color
from ymo.binary import bytes_equal
from ymo.doc import Doc


comptime ROOT = "ink.raster"
comptime TILE = "tile"
# The experiment assigns one immutable operation ID to each author.
# s001 precedes s002 in paint order, independent of ymo client number.
comptime FIRST = "s001"
comptime SECOND = "s002"
comptime MID = TILE_SIDE // 2


@fieldwise_init
struct Stroke(ImplicitlyCopyable):
    var start: Point
    var end: Point
    var color: Color

    @staticmethod
    def read(data: List[UInt8]) raises -> Self:
        # Tile-local integer endpoints, one-pixel brush, straight RGBA8.
        if len(data) != 8:
            raise Error("Unexpected stroke size")
        for i in range(4):
            if Int(data[i]) >= TILE_SIDE:
                raise Error("Stroke leaves trial tile")
        return Self(
            Point(Float32(data[0]), Float32(data[1])),
            Point(Float32(data[2]), Float32(data[3])),
            Color(Float32(data[4]) / 255, Float32(data[5]) / 255,
                  Float32(data[6]) / 255, Float32(data[7]) / 255),
        )

    def paint(self, mut tile: RasterImage) raises:
        if not tile.stroke_line(self.start, self.end, self.color):
            raise Error("Invalid stroke")


def replay(first: List[UInt8], second: List[UInt8]) raises -> List[UInt8]:
    var image = RasterImage(TILE_SIDE, TILE_SIDE)
    Stroke.read(first).paint(image)
    Stroke.read(second).paint(image)
    return image.pixels.copy()


def canvas(first: List[UInt8], second: List[UInt8]) raises -> List[UInt8]:
    var scene = Scene()
    var a = Stroke.read(first)
    var b = Stroke.read(second)
    scene.append_line(1, a.start, a.end, a.color, 1)
    scene.append_line(2, b.start, b.end, b.color, 1)
    var renderer = CanvasSceneRenderer(TILE_SIDE, TILE_SIDE)
    renderer.render_scene(scene)
    if renderer.error_count() or renderer.fallback_count:
        raise Error("Canvas could not replay brush strokes")
    return renderer.rgba_bytes()


def pixel(data: List[UInt8], x: Int, y: Int) raises -> Int:
    if len(data) != TILE_BYTES:
        raise Error("Wrong tile size")
    var i = 4 * (y * TILE_SIDE + x)
    return (Int(data[i]) << 24) | (Int(data[i + 1]) << 16) | (Int(data[i + 2]) << 8) | Int(data[i + 3])


def differences(a: List[UInt8], b: List[UInt8]) raises -> Int:
    var count = 0
    for y in range(TILE_SIDE):
        for x in range(TILE_SIDE):
            if pixel(a, x, y) != pixel(b, x, y):
                count += 1
    return count


def project(peer: Doc, records: Bool) raises -> List[UInt8]:
    if records:
        return replay(peer.map_get_bytes(FIRST), peer.map_get_bytes(SECOND))
    return peer.map_get_bytes(TILE)


def write(mut peer: Doc, key: String, data: List[UInt8], records: Bool) raises:
    if records:
        peer.map_set_bytes(key, data)
    else:
        var image = RasterImage(TILE_SIDE, TILE_SIDE)
        Stroke.read(data).paint(image)
        peer.map_set_bytes(TILE, image.pixels)


def trial(red: List[UInt8], blue: List[UInt8], records: Bool, red_id: Int) raises:
    var a = Doc(red_id, ROOT, "map")
    var b = Doc(3 - red_id, ROOT, "map")
    write(a, FIRST, red, records)
    write(b, SECOND, blue, records)
    var first = a.encode_update()
    var second = b.encode_update()
    a.apply_update(second)
    b.apply_update(first)
    var merged = a.encode_update()
    var fresh = Doc(3, ROOT, "map")
    fresh.apply_update(merged)
    var result = project(a, records)
    if not bytes_equal(result, project(b, records)) or not bytes_equal(result, project(fresh, records)):
        raise Error("Opposite arrival orders or reopen diverged")
    a.apply_update(second)
    b.apply_update(first)
    if not bytes_equal(result, project(a, records)) or not bytes_equal(result, project(b, records)):
        raise Error("Repeated delivery repainted a stroke")

    var red_only = pixel(result, 16, MID)
    var blue_only = pixel(result, MID, 16)
    var overlap = pixel(result, MID, MID)
    if records:
        if red_only != 0xFF000080 or blue_only != 0x0000FF80 or overlap != 0x5500AAC0:
            raise Error("Stroke replay lost or reordered paint")
        if not bytes_equal(result, replay(red, blue)):
            raise Error("Stroke replay changed the reference tile")
        var x = canvas(a.map_get_bytes(FIRST), a.map_get_bytes(SECOND))
        var y = canvas(b.map_get_bytes(FIRST), b.map_get_bytes(SECOND))
        if not bytes_equal(x, y):
            raise Error("Canvas replay diverged")
    else:
        var expected = RasterImage(TILE_SIDE, TILE_SIDE)
        Stroke.read(red if red_id == 2 else blue).paint(expected)
        if not bytes_equal(result, expected.pixels):
            raise Error("Unexpected tile winner")
        if red_id == 2:
            if red_only != 0xFF000080 or overlap != red_only or blue_only != 0:
                raise Error("Expected only red")
        elif blue_only != 0x0000FF80 or overlap != blue_only or red_only != 0:
            raise Error("Expected only blue")
    print("records" if records else "tile", "red client", red_id,
          "update bytes red/blue/merged", len(first), len(second), len(merged),
          "pixels differing from ordered replay", differences(result, replay(red, blue)))


def main() raises:
    var red: List[UInt8] = [8, MID, 56, MID, 255, 0, 0, 128]
    var blue: List[UInt8] = [MID, 8, MID, 56, 0, 0, 255, 128]
    var forward = replay(red, blue)
    var reverse = replay(blue, red)
    if (pixel(forward, MID, MID) != 0x5500AAC0 or pixel(reverse, MID, MID) != 0xAA0055C0
            or differences(forward, reverse) != 1):
        raise Error("Expected order dependence only at the crossing")
    var x = canvas(red, blue)
    var y = canvas(blue, red)
    if (pixel(x, 16, MID) != 0xFF000080 or pixel(x, MID, 16) != 0x0000FF80
            or pixel(x, MID, MID) != 0x5400AABF or pixel(y, MID, MID) != 0xAA0054BF
            or differences(x, y) != 1):
        raise Error("Canvas compositing changed")
    for row in range(TILE_SIDE):
        for col in range(TILE_SIDE):
            if pixel(forward, col, row) != pixel(x, col, row):
                print("Mismatch x/y, RasterImage/Canvas RGBA", col, row,
                      pixel(forward, col, row), pixel(x, col, row))
    if differences(x, forward) != 5 or differences(y, reverse) != 5:
        raise Error("Changed backend coverage or blending")
    for records in [False, True]:
        for red_id in range(1, 3):
            trial(red, blue, records, red_id)
