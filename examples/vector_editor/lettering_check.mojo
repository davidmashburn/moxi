"""Validate every outline and the point-type placement contract."""
from moxi_vector.lettering import lettering, Baseline, MAX_LETTERS, TRACK_MIN, TRACK_MAX
from moxi_vector.studio import measure_curve, Studio
from moxi_vector.lettering_data import EXTRA_LETTERS
from moxi_vector.letter_guide import LetterGuide
from moxi_vector.bezier import BezierPath
from std.time import perf_counter_ns
from std.math import sqrt


def reject(text: String, tracking: Int = 0) raises:
    var rejected = False
    try:
        _ = lettering(text,tracking)
    except:
        rejected = True
    assert rejected


def check_kerning() raises:
    # HarfBuzz default Latin kern advances in the pinned font. Tracking
    # adds a separate gap and the final letter never gets an extra gap.
    var plain = lettering("AVTo")
    var line = lettering("AVTo",kerning=True)
    assert plain.advance == 2515 and line.advance == 2345
    assert line.letters[0].origin == 0 and line.letters[1].origin == 618
    assert line.letters[2].origin == 1298 and line.letters[3].origin == 1831
    assert line.path.count() == plain.path.count()
    for i in range(len(line.letters)):
        var letter = line.letters[i]
        var shift = Float64(letter.origin-plain.letters[i].origin)
        for j in range(letter.first,letter.end):
            var k = line.path._knots[j]
            var p = plain.path._knots[j]
            assert k.x == p.x+shift and k.in_x == p.in_x+shift and k.out_x == p.out_x+shift
            assert k.y == p.y and k.loop == p.loop
    var soft = lettering(String("T",chr(0xAD),chr(0xAD),"o"),kerning=True)
    assert soft.letters[1].origin == 533 and soft.letters[3].origin == 1163
    assert soft.advance == 1677
    assert lettering(String("+",chr(0xAD),"o"),kerning=True).letters[2].origin == 1045
    assert lettering(String(chr(0xAD),chr(0xAD),"o"),kerning=True).letters[2].origin == 640
    assert lettering(String("T",chr(0xAD)),kerning=True).advance == 918
    var accent = lettering("ÀV’;Tó",25,True)
    var expected = [618,720,245,245,533,514]
    var x = 0
    for i in range(6):
        assert accent.letters[i].origin == x+25*i
        x += expected[i]
    assert accent.advance == x+125
    var path = BezierPath()
    path.append_line(0,10)
    path.append_line(235,10)
    var guide = LetterGuide(path)
    assert guide.fits(line,100) and not guide.fits(plain,100)
    assert guide.fit_size(line,8,320) == 100
    var along = guide.place(line,100,Baseline.CENTER)
    var flat = line.placed(117.5,10,100,Baseline.CENTER)
    for j in range(flat.count()):
        assert abs(along._knots[j].x-flat._knots[j].x) < 1e-9
        assert abs(along._knots[j].y-flat._knots[j].y) < 1e-9


