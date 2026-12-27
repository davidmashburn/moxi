import copy,json,math,sys
from pathlib import Path
import pytest
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from scripts.wave_c.fixtures import CASES,figure
from scripts.wave_c.boundaries import negatives
from moxi import PlotSpec,plot
from moxi.specialized import layout,GlyphKind

def geometry(name,columns=None):
    f=figure(next(c for c in CASES if c['id']==name),columns);return layout(f.spec.layers[0],f.data)

@pytest.mark.parametrize('case,columns,document',negatives())
def test_negative(case,columns,document):
    with pytest.raises((ValueError,TypeError,KeyError)):
        f=plot(columns,PlotSpec.from_json(json.dumps(document)));layout(f.spec.layers[0],f.data)

@pytest.mark.parametrize('case',CASES,ids=lambda c:c['id'])
def test_deterministic_source_contract(case):
    f=figure(case);g=layout(f.spec.layers[0],f.data)
    assert g==layout(f.spec.layers[0],f.data)
    assert len(f.table())==len(next(iter(case['columns'].values())))
    for p in g.glyphs:assert p.source_rows and all(0<=i<len(g.rows) for i in p.source_rows)
    assert json.loads(f.spec.to_json())==json.loads(PlotSpec.from_json(f.spec.to_json()).to_json())
    assert b'<svg' in f.to_svg()

def test_hierarchy_weights_and_depth():
    g=geometry('treemap');areas={p.row:abs((p.bounds[2]-p.bounds[0])*(p.bounds[3]-p.bounds[1])) for p in g.glyphs}
    assert areas==pytest.approx({3:.5,4:1/6,5:.25,6:1/12})
    t=geometry('tree');nodes=[p for p in t.glyphs if p.part=='node']
    assert [p.bounds[0] for p in nodes]==pytest.approx([.5,1/6,5/6,0,1/3,2/3,1])
    assert {p.source_rows for p in t.glyphs if p.part=='parent-edge'}=={(0,1),(0,2),(1,3),(1,4),(2,5),(2,6)}
    s=geometry('sunburst');assert {p.row for p in s.glyphs}==set(range(1,7))

@pytest.mark.parametrize("scale", [math.ulp(0.), math.ldexp(1., 1020)])
def test_sunburst_sector_weights_preserve_nested_angles_and_hits(scale):
    case = next(c for c in CASES if c["id"] == "sunburst")
    columns = dict(case["columns"])
    # Only leaves contribute. A has 8/12 of the first ring, and its first
    # child owns 6/8 of A, hence exactly half of the second ring.
    columns["value"] = [0, 0, 0, 6 * scale, 2 * scale, 3 * scale, scale]
    f = figure(case, columns)
    assert f.to_svg() == figure(case).to_svg()
    assert f.table()[0]["subtree_value"] == 12 * scale
    left, top, width, height, *_ = f._layout()
    for radius, turn, row in ((.15, .66, 1), (.15, .67, 2), (.38, .49, 3),
                              (.38, .51, 4), (.38, .90, 5), (.38, .95, 6)):
        angle = 2 * math.pi * turn - math.pi / 2
        x = left + width * (.5 + radius * math.cos(angle))
        y = top + height * (.5 + radius * math.sin(angle))
        hit = f.hit_test(x, y, tolerance=0)
        assert hit and hit["row_index"] == row

def test_flow_skip_links_and_node_identity():
    s=geometry('sankey');flows=[p for p in s.glyphs if p.part=='flow']
    assert len(flows)==12 # 5 edges, one spans an extra column, each quad two triangles
    assert {p.part:p.source_rows for p in s.glyphs if p.part.startswith('node:')}=={'node:A':(0,1,4),'node:B':(0,2),'node:C':(1,3),'node:D':(2,3,4)}
    assert all(not p.interactive for p in s.glyphs if p.part.startswith('node:'))
    g=geometry('graph');assert [p.part for p in g.glyphs[-4:]]==['node:A','node:B','node:C','node:D']
    assert g.glyphs[0].stroke_width>g.glyphs[1].stroke_width

def test_matrix_calendar_barbs_contours():
    m=geometry('marimekko');assert [p.bounds[2]-p.bounds[0] for p in m.glyphs[::2]]==pytest.approx([8/18,6/18,4/18])
    c=geometry('calendar_heatmap');assert c.glyphs[0].bounds==(0,5,1,6);assert c.glyphs[1].bounds==(8,2,9,3)
    b=geometry('barbs');staff=next(p for p in b.glyphs if p.row==1 and p.part=='staff');assert staff.bounds[2]<staff.bounds[0] # upwind
    half=next(p for p in b.glyphs if p.row==1 and p.part=='half');assert half.bounds[3]<half.bounds[1]
    t=geometry('tricontour');assert len(t.glyphs)==12
    first=t.glyphs[0];assert first.bounds==pytest.approx((1.75,.25,.25,.25));assert first.source_rows==(0,1,4)

