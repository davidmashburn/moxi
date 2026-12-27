"""Wave B v1: upstream radial/KDE/swarm/stream layouts and Moxi grid contours.

Adapted from dataviz_mojo 3fd5a7e7c622d6130c99a290b88c4fee039deab2 (MIT).
See tests/fixtures/wave_a/DATAVIZ-LICENSE and docs/plot-specialized-wave-b.md.
Regular contours use marching squares with the dataviz 0.15.0 center rule.
"""
from std.collections import List
from std.math import cos, sin, pi, sqrt, exp, pow, isfinite, floor, ceil
from moxi.geometry import Point
from moxi.style import Color
from .plot_point import PlotPoint, PlotGlyphKind, PlotSelectionPolicy
from .plot_series import PlotSeries, PlotLayoutLabel
from .plot_data import PlotDataTable, COLUMN_STRING, COLUMN_CATEGORY, COLUMN_BOOL, COLUMN_FLOAT64, COLUMN_FLOAT32, COLUMN_INT64, COLUMN_TIMESTAMP, COLUMN_DURATION
from .plot_spec_types import PlotLayer
from .plot_spec_json import _string_array
from .plot_scalar import scalar_color, scalar_level_label, scalar_band_label
from .plot_marks import (PLOT_PIE, PLOT_DONUT, PLOT_RADAR, PLOT_GAUGE, PLOT_POLAR, PLOT_POLAR_BAR, PLOT_RADIALBAR, PLOT_BEESWARM, PLOT_VIOLIN, PLOT_RIDGELINE, PLOT_NIGHTINGALE, PLOT_STREAMGRAPH, PLOT_CONTOUR, PLOT_CONTOURF)

comptime _KDE_SAMPLES = 30
comptime _RIDGELINE_PEAK_HEIGHT = 1.3
comptime _CONTOUR_BANDS = 8
comptime _ARC_STEPS = 128


def _wave_b(mark: Int) -> Bool:
    return mark == PLOT_PIE or mark == PLOT_DONUT or mark == PLOT_RADAR or mark == PLOT_GAUGE or mark == PLOT_POLAR or mark == PLOT_POLAR_BAR or mark == PLOT_RADIALBAR or mark == PLOT_BEESWARM or mark == PLOT_VIOLIN or mark == PLOT_RIDGELINE or mark == PLOT_NIGHTINGALE or mark == PLOT_STREAMGRAPH or mark == PLOT_CONTOUR or mark == PLOT_CONTOURF


def _grid(mark: Int) -> Bool:
    return mark == PLOT_CONTOUR or mark == PLOT_CONTOURF


def _distribution(mark: Int) -> Bool:
    return mark == PLOT_BEESWARM or mark == PLOT_VIOLIN or mark == PLOT_RIDGELINE


def _b_valid(layer: PlotLayer) -> Bool:
    var mark = layer.mark
    if not _wave_b(mark) or layer.horizontal or layer.percent or layer.range_fields_json != "[]" or layer.error_fields_json != "[]" or layer.total_field != "":
        return False
    if layer.x2_field != "" or layer.color_field != "" or layer.fill_field != "" or layer.stroke_field != "" or layer.size_field != "" or layer.opacity_field != "" or layer.text_field != "" or layer.median_field != "":
        return False
    if layer.series_fields_json != "[]" and mark != PLOT_RADAR and mark != PLOT_STREAMGRAPH:
        return False
    if mark == PLOT_STREAMGRAPH and len(_string_array(layer.series_fields_json)) == 0:
        return False
    if layer.y2_field != "" and not _grid(mark) and mark != PLOT_RADAR:
        return False
    if _grid(mark) and layer.y2_field == "":
        return False
    if (layer.stat_low_field != "" or layer.stat_high_field != "") and mark != PLOT_GAUGE:
        return False
    if mark == PLOT_GAUGE and (layer.stat_low_field == "") != (layer.stat_high_field == ""):
        return False
    return True


def _numeric(data: PlotDataTable, field: String) -> Bool:
    var kind = data.field_kind(field)
    if kind == 0 or kind == COLUMN_STRING or kind == COLUMN_CATEGORY or kind == COLUMN_BOOL:
        return False
    for i in range(data.row_count()):
        var v = _scalar_value(data, field, i)
        if not data.field_is_valid(field, i) or not isfinite(v) or abs(v) > 1e15:
            return False
    return True


