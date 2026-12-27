"""Independent numerical and boundary checks, beyond emitted-mark presence."""
import copy, math, sys
from pathlib import Path
import pytest
sys.path.insert(0,str(Path(__file__).parents[2]))
from scripts.wave_b.fixtures import load_cases, figure
from scripts.wave_b.boundaries import examples
from moxi import PlotSpec, plot
from moxi.specialized import layout, GlyphKind, LayoutVersion
from moxi.wave_b import WaveBMark, _density

CASES=load_cases()

def case(name):return copy.deepcopy(next(c for c in CASES if c['id']==name))
def result(c):
    f=figure(c);return layout(f.spec.layers[0],f.data)

@pytest.mark.parametrize('label,c,valid',examples(),ids=lambda v:v if isinstance(v,str) else None)
def test_boundary(label,c,valid):
    if not valid:
        with pytest.raises((ValueError,KeyError)):result(c)
    else:
        r=result(c)
        assert all(math.isfinite(v) for g in r.glyphs for v in g.bounds)

@pytest.mark.parametrize('c',CASES,ids=lambda c:c['id'])
def test_wire_exports_keys_and_repeated_order(c):
    f=figure(c);r=result(c)
    assert PlotSpec.from_json(f.spec.to_json()).layers[0].layout_version is LayoutVersion.SPECIALIZED
    assert r==result(c)
    assert len(f.table())==c['rows']
    assert len([row for row in f.accessibility() if row['role']=='row'])==c['rows']
    assert f.to_svg().startswith(b'<svg') and f.to_pdf().startswith(b'%PDF')
    for g in r.glyphs:
        assert g.source_rows and g.row==g.source_rows[0]
        assert all(0<=i<c['rows'] for i in g.source_rows)
    for _,g in f._render_geometries():
        if not g.interactive:continue
        p=(g.polygons[0][0] if g.polygons else g.points[0] if g.points else g.segments[0][:2])
        hit=f.hit_test(*p,1)
        assert hit is not None and hit['row_index'] in hit['source_rows']


@pytest.mark.parametrize("c", CASES, ids=lambda c: c["id"])
def test_transparent_glyphs_do_not_capture_hits(c):
    f = figure(c)
    glyph = next(g for _, g in f._render_geometries() if g.interactive)
    if glyph.polygons:
        anchor = glyph.polygons[0][0]
    elif glyph.segments:
        x0, y0, x1, y1 = glyph.segments[0]
        anchor = ((x0 + x1) / 2, (y0 + y1) / 2)
    else:
        anchor = glyph.points[0]
    hit = f.hit_test(*anchor, 1)
    assert hit is not None and hit["row_index"] in hit["source_rows"]
    f.spec.layers[0].opacity = 0
    assert f.hit_test(*anchor, 1) is None
    f.spec.layers[0].opacity = 0.25
    assert f.hit_test(*anchor, 1) == hit


def test_inventory_is_exactly_authoritative_wave_b():
    assert {c['id'] for c in CASES}=={m.value for m in WaveBMark}
    text=(Path(__file__).parents[2]/'docs/dataviz-capabilities.tsv').read_text()
    for c in CASES:assert c['id'] in text


def test_version_zero_polygon_hit_behavior_stays_anchor_based():
    spec=PlotSpec();spec.add_catalog_mark('pie',x_field='x',y_field='y')
    f=plot({'x':[0,1],'y':[2,3]},spec,width=640,height=480)
    _,g=next(f._render_geometries())
    # A nearby interior location is not an anchor hit under the version-0 API.
    x,y=g.points[0]
    assert f.hit_test(x,y,1) is not None
    assert f.hit_test(x+3,y+3,1) is None


def test_pie_proportions_and_donut_hole():
    r=result(case('pie'));g=r.glyphs[0]
    # 4/10 wedge, clockwise from twelve o'clock, final point is origin.
    assert g.vertices[0]==pytest.approx((math.cos(math.pi/2-.8*math.pi),math.sin(math.pi/2-.8*math.pi)))
    assert g.vertices[-1]==(0,0)
    f=figure(case('donut'));assert f.hit_test(328,236,1) is None
    assert min(math.hypot(x,y) for g in result(case('donut')).glyphs for x,y in g.vertices)==pytest.approx(.5)


