"""Behavioral acceptance of the opt-in Wave A schema and geometry."""
import copy
import json
from pathlib import Path
import pytest
from moxi import PlotSpec, plot
from moxi.specialized import GlyphKind, LayoutVersion, PALETTE, layout

CASES = json.loads((Path(__file__).parents[1]/'fixtures/wave_a/cases.json').read_text())


def make(case):
    spec=PlotSpec(case['id'])
    identity=spec.add_catalog_mark(case['id'],x_field='category',y_field='value',**case['channels'])
    spec.specialize(identity,**case['layout'])
    return plot(case['columns'],spec)


@pytest.mark.parametrize('case',CASES,ids=lambda c:c['id'])
def test_all_families_have_row_identity_exports_and_roundtrip(case):
    f=make(case)
    decoded=PlotSpec.from_json(f.spec.to_json())
    assert decoded.layers[0].layout_version is LayoutVersion.SPECIALIZED
    assert decoded.to_json()==f.spec.to_json()
    result=layout(f.spec.layers[0],f.data)
    assert len(result.rows)==len(case['columns']['category'])
    assert f.table()==[dict(row,layer=1) for row in result.rows]
    assert len([r for r in f.accessibility() if r['role']=='row'])==len(result.rows)
    assert f.to_png().startswith(b'\x89PNG')
    assert f.to_svg().startswith(b'<svg')
    assert f.to_pdf().startswith(b'%PDF')
    for layer,g in f._render_geometries():
        if not g.interactive:continue
        if g.rects:
            a,b,c,d,_=g.rects[0]
        elif g.segments:a,b,c,d=g.segments[0]
        else:
            a,b=g.points[0];c,d=a,b
        hit=f.hit_test((a+c)/2,(b+d)/2,1)
        assert hit is not None
        assert hit['row_index']==g.source_row
        assert 'source_rows' not in hit  # Wave A's existing hit-result contract.


def result(name):
    f=make(next(c for c in CASES if c['id']==name))
    return layout(f.spec.layers[0],f.data)


def test_upstream_waterfall_total_is_cumulative_including_its_delta():
    case=copy.deepcopy(CASES[1]);case['columns']['value'][-1]=2
    r=layout(make(case).spec.layers[0],make(case).data)
    assert r.rows[-1]['end']==25
    assert r.rows[-1]['start']==0
    assert [g.interactive for g in r.glyphs if g.part=='connector']==[False]*3


def test_candlestick_doji_is_preserved_and_has_wick():
    r=result('candlestick')
    doji=[g for g in r.glyphs if g.row==2 and g.part=='body'][0]
    assert doji.bounds[1]==doji.bounds[3]==7
    assert len([g for g in r.glyphs if g.part=='wick'])==4


def test_bullet_ranges_are_disjoint_background_and_target_is_last():
    r=result('bullet')
    assert [g.part for g in r.glyphs[:5]]==['range:0','range:1','range:2','measure','target']
    assert [g.bounds[1::2] for g in r.glyphs[:3]]==[(0,40),(40,60),(60,100)]


@pytest.mark.parametrize("alpha, opacity, expected", [
    (0, 1, "range:0"),
    (5e-324, 0.25, "range:0"),  # Both positive, but their product rounds to zero.
    (0.25, 0.5, "measure"),
    (1, 1, "measure"),
])
def test_bullet_hits_ignore_fully_transparent_parts(alpha, opacity, expected):
    case = copy.deepcopy(next(case for case in CASES if case["id"] == "bullet"))
    case["channels"]["color"] = (0.25, 0.75, 1.0, alpha)
    figure = make(case)
    figure.spec.layers[0].opacity = opacity
    parts = {(g.source_row, g.part): g for _, g in figure._render_geometries()}
    for row in range(3):
        a, top, b, bottom, _ = parts[row, "measure"].rects[0]
        x, y = (a + b) / 2, (top + bottom) / 2
        hit = figure.hit_test(x, y, 0)
        assert (hit["row_index"], hit["part"]) == (row, expected)
        left, target_y, right, _ = parts[row, "target"].segments[0]
        assert figure.hit_test((left + right) / 2, target_y, 0)["part"] == "target"

    invisible = make(case)
    invisible.spec.layers[0].opacity = 0.0
    assert invisible.hit_test(x, y) is None
    assert invisible.hit_test(x, target_y) is None