def _scalar_value(data: PlotDataTable, field: String, row: Int) -> Float64:
    # Read typed scalar samples before float_field_at can narrow them.
    var index = data.column_index(field)
    if index >= 0:
        var kind = data.columns[index].kind
        if kind == COLUMN_FLOAT64:
            return data.columns[index].float64_values[row]
        if kind == COLUMN_INT64 or kind == COLUMN_TIMESTAMP or kind == COLUMN_DURATION:
            return Float64(data.int_field_at(field, row))
    return Float64(data.float_field_at(field, row))


def _grid_boundary(low: Float64, high: Float64, index: Int) -> Float64:
    # Adding the span back to low can round away the actual maximum.
    if index == _CONTOUR_BANDS:
        return high
    return low+(high-low)*Float64(index)/Float64(_CONTOUR_BANDS)


def _radial_weight_column(layer: PlotLayer, data: PlotDataTable) -> Int:
    if (layer.mark == PLOT_PIE or layer.mark == PLOT_DONUT
        or layer.mark == PLOT_RADIALBAR or layer.mark == PLOT_POLAR_BAR
        or layer.mark == PLOT_NIGHTINGALE):
        var index = data.column_index(layer.y_field)
        if index >= 0 and data.columns[index].kind == COLUMN_FLOAT64:
            return index
    return -1


def _b_valid(layer: PlotLayer, data: PlotDataTable) -> Bool:
    if not _b_valid(layer) or data.row_count() == 0 or data.field_kind(layer.x_field) == 0:
        return False
    var fields = _string_array(layer.series_fields_json)
    var numeric: List[String] = [layer.y_field]
    for f in fields:
        numeric.append(f)
    if layer.y2_field != "":
        numeric.append(layer.y2_field)
    if layer.stat_low_field != "":
        numeric.append(layer.stat_low_field)
        numeric.append(layer.stat_high_field)
    if data.field_kind(layer.x_field) != COLUMN_STRING and data.field_kind(layer.x_field) != COLUMN_CATEGORY and data.field_kind(layer.x_field) != COLUMN_BOOL:
        numeric.append(layer.x_field)
    for f in numeric:
        if not _numeric(data, f):
            return False
    var maximum: Float64 = 0.0
    for i in range(data.row_count()):
        if not data.field_is_valid(layer.x_field, i):
            return False
        var v = _scalar_value(data, layer.y_field, i)
        maximum = max(maximum, v)
        if not _distribution(layer.mark) and not _grid(layer.mark) and layer.mark != PLOT_GAUGE and v < 0.0:
            return False
        if layer.mark == PLOT_RADAR or layer.mark == PLOT_STREAMGRAPH:
            for f in fields:
                var sample = _scalar_value(data, f, i)
                if sample < 0:
                    return False
            if layer.mark == PLOT_RADAR and layer.y2_field != "":
                var bound = _scalar_value(data, layer.y2_field, i)
                if bound < 0:
                    return False
    var mark = layer.mark
    if (mark == PLOT_PIE or mark == PLOT_DONUT or mark == PLOT_POLAR_BAR or mark == PLOT_NIGHTINGALE or mark == PLOT_RADIALBAR or mark == PLOT_POLAR) and maximum <= 0.0:
        return False
    if mark == PLOT_RADAR and (data.row_count() < 3 or data.row_count() > 4095) or mark == PLOT_STREAMGRAPH and data.row_count() < 2:
        return False
    if mark == PLOT_GAUGE:
        if data.row_count() != 1:
            return False
        if layer.stat_low_field != "" and _scalar_value(data, layer.stat_low_field, 0) >= _scalar_value(data, layer.stat_high_field, 0):
            return False
    if _grid(mark):
        var low = _scalar_value(data,layer.y2_field,0)
        var high = low
        for row in range(data.row_count()):
            var value = _scalar_value(data,layer.y2_field,row)
            low = min(low,value)
            high = max(high,value)
        if high > low:
            # Reject ranges whose eight bands cannot remain distinct even in
            # Float64, before an eager or queued update can replace the plot.
            var previous = low
            for k in range(1,_CONTOUR_BANDS+1):
                var boundary = _grid_boundary(low,high,k)
                if boundary <= previous:
                    return False
                previous = boundary
        var xs = _unique(data, layer.x_field)
        var ys = _unique(data, layer.y_field)
        if len(xs) < 2 or len(ys) < 2 or len(xs)*len(ys) != data.row_count():
            return False
        for i in range(data.row_count()):
            for j in range(i):
                if data.float_field_at(layer.x_field,i) == data.float_field_at(layer.x_field,j) and data.float_field_at(layer.y_field,i) == data.float_field_at(layer.y_field,j):
                    return False
    return True