def check_guide() raises:
    var path = BezierPath()
    path.append_line(0,10)
    path.append_line(0,10)
    path.append_line(1000,10)
    var guide = LetterGuide(path,20,50)
    var run = lettering("O i",50)
    assert guide.length == 1000 and guide.fits(run,100) and not guide.fits(run,1000)
    var fitted = guide.fit_size(run,8,1000)
    assert fitted == 736 and guide.fit_size(run,8,320) == 320
    assert guide.fit_size(run,737,1000) == 0 and guide.fit_size(run,320,8) == 0
    var hit = guide.measure.nearest(270,87)
    assert hit.x == 270 and hit.y == 60 and hit.distance == 250
    assert guide.measure.nearest(-5,70).distance == 0
    assert guide.measure.nearest(1200,60).distance == 1000
    var at = guide.position(run,100,hit.distance,False)
    assert abs(guide.midpoint(run,100,Baseline.END,at)-250) < 1e-10
    assert abs(guide.position(run,100,250,True)+at-1) < 1e-10
    assert guide.position(run,100,0,True) == 1 and guide.position(run,100,0,False) == 0
    var slide = guide.place(run,100,Baseline.END,False,0,at,True)
    var ref_line = run.placed(270,60,100,Baseline.CENTER)
    for j in range(slide.count()):
        var a = slide._knots[j]
        var b = ref_line._knots[j]
        assert abs(a.x-b.x)+abs(a.y-b.y) < 1e-9 and a.loop == b.loop
    for invalid in [-0.1,1.1]:
        var failed = False
        try:
            _ = guide.place(run,100,Baseline.CENTER,position=invalid)
        except:
            failed = True
        assert failed
    for i in range(3):
        var straight = run.placed(20+500*Float64(i),60,100,Baseline(i))
        var along = guide.place(run,100,Baseline(i))
        var flip = guide.place(run,100,Baseline(i),True,0.25)
        assert straight.count() == along.count()
        for j in range(along.count()):
            var a = straight._knots[j]
            var b = along._knots[j]
            var c = flip._knots[j]
            assert abs(a.x-b.x)+abs(a.y-b.y) < 1e-9 and a.loop == b.loop
            assert abs(a.in_x-b.in_x)+abs(a.out_y-b.out_y) < 1e-9
            assert abs(a.x+c.x-1040)+abs(a.y+c.y-145) < 1e-9
    var rejected = False
    try:
        _ = guide.place(run,1000,Baseline.CENTER)
    except:
        rejected = True
    assert rejected
    var back = BezierPath()
    back.append_line(0,0)
    back.append_line(200,0)
    back.append_line(0,0)
    rejected = False
    try:
        _ = LetterGuide(back).place(lettering("O"),100,Baseline.CENTER)
    except:
        rejected = True
    assert rejected
    assert LetterGuide(back).measure.nearest(100,20).distance == 100
    # A vertical seam at the start runs up into a horizontal segment.
    var box = BezierPath()
    box.append_line(0,0)
    box.append_line(300,0)
    box.append_line(300,200)
    box.append_line(0,200)
    box.set_closed(True)
    var badge = LetterGuide(box,25,80)
    var oo = lettering("OO")
    assert badge.measure.nearest(11,150).distance == 930
    var tangent = badge.place(lettering("O"),100,Baseline.CENTER,position=0.0)
    var turn = tangent._knots[0]
    assert abs(turn.x-(25-1.9/sqrt(Float64(2)))) < 1e-9
    assert abs(turn.y-(80-65.7/sqrt(Float64(2)))) < 1e-9
    var seam = badge.place(oo,100,Baseline.START,False,0,0.0,True)
    var end_seam = badge.place(oo,100,Baseline.END,False,0,1.0,True)
    var flipped = badge.place(oo,100,Baseline.CENTER,True,0.25,0.0,True)
    var half = seam.count()//2
    for j in range(seam.count()):
        var a = seam._knots[j]
        var b = end_seam._knots[j]
        var c = flipped._knots[(j+half)%seam.count()]
        assert abs(a.x-b.x)+abs(a.y-b.y) < 1e-9
        assert abs(a.x-c.x)+abs(a.y-c.y-25) < 1e-9
    assert abs(seam._knots[0].x-56.9)+abs(seam._knots[0].y-83.1) < 1e-9
    assert abs(seam._knots[half].x-93.8)+abs(seam._knots[half].y-46.2) < 1e-9
    back.set_closed(True)
    rejected = False
    try:
        _ = LetterGuide(run.path)
    except:
        rejected = True
    assert rejected
    var arc = BezierPath()
    arc.append_line(0,300)
    arc.append_cubic(0,100,400,100,400,300)
    var arch = LetterGuide(arc)
    assert arch.length > 400 and arch.length < 800
    var top = arch.place(lettering("O"),100,Baseline.CENTER)
    var first = top._knots[0]
    assert abs(first.x-231.9)+abs(first.y-116.2) < 0.01
    arc.set_closed(True)
    assert abs(LetterGuide(arc).length-arch.length-400) < 1e-8
    var grid = BezierPath()
    for i in range(4096):
        grid.append_line(Float64(i)*2,Float64(i%2))
    var words = String()
    for _ in range(MAX_LETTERS):
        words += "g"
    var line = lettering(words)
    var start = perf_counter_ns()
    var track = LetterGuide(grid)
    var built = perf_counter_ns()
    var total = 0
    for i in range(100):
        var nearest = track.measure.nearest(Float64(i*80),0.25)
        var fraction = track.position(line,Float64(i+8),nearest.distance,False)
        var sample = track.place(line,Float64(i+8),Baseline(i%3),position=fraction)
        total += sample.count()
    var end = perf_counter_ns()
    assert total == line.path.count()*100
    print("Guide 4096 points ns",built-start,"mean projection and 64-letter placement ns",(end-built)//100)


def main() raises:
    check_kerning()
    check_guide()
    var repertoire = String()
    for code in range(33,127):
        repertoire += chr(code)
    for code in range(161,384):
        repertoire += chr(code)
    repertoire += EXTRA_LETTERS
    var count = 0
    var maximum = 0
    for symbol in repertoire.codepoints():
        var s = String(symbol)
        try:
            var run = lettering(s)
            assert len(run.letters) == 1 and run.path.closed
            var outline = run.placed(0,0,96,Baseline.START)
            _ = measure_curve(outline,1,True)
            maximum = max(maximum,outline.count())
            count += 1
        except:
            print("Invalid glyph",s,ord(s))
            raise Error("Lettering failed")
    assert count == 327
    var line = lettering("O i",50)
    assert line.advance == 738+235+285+100
    assert line.letters[1].first == line.letters[1].end
    assert line.letters[2].origin == 1073
    assert line.path.compound()
    var left = line.placed(20,30,1000,Baseline.START)
    var center = line.placed(20,30,1000,Baseline.CENTER)
    var right = line.placed(20,30,1000,Baseline.END)
    assert left._knots[0].x == 708 and left._knots[0].y == -308
    assert center._knots[0].x == 29 and right._knots[0].x == -650
    assert left._knots[0].in_y != left._knots[0].y
    var page = Studio()
    page.append_curve(center^,0x63254cff,1,0,filled=True)
    page.undo()
    assert page.can_redo()
    page.redo()
    assert page.curves[0].count() == line.path.count()
    reject("")
    reject("   ")
    reject("Tab\there")
    reject("Missing 🐙")
    reject("x",TRACK_MIN-1)
    reject("x",TRACK_MAX+1)
    var words = String()
    for _ in range(MAX_LETTERS):
        words += "g"
    reject(words+"g")
    var start = perf_counter_ns()
    var longest = lettering(words,TRACK_MAX)
    var elapsed = perf_counter_ns()-start
    assert len(longest.letters) == MAX_LETTERS
    print("Passed",count,"visible glyphs, spaces, tracking, baseline, undo, limits. Max knots per glyph",maximum)
    print("64 letters",longest.path.count(),"knots, layout ns",elapsed)