@pytest.mark.parametrize('mark', ['pie', 'donut'])
@pytest.mark.parametrize('weight', [math.ulp(0.), 2*math.ulp(0.)])
def test_subnormal_sectors_match_equal_halves(mark, weight):
    c = case(mark)
    def halves(w):
        return figure(c, columns={c['x']: ['A']*3, c['y']: [w, 0, w]})

    f = halves(weight)
    # Either side of twelve o'clock, rounding used to leave a gap or an overlap.
    for x, row in [(318, 2), (338, 0)]:
        hit = f.hit_test(x, 96, 0)
        assert hit is not None and hit['row_index'] == row and hit['source_rows'] == [row]
    assert f.to_svg() == halves(1.).to_svg()


def test_subnormal_radialbar_matches_full_and_quarter_turns():
    c = case('radialbar')
    def rings(w):
        return figure(c, columns={c['x']: ['A']*4, c['y']: [4*w, 0, w, 4*w]})

    f = rings(math.ulp(0.))
    # Just inside the clockwise ends of the full and quarter turns.
    for x, y, row in [(325, 72, 0), (397, 233, 2)]:
        hit = f.hit_test(x, y, 0)
        assert hit is not None and hit['row_index'] == row and hit['source_rows'] == [row]
    assert f.hit_test(328, 120, 0) is None  # Zero row has only a decorative track.
    assert f.to_svg() == rings(1.).to_svg()


def test_polar_uses_upstream_clockwise_radians():
    c=case('polar');c['columns']['angle']=[0,math.pi/2,math.pi,3*math.pi/2,0,0,0]
    r=result(c);points=[g for g in r.glyphs if g.part=='sample']
    assert points[1].bounds[:2]==pytest.approx((0,-4/6),abs=1e-12)


def test_kde_is_gaussian_silverman_not_histogram():
    samples,d=_density([-1,0,1])
    bandwidth=.9*math.sqrt(2/3)*3**(-.2)
    raw=[sum(math.exp(-.5*((x-v)/bandwidth)**2) for v in [-1,0,1]) for x in samples]
    assert d==pytest.approx([v/max(raw) for v in raw])
    assert d[0]==pytest.approx(d[-1]) and max(d)==1


def test_stream_centering_source_pairs_and_continuity():
    c=case('streamgraph');r=result(c);n=c['rows']
    total=[sum(c['columns'][f][i] for f in c['layout']['series_fields']) for i in range(n)]
    assert r.glyphs[0].vertices[3][1]==-total[0]/2
    assert r.glyphs[-1].vertices[1][1]==total[-1]/2
    assert all(len(g.source_rows)==2 for g in r.glyphs)


def test_analytic_plane_contours_and_band_area():
    for name in ('contour','contourf'):
        c=case(name);c['columns']={'x':[0,1,0,1],'y':[0,0,1,1],'z':[0,1,1,2]};r=result(c)
        if name=='contour':
            for g in r.glyphs:
                x0,y0,x1,y1=g.bounds
                assert x0+y0==pytest.approx(x1+y1)
                assert (x0+y0)*4==pytest.approx(round((x0+y0)*4))
        else:
            area=sum(abs(sum(a[0]*b[1]-b[0]*a[1] for a,b in zip(g.vertices,g.vertices[1:]+g.vertices[:1])))/2 for g in r.glyphs)
            assert area==pytest.approx(1)
        shuffled=copy.deepcopy(c);shuffled['columns']={k:[v[i] for i in [3,0,2,1]] for k,v in c['columns'].items()}
        rr=result(shuffled)
        assert [(g.part,g.bounds,g.vertices) for g in r.glyphs]==[(g.part,g.bounds,g.vertices) for g in rr.glyphs]
        assert [g.source_rows for g in r.glyphs]!=[g.source_rows for g in rr.glyphs]