def _unique(data: PlotDataTable, field: String) -> List[Float32]:
    var result = List[Float32]()
    for i in range(data.row_count()):
        var v = data.float_field_at(field,i)
        var found = False
        for x in result:
            if x == v:
                found = True
        if not found:
            result.append(v)
    # Stable insertion sort keeps the grid contract independent of source row order.
    for i in range(1,len(result)):
        var j = i
        while j > 0 and result[j] < result[j-1]:
            var tmp = result[j]
            result[j] = result[j-1]
            result[j-1] = tmp
            j -= 1
    return result^


def _color(i: Int) -> Color:
    if i%4 == 0:
        return Color(.25,.75,1,1)
    if i%4 == 1:
        return Color(.95,.45,.30,1)
    if i%4 == 2:
        return Color(.4,.85,.55,1)
    return Color(.65,.45,.95,1)


def _emit(mut result: PlotSeries, layer: PlotLayer, data: PlotDataTable, ids: List[Int], kind: PlotGlyphKind, part: String, vertices: List[Point], color: Color, interactive: Bool = True, label: String = ""):
    if len(vertices) == 0:
        return
    var p = PlotPoint(vertices[0].x,vertices[0].y,data.key_at(ids[0]))
    p.selection_policy = PlotSelectionPolicy.CONTRIBUTORS
    p.glyph = kind
    p.interactive = interactive
    p.part = part
    p.set_extent(vertices[len(vertices)-1].x,vertices[len(vertices)-1].y)
    if kind.value == PlotGlyphKind.POLYGON.value:
        p.vertices = vertices.copy()
        for v in vertices:
            p.x = min(p.x,v.x)
            p.y = min(p.y,v.y)
            p.x2 = max(p.x2,v.x)
            p.y2 = max(p.y2,v.y)
    p.color = color
    p.has_color = True
    p.size = layer.size
    p.text = label if label != "" else data.string_field_at(layer.x_field,ids[0])
    p.tooltip = String(label, "; ") if label != "" else ""
    p.tooltip += String(part, "; representative key=", p.row_key, "; source keys=")
    for i in ids:
        p.source_keys.append(data.key_at(i))
        p.tooltip += String(data.key_at(i), " ")
    result.append(p)


def _polar(a: Float64, r: Float64) -> Point:
    return Point(Float32(r*cos(a)),Float32(r*sin(a)))


def _sector(mut result: PlotSeries, layer: PlotLayer, data: PlotDataTable, i: Int, part: String, a: Float64, b: Float64, outer: Float64, inner: Float64, color: Color, interactive: Bool = True):
    if b <= a or outer <= inner:
        return
    var steps = max(1,Int(ceil((b-a)/(2*pi)*_ARC_STEPS)))
    var points = List[Point]()
    for j in range(steps+1):
        points.append(_polar(a+(b-a)*Float64(j)/Float64(steps),outer))
    if inner > 0.0:
        for j in range(steps,-1,-1):
            points.append(_polar(a+(b-a)*Float64(j)/Float64(steps),inner))
    else:
        points.append(Point(0,0))
    _emit(result,layer,data,[i],PlotGlyphKind.POLYGON,part,points,color,interactive)


