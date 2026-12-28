"""Anchored view navigation leaves document coordinates unchanged."""
from camera import Camera, Contact, Projection, QUARTER, snapped


def main():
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