def test_zero_edges_and_constant_contour():
    case=next(c for c in CASES if c['id']=='sankey');c=copy.deepcopy(case['columns']);c['value'][0]=0;assert geometry('sankey',c).glyphs
    case=next(c for c in CASES if c['id']=='tricontour');c=copy.deepcopy(case['columns']);c['z']=[1]*5;assert not geometry('tricontour',c).glyphs


from scripts.wave_c.boundaries import positives
@pytest.mark.parametrize('case,columns',positives())
def test_degenerate_valid_boundaries(case,columns):
    f=figure(case,columns)
    g=layout(f.spec.layers[0],f.data)
    assert all(math.isfinite(v) for p in g.glyphs for v in p.bounds)
    assert len(f.table())==len(next(iter(columns.values())))

def test_zero_cell_is_not_a_hit_target():
    assert not geometry('punchcard').glyphs[2].interactive


@pytest.mark.parametrize("values", [[1.], [4., 2., 1.], [4., 0., 3.]])
def test_graph_finite_edge_widths_at_large_weights(values):
    graph = next(c for c in CASES if c["id"] == "graph")
    count = len(values)
    columns = dict(source=list("ABC"[:count]), target=list("BCA"[:count]))
    ordinary = figure(graph, dict(columns, value=values))
    scale = math.ldexp(1., 1024 - int(sum(values)).bit_length())
    large = figure(graph, dict(columns, value=[v * scale for v in values]))
    assert large.to_svg() == ordinary.to_svg()
    assert large.to_png() == ordinary.to_png()
    assert large.to_pdf() == ordinary.to_pdf()


def test_punchcard_size_six_is_data_not_style_default():
    case=next(c for c in CASES if c['id']=='punchcard')
    cols={**case['columns'],'count':[30,50,0,90,35]}
    doc=json.loads(figure(case).spec.to_json());doc['layers'][0]['size']=12
    f=plot(cols,PlotSpec.from_json(json.dumps(doc)))
    assert next(f._render_geometries())[1].sizes==[6]


@pytest.mark.parametrize("large", [False, True])
@pytest.mark.parametrize("source,target,values", [
    (["A"], ["A"], [1]),
    (["A", "B", "C", "A"], ["B", "C", "A", "A"], [1, 2, 0, 3]),
    (["A", "A", "B", "C", "A"], ["B", "C", "D", "D", "D"], [5, 3, 5, 3, 2]),
])
def test_chord_scale_preserves_ribbons_nodes_and_hits(large, source, target, values):
    case = next(c for c in CASES if c['id'] == 'chord')
    original = figure(case, dict(source=source, target=target, value=values))
    scale = math.ldexp(1., 1024 - sum(values).bit_length()) if large else math.ulp(0.)
    weights = [scale * v for v in values]
    scaled = figure(case, dict(source=source, target=target, value=weights))
    assert scaled.to_svg() == original.to_svg()
    assert list(scaled.data.columns["value"]) == weights
    left, top, side, *_ = original._layout()
    for _, g in original._render_geometries():
        if g.interactive:
            x, y = g.polygons[0][16]
            hit = scaled.hit_test(.99*x+.01*(left+side/2), .99*y+.01*(top+side/2), tolerance=0)
            assert hit is not None and hit['source_rows'] == [g.source_row]


@pytest.mark.parametrize("width,height", [(640,480), (400,700)])
def test_chord_single_path_per_object_and_screen_selection(width, height):
    case = next(c for c in CASES if c['id'] == 'chord')
    f = plot(case['columns'], figure(case).spec, width=width, height=height)
    shapes = [geometry for _, geometry in f._render_geometries()]
    assert len(shapes) == 9
    assert [g.source_row for g in shapes if g.interactive] == list(range(5))
    left, top, side, height, *_ = f._layout()
    assert side == height
    for g in shapes:
        assert len(g.polygons) == 1
        points = g.polygons[0]
        if g.interactive:
            # Sample just inside this ribbon's source arc, away from adjoining ribbons.
            x,y = points[16]
            hit = f.hit_test(.99*x+.01*(left+side/2), .99*y+.01*(top+side/2), tolerance=0)
            assert hit is not None and hit['source_rows'] == [g.source_row]
        else:
            for x,y in points:
                radius = math.hypot(x-left-side/2, y-top-side/2)/side
                assert min(abs(radius-.45), abs(radius-.414)) < 1e-6


