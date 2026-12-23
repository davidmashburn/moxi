"""Check pinned E06 geometry and source anchors with PYTHONPATH=python."""

from math import cos, isclose, pi, sin
from pathlib import Path
import re
import struct
import xml.etree.ElementTree as ET
import zlib

import moxi
from moxi.scenarios import catalog_scenarios


REFERENCES = {
    "parallel": ("path", 2),
    "funnel": ("path", 3),
    "bump": ("path", 2),
    "effect_scatter": ("circle", 6),
    "arc_diagram": ("path", 3),
}
# Pinned dataviz plot rectangles, excluding axes and legends. Do not fit the
# bounds to the marks: doing so would hide a translated or rescaled path.
REFERENCE_BOUNDS = {
    "parallel": (60, 20, 430, 350),
    "funnel": (60, 20, 430, 350),
    "bump": (78, 20, 412, 350),
    "effect_scatter": (60, 20, 560, 350),
    "arc_diagram": (60, 20, 560, 350),
}
NUMBER = r"[-+]?(?:\d*\.\d+|\d+\.?\d*)(?:[eE][-+]?\d+)?"


def numbers(text):
    values = [float(value) for value in re.findall(NUMBER, text)]
    assert all(abs(value) < float("inf") for value in values), text
    return values


def vertices(element):
    if element.tag.endswith("path"):
        text = element.attrib["d"]
        # This checker supports only the pinned straight-path grammar.
        assert not re.sub(NUMBER + r"|[MLZ,\s]", "", text), text
    else:
        text = element.attrib["points"]
        assert not re.sub(NUMBER + r"|[,\s]", "", text), text
    values = numbers(text)
    assert len(values) % 2 == 0 and len(values) >= 4, text
    return list(zip(values[::2], values[1::2]))


def normalized(points, bounds):
    left, top, width, height = bounds
    return [((x-left)/width, (y-top)/height) for x, y in points]


def close(actual, expected, context, tolerance=.003):
    assert len(actual) == len(expected), context
    for got, want in zip(actual, expected):
        assert isclose(got, want, abs_tol=tolerance, rel_tol=0), (context, got, want)


def paint(element):
    fill = element.attrib["fill"]
    if fill.startswith("#"):
        values = [int(fill[i:i+2], 16) for i in (1, 3, 5)] + [1.]
    else:
        assert fill.startswith("rgba(") and fill.endswith(")"), fill
        values = numbers(fill)
        assert len(values) == 4, fill
    values[3] *= float(element.get("opacity", 1)) * float(element.get("fill-opacity", 1))
    return values


def reference_figures():
    """The same source values as reference.mojo, through the actual consumer."""
    for mark in REFERENCES:
        spec = moxi.PlotSpec(mark)
        if mark in ("parallel", "bump"):
            data = {"x": ["East", "West"], "A": [3, 8], "B": [9, 4], "C": [6, 7]}
            layer_id = spec.add_catalog_mark(mark, y_field="A")
            spec.specialize(layer_id, series_fields=["B", "C"])
        else:
            data = {"x": ["A", "B", "C"], "y": [3, 9, 6], "x2": ["C", "A", "B"]}
            if mark == "effect_scatter":
                data = {"x": [3, 9, 6], "y": [8, 4, 7]}
            layer_id = spec.add_catalog_mark(mark, x2_field="x2" if mark == "arc_diagram" else "",
                                             color=(30/255, 100/255, 180/255, 1))
            if mark == "effect_scatter":
                spec.layers[0].size = 8
            else:
                spec.specialize(layer_id)
        yield mark, moxi.plot(data, spec, width=640, height=420)


def check_reference(mark, reference, figure):
    output = ET.fromstring(figure.to_svg())
    bounds = figure._layout()[:4]
    ref_bounds = REFERENCE_BOUNDS[mark]
    tag, count = REFERENCES[mark]
    pinned = reference.findall(f".//{{*}}{tag}")
    actual_tag = {"path": "polygon" if mark == "funnel" else "polyline"}.get(tag, tag)
    actual = [element for element in output.findall(f".//{{*}}{actual_tag}")
              if element.get("data-mark") == mark]
    assert len(pinned) == len(actual) == count, mark
    if mark in ("parallel", "funnel", "bump"):
        for index, (source, consumer) in enumerate(zip(pinned, actual)):
            expected = normalized(vertices(source), ref_bounds)
            got = normalized(vertices(consumer), bounds)
            close([v for point in got for v in point], [v for point in expected for v in point],
                  (mark, index, "vertices/bounds/ranks"))
    elif mark == "arc_diagram":
        for index, (source, consumer) in enumerate(zip(pinned, actual)):
            path = source.attrib["d"]
            assert re.fullmatch(r"M" + NUMBER + "," + NUMBER + r" A" + NUMBER + "," +
                                NUMBER + r" 0 0,1 " + NUMBER + "," + NUMBER, path), path
            x0, y0, rx, ry, _, _, _, x1, y1 = numbers(path)
            close([y0], [ref_bounds[1]+ref_bounds[3]], (mark, index, "arc baseline"), .001)
            close([rx, ry, y1], [(x1-x0)/2, (x1-x0)/2, y0], (mark, index), .001)
            # Arc height uses the horizontal unit: the two plots have different
            # aspect ratios, but both must emit a true semicircle.
            left, top, width, height = bounds
            points = normalized(vertices(consumer), (left, top+height, width, width))
            start = (x0-ref_bounds[0])/ref_bounds[2]
            end = (x1-ref_bounds[0])/ref_bounds[2]
            radius = rx/ref_bounds[2]
            assert len(points) >= 3, (mark, index)
            for i, point in enumerate(points):
                angle = pi*i/(len(points)-1)
                close(point, [(start+end)/2-radius*cos(angle), -radius*sin(angle)], (mark, index, i))
            close([float(consumer.attrib["stroke-width"])], [float(source.attrib["stroke-width"])],
                  (mark, index, "weight"), .001)
    else:
        for index, (source, consumer) in enumerate(zip(pinned, actual)):
            xy = lambda e: [(float(e.attrib["cx"]), float(e.attrib["cy"]))]
            close(normalized(xy(consumer), bounds)[0], normalized(xy(source), ref_bounds)[0], (mark, index, "position"))
            close([float(consumer.attrib["r"])], [float(source.attrib["r"])], (mark, index, "radius"), .5)
            expected, got = paint(source), paint(consumer)
            # The reference flattens halo alpha onto white; compare visible
            # coverage rather than requiring an explicit SVG opacity attribute.
            close([c*got[3]+255*(1-got[3]) for c in got[:3]],
                  [c*expected[3]+255*(1-expected[3]) for c in expected[:3]],
                  (mark, index, "halo opacity/tint"), 1.1)
    return output