@pytest.mark.parametrize('explicit_maxima', [False, True])
@pytest.mark.parametrize('units', [[1., 1., 1.], [math.ulp(0.), 2.**-1022, 1e14]])
def test_radar_series_fills_preserve_other_series_anchors(explicit_maxima, units):
    c = case('radar')
    c['columns'] = {
        'category': ['A', 'B', 'C'],
        'value': list(units),
        'other': [2*u for u in units],
        'maximum': [m*u for m, u in zip([2, 4, 8], units)],
    }
    if not explicit_maxima:
        c['channels'] = {}
    f = figure(c)
    anchors = [glyph for _, glyph in f._render_geometries() if glyph.points]
    assert len(anchors) == 6
    for glyph in anchors:
        hit = f.hit_test(*glyph.points[0], 0)
        assert hit is not None
        assert hit['source_rows'] == list(glyph.source_rows)
    fill_hit = f.hit_test(328, 236, 0)
    assert fill_hit is not None and fill_hit['source_rows'] == [0, 1, 2]


def test_radar_rejects_more_vertices_than_extended_scene_path():
    c=case('radar');c['columns']={k:([v[0]]*4096) for k,v in c['columns'].items()}
    with pytest.raises(ValueError,match='4095'):result(c)


def test_plateau_band_boundary_has_single_ownership():
    c=case('contourf');c['columns']={'x':[0,1,2,0,1,2],'y':[0,0,0,1,1,1],'z':[1,1,0,1,1,2]}
    r=result(c)
    area=sum(abs(sum(a[0]*b[1]-b[0]*a[1] for a,b in zip(g.vertices,g.vertices[1:]+g.vertices[:1])))/2 for g in r.glyphs)
    assert area==pytest.approx(2)
    assert all(abs(sum(a[0]*b[1]-b[0]*a[1] for a,b in zip(g.vertices,g.vertices[1:]+g.vertices[:1])))>0 for g in r.glyphs)


@pytest.mark.parametrize('heights', [[8,0,0,8], [0,8,8,0]])
def test_saddle_switches_connectivity_at_center(heights):
    columns = dict(x=[0,1,0,1], y=[0,0,1,1], z=heights)
    line = case('contour')
    line['columns'] = columns
    glyphs = result(line).glyphs
    for k in (3, 4, 5):
        segments = [g for g in glyphs if g.part == f'level:{k}']
        assert len(segments) == 2
        # Both endpoints of each segment touch edges incident to an isolated corner.
        isolated = set()
        for g in segments:
            x0,y0,x1,y1 = g.bounds
            isolated.add((x0 if x0 in (0,1) else x1, y0 if y0 in (0,1) else y1))
            assert set(g.source_rows) == set(range(4))
        assert isolated == {(x,y) for x,y,z in zip(*columns.values()) if (z > k) == (k >= 4)}

    fill = case('contourf')
    fill['columns'] = columns
    bands = result(fill).glyphs
    for k, expected in [(3, 1-(3/8)**2), (4, .25), (5, (3/8)**2)]:
        above = [g.vertices for g in bands if int(g.part.split(':')[1]) >= k]
        area = sum(abs(sum(x*v-y*u for (x,y),(u,v) in zip(p,p[1:]+p[:1])))/2 for p in above)
        assert area == pytest.approx(expected)


def test_asymmetric_saddle_uses_all_four_values_for_center():
    c = case('contour')
    # Center is 4.5. At level 4 the two low corners are isolated even
    # though the threshold is exactly midway between the scalar extrema.
    c['columns'] = dict(x=[0,1,0,1], y=[0,0,1,1], z=[8,0,3,7])
    lines = [g.bounds for g in result(c).glyphs if g.part == 'level:4']
    assert len(lines) == 2
    for x0,y0,x1,y1 in lines:
        corner = (x0 if x0 in (0,1) else x1, y0 if y0 in (0,1) else y1)
        assert corner in {(0,1), (1,0)}
