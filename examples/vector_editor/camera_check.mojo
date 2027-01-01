"""Anchored view navigation leaves document coordinates unchanged."""
from moxi_vector.visibility import InkBounds
from navigation import on_page
from camera import parse_zoom, zoom_label, Camera, Contact, Projection, QUARTER, snapped


def main():
    assert parse_zoom("37,5") == 0.375 and parse_zoom("100") == 1
    assert parse_zoom(".1") == Float32(0.001) and parse_zoom("6400") == 64
    assert parse_zoom("6400.01") == 0 and parse_zoom("0.09") == 0
    assert parse_zoom("1.234") == 0 and parse_zoom("1..1") == 0
    assert parse_zoom("1e2") == 0 and parse_zoom("-1") == 0
    assert zoom_label(parse_zoom("133.03")) == "133.03"
    assert zoom_label(parse_zoom("37.50")) == "37.5"
    var view = Camera()
    assert view.page_scale(0.25) == 0.25
    view.set_scale(1)
    view.dx = 20
    view.dy = -16
    view.set_scale(0.375)
    assert view.dx == 7.5 and view.dy == -6
    assert view.page_scale(0.5) == 0.375 and view.zoom == 0.75
    view.first = Contact(1,0,0)
    view.begin(Contact(2,200,0))
    view.move(Contact(2,100,0))
    assert view.page_scale(0.25) == 0.1875
    view.end(2)
    view.toggle()
    assert view.at_fit() and view.page_scale(0.5) == 0.5
    view.set_scale(0.5)
    assert not view.at_fit()
    view.toggle()
    assert view.at_fit()
    var focus = Camera()
    focus.frame_area(InkBounds(250,125,750,375),1000,500,1000,500)
    assert focus.page_scale(1) == 2 and focus.dx == 0 and focus.dy == 0
    focus.angle = QUARTER
    focus.frame_area(InkBounds(100,100,350,300),1000,500,1000,500)
    assert focus.page_scale(1) == 2 and focus.dx == -100 and focus.dy == 550
    focus.frame_area(InkBounds.empty(),1000,500,1000,500)
    assert focus.page_scale(1) == 2 and focus.angle == QUARTER
    focus.frame_area(InkBounds(1,1,2,2),1000,500,1000,500)
    assert focus.page_scale(1) == 64
    assert on_page(InkBounds(-30,10,810,60),800,100) == InkBounds(0,10,800,60)
    assert on_page(InkBounds(800,0,900,50),800,100).is_empty()
    assert on_page(InkBounds.uncullable(),800,100).is_empty()
    var box = Camera()
    box.resize(1000,50,750,1000,700)
    box.zoom_box(Contact(1,750,475),Contact(1,250,125),1000,700)
    assert box.zoom == 2 and box.dx == 0 and box.dy == 200
    box.angle = QUARTER
    box.zoom_box(Contact(1,450,500),Contact(1,450,500),1000,700)
    assert box.zoom == 4 and box.dx == 100 and box.dy == 200
    assert box.angle == QUARTER
    box.zoom_box(Contact(1,500,225),Contact(1,500,575),1000,700)
    assert box.zoom == 8 and box.dx == 200 and box.dy == 400
    box.zoom_box(Contact(1,496,400),Contact(1,504,400),1000,700)
    assert box.zoom == 64 and box.dx == 1600 and box.dy == 3200
    assert box.page_scale(0.5) == 64
    var modes = Camera()
    modes.set_scale(1)
    modes.resize(1000,50,750,1000,700)
    assert Bool(modes.previous)
    assert modes.page_scale(0.5) == 1
    modes.revert()
    assert modes.at_fit() and modes.page_scale(0.5) == 0.5
    modes.revert()
    assert modes.page_scale(1) == 1 and not modes.at_fit()
    modes.reset()
    modes.resize(1000,50,750,1000,700)
    assert modes.page_scale(0.25) == 0.25
    modes.revert()
    assert modes.page_scale(0.25) == 1
    var last = Camera()
    last.resize(1000,50,750,1000,700)
    last.revert()
    assert not last.previous
    last.remember()
    last.dx = 20
    last.resize(1000,50,750,1000,700)
    assert not last.previous and last.dx == 0
    last.toggle()
    last.resize(1000,50,750,2000,1400)
    assert last.previous and last.previous.value().zoom == 1
    last.remember()
    last.dx = 20
    last.resize(1000,50,750,2000,1400)
    last.dx = 100
    last.resize(1000,50,750,2000,1400)
    last.revert()
    assert last.zoom == 2 and last.dx == 0
    last.revert()
    assert last.dx == 100
    last.turn(0.5,True)
    last.resize(1000,50,750,2000,1400)
    last.turn(QUARTER,True)
    last.resize(1000,50,750,2000,1400)
    last.revert()
    assert last.angle == 0 and last.dx == 100
    last.revert()
    assert last.angle == QUARTER
    last.set_scale(4)
    last.resize(1000,50,750,4000,2800)
    assert last.page_scale(0.5) == 4
    last.revert()
    assert last.page_scale(0.5) == 1 and last.dx == 50 and last.angle == QUARTER
    last.revert()
    assert last.page_scale(0.5) == 4 and last.dx == 200 and last.angle == QUARTER
    last.reset()
    last.resize(500,50,400,500,350)
    last.remember()
    last.dx = 64
    last.resize(500,50,400,500,350)
    last.revert()
    assert last.page_scale(0.5) == 4 and last.dx == 200 and last.angle == QUARTER
    var inset = Camera()
    inset.frame_area(InkBounds(0,0,800,600),800,600,760,452,108)
    inset.resize(800,0,600,800*inset.zoom,600*inset.zoom)
    assert inset.dy == -54
    inset.revert()
    assert inset.at_fit() and inset.dy == 0
    inset.revert()
    inset.resize(800,0,600,800*inset.zoom,600*inset.zoom)
    assert inset.dy == -54
    inset.reset()
    inset.resize(800,0,600,800,600)
    assert inset.dy == 0
    var c = Camera()
    c.resize(1000,50,750,1000,700)
    c.first = Contact(1,500,420)
    c.begin(Contact(2,700,420))
    c.move(Contact(1,510,190))
    c.move(Contact(2,510,590))
    assert c.angle == QUARTER and c.zoom == 2
    assert c.dx == 50 and c.dy == -210
    c.resize(1000,50,750,2000,1400)
    var basis = Projection(c.angle,500+c.dx,400+c.dy)
    assert basis.inverse_x(510,390)-basis.cx == 200
    assert basis.inverse_y(510,390)-basis.cy == 40
    c.end(2)
    c.begin(Contact(2,510,590))
    c.move(Contact(2,511,590))
    assert c.angle == QUARTER
    c.move(Contact(2,910,190))
    assert c.angle == 0
    c.end(1)
    c.angle = -QUARTER
    c.zoom = 1
    c.toggle()
    assert c.angle == 0 and c.zoom == 1 and c.dx == 0 and c.dy == 0
    c.first = Contact(1,500,400)
    c.begin(Contact(2,503,405))
    c.move(Contact(2,499,250))
    assert c.angle == 0
    for i in range(-180,181):
        var turn = snapped(Float32(i)*QUARTER/90)
        var p = Projection(turn,512,382)
        var x = p.cx+p.c*108-p.s*57
        var y = p.cy+p.s*108+p.c*57
        assert abs(p.inverse_x(x,y)-620) < 0.001 and abs(p.inverse_y(x,y)-439) < 0.001
    print("anchored rotation, second pinch, snap, fit, tiny contacts and inverse projections passed")