def test_calendar_and_flow_svg_annotations_are_outside_source_table():
    from xml.etree import ElementTree as ET
    calendar = next(c for c in CASES if c['id'] == 'calendar_heatmap')
    f = figure(calendar)
    texts = {el.text: el for el in ET.fromstring(f.to_svg()).findall('.//{*}text')}
    assert set('Sun Mon Tue Wed Thu Fri Sat Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec'.split()) <= texts.keys()
    assert float(texts['Mar'].get('x')) == pytest.approx(48+560*8/53, abs=.001)
    assert texts['Sun'].get('text-anchor') == 'end'
    assert len(f.table()) == len(calendar['columns']['date'])
    sankey = next(c for c in CASES if c['id'] == 'sankey')
    columns = copy.deepcopy(sankey['columns'])
    columns['source'] = ['<A&>' if s == 'A' else s for s in columns['source']]
    f = figure(sankey, columns)
    texts = [el.text for el in ET.fromstring(f.to_svg()).findall('.//{*}text')]
    assert texts.count('<A&>') == 1
    assert len(f.table()) == len(columns['source'])


@pytest.mark.parametrize(
    "values, reference, channel_tolerance",
    [
        pytest.param((1e308, -1e308, 0), (1, -1, 0), 0, id="large"),
        pytest.param((sys.float_info.max, -sys.float_info.max, 0), (1, -1, 0), 0, id="max"),
        pytest.param(
            (sys.float_info.max / 2, -sys.float_info.max, 0), (1, -2, 0), 1, id="asymmetric",
        ),
        pytest.param(
            (sys.float_info.max, -sys.float_info.max / 2, 0), (2, -1, 0), 1, id="asymmetric-positive",
        ),
        pytest.param((5e-324, -5e-324, 0), (1, -1, 0), 0, id="subnormal"),
    ],
)
def test_calendar_normalization_preserves_colors_and_source_rows(values, reference, channel_tolerance):
    from xml.etree import ElementTree as ET

    case = next(c for c in CASES if c['id'] == 'calendar_heatmap')
    # Use nonchronological input spanning leap day.
    dates = ('2024-03-01', '2024-02-28', '2024-02-29')
    f = figure(case, {'date': dates, 'value': values})
    usual = figure(case, {'date': dates, 'value': reference})
    actual = layout(f.spec.layers[0], f.data)
    expected = layout(usual.spec.layers[0], usual.data)
    assert expected.glyphs[0].color == pytest.approx((.2, .55, .8, 1))
    assert expected.glyphs[1].color == pytest.approx((.9, .95, 1, 1))
    v = -reference[1] / (reference[0] - reference[1])
    assert expected.glyphs[2].color == pytest.approx((.9 - .7*v, .95 - .4*v, 1 - .2*v, 1))
    bounds = [(8, 1, 9, 2), (8, 3, 9, 4), (8, 2, 9, 3)]
    assert [g.bounds for g in actual.glyphs] == bounds
    for row, (glyph, control) in enumerate(zip(actual.glyphs, expected.glyphs)):
        assert glyph.color == pytest.approx(control.color, abs=1e-14, rel=0)
        assert (glyph.row, glyph.source_rows) == (row, (row,))
    assert [(r['row_index'], r['date'], r['value']) for r in f.table()] == [
        (row, date, value) for row, (date, value) in enumerate(zip(dates, values))
    ]

    svg, png = f.to_svg(), f.to_png()
    if channel_tolerance == 0:
        assert (svg, png) == (usual.to_svg(), usual.to_png())
    rgba = f.to_rgba()
    control_rgba = usual.to_rgba()
    rects = ET.fromstring(svg).findall(".//{*}rect[@data-mark='calendar_heatmap']")
    assert len(rects) == len(dates)
    for row, rect in enumerate(rects):
        x = float(rect.get('x')) + float(rect.get('width')) / 2
        y = float(rect.get('y')) + float(rect.get('height')) / 2
        hit = f.hit_test(x, y, tolerance=0)
        assert hit is not None
        assert (hit['mark'], hit['part'], hit['row_index'], hit['source_rows']) == (
            case['id'], 'day', row, [row],
        )
        pixel = 4 * (round(y) * f.width + round(x))
        red, green, blue, alpha = rgba[pixel:pixel + 4]
        assert alpha == 255
        assert rect.get('fill') == f'rgba({red},{green},{blue},1)'
        # Asymmetric rounding at a half-channel boundary can shift one byte by one.
        assert rgba[pixel:pixel + 4] == pytest.approx(
            tuple(control_rgba[pixel:pixel + 4]), abs=channel_tolerance, rel=0,
        )


