"""Geometry, editable restore and local SVG fixtures for one-drag shapes.

--emit EXISTING_DIRECTORY also writes independent SVG primitive references.
"""
from std.collections import List
from std.math import sqrt, sin, cos, tan, ceil
from std.sys import argv, size_of
from std.ffi import external_call
from std.testing import assert_equal, assert_true
from std.time import perf_counter_ns
from moxi_vector.shapes import ShapeKind, shape_path, shape_drag_bounds
from moxi_vector.bezier import BezierPath, BezierKnot, BezierKind, BezierSvgCursor, bezier_bounds, bezier_fill_valid, encode_bezier, decode_bezier, bezier_frame_bytes, flatten_bezier
from moxi_vector.visibility import InkBounds
from moxi_vector.svg_stream import SvgStream, SvgByteSink

comptime PI = 3.1415926535897932384626433832795


struct FileSink(SvgByteSink):
    var fd: Int32
    def __init__(out self, var name: String) raises:
        self.fd = external_call["creat",Int32](name.as_c_string_span().ptr(),UInt32(384))
        if self.fd < 0:
            raise Error('Shape fixture create')
    def __deinit__(deinit self):
        if self.fd >= 0:
            _ = external_call["close",Int32](self.fd)
    def write(mut self, data: Span[UInt8, _]) raises -> Int:
        return external_call["write",Int](Int(self.fd),data.unsafe_ptr(),len(data))


def near(a: Float64, b: Float64, error: Float64 = 1e-10) raises:
    assert_true(abs(a-b) <= error,String(a,' != ',b))


def radial_error(path: BezierPath, box: InkBounds, samples: Int = 8192) raises -> Float64:
    var rx = (box.x1-box.x0)/2
    var ry = (box.y1-box.y0)/2
    var cx = box.x0+rx
    var cy = box.y0+ry
    var error: Float64 = 0
    for i in range(path.segment_count()):
        var segment = path.segment(i)
        for j in range(samples+1):
            # Independent implicit-ellipse equation, using de Casteljau at(t).
            var p = segment.at(Float64(j)/Float64(samples))
            var x = (p.x-cx)/rx
            var y = (p.y-cy)/ry
            error = max(error,abs(sqrt(x*x+y*y)-1))
    return error


def arc_error(segments: Int) -> Float64:
    # Squared radius error is K*t^2*(1-t)^2*(2t-1)^2. Its two
    # interior maxima are at (3 +/- sqrt(3))/6, independent of arc angle.
    var angle = 2*PI/Float64(segments)
    var h = (4.0/3.0)*tan(angle/4)
    var c = cos(angle)
    var s = sin(angle)
    var t = (3-sqrt(Float64(3)))/6
    var u = 1-t
    var x = u*u*u+3*u*u*t+3*u*t*t*(c+h*s)+t*t*t*c
    var y = 3*u*u*t*h+3*u*t*t*(s-h*c)+t*t*t*s
    return sqrt(x*x+y*y)-1


def rounded_error(path: BezierPath, box: InkBounds, radius: Float64) raises -> Float64:
    # Signed-distance equation of an exact circular-corner rounded rectangle.
    var rx = (box.x1-box.x0)/2
    var ry = (box.y1-box.y0)/2
    var cx = box.x0+rx
    var cy = box.y0+ry
    var error: Float64 = 0
    for i in range(path.segment_count()):
        var segment = path.segment(i)
        for j in range(4099):
            var t = Float64(j)/4096
            if j == 4097:
                t = (3-sqrt(Float64(3)))/6
            elif j == 4098:
                t = (3+sqrt(Float64(3)))/6
            var p = segment.at(t)
            var qx = abs(p.x-cx)-(rx-radius)
            var qy = abs(p.y-cy)-(ry-radius)
            var dx = max(qx,Float64(0))
            var dy = max(qy,Float64(0))
            var distance = sqrt(dx*dx+dy*dy)+min(max(qx,qy),Float64(0))-radius
            error = max(error,abs(distance))
    return error