def check_anchors(figure):
    rows = figure.table()
    assert [row["row_index"] for row in rows] == list(range(len(rows)))
    seen = set()
    for _, geometry in figure._render_geometries():
        if not getattr(geometry, "interactive", True) or not hasattr(geometry, "source_rows"):
            continue
        if geometry.polygons:
            polygon = geometry.polygons[0]
            point = tuple(sum(p[axis] for p in polygon)/len(polygon) for axis in (0, 1))
        else:
            x0, y0, x1, y1 = geometry.segments[0]
            point = (x0*.75+x1*.25, y0*.75+y1*.25)
        hit = figure.hit_test(*point, tolerance=1e-6)
        assert hit and hit["row_index"] == geometry.source_row, (geometry.source_row, hit)
        seen.add(geometry.source_row)
    if seen:
        assert seen == set(range(len(rows))), seen


def check_scatter_channels():
    data = {"x": [3, 9, 6], "y": [8, 4, 7], "size": [4, 8, 12], "alpha": [.25, .5, 1.]}
    spec = moxi.PlotSpec("weighted effect scatter")
    spec.add_catalog_mark("effect_scatter", size_field="size", opacity_field="alpha", color=(.2, .4, .6, .5))
    spec.layers[0].opacity = .8
    figure = moxi.plot(data, spec)
    circles = ET.fromstring(figure.to_svg()).findall(".//{*}circle")
    assert len(circles) == 6
    for index, (halo, core) in enumerate(zip(circles[::2], circles[1::2])):
        radius = data["size"][index]/2
        close([float(halo.attrib["r"]), float(core.attrib["r"])], [2.2*radius, radius], (index, "scatter weights"), 1e-6)
        close([paint(halo)[3], paint(core)[3]], [data["alpha"][index]*.4]*2, (index, "scatter opacity"), 1e-6)
        hit = figure.hit_test(*figure._screen_geometry(spec.layers[0]).points[index], tolerance=0)
        assert hit and hit["row_index"] == index, hit


def check_png(payload):
    assert payload.startswith(b"\x89PNG\r\n\x1a\n")
    offset, compressed = 8, bytearray()
    while offset < len(payload):
        length = int.from_bytes(payload[offset:offset+4], "big")
        kind = payload[offset+4:offset+8]
        chunk = payload[offset+8:offset+8+length]
        assert len(chunk) == length
        assert zlib.crc32(kind+chunk) == int.from_bytes(payload[offset+8+length:offset+12+length], "big")
        if kind == b"IHDR":
            width, height, depth, color, compression, filtering, interlace = struct.unpack(">IIBBBBB", chunk)
            assert (depth, color, compression, filtering, interlace) == (8, 6, 0, 0, 0)
        if kind == b"IDAT":
            compressed.extend(chunk)
        offset += length+12
        if kind == b"IEND":
            assert offset == len(payload)
            break
    assert kind == b"IEND"
    assert len(zlib.decompress(compressed)) == height*(1+4*width)


def main():
    fixtures = Path(__file__).resolve().parents[2] / "tests/fixtures/plot_catalog"
    for mark, figure in reference_figures():
        check_reference(mark, ET.parse(fixtures / f"{mark}.svg").getroot(), figure)
        check_anchors(figure)
        print(mark, "reference geometry and source anchors match consumer")
    check_scatter_channels()
    verified = set()
    for mark, data, spec in catalog_scenarios():
        if mark not in REFERENCES:
            continue
        figure = moxi.plot(data, spec)
        layer = spec.layers[0]
        rows = figure.table()
        points = figure._screen_geometry(layer).points
        assert len(rows) == len(points) == len(data["x"]), mark
        for index, point in enumerate(points):
            hit = figure.hit_test(*point, tolerance=0)
            assert hit and hit["row_index"] == index, (mark, index, hit)
            assert all(rows[index][key] == values[index] for key, values in data.items())
        ET.fromstring(figure.to_svg())
        check_png(figure.to_png())
        print(mark, figure._raw_geometry(layer).kind, len(rows), "source rows")
        verified.add(mark)
    assert verified == REFERENCES.keys()


if __name__ == "__main__":
    main()