def test_bullet_hits_prefer_the_frontmost_part_at_equal_distance():
    case = copy.deepcopy(next(case for case in CASES if case["id"] == "bullet"))
    # A target above the measure, one crossing it, and one on a band seam.
    case["columns"]["target"] = [75, 35, 50]
    figure = make(case)
    parts = {(g.source_row, g.part): g for _, g in figure._render_geometries()}
    for row in range(3):
        left, y, right, _ = parts[row, "target"].segments[0]
        x = (left + right) / 2
        a, top, b, bottom, _ = parts[row, "measure"].rects[0]
        wing = (left + a) / 2
        middle = (top + bottom) / 2
        # Sample the whole line. Reconstructing x from a fractional distance
        # can move the projection a fraction of a pixel off the pointer.
        for px in (left, wing, x, right, *range(int(left) + 1, int(right) + 1)):
            target = figure.hit_test(px, y, 0)
            assert (target["row_index"], target["part"]) == (row, "target")
            assert (target["x"], target["y"]) == pytest.approx((px, y))
        measure = figure.hit_test(x, middle)
        assert (measure["row_index"], measure["part"]) == (row, "measure")
        assert (measure["x"], measure["y"]) == pytest.approx(((a + b) / 2, middle))
        assert figure.hit_test(x, y + 1)["part"] == ("range:2" if row == 0 else "measure")
        for band in range(3):
            name = f"range:{band}"
            _, start, _, end, _ = parts[row, name].rects[0]
            assert figure.hit_test(wing, (start + end) / 2, 0)["part"] == name
        assert figure.hit_test(right + 2, y, 2)["part"] == "target"
        assert figure.hit_test(right + 2, y, 1.99) is None


def test_stacks_have_independent_positive_negative_sums():
    r=result('stacked_bar')
    assert r.y_domain==(-5,10)
    assert [g.bounds[1::2] for g in r.glyphs[:3]]==[(0,6),(6,10),(0,-2)]


@pytest.mark.parametrize("horizontal", [False, True])
def test_zero_percent_shares_keep_source_rows_without_paint_or_hits(horizontal, monkeypatch):
    from xml.etree import ElementTree as ET

    case = copy.deepcopy(CASES[5])
    case["layout"].update(percent=True, horizontal=horizontal)
    case["columns"] = {
        "category": ["empty", "single", "split"],
        "value": [0, 1, 2],
        "north": [0, 0, 1],
        "south": [0, 1, 0],
        "west": [0, 0, 2],
    }
    figure = make(case)
    rows = figure.table()
    assert rows[0]["series"] == {"north": 0, "south": 0, "west": 0}
    assert len([r for r in figure.accessibility() if r["role"] == "row"]) == 3
    geometries = list(figure._render_geometries())
    root = ET.fromstring(figure.to_svg())
    rects = root.findall(".//{*}rect[@data-mark='stacked_bar']")
    assert len(rects) == len(geometries) == 9
    visible = []
    for (layer, g), rect in zip(geometries, rects):
        x, y, right, bottom, _ = g.rects[0]
        midpoint = ((x + right) / 2, (y + bottom) / 2)
        hit = figure.hit_test(*midpoint, tolerance=0)
        value = rows[g.source_row]["series"][g.part]
        span = float(rect.attrib["width" if horizontal else "height"])
        if value:
            assert span > 0
            assert (hit["row_index"], hit["part"]) == (g.source_row, g.part)
            visible.append((layer, g))
        else:
            assert span == 0
            if g.source_row == 0:
                assert hit is None
            else:
                assert hit["row_index"] == g.source_row
                assert rows[g.source_row]["series"][hit["part"]] > 0

    # Removing just the zero shares must not change any ink, even where
    # the shared edge falls between pixel centers.
    rgba, pdf = figure.to_rgba(), figure.to_pdf()
    monkeypatch.setattr(figure, "_render_geometries", lambda: iter(visible))
    assert figure.to_rgba() == rgba
    assert figure.to_pdf() == pdf


