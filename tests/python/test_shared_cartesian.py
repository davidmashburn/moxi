import numpy as np
import pytest
from moxi import Figure, PlotSpec

@pytest.mark.parametrize('line',[False,True])
@pytest.mark.parametrize('share_x',[False,True])
@pytest.mark.parametrize('share_y',[False,True])
def test_shared_domains_and_centers(line,share_x,share_y):
    s=PlotSpec('');s.add_scatter('a','x','a')
    (s.add_line if line else s.add_scatter)('b','z','b')
    s.shared_scales={'x':share_x,'y':share_y}
    d={'x':[0.,0.],'z':[10.,10.],'a':[0.,1.],'b':[10.,11.]}
    f=Figure(d,s.as_dict(),421,239)
    geoms=[f._screen_geometry(l) for l in f.spec.layers]
    assert (geoms[0].x_domain==geoms[1].x_domain)==share_x
    assert (geoms[0].y_domain==geoms[1].y_domain)==share_y
    left,top,w,h,*_=f._layout()
    if share_y:
        assert geoms[0].y_domain==(-.55,11.55)
        got=[(top+h-y)/h for g in geoms for x,y in g.points]
        assert np.allclose(got,[(v+.55)/12.1 for v in [0,1,10,11]])


def test_one_row_shared_scale_and_single_layer_control():
    s=PlotSpec('');s.add_scatter('a','x','a');s.add_scatter('b','x','b')
    d={'x':[0.],'a':[0.],'b':[1.]}
    fixed=Figure(d,s,421,239)
    centers=[fixed._screen_geometry(l).points[0] for l in fixed.spec.layers]
    assert np.allclose(centers,[(228.5,200.318181818),(228.5,26.681818182)])
    single=PlotSpec('');single.add_scatter('a','x','a')
    figure=Figure(d,single,421,239)
    assert figure._points(single.layers[0])==[(228.5,113.5)]


def test_repeated_and_reversed_points_preserve_order():
    s=PlotSpec('');s.add_line('a','x','a');s.add_scatter('b','x','b')
    d={'x':[1.,0.,1.,1.],'a':[3.,0.,2.,2.],'b':[13.,10.,12.,12.]}
    f=Figure(d,s.as_dict(),421,239)
    for layer in f.spec.layers:
        raw=f._raw_geometry(layer);assert raw.points==list(zip(d['x'],d[layer.y]))
        screen=f._screen_geometry(layer)
        assert screen.points[2]==screen.points[3]
    assert f._screen_geometry(f.spec.layers[0]).y_domain==(-.65,13.65)


def test_many_layers_linear_work_and_hit_testing(monkeypatch):
    s=PlotSpec('')
    for i in range(40):s.add_scatter(str(i),'x',f'y{i}')
    d={'x':[0.,1.]};d.update({f'y{i}':[float(i*10),float(i*10+1)] for i in range(40)})
    f=Figure(d,s.as_dict(),421,239)
    calls=0
    original=f._raw_geometry
    def counted(layer):
        nonlocal calls
        calls+=1
        return original(layer)
    monkeypatch.setattr(f,'_raw_geometry',counted)
    rendered=list(f._render_geometries())
    assert len(rendered)==40 and calls<=80
    layer,g=rendered[17]
    assert f._points(layer)==g.points
    for x,y in g.points:
        hit=f.hit_test(x,y,tolerance=.01)
        assert hit['layer']==layer.id
    # No persistent domains: mutation must recompute the current data boundary.
    f.data=type(f.data)({**d,'y39':[1000.,1001.]})
    assert f._screen_geometry(layer).y_domain==pytest.approx((-50.05,1051.05))