def sampled_ellipse(samples: Int) raises -> BezierPath:
    var path = BezierPath()
    for i in range(samples):
        var a = 2*PI*Float64(i)/Float64(samples)
        path.append_line(100*cos(a),50*sin(a))
    path.set_closed(True)
    return path^


def turning_stars() raises:
    # Unequal radii and reversed drags expose tangent errors hidden by a circle.
    for count in range(3,65):
        var regular = shape_path(ShapeKind.STAR,-100,-40,100,40,star_points=count)
        for amount in [-0.9,-0.5,0.0,0.5,0.9]:
            var star = shape_path(ShapeKind.STAR,100,40,-100,-40,star_points=count,
                                  inner_ratio=0.05,spoke_twist=amount,roundness=1)
            assert_true(star.closed and star.count() == 2*count)
            var frame = encode_bezier(star)
            assert_equal(encode_bezier(decode_bezier(frame)),frame)
            for i in range(star.count()):
                var knot = star.knot(i)
                assert_true(knot.outgoing == BezierKind.CUBIC)
                if i%2 == 0:
                    near(knot.x,regular.knot(i).x,0)
                    near(knot.y,regular.knot(i).y,0)
                else:
                    var angle = PI*(Float64(i)+amount)/Float64(count)
                    near(knot.x,5*sin(angle))
                    near(knot.y,-2*cos(angle))
                var x = knot.x/100
                var y = knot.y/40
                near((knot.out_x-knot.x)*x/100+(knot.out_y-knot.y)*y/40,0)
                near((knot.in_x-knot.x)*x/100+(knot.in_y-knot.y)*y/40,0)
                # Each segment, including the closing one, turns forward.
                var edge = star.segment(i)
                for j in range(1,17):
                    var p = edge.at(Float64(j)/16)
                    assert_true(x*p.y/40-y*p.x/100 > 0)
                    x = p.x/100
                    y = p.y/40
        var polygon = shape_path(ShapeKind.POLYGON,-100,-40,100,40,polygon_sides=count,
                                 spoke_twist=0.9,roundness=1)
        assert_equal(polygon.count(),count)
        near(radial_error(polygon,InkBounds(-100,-40,100,40),128),arc_error(count),1e-6)
    var half = shape_path(ShapeKind.STAR,0,0,200,80,star_points=4,spoke_twist=0.5,roundness=0.5)
    near(half.knot(0).out_x,100+100*(2.0/3.0)*tan(3*PI/32))
    near(half.knot(0).in_x,100-100*(2.0/3.0)*tan(PI/32))
    var sharp = shape_path(ShapeKind.STAR,0,0,200,80,star_points=4,spoke_twist=0.5)
    for i in range(sharp.count()):
        assert_true(sharp.knot(i) == BezierKnot.anchor(half.knot(i).x,half.knot(i).y))
    # Keep the author coordinate limit on handles as well as anchors.
    # A full-radius triangular arc needs controls beyond the drag box.
    var huge = shape_path(ShapeKind.POLYGON,-7e11,-7e11,7e11,7e11,polygon_sides=3,roundness=1)
    assert_equal(huge.count(),3)
    var outside = False
    try:
        _ = shape_path(ShapeKind.POLYGON,-1e12,-1e12,1e12,1e12,polygon_sides=3,roundness=1)
    except:
        outside = True
    assert_true(outside)
    for bad in [-0.91,0.91,-1.0,1.0]:
        var rejected = False
        try:
            _ = shape_path(ShapeKind.STAR,0,0,0,0,spoke_twist=bad)
        except:
            rejected = True
        assert_true(rejected)
    for bad in [-0.01,1.01]:
        var rejected = False
        try:
            _ = shape_path(ShapeKind.POLYGON,0,0,0,0,roundness=bad)
        except:
            rejected = True
        assert_true(rejected)