def test_nonzero_percent_source_below_float_range_keeps_minimum_extent():
    from decimal import Decimal
    from fractions import Fraction
    from xml.etree import ElementTree as ET

    case = copy.deepcopy(CASES[5])
    case["layout"].update(percent=True, horizontal=False)
    case["columns"] = dict(category=["a", "b"], value=[1, 1],
                           north=[Decimal("1e-400"), Fraction(1, 10**400)],
                           south=[1, 1], west=[0, 0])
    figure = make(case)
    glyphs = layout(figure.spec.layers[0], figure.data).glyphs
    rects = ET.fromstring(figure.to_svg()).findall(".//{*}rect[@data-mark='stacked_bar']")
    assert len(rects) == len(glyphs) == 6
    for glyph, rect in zip(glyphs, rects):
        assert glyph.interactive == (glyph.part != "west")
        assert (float(rect.attrib["height"]) > 0) == glyph.interactive


def test_gantt_and_span_are_distinct_and_reversed_intervals_are_sorted():
    gantt=result('gantt');span=result('span_chart')
    assert gantt.glyphs[-1].bounds==(8,-.4,10,.4)
    assert span.glyphs[-1].bounds==(1.6,6,2.4,12)


def test_pyramid_uses_magnitudes_and_symmetric_domain():
    r=result('population_pyramid')
    assert r.x_domain==(-45,45)
    assert r.glyphs[2].bounds[0]==-45
    assert r.glyphs[5].bounds[2]==38


def test_percent_zero_column_and_horizontal_transpose():
    case=copy.deepcopy(CASES[5]);case['layout'].update(percent=True,horizontal=True)
    for key in ('value','north','south','west'):case['columns'][key]=[0,2,4]
    f=make(case);r=layout(f.spec.layers[0],f.data)
    assert r.x_domain==(0,100)
    assert r.glyphs[0].bounds[0]==r.glyphs[0].bounds[2]==0
    assert r.glyphs[5].bounds[2]==100


@pytest.mark.parametrize("horizontal", [False, True])
@pytest.mark.parametrize("ordinary,extreme", [
    ((1., 2.), (1e307, 2e307)),
    ((1., 1.), (1e308, 1e308)),
    ((1., 2.), (10**307, 2e307)),
], ids=["numerator-overflow", "total-overflow", "mixed-int-float"])
def test_percent_stack_overflow_preserves_proportions_hits_and_exports(horizontal, ordinary, extreme):
    from math import isfinite
    from xml.etree import ElementTree as ET

    case = copy.deepcopy(CASES[5])
    case["layout"].update(percent=True, horizontal=horizontal)

    def figure(values):
        north, south = values
        case["columns"] = {
            "category": ["A", "B"],
            "value": [1, 1],
            "north": [north, south],
            "south": [south, north],
            "west": [0, 0],
        }
        return make(case)

    reference = figure(ordinary)
    scaled = figure(extreme)
    expected = layout(reference.spec.layers[0], reference.data)
    actual = layout(scaled.spec.layers[0], scaled.data)
    axis = 0 if horizontal else 1
    assert len(actual.glyphs) == len(expected.glyphs) == 6
    for glyph, baseline in zip(actual.glyphs, expected.glyphs):
        for bound, typical in zip(glyph.bounds, baseline.bounds):
            assert isfinite(bound)
            assert abs(bound - typical) <= .001
    for row in range(2):
        assert actual.glyphs[3 * row + 1].bounds[axis + 2] == 100.
        assert actual.glyphs[3 * row + 2].bounds[axis::2] == (100., 100.)

    for _, glyph in reference._render_geometries():
        if glyph.part == "west":
            continue
        left, top, right, bottom, _ = glyph.rects[0]
        hit = scaled.hit_test((left + right) / 2, (top + bottom) / 2, tolerance=0)
        assert hit is not None
        assert (hit["row_index"], hit["part"]) == (glyph.source_row, glyph.part)

    root = ET.fromstring(scaled.to_svg())
    rects = root.findall(".//{*}rect[@data-mark='stacked_bar']")
    assert len(rects) == 6
    for rect in rects:
        assert all(isfinite(float(rect.attrib[key])) for key in ("x", "y", "width", "height"))
    png = scaled.to_png()
    assert png.startswith(b"\x89PNG\r\n\x1a\n")
    assert png == reference.to_png()
    pdf = scaled.to_pdf()
    assert pdf.startswith(b"%PDF")
    assert pdf == reference.to_pdf()