def _gauge_value(data: PlotDataTable, field: String) -> String:
    # Read the measurement before projection to Float32 or needle clamping.
    var kind = data.field_kind(field)
    var value = Float64(data.float_field_at(field, 0))
    if kind == COLUMN_FLOAT64:
        value = data.columns[data.column_index(field)].float64_values[0]
    elif kind != COLUMN_FLOAT32:
        return String(data.int_field_at(field, 0), ".0")
    # Match the pinned half-away-from-zero formatter, including negative zero.
    if abs(value) * 10 > 9007199254740992.0:
        return String(value)
    var tenths = Int(floor(abs(value) * 10 + 0.5))
    var sign = "-" if value < 0 and tenths != 0 else ""
    return String(sign, tenths // 10, ".", tenths % 10)


def _b_series(layer: PlotLayer, data: PlotDataTable, id: Int, width: Float32, height: Float32) -> PlotSeries:
    var result = PlotSeries(id,layer.label,layer.color,layer.mark)
    result.line_width = layer.line_width
    result.marker_size = layer.size
    result.opacity = layer.opacity
    if not _b_valid(layer,data):
        return result^
    var mark = layer.mark
    var n = data.row_count()
    var values = List[Float64]()
    # Keep source precision until the projection domain is known.
    var typed = mark == PLOT_POLAR or mark == PLOT_GAUGE or _distribution(mark)
    var lo = _scalar_value(data, layer.y_field, 0) if typed else Float64(data.float_field_at(layer.y_field,0))
    var hi = lo
    var total = Float64(0.0)
    for i in range(n):
        var v = _scalar_value(data, layer.y_field, i) if typed else Float64(data.float_field_at(layer.y_field,i))
        values.append(v)
        lo = min(lo,v)
        hi = max(hi,v)
        total += v
    var origin = Float64(0)
    var unit = Float64(1)
    if _distribution(mark) and hi > lo:
        # A distant group can mask a narrow distribution in the global span.
        if _loses_density_step(lo, hi) or (mark != PLOT_BEESWARM and _loses_group_density_step(layer, data, values)):
            origin = lo
            unit = hi - lo
            lo = 0
            hi = 1
            if mark == PLOT_RIDGELINE:
                result.layout_x_origin = origin
                result.layout_x_unit = unit
            else:
                result.layout_y_origin = origin
                result.layout_y_unit = unit
    if _distribution(mark) and origin == 0 and unit == 1:
        # Ordinary projections use the same rounded endpoints as their samples.
        lo = Float64(Float32(lo))
        hi = Float64(Float32(hi))
    var pad = (hi-lo)*.05 if hi>lo else 1.0
    if _distribution(mark) and Float32(lo-pad) == Float32(hi+pad):
        # At large constant origins even the +/-1 fallback rounds away. Keep
        # the native domain finite after projection by spanning a Float32 step.
        comptime FLOAT32_RELATIVE_STEP = 1.1920928955078125e-7
        pad = max(pad, abs(lo)*Float64(FLOAT32_RELATIVE_STEP))
    result.has_layout_domain = True
    result.layout_x_min = -.5
    result.layout_x_max = Float32(n)-.5
    result.layout_y_min = Float32(lo-pad)
    result.layout_y_max = Float32(hi+pad)
    if not _distribution(mark) and not _grid(mark) and mark != PLOT_STREAMGRAPH:
        var aspect = max(Float32(1),width)/max(Float32(1),height)
        result.layout_x_min = -max(Float32(1),aspect)/.9
        result.layout_x_max = -result.layout_x_min
        result.layout_y_min = -max(Float32(1),1/aspect)/.9
        result.layout_y_max = -result.layout_y_min
    if mark == PLOT_PIE or mark == PLOT_DONUT or mark == PLOT_POLAR_BAR or mark == PLOT_NIGHTINGALE or mark == PLOT_RADIALBAR:
        # Preserve normal-scale layouts. A 52-bit shift brings even the
        # least Float64 subnormal into normal range before multiplying by
        # 2π, without rounding ratios at arc subdivision boundaries.
        comptime MIN_NORMAL_F32 = 1.1754943508222875e-38
        var weights = _radial_weight_column(layer, data)
        if weights >= 0 and hi < MIN_NORMAL_F32:
            hi = 0
            total = 0
            for i in range(n):
                values[i] = data.columns[weights].float64_values[i] * Float64(1 << 52)
                hi = max(hi, values[i])
                total += values[i]
        var angle = pi/2
        for i in range(n):
            var v = values[i]
            if mark == PLOT_PIE or mark == PLOT_DONUT:
                var span = 2*pi*v/total
                _sector(result,layer,data,i,"wedge",angle-span,angle,1,.5 if mark == PLOT_DONUT else 0.0,_color(i))
                angle -= span
            elif mark == PLOT_RADIALBAR:
                var outer = 1-Float64(i)/Float64(n)-.125/Float64(n)
                var inner = 1-Float64(i+1)/Float64(n)+.125/Float64(n)
                _sector(result,layer,data,i,"track",pi/2-2*pi,pi/2,outer,inner,Color(.9,.9,.9,1),False)
                _sector(result,layer,data,i,"arc",pi/2-2*pi*v/hi,pi/2,outer,inner,_color(i))
            else:
                var span = 2*pi/Float64(n)
                var gap = span*.1 if mark == PLOT_POLAR_BAR else 0.0
                _sector(result,layer,data,i,"wedge",angle-span+gap,angle-gap,v/hi,0,_color(i))
                angle -= span
    elif mark == PLOT_GAUGE:
        result.layout_labels.append(PlotLayoutLabel(_gauge_value(data, layer.y_field), 0, -.35, 0, 0, False))
        var minimum = _scalar_value(data, layer.stat_low_field, 0) if layer.stat_low_field != "" else 0.0
        var maximum = _scalar_value(data, layer.stat_high_field, 0) if layer.stat_high_field != "" else 100.0
        var breaks: List[Float64] = [0,.2,.8,1]
        for j in range(3):
            _sector(result,layer,data,0,String("band:",j),-3*pi/4-3*pi/2*breaks[j+1],-3*pi/4-3*pi/2*breaks[j],1,.7,_color(j),False)
        var a = -3*pi/4-3*pi/2*max(Float64(0),min(Float64(1),(values[0]-minimum)/(maximum-minimum)))
        _emit(result,layer,data,[0],PlotGlyphKind.SEGMENT,"needle",[Point(0,0),_polar(a,.9)],Color(.15,.20,.28,1))
        _emit(result,layer,data,[0],PlotGlyphKind.POINT,"pivot",[Point(0,0)],Color(.15,.20,.28,1))
    elif mark == PLOT_POLAR:
        var points = List[Point]()
        for i in range(n):
            points.append(_polar(-_scalar_value(data, layer.x_field, i), values[i]/hi))
            if i > 0:
                _emit(result,layer,data,[i-1,i],PlotGlyphKind.SEGMENT,"line",[points[i-1],points[i]],layer.color)
        for i in range(n):
            _emit(result,layer,data,[i],PlotGlyphKind.POINT,"sample",[points[i]],layer.color)
    elif mark == PLOT_RADAR:
        var fields = _string_array(layer.series_fields_json)
        if len(fields) == 0:
            fields.append(layer.y_field)
        # Radar polygons share one PlotSeries, but each field has its own
        # palette identity. Carry those identities separately from hit geometry.
        result.legend_labels = fields.copy()
        var indicators = List[List[Point]]()
        for j in range(len(fields)):
            result.legend_colors.append(_color(j))
            var points = List[Point]()
            var ids = List[Int]()
            for i in range(n):
                var maximum = Float64(0)
                if layer.y2_field != "":
                    maximum = _scalar_value(data, layer.y2_field, i)
                else:
                    for f in fields:
                        maximum = max(maximum,_scalar_value(data, f, i))
                var frac = _scalar_value(data, fields[j], i)/maximum if maximum > 0 else 0.0
                var angle = pi/2-2*pi*Float64(i)/Float64(n)
                if j == 0:
                    # One name per spoke, even when a series is zero at this row.
                    var spoke = _polar(angle, 1)
                    result.layout_labels.append(PlotLayoutLabel(
                        data.string_field_at(layer.x_field, i), spoke.x, spoke.y, 0, 0, False,
                    ))
                points.append(_polar(angle,frac))
                ids.append(i)
            var color = _color(j)
            var fill = color
            fill.alpha = .25
            _emit(result,layer,data,ids,PlotGlyphKind.POLYGON,String("series:",j),points,fill)
            for i in range(n):
                _emit(result,layer,data,[i,(i+1)%n],PlotGlyphKind.SEGMENT,String("edge:",j),[points[i],points[(i+1)%n]],color)
            indicators.append(points^)
        # Keep indicators above all fills and edges. The last exact hit wins,
        # so a later polygon must not take ownership of an earlier spoke.
        for j in range(len(indicators)):
            for i in range(n):
                _emit(result,layer,data,[i],PlotGlyphKind.POINT,String("indicator:",j),[indicators[j][i]],_color(j))
    elif _distribution(mark):
        _distributions(result,layer,data,width,height,lo-pad,hi+pad,origin,unit)
    elif mark == PLOT_STREAMGRAPH:
        _stream(result,layer,data)
    elif _grid(mark):
        _contour(result,layer,data)
    return result^


def _loses_density_step(lo: Float64, hi: Float64) -> Bool:
    if hi <= lo:
        return False
    var step = (hi - lo) / Float64(_KDE_SAMPLES - 1)
    return Float32(lo + step) == Float32(lo) or Float32(hi - step) == Float32(hi) or step < 1.1754943508222875e-38


def _loses_group_density_step(layer: PlotLayer, data: PlotDataTable, values: List[Float64]) -> Bool:
    var indices = Dict[String, Int]()
    var lows = List[Float64]()
    var highs = List[Float64]()
    for i in range(len(values)):
        var name = data.string_field_at(layer.x_field, i)
        var g = indices.get(name, -1)
        if g < 0:
            indices[name] = len(lows)
            lows.append(values[i])
            highs.append(values[i])
        else:
            lows[g] = min(lows[g], values[i])
            highs[g] = max(highs[g], values[i])
    for i in range(len(lows)):
        if _loses_density_step(lows[i], highs[i]):
            return True
    return False


def _distributions(mut result: PlotSeries, layer: PlotLayer, data: PlotDataTable, width: Float32, height: Float32, low: Float64, high: Float64, origin: Float64, unit: Float64):
    var groups = List[String]()
    for i in range(data.row_count()):
        var category = data.string_field_at(layer.x_field,i)
        var found = False
        for g in groups:
            if g == category:
                found = True
        if not found:
            groups.append(category)
    result.layout_x_max = Float32(len(groups))-.5
    for g in range(len(groups)):
        var ids = List[Int]()
        var values = List[Float64]()
        for i in range(data.row_count()):
            if data.string_field_at(layer.x_field,i) == groups[g]:
                ids.append(i)
                if origin != 0 or unit != 1:
                    values.append((_scalar_value(data, layer.y_field, i) - origin) / unit)
                else:
                    values.append(Float64(data.float_field_at(layer.y_field,i)))
        var n = len(ids)
        if layer.mark == PLOT_BEESWARM:
            var pixels = List[Int]()
            var order = List[Int]()
            for i in range(n):
                pixels.append(Int(floor((high-values[i])/(high-low)*Float64(height)+.5)))
                order.append(i)
            for i in range(1,n):
                var j = i
                while j > 0 and pixels[order[j]] < pixels[order[j-1]]:
                    var tmp = order[j]
                    order[j] = order[j-1]
                    order[j-1] = tmp
                    j -= 1
            var spacing = max(1,Int(layer.size))
            var start = 0
            for end in range(1,n+1):
                if end == n or pixels[order[end]]-pixels[order[end-1]] > spacing:
                    for k in range(end-start):
                        var j = order[start+k]
                        var offset = 0 if k == 0 else ((k+1)//2)*spacing*(1 if k%2 != 0 else -1)
                        var x = Float32(g)+Float32(offset)*Float32(len(groups))/max(Float32(1),width)
                        _emit(result,layer,data,[ids[j]],PlotGlyphKind.POINT,"sample",[Point(x,Float32(values[j]))],layer.color)
                    start = end
        else:
            var mean = Float64(0)
            var lo = values[0]
            var hi = lo
            for v in values:
                mean += v
                lo = min(lo,v)
                hi = max(hi,v)
            mean /= Float64(n)
            var variance = Float64(0)
            for v in values:
                variance += (v-mean)**2
            var std = sqrt(variance/Float64(n))
            var bandwidth = .9*std*pow(Float64(n),Float64(-.2)) if std > 0 else 1.0
            var samples = List[Float64]()
            var density = List[Float64]()
            var peak = Float64(0)
            for j in range(_KDE_SAMPLES):
                var x = lo+(hi-lo)*Float64(j)/Float64(_KDE_SAMPLES-1)
                samples.append(x)
                var d = Float64(0)
                for v in values:
                    var u = (x-v)/bandwidth
                    d += exp(-.5*u*u)/sqrt(2*pi)
                d /= Float64(n)*bandwidth
                density.append(d)
                peak = max(peak,d)
            var vertices = List[Point]()
            if layer.mark == PLOT_VIOLIN:
                for j in range(_KDE_SAMPLES):
                    vertices.append(Point(Float32(Float64(g)+.32*density[j]/peak),Float32(samples[j])))
                for j in range(_KDE_SAMPLES-1,-1,-1):
                    vertices.append(Point(Float32(Float64(g)-.32*density[j]/peak),Float32(samples[j])))
            else:
                var base = Float32(len(groups)-1-g)
                vertices.append(Point(Float32(samples[0]),base))
                for j in range(_KDE_SAMPLES):
                    vertices.append(Point(Float32(samples[j]),base+Float32(_RIDGELINE_PEAK_HEIGHT*density[j]/peak)))
                vertices.append(Point(Float32(samples[_KDE_SAMPLES-1]),base))
            _emit(result,layer,data,ids,PlotGlyphKind.POLYGON,"density",vertices,layer.color)
    if layer.mark == PLOT_RIDGELINE:
        result.layout_x_min = Float32(low)
        result.layout_x_max = Float32(high)
        result.layout_y_min = 0
        result.layout_y_max = Float32(len(groups)-1)+Float32(_RIDGELINE_PEAK_HEIGHT)


def _stream_sample(data: PlotDataTable, field: String, row: Int, unit: Float64) -> Float64:
    if unit == 1:
        return Float64(data.float_field_at(field, row))
    return _scalar_value(data, field, row) / unit


def _stream(mut result: PlotSeries, layer: PlotLayer, data: PlotDataTable):
    var fields = _string_array(layer.series_fields_json)
    var n = data.row_count()
    # A subnormal Float32 stack can lose entire bands before projection.
    # Keep the unit for axis text and divide directly, even at Float64.MIN.
    var peak = Float64(0)
    for field in fields:
        for row in range(n):
            peak = max(peak, _scalar_value(data, field, row))
    # Below twice the smallest normal Float32, even half a peak can be subnormal.
    if peak > 0 and peak < 2.350988701644575e-38:
        result.layout_y_unit = peak
    var unit = result.layout_y_unit
    var running = List[Float64]()
    var maximum = Float64(0)
    for i in range(n):
        var total = Float64(0)
        for f in fields:
            total += _stream_sample(data, f, i, unit)
        maximum = max(maximum,total)
        running.append(-total/2)
    var bound = maximum*.55 if maximum > 0 else 1.0
    result.layout_y_min = -Float32(bound)
    result.layout_y_max = Float32(bound)
    for j in range(len(fields)):
        var top = List[Float64]()
        for i in range(n):
            top.append(running[i]+_stream_sample(data, fields[j], i, unit))
        for i in range(n-1):
            var vertices: List[Point] = [Point(Float32(i),Float32(top[i])),Point(Float32(i+1),Float32(top[i+1])),Point(Float32(i+1),Float32(running[i+1])),Point(Float32(i),Float32(running[i]))]
            _emit(result,layer,data,[i,i+1],PlotGlyphKind.POLYGON,fields[j],vertices,_color(j))
        running = top^


struct _ScalarVertex(ImplicitlyCopyable):
    var x: Float64
    var y: Float64
    var z: Float64
    def __init__(out self, x: Float64, y: Float64, z: Float64):
        self.x = x
        self.y = y
        self.z = z


def _interpolate(a: _ScalarVertex, b: _ScalarVertex, level: Float64) -> _ScalarVertex:
    var t = (level-a.z)/(b.z-a.z)
    return _ScalarVertex(a.x+t*(b.x-a.x),a.y+t*(b.y-a.y),level)


def _center_above(corners: List[_ScalarVertex], level: Float64) -> Bool:
    # Grow an exact expansion of sum(z) - 4*level. Each FastTwoSum keeps
    # the rounding error in a lower lane, from smallest to largest.
    var errors = SIMD[DType.float64, 4](0)
    var total = -4*level
    for i in range(4):
        var x = corners[i].z
        for j in range(i+1):
            var y = total if j == i else errors[j]
            if abs(x) < abs(y):
                x, y = y, x
            var high = x + y
            errors[j] = y - (high - x)
            x = high
        total = x
    # The most significant nonzero component determines the sign.
    if total != 0:
        return total > 0
    for i in range(4):
        if errors[3-i] != 0:
            return errors[3-i] > 0
    return False


def _regions(vertices: List[_ScalarVertex], level: Float64, above: Bool, center_above: Bool) -> List[List[_ScalarVertex]]:
    # Start outside so each retained boundary run has two crossing endpoints.
    var runs = List[List[_ScalarVertex]]()
    var start = -1
    for i in range(len(vertices)):
        if (vertices[i].z > level) != above:
            start = i
            break
    if start < 0:
        runs.append(vertices.copy())
        return runs^
    for offset in range(len(vertices)):
        var i = (start + offset) % len(vertices)
        var a = vertices[i]
        var b = vertices[(i+1) % len(vertices)]
        var inside = (b.z > level) == above
        if ((a.z > level) == above) != inside:
            if inside:
                runs.append(List[_ScalarVertex]())
            runs[len(runs)-1].append(_interpolate(a,b,level))
        if inside:
            runs[len(runs)-1].append(b)
    if len(runs) > 1 and center_above == above:
        var joined = List[_ScalarVertex]()
        for run in runs:
            joined.extend(run.copy())
        runs.clear()
        runs.append(joined^)
    return runs^


def _contour(mut result: PlotSeries, layer: PlotLayer, data: PlotDataTable):
    var xs = _unique(data,layer.x_field)
    var ys = _unique(data,layer.y_field)
    result.layout_x_min = xs[0]
    result.layout_x_max = xs[len(xs)-1]
    result.layout_y_min = ys[0]
    result.layout_y_max = ys[len(ys)-1]
    var grid = List[Int]()
    var lo = _scalar_value(data,layer.y2_field,0)
    var hi = lo
    for y in ys:
        for x in xs:
            for i in range(data.row_count()):
                if x == data.float_field_at(layer.x_field,i) and y == data.float_field_at(layer.y_field,i):
                    grid.append(i)
                    var z = _scalar_value(data,layer.y2_field,i)
                    lo = min(lo,z)
                    hi = max(hi,z)
    if hi == lo:
        return
    for gy in range(len(ys)-1):
        for gx in range(len(xs)-1):
            var corners: List[Int] = [grid[gy*len(xs)+gx],grid[gy*len(xs)+gx+1],grid[(gy+1)*len(xs)+gx+1],grid[(gy+1)*len(xs)+gx]]
            var vertices = List[_ScalarVertex]()
            var cell_lo = hi
            var cell_hi = lo
            var center = Float64(0)
            for i in corners:
                var z = _scalar_value(data,layer.y2_field,i)
                vertices.append(_ScalarVertex(Float64(data.float_field_at(layer.x_field,i)),Float64(data.float_field_at(layer.y_field,i)),z))
                cell_lo = min(cell_lo,z)
                cell_hi = max(cell_hi,z)
                center += z/4
            if layer.mark == PLOT_CONTOUR:
                for k in range(1,_CONTOUR_BANDS):
                    var level = _grid_boundary(lo,hi,k)
                    if cell_lo <= level and level < cell_hi:
                        # Only an interior saddle needs a topology decision.
                        # Preserve endpoint order and the walk at local minima.
                        var center_above = center > level
                        var a_high = vertices[0].z > level
                        var b_high = vertices[1].z > level
                        if (cell_lo < level and a_high != b_high
                            and a_high == (vertices[2].z > level)
                            and b_high == (vertices[3].z > level)):
                            center_above = _center_above(vertices,level)
                        for run in _regions(vertices,level,not center_above,center_above):
                            var a = run[0]
                            var b = run[len(run)-1]
                            var points: List[Point] = [Point(Float32(a.x),Float32(a.y)),Point(Float32(b.x),Float32(b.y))]
                            if points[0].x != points[1].x or points[0].y != points[1].y:
                                _emit(result,layer,data,corners,PlotGlyphKind.SEGMENT,String("level:",k),points,scalar_color(level,lo,hi),label=scalar_level_label(layer.y2_field,level))
            else:
                # Both cuts use the original corners. Reuse the upper cut's
                # decision for the next band, even after clipping.
                var center_above = True
                for k in range(_CONTOUR_BANDS):
                    var lower = _grid_boundary(lo,hi,k)
                    var upper = _grid_boundary(lo,hi,k+1)
                    var above = List[List[_ScalarVertex]]()
                    if cell_lo == cell_hi:
                        if cell_lo < lower or cell_lo > upper or (cell_lo == upper and k < _CONTOUR_BANDS-1):
                            continue
                        above.append(vertices.copy())
                    elif k == 0:
                        above.append(vertices.copy())
                    else:
                        above = _regions(vertices,lower,True,center_above)
                    # Keep the rounded walk at local extrema, including
                    # adjacent values embedded in a wider accepted grid.
                    center_above = center > upper
                    if cell_lo < upper and upper < cell_hi:
                        center_above = _center_above(vertices,upper)
                    for region in above:
                        for piece in _regions(region,upper,False,center_above):
                            var points = List[Point]()
                            var area = Float64(0)
                            for i in range(len(piece)):
                                var a = piece[i]
                                var b = piece[(i+1)%len(piece)]
                                area += a.x*b.y-b.x*a.y
                                points.append(Point(Float32(a.x),Float32(a.y)))
                            if abs(area) > 0:
                                # Normalize before averaging close, possibly uneven bounds.
                                var fraction = ((lower-lo)/(hi-lo) + (upper-lo)/(hi-lo))/2
                                _emit(result,layer,data,corners,PlotGlyphKind.POLYGON,String("band:",k),points,scalar_color(fraction,0,1),label=scalar_band_label(layer.y2_field,lower,upper,k==_CONTOUR_BANDS-1))