def contracts() raises:
    turning_stars()
    var normal = shape_drag_bounds(20,30,230,210)
    for k in [ShapeKind.RECTANGLE,ShapeKind.ROUNDED_RECTANGLE,ShapeKind.ELLIPSE,ShapeKind.STAR,ShapeKind.POLYGON]:
        var path = shape_path(k,20,30,230,210,corner_radius=35)
        assert_true(path.closed and bezier_fill_valid(path))
        assert_true(path.count() <= 128)
        assert_equal(encode_bezier(path),encode_bezier(shape_path(k,230,210,20,30,corner_radius=35)))
        var encoded = encode_bezier(path)
        var restored = decode_bezier(encoded)
        assert_equal(encoded,encode_bezier(restored))
        assert_equal(len(encoded),bezier_frame_bytes(path))
        var b = bezier_bounds(path)
        assert_true(b.valid())
        var points = flatten_bezier(path,error_px=0.1,zoom=8,width=7)
        assert_true(len(points) >= path.count())
        near(points[0].x,points[len(points)-1].x,0)
        near(points[0].y,points[len(points)-1].y,0)
        for p in points:
            near(p.width,7,0)
        # A later ordinary node edit survives the same author frame format.
        var knot = restored.knot(1)
        knot.x += 2
        knot.out_y += 3
        restored.set_knot(1,knot)
        assert_true(encode_bezier(restored) != encoded)
        assert_equal(encode_bezier(decode_bezier(encode_bezier(restored))),encode_bezier(restored))
        assert_equal(encode_bezier(path),encoded)
        print('shape kind=',k.value,' knots=',path.count(),' author_bytes=',len(encoded),
              ' knot_storage=',path.count()*size_of[BezierKnot](),
              ' knot_capacity_bytes=',path._knots.capacity()*Int(size_of[BezierKnot]()),
              ' derived_points=',len(points))
    assert_equal(shape_path(ShapeKind.RECTANGLE,20,30,230,210).count(),4)
    assert_equal(shape_path(ShapeKind.ROUNDED_RECTANGLE,20,30,230,210,corner_radius=35).count(),12)
    assert_equal(shape_path(ShapeKind.STAR,20,30,230,210).count(),10)
    for sides in range(3,65):
        var polygon = shape_path(ShapeKind.POLYGON,100,100,-100,55,True,polygon_sides=sides)
        var star = shape_path(ShapeKind.STAR,-100,-100,100,100,star_points=sides,inner_ratio=0.35)
        assert_true(polygon.closed and polygon.count() == sides and star.count() == 2*sides)
        for j in range(sides):
            var a = polygon.knot(j)
            var b = polygon.knot((j+1)%sides)
            var spoke = star.knot(2*j+1)
            near(a.x,star.knot(2*j).x)
            near(a.y,star.knot(2*j).y)
            near(sqrt(spoke.x*spoke.x+spoke.y*spoke.y),35)
            near(sqrt((a.x-b.x)**2+(a.y-b.y)**2),200*sin(PI/Float64(sides)))
    for bad in [2,65]:
        var rejected = False
        try:
            _ = shape_path(ShapeKind.POLYGON,0,0,0,0,polygon_sides=bad)
        except:
            rejected = True
        assert_true(rejected)
    for n in [4,8,16,32,64]:
        var ellipse = shape_path(ShapeKind.ELLIPSE,-100,-50,100,50,ellipse_segments=n)
        var error = radial_error(ellipse,InkBounds(-100,-50,100,50))
        near(error,arc_error(n),1e-11)
        assert_true(error <= arc_error(n)+1e-14)
        assert_equal(ellipse.count(),n)
        near(ellipse.knot(0).x,0,0)
        near(ellipse.knot(0).y,-50,0)
        near(ellipse.knot(n//4).x,100,0)
        near(ellipse.knot(n//2).y,50,0)
        var p = ellipse.knot(0)
        near(p.in_y,p.y,0)
        near(p.out_y,p.y,0)
        print('ellipse cubics=',n,' unit_radial_error=',error,' max_distance_100radius=',100*error,
              ' frame_bytes=',bezier_frame_bytes(ellipse))
        var rounded = shape_path(ShapeKind.ROUNDED_RECTANGLE,20,30,230,210,
                                 corner_radius=35,ellipse_segments=n)
        var corner_error = rounded_error(rounded,normal,35)
        assert_true(corner_error <= 35*arc_error(n)+1e-12)
        near(corner_error,35*arc_error(n),1e-10)
        var rb = bezier_bounds(rounded)
        assert_true(rb.x0 <= normal.x0 and rb.y0 <= normal.y0
                    and rb.x1 >= normal.x1 and rb.y1 >= normal.y1)
        near(rb.x0,normal.x0)
        near(rb.y0,normal.y0)
        near(rb.x1,normal.x1)
        near(rb.y1,normal.y1)
        print('rounded segments=',n,' boundary_error=',corner_error,
              ' knots=',rounded.count(),' frame_bytes=',bezier_frame_bytes(rounded))
    for n in [128,512,1080,2048]:
        var poly = sampled_ellipse(n)
        var error = 1-cos(PI/Float64(n))
        var measured = radial_error(poly,InkBounds(-100,-50,100,50),samples=2)
        near(error,measured,1e-14)
        print('sampled ellipse lines=',n,' unit_radial_error=',error,' frame_bytes=',bezier_frame_bytes(poly))
    var square = shape_drag_bounds(10,20,-30,80,True)
    assert_true(square == InkBounds(-50,20,10,80))
    assert_true(shape_drag_bounds(10,20,10,80,True) == InkBounds(10,20,70,80))
    assert_true(shape_drag_bounds(1e12,1e12,1e-12,2e-12) == InkBounds(1e-12,2e-12,1e12,1e12))
    for k in [ShapeKind.RECTANGLE,ShapeKind.ROUNDED_RECTANGLE,ShapeKind.ELLIPSE,ShapeKind.STAR]:
        assert_equal(shape_path(k,1,2,1,3).count(),0)
        assert_equal(shape_path(k,1,2,3,2).count(),0)
        assert_equal(shape_path(k,1,2,1,2,constrained=True).count(),0)
        var tiny = shape_path(k,0,0,1e-12,2e-12,corner_radius=1e-13)
        assert_true(bezier_fill_valid(tiny))
        var huge = shape_path(k,-1e12,-1e12,1e12,1e12,corner_radius=1e11)
        assert_true(bezier_fill_valid(huge))
        for i in range(huge.count()):
            assert_true(huge.knot(i).valid())
    assert_equal(encode_bezier(shape_path(ShapeKind.ROUNDED_RECTANGLE,0,0,100,60,corner_radius=1000)),
                 encode_bezier(shape_path(ShapeKind.ROUNDED_RECTANGLE,0,0,100,60,corner_radius=30)))
    assert_equal(encode_bezier(shape_path(ShapeKind.ROUNDED_RECTANGLE,0,0,100,60,corner_radius=0)),
                 encode_bezier(shape_path(ShapeKind.RECTANGLE,0,0,100,60)))
    assert_equal(shape_path(ShapeKind.STAR,0,0,100,60,star_points=64).count(),128)
    var bounded = shape_path(ShapeKind.STAR,0,0,100,60,star_points=64)
    assert_true(bounded._knots.capacity()*Int(size_of[BezierKnot]()) <= 128*Int(size_of[BezierKnot]()))
    var bounded_before = encode_bezier(bounded)
    var split = bounded.split(0,0.5)
    assert_equal(bounded.count(),129)
    assert_true(bounded.undo_split(split))
    assert_equal(encode_bezier(bounded),bounded_before)
    var original = shape_path(ShapeKind.RECTANGLE,0,0,100,60)
    var snapshot = encode_bezier(original)
    # Cancel = discard fresh previews, with no model state or parameter record.
    for i in range(30):
        var preview = shape_path(ShapeKind.ELLIPSE,0,0,Float64(10+i),Float64(20+i))
        assert_true(preview.count()>0)
    assert_equal(encode_bezier(original),snapshot)
    for n in [-1,0,3,5,65,68]:
        var failed = False
        try:
            _ = shape_path(ShapeKind.ELLIPSE,0,0,10,20,ellipse_segments=n)
        except:
            failed = True
        assert_true(failed)
    for n in [0,2,65,1000000]:
        var failed = False
        try:
            _ = shape_path(ShapeKind.STAR,0,0,10,20,star_points=n)
        except:
            failed = True
        assert_true(failed)
    for ratio in [Float64(-1),Float64(0),Float64(1.1),Float64('nan')]:
        var failed = False
        try:
            _ = shape_path(ShapeKind.STAR,0,0,10,20,inner_ratio=ratio)
        except:
            failed = True
        assert_true(failed)
    for radius in [Float64(-1),Float64('nan'),Float64('inf'),Float64(1e12+1)]:
        var failed = False
        try:
            _ = shape_path(ShapeKind.ROUNDED_RECTANGLE,0,0,10,20,corner_radius=radius)
        except:
            failed = True
        assert_true(failed)
    for coordinate in [Float64('nan'),Float64('inf'),Float64(1e12+1)]:
        var failed = False
        try:
            _ = shape_path(ShapeKind.RECTANGLE,0,0,coordinate,20)
        except:
            failed = True
        assert_true(failed)
    var failed = False
    try:
        _ = shape_path(ShapeKind(99),0,0,1,1)
    except:
        failed = True
    assert_true(failed)
    failed = False
    try:
        _ = shape_path(ShapeKind.RECTANGLE,9e11,0,1e12,1e12,constrained=True)
    except:
        failed = True
    assert_true(failed)
    assert_equal(encode_bezier(original),snapshot)
    # CPU batches: bounded preview construction, including allocation/free.
    for kind in [ShapeKind.RECTANGLE,ShapeKind.ROUNDED_RECTANGLE,ShapeKind.ELLIPSE,ShapeKind.STAR]:
        var start = external_call['clock',Int]()
        var sum = 0
        for i in range(10000):
            var preview = shape_path(kind,20,30,230+Float64(i%7)/32,210,corner_radius=35)
            sum += preview.count()
        var elapsed = external_call['clock',Int]()-start
        print('10000 previews kind=',kind.value,' CPU_us=',elapsed,' knots=',sum)
    for segments in [4,8,16,64]:
        var batches = List[Int]()
        var sum = 0
        for batch in range(100):
            var before = perf_counter_ns()
            for i in range(256):
                var preview = shape_path(ShapeKind.ELLIPSE,20,30,
                                         230+Float64((i+batch)%7)/32,210,
                                         ellipse_segments=segments)
                sum += preview.count()
            batches.append(perf_counter_ns()-before)
        for i in range(1,len(batches)):
            var value = batches[i]
            var j = i
            while j > 0 and batches[j-1] > value:
                batches[j] = batches[j-1]
                j -= 1
            batches[j] = value
        print('256 ellipse previews segments=',segments,' median_us=',Float64(batches[50])/1000,
              ' p95_us=',Float64(batches[94])/1000,' sum_knots=',sum)
    print('SHAPES contracts PASS: bounds/inverted/aspect, ellipse error, round clamp, tiny/huge, caps/cancel, edit/restore')


def native_shape(kind: ShapeKind, box: InkBounds, radius: Float64,
                 tips: Int, ratio: Float64, style: String) -> String:
    var width = box.x1-box.x0
    var height = box.y1-box.y0
    if kind == ShapeKind.RECTANGLE or kind == ShapeKind.ROUNDED_RECTANGLE:
        return String('<rect x="',box.x0,'" y="',box.y0,'" width="',width,'" height="',height,
                      '" rx="',min(radius,min(width,height)/2),'"',style,'/>')
    if kind == ShapeKind.ELLIPSE:
        return String('<ellipse cx="',box.x0+width/2,'" cy="',box.y0+height/2,
                      '" rx="',width/2,'" ry="',height/2,'"',style,'/>')
    var points = String()
    for i in range(2*tips):
        var angle = -PI/2+PI*Float64(i)/Float64(tips)
        var r = 1.0 if i%2 == 0 else ratio
        points += String(box.x0+width*(1+r*cos(angle))/2,',',box.y0+height*(1+r*sin(angle))/2,' ')
    return String('<polygon points="',points,'"',style,'/>')


def fixtures(directory: String) raises:
    for index in range(18):
        var kind = ShapeKind.ELLIPSE
        var segments = 8
        var radius: Float64 = 0
        var tips = 5
        var constrained = False
        var x0: Float64 = 20
        var y0: Float64 = 30
        var x1: Float64 = 230
        var y1: Float64 = 210
        if index == 0 or index == 12:
            kind = ShapeKind.RECTANGLE
        elif index == 1 or index == 11:
            kind = ShapeKind.ROUNDED_RECTANGLE
            radius = 35 if index == 1 else 1000
        elif index == 2:
            segments = 4
        elif index == 4:
            segments = 16
        elif index == 5:
            segments = 64
        elif 6 <= index <= 8:
            kind = ShapeKind.STAR
            tips = 5 if index == 6 else (3 if index == 7 else 64)
        elif index == 9:
            x0 = 220
            y0 = 200
            x1 = 100
            y1 = 40
            constrained = True
        elif index == 10:
            kind = ShapeKind.ROUNDED_RECTANGLE
            radius = 1e-6
        elif index == 13:
            x0 = 125
            y0 = 20
            x1 = 131
            y1 = 230
        elif index == 14:
            x0 = 220
            y0 = 200
            x1 = 100
            y1 = 40
            constrained = True
            segments = 4
        elif index >= 15:
            kind = ShapeKind.ROUNDED_RECTANGLE
            radius = 35
            segments = 4 if index == 15 else (16 if index == 16 else 64)
        var path = shape_path(kind,x0,y0,x1,y1,constrained,radius,segments,tips,0.5)
        var box = shape_drag_bounds(x0,y0,x1,y1,constrained)
        for mode in range(3):
            var filled = mode != 1
            var color: UInt32 = 0x2040cfff if filled else 0xe69d23ff
            var style = String(' fill="rgb(32,64,207)" fill-rule="nonzero"')
            if not filled:
                style = String(' fill="none" stroke="rgb(230,157,35)" stroke-width="7" stroke-linecap="round" stroke-linejoin="round"')
            elif mode == 2:
                color = 0x2040cf88
                style += String(' opacity="',Float64(136)/255,'"')
            var base = String(directory,'/',index,'-',mode)
            var reference = String('<svg xmlns="http://www.w3.org/2000/svg" width="256" height="256" viewBox="0 0 256 256">',
                                   native_shape(kind,box,radius,tips,0.5,style),'</svg>')
            var native = FileSink(String(base,'-native.svg'))
            var bytes = reference.as_bytes()
            var done = 0
            while done < len(bytes):
                var n = native.write(bytes[done:])
                if n <= 0:
                    raise Error('Native shape fixture write')
                done += n
            var stream = SvgStream(FileSink(String(base,'-path.svg')),compact_integrals=True)
            stream.begin_page(256,256)
            var cursor = BezierSvgCursor(path,color,7,filled)
            while not cursor.advance(stream,path,16):
                pass
            stream.finish_page()
    print('SHAPES 54 native/path SVG fixture pairs written')


def main() raises:
    var args = argv()
    if len(args) == 3 and args[1] == '--emit':
        fixtures(args[2])
    else:
        contracts()