@pytest.mark.parametrize("horizontal", [False, True])
@pytest.mark.parametrize("north,south,west,expected", [
    (1e-16, 1e308, 0., 1e-322),
    (1e-16, 1e308, 1e308, 5e-323),
    (5e-324, 100., 99.99999999999999, 5e-324),
    (0., 3.634525717025102e-21, 1.471272389658499e305, 5e-324),
])
def test_percent_stack_keeps_representable_tiny_leading_share(horizontal, north, south, west, expected):
    case = copy.deepcopy(CASES[5])
    case["layout"].update(percent=True, horizontal=horizontal)
    case["columns"] = {
        "category": ["A"], "value": [1], "north": [north],
        "south": [south], "west": [west],
    }
    figure = make(case)
    result = layout(figure.spec.layers[0], figure.data)
    endpoint = 2 if horizontal else 3
    assert result.glyphs[0 if north else 1].bounds[endpoint] == expected
    assert result.glyphs[-1].bounds[endpoint] == 100.


def test_percent_stack_rejects_negative_series_values():
    case = copy.deepcopy(CASES[5])
    case["layout"]["percent"] = True
    with pytest.raises(ValueError, match="percent stacks require nonnegative values"):
        make(case)


@pytest.mark.parametrize('name,field,value',[
    ('candlestick','low',[20,4,6,2]),
    ('bullet','fair',[20,50,75]),
    ('grouped_bar','north_error',[-1,.5,.8]),
    ('lollipop','value',[1,float('nan'),3,4]),
    ('waterfall','total',[1,0,2,1]),
])
def test_malformed_layout_data_is_rejected_before_export(name,field,value):
    case=copy.deepcopy(next(c for c in CASES if c['id']==name));case['columns'][field]=value
    with pytest.raises(ValueError):make(case)


def test_future_version_and_unsupported_option_fail_closed():
    f=make(CASES[0]);value=json.loads(f.spec.to_json());value['layers'][0]['layout_version']=42
    with pytest.raises(ValueError):PlotSpec.from_dict(value)
    with pytest.raises(ValueError):f.spec.specialize(1,percent=True)
    assert f.spec.layers[0].percent is False


def test_specialized_composition_and_unused_encoding_are_rejected():
    f=make(CASES[0]);f.spec.add_line()
    assert not f.spec.validate()
    f=make(CASES[0]);f.spec.layers[0].color_field='value'
    assert not f.spec.validate()
    f=make(CASES[0]);f.spec.layers[0].series_fields=['value']
    assert not f.spec.validate()
    f=make(CASES[0]);f.spec.layers[0].horizontal='false'
    assert not f.spec.validate()


def test_lollipop_endpoints_have_clip_clearance():
    r=result('lollipop')
    assert r.y_domain[0]<-3 and r.y_domain[1]>9