def test_calendar_constant_uses_midpoint_color():
    case = next(c for c in CASES if c['id'] == 'calendar_heatmap')
    columns = {'date': ['2024-02-28', '2024-02-29'], 'value': [sys.float_info.max] * 2}
    f = figure(case, columns)
    colors = [g.color for g in layout(f.spec.layers[0], f.data).glyphs]
    assert colors == [pytest.approx((.55, .75, .9, 1))] * 2


@pytest.mark.parametrize(
    "dates, values, reason",
    [
        pytest.param(('2024-02-29', '2024-02-29'), (1, 2), 'unique ISO', id="duplicate"),
        pytest.param(('2024-02-28', '2024-02-29'), (1, math.inf), 'finite numeric', id="infinity"),
        pytest.param(('2024-02-28', '2024-02-29'), (1, math.nan), 'finite numeric', id="nan"),
    ],
)
def test_calendar_rejects_duplicate_dates_and_nonfinite_values(dates, values, reason):
    case = next(c for c in CASES if c['id'] == 'calendar_heatmap')
    with pytest.raises(ValueError, match=reason):
        figure(case, {'date': dates, 'value': values})


@pytest.mark.parametrize("threshold, below, at_or_above", [
    (2.5, ["calm"] * 32, ["staff", "half"]),
    (7.5, ["staff", "half"], ["staff", "full"]),
    (47.5, ["staff"] + ["full"] * 4 + ["half"], ["staff", "flag"]),
    (52.5, ["staff", "flag"], ["staff", "flag", "half"]),
])
def test_barbs_nearest_five_half_step_boundaries(threshold, below, at_or_above):
    for speed, expected in ((math.nextafter(threshold, -math.inf), below),
                            (threshold, at_or_above),
                            (math.nextafter(threshold, math.inf), at_or_above)):
        g = geometry("barbs", dict(x=[0.], y=[0.], u=[speed], v=[0.]))
        assert [p.part for p in g.glyphs] == expected
        assert all(p.row == 0 and p.source_rows == (0,) for p in g.glyphs)


def test_barbs_calm_and_half_ticks_keep_source_hits():
    case = next(c for c in CASES if c["id"] == "barbs")
    f = figure(case, dict(x=[0., 1.], y=[0., 1.], u=[2.1, 7.2], v=[0., 0.]))
    g = layout(f.spec.layers[0], f.data)
    assert [p.part for p in g.glyphs if p.row == 0] == ["calm"] * 32
    assert [p.part for p in g.glyphs if p.row == 1] == ["staff", "half"]
    shapes = [shape for _, shape in f._render_geometries()]
    for row, part in ((0, "calm"), (1, "half")):
        shape = next(s for s in shapes if s.source_row == row and s.part == part)
        x0, y0, x1, y1 = shape.segments[0]
        hit = f.hit_test((x0 + x1) / 2, (y0 + y1) / 2, tolerance=1e-6)
        assert hit and (hit["row_index"], hit["source_rows"], hit["part"]) == (row, [row], part)
    assert [(row["row_index"], row["u"]) for row in f.table()] == [(0, 2.1), (1, 7.2)]


def test_barbs_inclusive_speed_limit_has_bounded_finite_geometry():
    g = geometry("barbs", dict(x=[0., 1.], y=[0., 1.],
                               u=[50000., 30000.], v=[0., 40000.]))
    for row in range(2):
        glyphs = [p for p in g.glyphs if p.row == row]
        assert [p.part for p in glyphs] == ["staff"] + ["flag"] * 1000
        assert all(p.source_rows == (row,) for p in glyphs)
        assert all(math.isfinite(value) for p in glyphs
                   for point in (p.bounds, *p.vertices) for value in point)


@pytest.mark.parametrize("u,v", [
    (math.nextafter(50000., math.inf), 0.),
    (50000., 50000.),
    (1e308, 1e308),
    (sys.float_info.max, 0.),
    (sys.float_info.max, sys.float_info.max),
    (-sys.float_info.max, sys.float_info.max),
])
def test_barbs_invalid_speed_rejects_before_conversion_and_after_data_replacement(u, v):
    case = next(c for c in CASES if c["id"] == "barbs")
    columns = dict(x=[0.], y=[0.], u=[u], v=[v])
    with pytest.raises(ValueError, match="barb glyph exceeds bounded flag count"):
        figure(case, columns)
    f = figure(case, dict(x=[0.], y=[0.], u=[5.], v=[0.]))
    f.data = type(f.data)(columns)
    operations = (lambda: layout(f.spec.layers[0], f.data), f.table, f.to_svg,
                  f.to_png, f.to_pdf, lambda: f.hit_test(0., 0.))
    for operation in operations:
        with pytest.raises(ValueError, match="barb glyph exceeds bounded flag count"):
            operation()