@pytest.mark.parametrize('version', [True, 1.0, '1'])
def test_layout_version_requires_integer_wire_type(version):
    value=json.loads(make(CASES[0]).spec.to_json())
    value['layers'][0]['layout_version']=version
    with pytest.raises(ValueError):PlotSpec.from_dict(value)


def test_row_layout_accessibility_keeps_existing_bounded_summary():
    spec = PlotSpec("Row layout")
    spec.add_line(x_field="x", y_field="y")
    figure = plot({"x": list(range(1000)), "y": list(range(1000))}, spec)
    assert [row["role"] for row in figure.accessibility()] == ["chart", "mark"]


@pytest.mark.parametrize("case", CASES, ids=lambda c: c["id"])
def test_wave_a_output_labels(case):
    import xml.etree.ElementTree as ET
    f = make(case)
    root = ET.fromstring(f.to_svg())
    labels = [e for e in root.findall(".//{*}text") if e.get("font-family") == "monospace"]
    categories = case["columns"]["category"]
    legend = case["layout"].get("series_fields", [])
    if case["id"] in ("gantt", "population_pyramid"):
        categories = categories[::-1]
    if case["id"] == "population_pyramid":
        legend = ["Left", "Right"]
    assert [e.text for e in labels] == categories + legend
    rgba = f.to_rgba()
    pdf = f.to_pdf()
    previous = []
    for index, element in enumerate(labels):
        text = element.text
        x, y = int(element.get("x")), int(element.get("y")) - 9
        right, bottom = x + 7 * len(text), y + 9
        assert 0 <= x < right <= f.width and 0 <= y < bottom <= f.height
        assert all(right <= a or x >= c or bottom <= b or y >= d for a, b, c, d in previous)
        previous.append((x, y, right, bottom))
        assert any(rgba[4 * (row * f.width + col)] == 36
                   for row in range(y, bottom) for col in range(x, right))
        assert f.hit_test(x + 2, y + 3, 1) is None
        assert b"<" + text.encode("cp1252").hex().encode() + b"> Tj" in pdf
        if index >= len(categories):
            pixel = 4 * ((y + 4) * f.width + x - 9)
            assert rgba[pixel:pixel + 4] == bytes(round(c * 255) for c in PALETTE[index - len(categories)])


def test_horizontal_and_narrow_category_labels_keep_source_identity():
    import xml.etree.ElementTree as ET
    case = copy.deepcopy(next(c for c in CASES if c["id"] == "grouped_bar"))
    case["columns"]["category"] = ["North & East", "North & East", "West"]
    case["layout"]["horizontal"] = True
    figure = make(case)
    narrow = plot(case["columns"], figure.spec, width=180, height=150)
    labels = ET.fromstring(narrow.to_svg()).findall(".//{*}text[@font-family]")
    assert labels[0].text.endswith("…") and labels[0].text == labels[1].text
    assert int(labels[0].get("y")) > int(labels[1].get("y"))
    assert [item["category"] for item in narrow.table()] == case["columns"]["category"]
    assert "North &amp; East" in figure.to_svg().decode()


def test_dense_category_axis_samples_labels_and_preserves_rows():
    import xml.etree.ElementTree as ET
    case = copy.deepcopy(next(c for c in CASES if c["id"] == "lollipop"))
    case["columns"] = {"category": list("ABCDEFGHIJKLMNOPQRSTUVWXYZ"), "value": list(range(26))}
    f = plot(case["columns"], make(case).spec, width=180, height=150)
    labels = ET.fromstring(f.to_svg()).findall(".//{*}text[@font-family]")
    assert 1 < len(labels) < len(f.table()) == 26
    assert all(int(b.get("x")) - int(a.get("x")) >= 7 for a, b in zip(labels, labels[1:]))


@pytest.mark.parametrize("mark", ["waterfall", "gantt", "span_chart", "population_pyramid",
                                  "candlestick", "lollipop"])
@pytest.mark.parametrize("factor", [1e308, 10**308])
def test_signed_extremes_preserve_positions_and_hits(mark, factor):
    import math

    case = copy.deepcopy(next(c for c in CASES if c["id"] == mark))
    columns = case["columns"]
    n = len(columns["value"])
    columns["value"] = [1, -1, -1, 1][:n]
    for key in ("open", "end", "right"):
        if key in columns:
            columns[key] = [-v for v in columns["value"]]
    if mark == "candlestick":
        columns.update(low=[-1] * n, high=[1] * n)
    ordinary = make(copy.deepcopy(case))
    for key, values in list(columns.items()):
        if key not in ("category", "total"):
            columns[key] = [v * factor for v in values]
    large = make(case)
    baseline = list(ordinary._render_geometries())
    scaled = list(large._render_geometries())
    assert len(scaled) == len(baseline) > 0
    for (_, ref), (_, actual) in zip(baseline, scaled):
        assert (ref.source_row, ref.part) == (actual.source_row, actual.part)
        for group in ("points", "segments", "rects"):
            assert len(getattr(ref, group)) == len(getattr(actual, group))
            for first, second in zip(getattr(ref, group), getattr(actual, group)):
                assert all(math.isfinite(v) for v in second[:4])
                assert second[:4] == pytest.approx(first[:4])
                if actual.interactive:
                    x, y = second[:2]
                    if len(second) >= 4:
                        x, y = (x + second[2]) / 2, (y + second[3]) / 2
                    hit = large.hit_test(x, y, 1)
                    assert hit is not None and hit["row_index"] == ref.source_row
    assert large.to_svg() == ordinary.to_svg()
    assert large.to_png() == ordinary.to_png()
    assert large.to_pdf() == ordinary.to_pdf()


@pytest.mark.parametrize("mark,fields", [
    ("waterfall", ("value",)),
    ("stacked_bar", ("north", "south")),
    ("grouped_bar", ("north", "north_error")),
])
def test_unrepresentable_wave_a_endpoints_are_rejected(mark, fields):
    case = copy.deepcopy(next(c for c in CASES if c["id"] == mark))
    for key in fields:
        case["columns"][key][:2] = [1e308, 1e308]
    with pytest.raises(ValueError, match="finite"):
        make(case).table()


def test_lollipop_padding_stays_finite_at_float_limit():
    import sys

    case = copy.deepcopy(next(c for c in CASES if c["id"] == "lollipop"))
    limit = sys.float_info.max
    case["columns"]["value"] = [-limit, 0., limit / 2, limit]
    figure = make(case)
    result = layout(figure.spec.layers[0], figure.data)
    assert result.y_domain == (-limit, limit)
    heads = [g.points[0] for _, g in figure._render_geometries() if g.part == "head"]
    assert len(heads) == 4
    assert all(figure.hit_test(x, y, 1)["row_index"] == i for i, (x, y) in enumerate(heads))
    assert heads[0][1] > heads[1][1] > heads[2][1] > heads[3][1]


@pytest.mark.parametrize("mark", ["grouped_bar", "stacked_bar", "waterfall"])
def test_transparent_bar_layer_does_not_capture_hits(mark):
    figure = make(next(case for case in CASES if case["id"] == mark))
    centers = []
    for _, geometry in figure._render_geometries():
        if not geometry.interactive:
            continue
        for left, top, right, bottom, _ in geometry.rects:
            centers.append(((left + right) / 2, (top + bottom) / 2))
        for x0, y0, x1, y1 in geometry.segments:
            centers.append(((x0 + x1) / 2, (y0 + y1) / 2))
    assert centers
    assert all(figure.hit_test(*point, .01) is not None for point in centers)
    figure.spec.layers[0].opacity = 0.
    assert all(figure.hit_test(*point, .01) is None for point in centers)
