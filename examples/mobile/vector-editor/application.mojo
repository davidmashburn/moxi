"""Portable native ink workspace. App state belongs to one document window."""
from compare_tools import SplitView
import navigation as nav
import gradient_tools as gradients
import texture_panel as textures
import selection_tools as slots
import mask_tools as masks
import effect_tools as fx
import pixel_tools as pixels
import pixel_wire
from moxi.pixel_tiles import PixelPlane
from moxi.zip_reader import has_zip_signature
from moxi.image_reader import is_image, read_image, MAX_IMAGE_BYTES
from moxi.host_pixels import BitmapPlacement, PixelPresenter
from moxi import app_host as h
from moxi import tool_icons as icons
from std.math import cos, sin
from moxi_vector.svg_style import PaintAlpha
from moxi_vector.svg_document import read_artwork
from moxi_vector.svg_markup import SVG_INPUT_BYTES
from moxi_vector.studio import MAX_PATH_KNOTS
from moxi_vector.guide import PathMeasure
from moxi_vector.fill import fill_valid
from moxi_vector.tilt import TiltNib, TiltState, tilt_nib
from moxi_vector.paint_match import Attribute, MatchSet, PaintReference
import match_panel as match_ui
from moxi_vector.drawing_extent import DrawingExtent
from moxi_vector.same_paint import SamePaintScan
from moxi_vector.arrange import Alignment, arrange, pick_key, MAX_ARRANGE
from moxi_vector.hit_probe import HitProbe
from moxi_vector.pick import InkSweep
import opacity_panel as op
import trim_panel as trim_ui
import cut_wire
import trim_wire
import profile_panel as profiles
import width_panel as wp
import dash_panel as dp
import contour_panel as contour
from moxi_vector.symmetry import Mirror, BrushImage, expand_gesture, MAX_SOURCE
import spokes
import symmetry_wire
import brush_favorites as favorites
from brush_favorites import TILT_PRESET, BLOB_PRESET
import response_panel as rp
import offset_wire
import corner_wire
import knife_panel as blade
import knife_wire
import point_corner_panel as pc
import points_panel as pts
import anchor_wire
import distort_panel as dist
import edge_panel as edges
import redraw_panel as rd
import simplify_panel as simple
import simplify_wire
from std.memory import OwnedPointer
import stamp_panel as stamp_ui
import along_panel as route_ui
import blend_panel as bp
from moxi_vector.blend import compatible
import style_panel as styles
from moxi_vector.appearance import capture_style
import swatches as sw
import sample_panel as sample_ui
import paint_panel as paint_ui
import paint_wire
import width_wire
from moxi_vector.widths import WIDTH_LIMIT, WidthEdit, Profile, WidthStamp
import stack_wire
from moxi_vector.stacking import Depth, STACK_LIMIT
import arrange_wire
import arrange_panel as ap
import path_panel as pp
import transform_wire
import palette_panel as palette_ui
import color_wire
import bucket_panel as bk
import builder_panel as bu
import builder_wire
import mix_panel as mix_ui
import boolean_wire
from moxi_vector.outline import OUTLINE_POINTS
from moxi_vector.nib import Nib
from moxi_vector.blob import blob_target, merge_blob
from moxi_vector.pencil import PencilClosure, PencilMode, pencil_path
import pencil_panel as pencil_ui
from moxi_vector.boolean import BooleanOp
import contour_wire
import path_wire
from moxi_vector.refit import smart_delete
from moxi_vector.reshape import Tangent, PathPatch
import recovery as log
import space_label as room
import replica
import transform
import mirror_panel as mp
import transform_panel as tp
from patterns import RepeatDraft
from trace_copy import TraceCopy
import base
import shortcuts
from moxi import host_documents as docs
from moxi import host_file_export as files
from moxi_vector.ring_detail import RingDetail
from moxi_vector.ink import AngleNib, BrushTip, InkSample, InkVertex, InkQuad, ink_quad, LiveInk
from moxi_vector.visibility import InkBounds, VisibilityCursor, paint_position
from moxi_vector.stacking import STACK_LIMIT
from moxi.compositing import BlendMode
from moxi_vector.studio import Studio, Mark, LayerStyle, MAX_LAYERS, PixelOrigin
from recent import RecentInk
from export_svg import Export, ExportIssue, MAX_SVG_BYTES
from moxi_vector.drawing_svg import has_drawing_metadata
from raster import Raster
from eraser import Eraser
import guides as guide_ui
from guides import Guides
from nodes import Nodes, GRIP_OFFSET, EDGE
import path_type as pt
import letter_tool as lt
from shape_tool import ShapeTool, SHAPE_FIRST, SHAPE_FILL, SHAPE_POLYGON, SHAPE_LAST, ARC_FIRST, ARC_REVERSE, SPIRAL, SPIRAL_LAST, ROUNDNESS, TWIST
from pen import Pen, PEN_BACK, PEN_CANCEL, PEN_CLOSE, PEN_FINISH, PEN_FILL, connect, draw_path, emit_path, anchors, HAIRLINE
from moxi_vector.pixel_guide import PixelGuide
from moxi_vector.path_selection import path_selection
from moxi_vector.bezier import BezierPath
import selection as choose
from moxi_vector.selection_set import Combine
from selection import Selection
from scale_tools import WIDTH_PX, HEIGHT_PX
from camera import parse_zoom, zoom_label, Camera, Projection, QUARTER, Contact, HistoryTap, UNDO_FINGERS, REDO_FINGERS
from std.time import perf_counter_ns

# A partial image ends on a whole mark or group. One oversized mark or
# transparency group is allowed to exceed this work target.
comptime PAINT_POINTS = 3072
comptime MAX_IDLE_POINTS = 32768
comptime INTERACTIVE_NS = 1_500_000
comptime IDLE_NS = 10_000_000
comptime CLOCK_STRIDE = 32
# Leave the entire late-correction window and its neighboring joins live.
# Splitting opaque display paths can change edge AA. Never split exports.
comptime LIVE_PREFIX_MARGIN = RingDetail.MARGIN
comptime LIVE_PREFIX_CHUNK = 256
comptime BATCH_THRESHOLD = LIVE_PREFIX_MARGIN + LIVE_PREFIX_CHUNK
comptime PRIMARY_IMAGE = 0
comptime AUXILIARY_IMAGE = 1
comptime OVERLAY_IMAGE = 2
comptime MERGE_BLOB = 591
comptime UPPER_CACHE_THRESHOLD = 1000
comptime UPPER_PROBE_LIMIT = 32768
comptime TO_PATH = 334
comptime OUTLINE_STROKE = 322
comptime DRAW_BEHIND = 359
comptime MIRROR = 321
comptime BEHIND = 306
comptime OPENRASTER = 100
comptime UNDO = 101
comptime REDO = 102
comptime EXPORT = 103
comptime SIZE = 104
comptime ERASE_WHOLE = 391
comptime ERASE_CUT = 392
comptime VIEW_OUTLINE = 416
comptime VIEW_ANGLE = 395
comptime TURN_LEFT = 396
comptime TURN_RIGHT = 397
comptime ERASE_SIZE = 393
comptime ERASE = 105
comptime VIEW_ZOOM = 1420
comptime ZOOM_FIELD = 1421
comptime ZOOM_SET = 1422
comptime ZOOM_ACTUAL = 1423
comptime ZOOM = 106
comptime EDIT = 107
comptime LAYER_BOTTOM = 405
comptime LAYER_LOWER = 406
comptime LAYER_RAISE = 407
comptime LAYER_TOP = 408
comptime RELEASE = 441
comptime LAYERS = 108
comptime NEW_LAYER = 109
comptime LAYER_DOWN = 110
comptime LAYER_UP = 111
comptime VISIBILITY = 112
comptime LOCK = 113
comptime OPACITY = 114
comptime BRUSHES = 115
comptime SMOOTH = 116
comptime POINTS = 117
comptime LASSO = 118
comptime FOCUS = 119
comptime PRESET = 120
comptime FILL_PRESET = 4
comptime PEN_PRESET = 5
comptime SHAPE_PRESET = 6
comptime PENCIL_PRESET = 8
comptime FILES = 130
comptime PNG = 131
comptime PNG_SCALE = 132
comptime EDITABLE = 133
comptime LIBRARY = 134
comptime IMPORT = 135
comptime COPY = 140
comptime INSERT_NODE = 142
comptime COLOR_WELL = 143
comptime SELECTION_WELL = 150
comptime APPLY_COLOR = 151
comptime BOX_SELECT = 152
comptime DELETE_SELECTION = 153
comptime DUPLICATE = 154
comptime MIRROR_X = 155
comptime MIRROR_Y = 156
comptime SNAP = 157
comptime PEN_COPY = 158
comptime SELECT_SAME = 169
comptime SWATCH = 200
comptime SWATCH_COUNT = 5
comptime CHROME = UInt32(0x1C1F29FF)
comptime PANEL = UInt32(0x343947FF)
comptime PAPER = UInt32(0xFFFFFFFF)
comptime ACCENT = UInt32(0xB8F3CBFF)


def pigment(i: Int) -> UInt32:
    if i == 1:
        return 0x3463D8FF
    if i == 2:
        return 0x138665FF
    if i == 3:
        return 0xD24E39FF
    if i == 4:
        return 0xE69D23FF
    return 0x202332FF


def layer_caption(name: String, limit: Int) -> String:
    # Keep the full UTF-8 name on the Layers control for assistive input.
    var text = String()
    var count = 0
    for c in name.codepoints():
        if count >= limit:
            text += "…"
            break
        var ch = String(c)
        if ord(ch) < 32:
            text += " "
        else:
            text += ch
        count += 1
    return text^


def color_name(i: Int) -> String:
    if i == 1:
        return "Blue"
    if i == 2:
        return "Jade"
    if i == 3:
        return "Red"
    if i == 4:
        return "Gold"
    return "Midnight"


@fieldwise_init
struct BrushPreset(ImplicitlyCopyable):
    var name: String
    var diameter: Float64
    var color: UInt32
    var smooth: Float64
    var tip: BrushTip
    var response: rp.Response


struct Page(ImplicitlyCopyable):
    var view: Projection
    var reflection: BrushImage
    var width: Float32
    var height: Float32
    var scale: Float32
    var x: Float32
    var y: Float32

    def __init__(out self):
        self.view = Projection()
        self.reflection = BrushImage.original()
        self.width = 0
        self.height = 0
        self.x = 0
        self.y = 0
        self.scale = 1

    def fit(mut self, mut camera: Camera, w: Float32, top: Float32, bottom: Float32):
        var available = max(Float32(1), bottom - top)
        if self.width == 0 and w > 1 and available > 1:
            self.width = w
            self.height = available
        self.scale = max(Float32(0.001), min(w / max(Float32(1), self.width), available / max(Float32(1), self.height)))
        self.scale = camera.page_scale(self.scale)
        camera.resize(w, top, bottom, self.width*self.scale, self.height*self.scale)
        self.x = camera.dx + (w - self.width * self.scale) / 2
        self.y = camera.dy + top + (available - self.height * self.scale) / 2

        self.view = Projection(camera.angle,w/2+camera.dx,(top+bottom)/2+camera.dy)

    def push(self, inverse: Bool = False):
        if self.view.angle != 0:
            var c = self.view.c
            var s = -self.view.s if inverse else self.view.s
            h.push_transform(c,s,-s,c,(1-c)*self.view.cx+s*self.view.cy,
                             (1-c)*self.view.cy-s*self.view.cx)

    def pop(self):
        if self.view.angle != 0:
            h.pop_transform()

    def contains(self, x: Float32, y: Float32) -> Bool:
        return (self.x <= self.view.inverse_x(x,y) < self.x+self.width*self.scale
                and self.y <= self.view.inverse_y(x,y) < self.y+self.height*self.scale)

    def sample(self, id: Int, x: Float32, y: Float32, pressure: Float32 = 1, time: Float64 = 0) -> InkSample:
        return InkSample(id, Float64((self.view.inverse_x(x,y)-self.x)/self.scale),
                         Float64((self.view.inverse_y(x,y)-self.y)/self.scale), Float64(pressure), time)

    def px(self, v: InkVertex) -> Float32:
        return self.x + self.scale * Float32(self.reflection.x(v.x,v.y))

    def py(self, v: InkVertex) -> Float32:
        return self.y + self.scale * Float32(self.reflection.y(v.x,v.y))

    def disc(self, v: InkVertex, color: UInt32):
        var d = Float32(v.width)*self.scale
        h.ellipse(self.px(v)-d/2, self.py(v)-d/2, d, d, color)

    def strip(self, q: InkQuad):
        h.path_move(self.px(q.a), self.py(q.a))
        h.path_line(self.px(q.b), self.py(q.b))
        h.path_line(self.px(q.c), self.py(q.c))
        h.path_line(self.px(q.d), self.py(q.d))
        h.path_close()

    def nib(self, v: InkVertex):
        # A single reflection reverses the strip contours. Their discs must
        # have the same winding so overlaps stay filled under nonzero paint.
        var reverse = self.reflection.reversed()
        h.path_disc(self.px(v),self.py(v),Float32(v.width)*self.scale/2,reverse)

    def draw(self, points: List[InkVertex], color: UInt32):
        var translucent = (color & 255) != 255
        if len(points) > 1 or translucent:
            h.path_begin()
            for i in range(1, len(points)):
                self.strip(ink_quad(points[i-1], points[i]))
            if translucent:
                for point in points:
                    self.nib(point)
                h.path_paint_rgba(color)
                return
            h.path_paint(color, 1, 0, 0, 0)
        for point in points:
            self.disc(point, color)

    def centerline(self, points: List[InkVertex], closed: Bool):
        var x = self.px(points[0])
        var y = self.py(points[0])
        h.path_begin()
        h.path_move(x,y)
        var moved = False
        for i in range(1,len(points)):
            var u = self.px(points[i])
            var v = self.py(points[i])
            h.path_line(u,v)
            moved = moved or x != u or y != v
        if closed:
            h.path_close()
        h.path_paint_rgba(0,HAIRLINE,1)
        if not moved:
            h.ellipse(x-1,y-1,2,2,HAIRLINE)

    def preview_stroke(self, points: List[InkVertex], color: UInt32, wire: Bool):
        if wire:
            self.centerline(points,False)
        else:
            self.draw_display(points,color)

    def draw_display(self, points: List[InkVertex], color: UInt32):
        # DISPLAY ONLY. PNG/export retain draw(). Match live-prefix promotion:
        # quads[q] joins points[q] to points[q+1]; strip batch then same discs.
        var n = len(points)
        if n <= BATCH_THRESHOLD or (color & 255) != 255:
            self.draw(points, color)
            return
        self.display_tail(points, color, 0)

    def display_tail(self, points: List[InkVertex], color: UInt32, start: Int, cap: Bool = True):
        var n = len(points)
        for first in range(start, n-1, LIVE_PREFIX_CHUNK):
            var stop = min(first+LIVE_PREFIX_CHUNK, n-1)
            h.path_begin()
            for q in range(first, stop):
                self.strip(ink_quad(points[q], points[q+1]))
            h.path_paint(color, 1, 0, 0, 0)
            for p in range(first, stop):
                self.disc(points[p], color)
        if cap:
            self.disc(points[n-1], color)

    def solid(self, points: List[InkVertex], color: UInt32):
        self.closed_polyline(points)
        h.path_paint_rgba(color)

    def closed_polyline(self, points: List[InkVertex]):
        h.path_begin()
        h.path_move(self.px(points[0]), self.py(points[0]))
        for i in range(1, len(points)):
            h.path_line(self.px(points[i]), self.py(points[i]))
        h.path_close()

    def preview_prefix(self, live: LiveInk, color: UInt32, first: Int, stop: Int):
        h.path_begin()
        for i in range(first, stop):
            self.strip(live.quads[i])
        h.path_paint(color, 1, 0, 0, 0)
        for i in range(first, stop):
            self.disc(live.points[i], color)

    def broad_contact(self, tip: Nib, p: InkVertex):
        var u = tip.point(p.width/2,0)
        var v = tip.point(0,p.width/2)
        var m = self.reflection
        rp.impression(self.px(p),self.py(p),
                      self.scale*Float32(m.vector_x(u.x,u.y)),self.scale*Float32(m.vector_y(u.x,u.y)),
                      self.scale*Float32(m.vector_x(v.x,v.y)),self.scale*Float32(m.vector_y(v.x,v.y)))

    def broad_preview(self, points: List[InkVertex], color: UInt32, tip: Nib,
                      predicted: List[InkVertex] = List[InkVertex]()):
        if not len(points):
            return
        h.path_begin()
        var last = points[0]
        self.broad_contact(tip,last)
        for i in range(1,len(points)):
            var p = points[i]
            self.strip(tip.strip(last,p))
            self.broad_contact(tip,p)
            last = p
        for p in predicted:
            self.strip(tip.strip(last,p))
            self.broad_contact(tip,p)
            last = p
        h.path_paint_rgba(color)

    def preview(self, live: LiveInk, color: UInt32, filled: Bool, start: Int = 0):
        if filled and len(live.points) >= 3:
            self.solid(live.points, color)
            return
        # Keep the same batch boundaries on cache refusal or while earlier
        # marks are refining. Only the mutable tail includes predictions.
        var offset = start
        if not filled and len(live.points) > BATCH_THRESHOLD and (color & 255) == 255:
            while offset < len(live.quads):
                var stop = min(offset+LIVE_PREFIX_CHUNK, len(live.quads))
                self.preview_prefix(live, color, offset, stop)
                offset = stop
            self.disc(live.points[offset], color)
            offset += 1
        h.path_begin()
        for i in range(offset, len(live.quads)):
            self.strip(live.quads[i])
        for q in live.predicted_quads:
            self.strip(q)
        if (color & 255) != 255:
            for point in live.points:
                self.nib(point)
            for point in live.predicted_points:
                self.nib(point)
            h.path_paint_rgba(color)
            return
        h.path_paint(color, 1, 0, 0, 0)
        for i in range(offset, len(live.points)):
            self.disc(live.points[i], color)
        for point in live.predicted_points:
            self.disc(point, color)


@fieldwise_init
struct InkPrefix(ImplicitlyCopyable):
    # A closed image containing all previous marks and the stable part of
    # exactly one freehand stroke. A nonnegative slot means the stroke ended.
    var epoch: UInt64
    var revision: UInt64
    var image: Int
    var layer: Int
    var slot: Int
    var points: Int
    var expected: Int


struct App(h.HostedApp, docs.HostedDocuments):
    @staticmethod
    def import_kind(prefix: Span[UInt8, _], size: Int) -> Int:
        if has_zip_signature(prefix):
            return docs.IMPORT_EDITABLE if size <= MAX_IMAGE_BYTES else docs.IMPORT_TOO_LARGE
        if is_image(prefix):
            return docs.IMPORT_IMAGE if size <= MAX_IMAGE_BYTES else docs.IMPORT_TOO_LARGE
        if size > MAX_SVG_BYTES:
            return docs.IMPORT_TOO_LARGE
        if has_drawing_metadata(prefix):
            return docs.IMPORT_EDITABLE
        if size > SVG_INPUT_BYTES:
            return docs.IMPORT_TOO_LARGE
        return docs.IMPORT_PATHS

    @staticmethod
    def import_image(context: docs.DocumentTransfer) -> Int32:
        try:
            base.stage_image(context)
            return 1
        except:
            return 0

    def image_budget(self) -> Int:
        if (not self.showing_layers or self.busy() or self.camera.navigating
                or self.export_job.active() or self.raster.active()
                or not self.journal.writable() or len(self.studio.layers) >= MAX_LAYERS):
            return 0
        return max(0,self.studio.pixel_budget-self.studio.pixel_bytes())

    @staticmethod
    def prepare_image(context: docs.DocumentTransfer, budget: Int) raises -> docs.PreparedImage:
        var plane = read_image(base.DrawingReader(context),budget)
        # Only the committing window knows the final layer index.
        var record = pixel_wire.place(plane,1)
        return docs.PreparedImage(plane^,record^)

    def place_image(mut self, var image: docs.PreparedImage) -> Int32:
        var available = self.image_budget()
        if not available or image.plane.payload_bytes() > available:
            return 0
        if not self.journal.admit(len(image.record)):
            return 0
        try:
            self.journal.header(self.page.width,self.page.height)
            if not self.journal.writable():
                return 0
            image.record[2] = UInt8(len(self.studio.layers))
            var plane = PixelPlane(1,1,0)
            var record = List[UInt8]()
            swap(plane,image.plane)
            swap(record,image.record)
            self.studio.place_pixels(plane^)
            self.journal.write(record^)
            self.layer_epoch += 1
            self.showing_layers = False
            self.eraser.selected = False
            self.status = "Moxi Ink"
            return 1
        except error:
            self.status = String(error)
            return 0

    @staticmethod
    def import_paths(context: docs.DocumentTransfer) -> Int32:
        try:
            var stage = read_artwork(base.DrawingReader(context),PaintAlpha.NEAREST)
            if not (stage.width >= 1 and stage.width <= base.MAX_PAGE
                    and stage.height >= 1 and stage.height <= base.MAX_PAGE):
                return 0
            stage.width = Float64(Float32(stage.width))
            stage.height = Float64(Float32(stage.height))
            var copy = base.CopyCursor()
            while not copy.advance(stage.studio, stage.width, stage.height, context):
                pass
            return 1
        except:
            return 0


    @staticmethod
    def import_drawing(context: docs.DocumentTransfer) -> Int32:
        try:
            base.stage(context)
            return 1
        except:
            return 0

    def drawing_copy(mut self, context: docs.DocumentTransfer, first: Bool) -> Int32:
        if first:
            self.copy_cursor = base.CopyCursor()
        try:
            var done = self.copy_cursor.advance(
                self.studio, Float64(self.page.width), Float64(self.page.height), context)
            return docs.COPY_DONE if done else docs.COPY_MORE
        except:
            return docs.COPY_FAILED

    var copy_cursor: base.CopyCursor
    var pixel: pixels.PixelTools
    var studio: Studio
    var page: Page
    var selection: Selection
    var tracing: Optional[TraceCopy]
    var match_tolerance: Int
    var match_weight_steps: Int
    var combination: Optional[MatchSet]
    var choosing_match: Bool
    var matching: Optional[SamePaintScan]
    var opacity_draft: Int
    var mode_draft: BlendMode
    var contour_draft: Optional[contour.ContourPanel]
    var knife: Optional[blade.KnifePanel]
    var anchors_draft: Optional[OwnedPointer[pts.PointsPanel]]
    var redraw: Optional[OwnedPointer[rd.RedrawPanel]]
    var simplify_draft: Optional[simple.SimplifyPanel]
    var cycling: Optional[HitProbe]
    var palette: Optional[OwnedPointer[palette_ui.PalettePanel]]
    var bucket: Optional[OwnedPointer[bk.BucketPanel]]
    var builder: Optional[bu.Builder]
    var mixing: Optional[mix_ui.MixPanel]
    # Large previews own a Studio only while their panel is open.
    var stamps: Optional[OwnedPointer[stamp_ui.StampPanel]]
    var stamp_slot: Int
    var along: Optional[OwnedPointer[route_ui.AlongPanel]]
    var blending: Optional[OwnedPointer[bp.BlendPanel]]
    var sampler: Optional[OwnedPointer[sample_ui.Sampler]]
    var paint_draft: Optional[paint_ui.PaintPanel]
    var width_stamp: WidthStamp
    var width_draft: Optional[wp.WidthPanel]
    var transform_draft: Optional[OwnedPointer[tp.TransformPanel]]
    var last_transform: Optional[tp.LastTransform]
    # A repeat owns a private staging Studio only while creating the copies.
    var repeating: Optional[OwnedPointer[RepeatDraft]]
    var focused: Bool
    var outlines: Bool
    var outline_cache: Bool
    var contacts: h.ActiveContacts
    var hand: nav.Hand
    var extent: OwnedPointer[DrawingExtent]
    var zoom_editing: Bool
    var zoom_text: String
    var showing_layers: Bool
    var showing_brushes: Bool
    var tilt: TiltState
    var tune_page: rp.TunePage
    var tuning: Bool
    var favorites: favorites.Favorites
    var presets: List[BrushPreset]
    var behind: Bool
    var mirror: Mirror
    var merge_blobs: Bool
    var uncached_blob: Int
    var sketch_shapes: Bool
    var pencil: PencilClosure
    var rays: spokes.Spokes
    var preset: Int
    var stylus: Bool
    var pointer: Int
    var status: String
    var recent: RecentInk
    var prefix: InkPrefix
    var live_prefix_from: Int
    var split_preview: Bool
    var batch_dirty: Bool
    var layer_epoch: UInt64
    var viewport: InkBounds
    var pending_epoch: UInt64
    var cache_upper: Bool
    var overlay_start: Int
    var paint_deadline: Int
    var interactive_paint: Bool
    var pending_from: Int
    var pending_total: Int
    var journal: log.Recovery
    var eraser: Eraser
    var guides: Guides
    var release_requested: Bool
    var selection_color: UInt32
    var nodes: Nodes
    var pen: Pen
    var path_type: Optional[OwnedPointer[pt.PathType]]
    var shape: ShapeTool
    var export_job: Export
    var raster: Raster
    var file_menu: Bool
    var camera: Camera
    var history_tap: HistoryTap
    var paper_top: Float32
    var layers_left: Float32
    var layers_right: Float32
    var layers_top: Float32
    var paper_bottom: Float32
    var wide_tune: Bool
    var compact_brushes: Bool

    def __init__(out self) raises:
        self.mode_draft = BlendMode.NORMAL
        self.stamp_slot = 0
        self.stamps = None
        self.opacity_draft = 0
        self.selection = Selection()
        self.contour_draft = None
        self.bucket = None
        self.builder = None
        self.palette = None
        self.mixing = None
        self.knife = None
        self.anchors_draft = None
        self.redraw = None
        self.simplify_draft = None
        self.cycling = None
        self.along = None
        self.blending = None
        self.sampler = None
        self.paint_draft = None
        self.width_stamp = WidthStamp()
        self.width_draft = None
        self.tracing = None
        self.match_tolerance = 0
        self.combination = None
        self.match_weight_steps = 0
        self.choosing_match = False
        self.matching = None
        self.transform_draft = None
        self.last_transform = None
        self.repeating = None
        self.focused = False
        self.outlines = False
        self.outline_cache = False
        self.showing_layers = False
        self.showing_brushes = False
        self.behind = False
        self.mirror = Mirror.OFF
        self.merge_blobs = False
        self.uncached_blob = -1
        self.sketch_shapes = False
        self.pencil = PencilClosure.disabled()
        self.rays = spokes.Spokes()
        self.preset = 0
        self.tilt = TiltState()
        self.tuning = False
        self.favorites = favorites.Favorites()
        self.presets = List[BrushPreset]()
        self.presets.append(BrushPreset("Ink", 6, pigment(0), 0, BrushTip.ROUND, rp.Response()))
        self.presets.append(BrushPreset("Sketch", 2, pigment(1), 0.4, BrushTip.ROUND, rp.Response()))
        self.presets.append(BrushPreset("Taper", 12, pigment(0), 0.75, BrushTip.TAPER, rp.Response()))
        self.presets.append(BrushPreset("Angle", 22, pigment(0), 0.5, BrushTip.ANGLED, rp.Response(angled=True)))
        self.presets.append(BrushPreset("Fill", 22, pigment(4), 0.4, BrushTip.ROUND, rp.Response()))
        self.presets.append(BrushPreset("Pen", 3, pigment(0), 0, BrushTip.ROUND, rp.Response()))
        self.presets.append(BrushPreset("Shape", 3, pigment(4), 0, BrushTip.ROUND, rp.Response()))
        self.presets.append(BrushPreset("Tilt", 22, pigment(0), 0.5, BrushTip.ANGLED, rp.Response()))
        self.presets.append(BrushPreset("Pencil", 3, pigment(0), 0.5, BrushTip.ROUND, rp.Response()))
        self.presets.append(BrushPreset("Blob", 22, pigment(0), 0, BrushTip.ROUND, rp.Response()))
        self.path_type = None
        self.shape = ShapeTool()
        self.pen = Pen()
        self.copy_cursor = base.CopyCursor()
        self.export_job = Export()
        self.raster = Raster()
        self.file_menu = False
        self.eraser = Eraser()
        self.guides = Guides()
        self.release_requested = False
        self.nodes = Nodes()
        self.camera = Camera()
        self.extent = OwnedPointer(DrawingExtent())
        self.zoom_editing = False
        self.zoom_text = String()
        self.contacts = h.ActiveContacts()
        self.hand = nav.Hand()
        self.history_tap = HistoryTap()
        self.paper_top = 0
        self.layers_left = 0
        self.layers_right = 0
        self.layers_top = 0
        self.paper_bottom = 0
        self.wide_tune = False
        self.tune_page = rp.TunePage.BASIC
        self.compact_brushes = False
        self.recent = RecentInk(0, -1, 0, 0)
        self.prefix = InkPrefix(0, 0, 0, 0, -1, 0, 0)
        self.live_prefix_from = 0
        self.split_preview = False
        self.batch_dirty = False
        self.layer_epoch = 1
        self.pending_epoch = 0
        self.cache_upper = False
        self.overlay_start = 0
        self.viewport = InkBounds.uncullable()
        self.paint_deadline = 0
        self.interactive_paint = False
        self.pending_from = 0
        self.pending_total = 0
        self.journal = log.Recovery()
        self.pixel = pixels.PixelTools()
        self.studio = Studio()
        self.selection_color = 0
        self.page = Page()
        self.stylus = False
        self.pointer = 0
        self.status = "Moxi Ink"

    def advance_pixel_job(mut self) -> Bool:
        try:
            var previous = self.studio.current_layer
            if self.pixel.job.value()[].advance(self.studio,self.journal,self.pixel.marquee,INTERACTIVE_NS,self.viewport):
                if self.pixel.job.value()[].saved and self.journal.admission == log.ADMITTED and self.journal.writable():
                    var slot = self.pixel.job.value()[].saved.value().slot
                    self.status = String("Stored selection " if self.studio.selections.occupied(slot)
                                         else "Cleared selection ",slot+1)
                # Mask strokes already damage just the touched tiles.
                if self.pixel.job.value()[].filters or (
                        self.pixel.job.value()[].mask and self.pixel.mask_layer < 0):
                    self.layer_epoch += 1
                if previous != self.studio.current_layer:
                    self.layer_epoch += 1
                    self.pixel.close()
                    self.eraser.selected = False
                    self.status = "Copied to a new pixel layer"
                self.pixel.job = None
            elif not self.pixel.job.value()[].ready or self.pixel.job.value()[].reading_input():
                return True
        except error:
            self.pixel.abort(self.studio)
            self.status = String(error)
        return False

    def frame(mut self, width: Float32, height: Float32, top_inset: Float32,
              bottom_inset: Float32, dt: Float32) -> Bool:
        h.begin(CHROME)
        h.set_canvas_captures_pan(True)
        h.enable_ink(True)
        var top = top_inset - 50 if self.focused else top_inset + 6
        var bottom = height - bottom_inset - Float32(0 if self.focused else 60)
        var loading = self.journal.status == log.WAITING
        var keep_loading = self.journal.refresh(self.studio)
        var painting = self.on_pixels()
        if painting:
            if self.pixel.mask_layer >= 0:
                var layer = self.studio.current_layer
                if (layer != self.pixel.mask_layer or not self.studio.pixel_editable(layer)
                        or not self.studio.planes[self.studio.layers[layer].plane].mask.enabled):
                    self.pixel.close()
            if self.studio.layers[self.studio.current_layer].style.alpha_locked:
                self.eraser.selected = False
            self.nodes.selected = False
            self.selection.enabled = False
            self.showing_brushes = False
        else:
            self.pixel.close()
        if not self.journal.writable() and self.busy():
            self.path_type = None
            # A queued write may fail while a second gesture is in progress.
            # Roll back the preview, leaving the last completed edit exportable.
            self.cancel()
        if self.pixel.tips:
            try:
                if self.pixel.spray_frame(self.studio):
                    keep_loading = True
            except error:
                self.pixel.abort(self.studio)
                self.status = String(error)
        if self.pixel.quick_pending():
            var preparing = self.pixel.quick.value()[].preparing()
            try:
                if not self.pixel.advance_quick(INTERACTIVE_NS):
                    keep_loading = True
            except error:
                if preparing:
                    self.pixel.close()
                self.status = String(error)
        # Adjustment previews need this frame's camera bounds, calculated below.
        var defer_effect = self.pixel.job and self.pixel.job.value()[].previewing_effect()
        if self.pixel.job and not defer_effect:
            keep_loading = self.advance_pixel_job() or keep_loading
        if loading:
            # Undo followed by append can replace a prefix at equal count.
            self.layer_epoch += 1
            if self.journal.has_header:
                self.page.width = self.journal.page_width
                self.page.height = self.journal.page_height
        if self.repeating:
            self.advance_repeat()
            keep_loading = keep_loading or Bool(self.repeating)
        if self.tracing:
            self.advance_trace()
            keep_loading = keep_loading or Bool(self.tracing)
        if self.stamps:
            self.stamps.value()[].refresh()
        if self.simplify_draft and self.simplify_draft.value().pending():
            try:
                if self.simplify_draft.value().advance(self.studio):
                    self.refresh_path_preview()
                else:
                    keep_loading = True
            except:
                self.cancel()
                self.status = "Cannot simplify this path"
        if self.palette and not self.palette.value()[].mapping.ready():
            try:
                self.studio.scan_palette(self.selection.result.slots,self.palette.value()[].mapping)
                keep_loading = keep_loading or not self.palette.value()[].mapping.ready()
            except:
                self.palette = None
                self.status = "Choose up to 32 colors"
        if self.cycling:
            self.advance_cycle()
            keep_loading = keep_loading or Bool(self.cycling)
        if self.sampler and self.sampler.value()[].probe:
            self.advance_sample()
            keep_loading = keep_loading or (Bool(self.sampler) and Bool(self.sampler.value()[].probe))
        if self.matching:
            self.advance_match()
            keep_loading = keep_loading or Bool(self.matching)
        var selecting = self.selection.advance(self.studio)
        if self.eraser.advance(self.studio):
            self.finish_erase()
            self.layer_epoch += 1
        elif self.eraser.failed:
            self.status = "Erase cancelled · Try a shorter stroke"
            self.eraser.failed = False
        elif self.eraser.pending:
            selecting = selecting or self.eraser.pending.value().queued > 0
        if self.release_requested:
            self.trim()
        var old = self.page
        if not self.showing_layers or self.zoom_editing:
            self.camera.turning = False
        self.hand.layout(self.camera,width,top+50,bottom)
        self.paper_top = top+50
        self.paper_bottom = bottom
        self.wide_tune = width-16 >= 470 and bottom-self.paper_top < 286
        self.compact_brushes = width-16 < 72*Float32(len(self.presets))
        self.page.fit(self.camera, width, self.paper_top, bottom)
        var page = self.page
        if page.x != old.x or page.y != old.y or page.scale != old.scale or page.view.angle != old.view.angle:
            self.layer_epoch += 1
            # A grab delta cannot span two different screen-to-page maps.
            if self.pixel.job:
                self.pixel.job.value()[].comparison.cancel_drag()
                if self.pixel.job.value()[].picker:
                    self.pixel.job.value()[].picker.value().cancel()
            if self.pixel.job and self.pixel.job.value()[].dragging_handle():
                ref settings = self.pixel.job.value()[].resample.value()
                settings.handles.dragging = False
                settings.grips.dragging = False
            # These previews live entirely in page coordinates.
            if self.anchors_draft:
                if self.anchors_draft.value()[].cancel_drag(self.studio):
                    self.refresh_path_preview()
            elif not self.pixel.job and not self.along and not self.blending and not self.stamps and not (self.redraw and
                    (self.redraw.value()[].edges or (self.redraw.value()[].corners and not self.redraw.value()[].active))):
                self.cancel()
        if self.studio.active:
            self.refresh_rings()
        # The inverse viewport is a rotated rectangle. Use its enclosing
        # bounds for the visibility index and the screen clip for exact edges.
        var low_x = Float32(0)
        var low_y = self.paper_top
        var high_x = width
        var high_y = bottom
        if page.view.angle != 0:
            var x = page.view.inverse_x(width/2,(self.paper_top+bottom)/2)
            var y = page.view.inverse_y(width/2,(self.paper_top+bottom)/2)
            var rx = (abs(page.view.c)*width+abs(page.view.s)*(bottom-self.paper_top))/2
            var ry = (abs(page.view.s)*width+abs(page.view.c)*(bottom-self.paper_top))/2
            low_x = x-rx-1
            low_y = y-ry-1
            high_x = x+rx+1
            high_y = y+ry+1
        var min_x = max(low_x, page.x)
        var min_y = max(low_y, page.y)
        var w = min(high_x, page.x+page.width*page.scale)-min_x
        var ht = min(high_y, page.y+page.height*page.scale)-min_y
        if w > 0 and ht > 0:
            self.viewport = InkBounds(Float64((min_x-page.x)/page.scale),Float64((min_y-page.y)/page.scale),
                                      Float64((min_x+w-page.x)/page.scale),Float64((min_y+ht-page.y)/page.scale))
        else:
            self.viewport = InkBounds.empty()
        if defer_effect and self.pixel.job:
            keep_loading = self.advance_pixel_job() or keep_loading
        if w > 0 and ht > 0:
            if page.view.angle != 0:
                h.clip(0,self.paper_top,width,bottom-self.paper_top,0)
                page.push()
            h.rect(min_x, min_y, w, ht, 0, PAPER)
            h.clip(min_x, min_y, w, ht, 0)
            # An unfinished replay may still undo or replace any earlier mark.
            # Wait for its final revision before constructing the first image.
            if self.journal.status != log.WAITING:
                self.guides.draw_grid(self.viewport,page.x,page.y,page.scale)
                # Keep the display paper and grid out of the blend backdrop.
                var isolated = self.has_blend(0) or (self.opacity_draft and self.mode_draft != BlendMode.NORMAL)
                if isolated:
                    h.begin_ink_opacity(100)
                self.paint(dt)
                if isolated:
                    h.end_ink_opacity()
                if painting and self.pixel.job and self.pixel.job.value()[].comparison.split():
                    var view = self.pixel.job.value()[].comparison.view()
                    var sx = min_x if view.horizontal else min_x+w*view.fraction
                    var sy = min_y+ht*view.fraction if view.horizontal else min_y
                    var ex = min_x+w if view.horizontal else sx
                    var ey = sy if view.horizontal else min_y+ht
                    h.line(sx,sy,ex,ey,3,CHROME)
                    h.line(sx,sy,ex,ey,1,PAPER)
                if painting:
                    self.hand.draw_grid(self.viewport,page.x,page.y,page.scale)
                if self.preset == PENCIL_PRESET and self.studio.active and self.pencil.target(self.studio.live.points):
                    var start = self.studio.live.points[0]
                    pencil_ui.target(page.px(start),page.py(start),self.pencil.radius,
                              self.pencil.near(self.studio.live.points,Float64(page.scale)))
                self.guides.draw_lines(self.viewport,page.x,page.y,page.scale)
                if (not painting and self.width_brush() and not self.nodes.selected and not self.eraser.selected
                        and not self.selection.enabled and not self.sampler):
                    self.guides.draw_axis(self.viewport,page.x,page.y,page.scale,self.studio.active)
                if painting and self.pixel.mirroring() and not self.showing_layers and not self.sampler:
                    self.pixel.mirror.rays.guides(self.pixel.mirror.mode,page.x,page.y,page.scale,page.width,page.height)
                if (not painting and self.mirror != Mirror.OFF and not self.nodes.selected and not self.eraser.selected
                        and self.preset != PEN_PRESET and self.preset != SHAPE_PRESET and not self.sampler):
                    self.rays.guides(self.mirror,page.x,page.y,page.scale,page.width,page.height)
            if self.eraser.active:
                if self.eraser.cutting:
                    page.draw(self.eraser.trail,0xF06E454D)
                var r = Float32(self.eraser.radius)*page.scale
                var x = page.x+Float32(self.eraser.point.x)*page.scale-r
                var y = page.y+Float32(self.eraser.point.y)*page.scale-r
                h.stroke_ellipse(x, y, 2*r, 2*r, 3, PAPER)
                h.stroke_ellipse(x, y, 2*r, 2*r, 1, CHROME)
            if self.pen.draft.count():
                anchors(self.pen.draft,self.pen.draft.count()-1,page.x,page.y,page.scale,drafting=True)
            if self.path_type:
                self.path_type.value()[].overlay(page.x,page.y,page.scale)
            elif self.transform_draft:
                self.transform_draft.value()[].overlay(self.studio, page.x, page.y, page.scale)
            elif self.paint_draft and not self.sampler:
                var offset = self.studio.offset(self.paint_draft.value().slot)
                self.paint_draft.value().overlay(page.x+page.scale*Float32(offset.x),
                                                 page.y+page.scale*Float32(offset.y),page.scale)
            elif self.contour_draft:
                var offset = self.studio.offset(self.contour_draft.value().slot)
                self.contour_draft.value().overlay(self.studio,page.x+page.scale*Float32(offset.x),
                                                   page.y+page.scale*Float32(offset.y),page.scale)
            elif self.knife:
                var offset = self.studio.offset(self.knife.value().slot)
                var local = page
                local.x += page.scale*Float32(offset.x)
                local.y += page.scale*Float32(offset.y)
                ref knife = self.knife.value()
                if knife.erasing and knife.active:
                    var trail = knife.footprint(knife.trail,Float64(page.scale))
                    if knife.tip.roundness < 100:
                        local.broad_preview(trail,0xDE216E90,knife.tip.nib())
                    else:
                        local.draw(trail,0xDE216E90)
                else:
                    knife.overlay(local.x,local.y,page.scale)
            elif self.anchors_draft:
                var offset = self.studio.offset(self.anchors_draft.value()[].slot)
                self.anchors_draft.value()[].overlay(page.x+page.scale*Float32(offset.x),
                                                   page.y+page.scale*Float32(offset.y),page.scale)
            elif self.redraw:
                if self.redraw.value()[].corners:
                    # A grip can move off the sheet. Keep it visible in the
                    # surrounding workspace, under the same view rotation.
                    h.pop_clip()
                    h.clip(low_x,low_y,high_x-low_x,high_y-low_y,0)
                var offset = self.studio.offset(self.redraw.value()[].slot)
                self.redraw.value()[].overlay(self.studio,page.x+page.scale*Float32(offset.x),
                                            page.y+page.scale*Float32(offset.y),page.scale)
            elif self.simplify_draft:
                var offset = self.studio.offset(self.simplify_draft.value().slot)
                self.simplify_draft.value().overlay(self.studio,page.x+page.scale*Float32(offset.x),
                                                    page.y+page.scale*Float32(offset.y),page.scale)
            elif self.width_draft:
                var offset = self.studio.offset(self.width_draft.value().edit.slot)
                self.width_draft.value().overlay(page.x+page.scale*Float32(offset.x),
                                                 page.y+page.scale*Float32(offset.y),page.scale,
                                                 self.studio.marks[self.width_draft.value().edit.slot].points)
            elif self.bucket:
                self.bucket.value()[].overlay(page.x,page.y,page.scale)
            elif self.builder:
                self.builder.value().overlay(page.x,page.y,page.scale)
            elif self.stamps:
                self.stamps.value()[].overlay(page.x,page.y,page.scale)
            elif self.selection.enabled and not self.along and not self.blending and not self.mixing and not self.palette:
                self.selection.overlay(self.studio, page.x, page.y, page.scale)
            elif self.nodes.slot >= 0 and not self.along and not self.path_type and not self.palette and not self.width_draft and not self.paint_draft and not self.simplify_draft and not self.contour_draft:
                self.handles(min_x+w)
            if self.pixel.quick:
                try:
                    self.pixel.quick_overlay(page.x,page.y,page.scale,self.viewport.x0,self.viewport.y0,
                                             self.viewport.x1,self.viewport.y1)
                except error:
                    self.status = String(error)
            elif painting:
                var hide_selection = self.pixel.job and (self.pixel.job.value()[].trace or self.pixel.job.value()[].guided)
                var edging = self.pixel.job and self.pixel.job.value()[].edges
                if edging:
                    if self.pixel.job.value()[].ready:
                        ref draft = self.pixel.job.value()[].edges.value()
                        draft.displayed = not pixels.display_mask(draft.preview,draft.region,
                            page.x,page.y,page.scale,self.viewport.x0,self.viewport.y0,
                            self.viewport.x1,self.viewport.y1)
                        if not draft.displayed:
                            keep_loading = True
                elif not hide_selection and self.journal.status != log.WAITING and self.pixel.marquee.show_mask(
                        page.x,page.y,page.scale,self.viewport.x0,self.viewport.y0,
                        self.viewport.x1,self.viewport.y1):
                    keep_loading = True
                if self.pixel.job and self.pixel.job.value()[].showing_handles():
                    ref spec = self.pixel.job.value()[].resample.value()
                    ref layer = self.studio.layers[self.studio.pixel_target]
                    var px = page.x+Float32(layer.origin.x)*page.scale
                    var py = page.y+Float32(layer.origin.y)*page.scale
                    if spec.grips.enabled:
                        ref source = self.studio.planes[layer.plane]
                        spec.grips.overlay(px,py,page.scale,source.width,source.height,
                            spec.target_width,spec.target_height,min_x,min_y,min_x+w,min_y+ht,PAPER,CHROME,ACCENT)
                    else:
                        spec.handles.overlay(px,py,page.scale,PAPER,CHROME,ACCENT)
                self.pixel.clone.overlay(page.x,page.y,page.scale,
                    self.studio.pixel_target >= 0 and self.pixel.stroke.cloning,PAPER,CHROME)
                if not edging and not hide_selection:
                    self.pixel.marquee.overlay(page.x,page.y,page.scale,PAPER,CHROME)
                if ((self.pixel.choosing_seed and self.pixel.bucket and self.pixel.gradient.kind == gradients.GRADIENT
                        and not self.pixel.marquee.picking_color()) or (self.pixel.job and
                        self.pixel.job.value()[].gradient and not self.pixel.job.value()[].writer)):
                    self.pixel.gradient.overlay(page.x,page.y,page.scale,PAPER,CHROME,self.studio.color)
            if self.pen.active or self.shape.active or self.nodes.active:
                self.guides.overlay(page.x, page.y, page.scale)
            h.pop_clip()
            if page.view.angle != 0:
                page.pop()
                h.pop_clip()
        if self.raster.active():
            self.paint_strip()
        var exporting = self.export_job.advance(self.studio)
        var result = files.hosted_file_export_status()
        if result == files.FILE_EXPORT_SAVED:
            self.status = "Saved"
        elif result == files.FILE_EXPORT_CANCELLED:
            self.status = "Moxi Ink"
        elif result == files.FILE_EXPORT_FAILED:
            if self.export_job.issue == ExportIssue.EDITABLE:
                self.status = "Editable SVG unavailable · Try Plain SVG"
            elif self.export_job.issue == ExportIssue.OPENRASTER:
                self.status = self.export_job.detail.copy()
            elif self.export_job.issue == ExportIssue.TOO_LARGE:
                self.status = "SVG over 256 MiB · Try PNG"
            else:
                self.status = "Export failed · Check storage"
            self.export_job.issue = ExportIssue.NONE
        if result >= files.FILE_EXPORT_SAVED:
            files.acknowledge_hosted_file_export()
        if self.hand.active:
            self.hand.preview(self.camera,PAPER,CHROME)
            self.hand.controls(Bool(self.camera.previous),painting,self.contacts.active(),page.scale,width,top,bottom,CHROME,PANEL,PAPER,ACCENT)
            h.end()
            return keep_loading or selecting or exporting or self.pending_total > 0
        var idle = not self.busy() and not self.camera.navigating and self.journal.status != log.WAITING
        if self.pixel.quick:
            self.quick_controls(width,top,bottom,idle and not self.pixel.quick_pending())
            h.end()
            return keep_loading or exporting or self.pending_total > 0
        if self.path_type and self.path_type.value()[].tool.editing:
            shortcuts.publish(1 << (shortcuts.KEY_ESCAPE-1))
            self.path_type.value()[].tool.editor(width,top,PANEL,PAPER,ACCENT,CHROME)
            h.end()
            return keep_loading or exporting or self.pending_total > 0
        if self.shape.letters.editing:
            shortcuts.publish(1 << (shortcuts.KEY_ESCAPE-1))
            self.shape.letters.editor(width,top,PANEL,PAPER,ACCENT,CHROME)
            h.end()
            return keep_loading or exporting or self.pending_total > 0
        if self.guides.placing:
            shortcuts.publish(1 << (shortcuts.KEY_ESCAPE-1))
            var prompt = self.guides.placement_prompt()
            h.text(1,12,top,width-110,44,prompt,15,weight=h.WEIGHT_BOLD,color=PAPER)
            h.button(guide_ui.CANCEL_POINT,width-90,top,82,44,"Cancel","",h.STYLE_TOOL,PANEL,PAPER,14)
            h.end()
            return keep_loading or exporting or self.pending_total > 0
        var keys = Int(shortcuts.ALL) if idle else 0
        if painting:
            keys &= ~((1 << (shortcuts.KEY_NODES-1)) | (1 << (shortcuts.KEY_PEN-1))
                      | (1 << (shortcuts.KEY_BOX-1)))
        keys &= ~shortcuts.NAVIGATION | (nav.available(page.scale) if self.can_navigate() else 0)
        if not self.has_subject():
            keys &= ~(1 << (shortcuts.KEY_SELECTION-1))
        if not self.studio.cursor or not self.journal.writable():
            keys &= ~(1 << (shortcuts.KEY_UNDO-1))
        if not self.studio.can_redo() or not self.journal.writable():
            keys &= ~(1 << (shortcuts.KEY_REDO-1))
        if not self.studio.has_visible_art() or self.export_job.active() or self.raster.active() or result == files.FILE_EXPORT_PENDING:
            keys &= ~(1 << (shortcuts.KEY_EXPORT-1))
        if not self.journal.writable():
            keys &= ~(1 << (shortcuts.KEY_FOCUS-1))
        if self.selected_slot() < 0 or not self.journal.writable():
            keys &= ~((1 << (shortcuts.KEY_DELETE-1)) | (1 << (shortcuts.KEY_DUPLICATE-1)))
        var selection_size = len(self.selection.result.slots) if self.selection.enabled else 1
        var fits_copy = (selection_size <= replica.COPY_MARKS
                         and len(self.studio.marks)+selection_size <= log.MAX_MARKS)
        if not fits_copy:
            keys &= ~(1 << (shortcuts.KEY_DUPLICATE-1))
        var can_repeat = idle and self.can_repeat_transform()
        if not can_repeat:
            keys &= ~(1 << (shortcuts.KEY_AGAIN-1))
        if not self.dismissible():
            keys &= ~(1 << (shortcuts.KEY_ESCAPE-1))
        var polygon = self.pixel.marquee.armed == pixels.SELECT_POLYGON
        if polygon:
            keys &= ~(1 << (shortcuts.KEY_REDO-1))
            if idle and self.pixel.marquee.corners():
                keys |= 1 << (shortcuts.KEY_UNDO-1)
            else:
                keys &= ~(1 << (shortcuts.KEY_UNDO-1))
        var drafting = self.pen.draft.count() > 0
        var pen_idle = idle
        if drafting:
            keys = ((1 << (shortcuts.KEY_UNDO-1)) | (1 << (shortcuts.KEY_FIT-1)) | (1 << (shortcuts.KEY_ESCAPE-1))) if idle else 0
            idle = False
        if self.pixel.job or self.studio.active or self.studio.pixel_target >= 0 or self.pixel.dragging or self.pixel.marquee.dragging or self.pixel.quick_drawing or self.shape.active or self.path_type or self.guides.rulers.active or self.eraser.active or self.bucket or self.builder or self.palette or self.mixing or self.cycling or self.stamps or self.along or self.blending or self.sampler or self.eraser.finishing or self.tracing or self.choosing_match or self.matching or self.transform_draft or self.width_draft or self.paint_draft or self.simplify_draft or self.knife or self.redraw or self.anchors_draft or self.contour_draft or self.opacity_draft:
            keys = 1 << (shortcuts.KEY_ESCAPE-1)
        shortcuts.publish(keys)
        if self.focused and self.eraser.finishing:
            h.button(ERASE, width-54, top_inset+6, 44, 44, "Cancel erase", icons.CANCEL,
                     h.STYLE_TOOL, PANEL, PAPER, 14)
            h.end()
            return True
        var stroke_full = self.stroke_full()
        var denied = self.journal.admission != log.ADMITTED or stroke_full
        if self.focused and not drafting and not denied and self.journal.writable() and len(self.studio.marks) < log.MAX_MARKS:
            h.button(FOCUS, width-54, top_inset+6, 44, 44, "Show tools", icons.RESTORE,
                     h.STYLE_TOOL, PANEL, PAPER, 14)
            h.control_state(FOCUS, idle, False)
            h.end()
            return keep_loading or selecting or exporting or self.pending_total > 0
        if self.focused:
            self.focused = False
            h.end()
            return True
        var title = self.status
        if self.journal.status == log.WAITING:
            title = String("Opening · ", len(self.studio.marks), " strokes")
        elif self.journal.status == log.READ_ONLY:
            title = "Recovered · Export PNG" if self.studio.has_pixels() else "Recovered · Export SVG"
        elif self.journal.status == log.NO_SPACE:
            title = "Disk full · Export PNG" if self.studio.has_pixels() else "Disk full · Export SVG"
        elif self.journal.status == log.FAILED:
            title = "Unsaved · Export PNG" if self.studio.has_pixels() else "Unsaved · Export SVG"
        elif self.cycling:
            title = "Selecting behind…"
        elif self.bucket:
            title = self.bucket.value()[].title.copy()
        elif self.builder:
            title = self.builder.value().title()
        elif self.palette:
            title = self.palette.value()[].title()
        elif self.mixing:
            title = self.mixing.value().title()
        elif self.path_type:
            title = self.path_type.value()[].title
        elif self.stamps:
            title = self.stamps.value()[].title.copy()
        elif self.along:
            title = self.along.value()[].title.copy()
        elif self.blending:
            title = self.blending.value()[].title()
        elif self.sampler:
            title = self.sampler.value()[].title()
        elif self.opacity_draft:
            title = String("Layer ",self.studio.current_layer+1)
        elif self.contour_draft:
            title = self.contour_draft.value().title()
        elif self.knife:
            title = self.knife.value().title
        elif self.anchors_draft:
            title = self.anchors_draft.value()[].title()
        elif self.redraw:
            title = self.redraw.value()[].title
        elif self.simplify_draft:
            title = self.simplify_draft.value().title()
        elif self.paint_draft:
            title = self.paint_draft.value().title()
        elif self.width_draft and self.width_draft.value().library:
            title = self.width_draft.value().library.value().message
        elif self.width_draft and self.width_draft.value().trimming:
            ref trim = self.width_draft.value().trimming.value()
            title = trim.title()
            if (trim.pieces and len(trim.pieces.value().tail)
                    and self.studio.marks[self.width_draft.value().edit.slot].color & 255 != 255):
                title = "Two strokes · Overlaps darken"
        elif not self.width_draft and self.nodes.panel and self.nodes.slot >= 0 and title == "Moxi Ink":
            var row = Int(self.studio.marks[self.nodes.slot].curve)
            if row >= 0:
                title = String("Node ",self.nodes.vertex+1," / ",self.studio.curves[row].count())
        elif self.width_draft:
            title = self.width_draft.value().title()
        elif self.transform_draft:
            var mode = self.transform_draft.value()[].mode
            title = "Grid repeat" if mode == tp.GRID else ("Tap to set center" if mode == tp.RADIAL else "Tap to set pivot")
            if mode == mp.SHOW:
                title = "Tap to move axis"
            elif self.transform_draft.value()[].individual():
                ref draft = self.transform_draft.value()[]
                if len(draft.boxes) < len(draft.slots):
                    title = String("Preview ",len(draft.boxes)," of ",len(draft.slots))
                elif len(draft.slots) == 1:
                    title = "Transform around anchor"
                else:
                    title = String("Transform each · ",len(draft.slots))
        elif self.choosing_match:
            title = "Match first selected object" if selection_size > 1 else "Select same on this layer"
        elif self.matching:
            ref scan = self.matching.value()
            # The final mark or selection can still be in progress after
            # the last layer slot has been visited.
            var percent = min(99, scan.position*100//max(1,scan.total_count))
            var task = String("Selecting " if scan.whole_layer else "Matching ")
            title = String("Inverting " if scan.inverting() else task, percent, "%")
        elif self.tracing:
            title = "Fitting Pen copy…"
        elif self.pixel.job:
            ref job = self.pixel.job.value()[]
            title = job.title()
            if job.gradient and job.ready and not job.writer:
                title = self.pixel.gradient.guide_title(title^)
        elif self.eraser.finishing:
            title = "Erasing…"
        elif not painting and len(self.studio.marks) >= log.MAX_MARKS:
            title = "Stroke limit · Start a new drawing"
        elif self.pending_total:
            title = String("Drawing ", self.pending_from*100//self.pending_total, "%")
        var index = self.studio.current_layer
        var style = self.studio.layers[index].style
        ref name = self.studio.layers[index].pixel_name
        if painting and name.byte_length() and (title == "Moxi Ink" or (self.showing_layers and title == "Saved")):
            var state = String(" · Hidden" if not style.visible else " · Locked" if style.locked else
                               " · Alpha locked" if style.alpha_locked else "")
            if self.showing_layers and width-16 < 490:
                title = String(self.studio.order.position(index)+1,"/",len(self.studio.layers),
                               " · ",layer_caption(name,16),state)
            elif not style.visible or style.locked:
                title = String(layer_caption(name,20),state)
        if title == "Moxi Ink" and not (self.studio.editable(index) or self.studio.pixel_editable(index)):
            title = String("Layer ", index+1, " locked" if style.visible else " hidden")
        if title == "Moxi Ink" and self.showing_layers and not painting and self.pixel.marquee.region.active():
            title = "Selection · Choose a pixel layer"
        if title == "Moxi Ink" and painting and self.pixel.mirror.rays.picking:
            title = "Tap to place the symmetry center"
        if title == "Moxi Ink" and painting:
            title = (String("Pixels ",index+1," · ",self.studio.order.position(index)+1,"/",len(self.studio.layers),
                            " · Alpha locked" if style.alpha_locked else "") if self.showing_layers and width < 412 else
                     String("Layer mask · ","Reveal" if self.pixel.reveal else "Hide",
                            " · Selection" if self.pixel.marquee.region.active() else "") if self.pixel.mask_layer >= 0 else
                     "Tap a connected area" if self.pixel.marquee.armed == pixels.SELECT_CONNECTED else
                     "Tap a color on this layer" if self.pixel.marquee.armed == pixels.SELECT_COLOR else
                     "Drag to select a rectangle" if self.pixel.marquee.armed == pixels.SELECT_BOX else
                     "Drag to select an ellipse" if self.pixel.marquee.armed == pixels.SELECT_OVAL else
                     String("Tap corners · ",self.pixel.marquee.corners()," placed") if polygon else
                     "Draw a freehand selection" if self.pixel.marquee.armed == pixels.SELECT_LASSO else
                     self.pixel.clone.title() if self.pixel.clone.active else
                     "Tap a pixel to sample" if self.pixel.picking else
                     self.pixel.gradient.title(self.pixel.threshold,self.pixel.alpha) if self.pixel.bucket else
                     String("Drag to move layer") if self.pixel.positioning else
                     self.pixel.tone_title() if self.pixel.retouching() else
                     String("Pencil · ",Int(self.pixel.diameter)," px") if self.pixel.pencil and not self.eraser.selected else
                     "Pixels · Outside selection" if self.pixel.marquee.region.inverted else
                     String("Pixels · ",self.pixel.marquee.region.count()," shapes") if self.pixel.marquee.region.count() > 1 else
                     "Pixels · Inside selection" if self.pixel.marquee.region.active() else
                     String("Pixels · Alpha locked") if style.alpha_locked else
                     String("Pixels · ",layer_caption(name,24))
                     if name.byte_length() else String("Pixels · Layer ",index+1))
        if painting and self.pixel.positioning and not self.pixel.job and width-16 < pixels.POSITION_MIN:
            var position = self.pixel.preview if self.pixel.dragging else self.studio.layers[index].origin
            title = String("Move · X ",position.x,"   Y ",position.y)
        if title == "Moxi Ink" and self.selection.enabled and selection_size:
            title = String(selection_size, " selected")
        if title == "Moxi Ink" and self.preset == PEN_PRESET and not self.nodes.selected and not self.eraser.selected:
            title = "Tap to place · Drag to curve" if not drafting else String(self.pen.draft.count(), " nodes · Tap first to close")
        if (title == "Moxi Ink" and self.preset == SHAPE_PRESET and self.shape.letters.selected
                and not self.nodes.selected and not self.eraser.selected and not self.showing_brushes):
            title = "Drag to place outlines"
        if (title == "Moxi Ink" and self.behind and not self.nodes.selected and not self.eraser.selected
                and self.preset != PEN_PRESET and self.preset != SHAPE_PRESET):
            title = "Draw behind"
        var right = width - 8
        var step_top = min(Float32(82), (width-16)/8)
        var tool_x = right-step_top*8
        var tool_bg = ACCENT if self.eraser.selected else PANEL
        var tool_fg = CHROME if self.eraser.selected else PAPER
        var warning = False
        if self.journal.writable():
            if stroke_full:
                warning = True
                title = "Stroke full · Lift to finish"
            elif denied:
                warning = True
                if self.journal.admission == log.FILE_LIMIT:
                    title = "Edit too large · Save a copy in Files"
                elif self.journal.admission == log.QUEUE_LIMIT:
                    title = "Edit skipped · Retry after saving"
                else:
                    title = "Edit skipped · Check drawing"
            elif self.journal.remaining() <= log.CAPACITY_WARNING:
                title = "Drawing nearly full · Save a copy in Files"
                warning = True
        # A full or recovered journal can still be exported. Keep progress
        # and the result of the rescue attempt visible above capacity advice.
        if self.export_job.active():
            title = self.export_job.progress(self.studio)
        elif self.raster.active():
            title = String("PNG ", self.raster.row*100//self.raster.height, "%")
        elif result == files.FILE_EXPORT_FAILED:
            title = self.status
        # Allow room for the whole advisory even on iPad in portrait.
        if tool_x >= Float32(max(113, 9*title.byte_length()+20)) and not warning:
            h.text(1, 14, top, tool_x-20, 44, title, 16, weight=h.WEIGHT_BOLD, color=PAPER)
        elif title != "Moxi Ink":
            h.rect(0, top+50, width, 30, 0, CHROME)
            h.text(1, 12, top+50, width-24, 30, title, 14, weight=h.WEIGHT_BOLD, color=PAPER)
        if self.pixel.job and self.pixel.job.value()[].previewing_effect():
            ref job = self.pixel.job.value()[]
            job.comparison.controls(tool_x,top,5*step_top-4,job.compare_enabled(),
                                    CHROME,PANEL,PAPER,ACCENT)
        else:
            if self.transform_draft and self.last_transform:
                h.button(tp.RECALL,tool_x,top,2*step_top-4,44,"Recall","",h.STYLE_TOOL,ACCENT,CHROME,14)
                h.control_state(tp.RECALL,not self.repeating,False)
            else:
                if self.camera.at_fit() and not painting and self.has_subject():
                    h.button(nav.FIT_SELECTION,tool_x,top,step_top-4,44,"Fit selection",icons.TARGET,
                             h.STYLE_TOOL,PANEL,PAPER,14)
                    h.control_state(nav.FIT_SELECTION,idle,False)
                else:
                    var zoom_title = String("2×") if self.camera.at_fit() else String("Fit")
                    h.button(ZOOM, tool_x, top, step_top-4, 44, zoom_title, "", h.STYLE_TOOL, PANEL, PAPER, 14)
                    h.control_state(ZOOM, idle, False)
                var layer_bg = ACCENT if self.showing_layers else PANEL
                var layer_fg = CHROME if self.showing_layers else PAPER
                var layer_name = String("Layers, layer ", index+1)
                if self.studio.layers[index].pixel_name.byte_length():
                    layer_name += String(", ",self.studio.layers[index].pixel_name)
                h.button(LAYERS, tool_x+step_top, top, step_top-4, 44, layer_name, icons.LAYERS, h.STYLE_TOOL, layer_bg, layer_fg, 14)
                h.control_state(LAYERS, idle, self.showing_layers)
            var drawing = not self.eraser.selected and not self.nodes.selected and not self.pixel.positioning
            var brush_bg = ACCENT if drawing else PANEL
            var brush_fg = CHROME if drawing else PAPER
            h.button(BRUSHES, tool_x+2*step_top, top, step_top-4, 44, String("Pixel brush") if painting else String("Brushes, ", self.presets[self.preset].name),
                     icons.BRUSH if painting else icons.SHAPES if self.preset == SHAPE_PRESET else icons.PEN if self.preset == PEN_PRESET else (icons.FILL if self.preset == FILL_PRESET else icons.BRUSH), h.STYLE_TOOL, brush_bg, brush_fg, 14)
            h.control_state(BRUSHES, idle, drawing)
            var editing = self.pixel.positioning if painting else self.nodes.selected
            var edit_bg = ACCENT if editing else PANEL
            var edit_fg = CHROME if editing else PAPER
            if painting:
                h.button(pixels.MOVE,tool_x+3*step_top,top,step_top-4,44,"Move layer",icons.TRANSFORM,
                         h.STYLE_TOOL,edit_bg,edit_fg,14)
                h.control_state(pixels.MOVE,idle and self.journal.writable() and self.studio.pixel_editable(index),editing)
            else:
                h.button(EDIT, tool_x+3*step_top, top, step_top-4, 44, "Edit", icons.EDIT_NODES, h.STYLE_TOOL, edit_bg, edit_fg, 14)
                h.control_state(EDIT, idle, self.nodes.selected)
            h.button(ERASE, tool_x+4*step_top, top, step_top-4, 44,
                     "Cancel" if self.eraser.finishing else "Eraser",
                     icons.CANCEL if self.eraser.finishing else icons.ERASE, h.STYLE_TOOL, tool_bg, tool_fg, 14)
            var can_erase = not self.studio.layers[self.studio.current_layer].style.alpha_locked
            h.control_state(ERASE, (idle and can_erase) or self.eraser.finishing, self.eraser.selected)
        if self.pixel.job and self.pixel.job.value()[].comparison.split():
            ref job = self.pixel.job.value()[]
            job.comparison.direction_controls(right-step_top*3,top,step_top*3,
                job.compare_enabled(),CHROME,PANEL,PAPER,ACCENT)
        else:
            h.button(UNDO, right-step_top*3, top, step_top-4, 44, "Undo", icons.UNDO, h.STYLE_TOOL, PANEL, PAPER, 14)
            h.control_state(UNDO, idle and (self.pixel.marquee.corners() > 0 if polygon else
                            self.journal.writable() and self.studio.cursor > 0), False)
            h.button(REDO, right-step_top*2, top, step_top-4, 44, "Redo", icons.REDO, h.STYLE_TOOL, PANEL, PAPER, 14)
            h.control_state(REDO, idle and not polygon and self.journal.writable() and self.studio.can_redo(), False)
            var running = self.export_job.active() or self.raster.active()
            h.button(FILES, right-step_top, top, step_top, 44, "Stop" if running else "Files and export",
                     "" if running else icons.DOCUMENTS, h.STYLE_TOOL,
                     PANEL if self.file_menu else ACCENT, PAPER if self.file_menu else CHROME, 14)
            h.control_state(FILES, idle and (running or result != files.FILE_EXPORT_PENDING), self.file_menu)
        var rail = min(width-16, Float32(650))
        var left = (width - rail)/2
        if self.path_type:
            self.path_type.value()[].controls(left,bottom,rail,CHROME,PANEL,PAPER,ACCENT)
            h.end()
            return keep_loading or exporting or self.pending_total > 0
        if self.bucket:
            ref draft = self.bucket.value()[]
            draft.controls(left,bottom,rail,CHROME,PANEL,PAPER,ACCENT,self.journal.writable())
            if draft.library:
                h.end()
                return keep_loading or exporting or self.pending_total > 0
            var gap = (rail+4)/6
            for i in range(SWATCH_COUNT):
                var x = left+gap*Float32(i)+(gap-48)/2
                var selected = not draft.removing and draft.color == pigment(i)
                if selected or not i:
                    h.rect(x-2,bottom-46,48,48,18,PAPER if selected else 0x767F98FF)
                h.button(Int32(bk.FIRST+i),x,bottom-44,44,44,color_name(i),"",
                         h.STYLE_SWATCH,pigment(i),PAPER,16)
                h.control_state(Int32(bk.FIRST+i),not draft.active,selected)
            h.end()
            return keep_loading or exporting or self.pending_total > 0
        if self.builder:
            self.builder.value().controls(left,bottom,rail,CHROME,PANEL,PAPER,ACCENT,self.journal.writable())
            h.end()
            return keep_loading or exporting or self.pending_total > 0
        if self.palette:
            self.palette.value()[].controls(left,bottom,rail,CHROME,PANEL,PAPER,ACCENT,self.journal.writable())
            h.end()
            return keep_loading or exporting or self.pending_total > 0
        if self.mixing:
            self.mixing.value().controls(left,bottom,rail,CHROME,PANEL,PAPER,ACCENT,self.journal.writable())
            h.end()
            return keep_loading or exporting or self.pending_total > 0
        if self.stamps:
            self.stamps.value()[].controls(left,bottom,rail,CHROME,PANEL,PAPER,ACCENT,selection_size,
                                          self.journal.writable() and self.studio.editable(self.studio.current_layer))
            h.end()
            return keep_loading or exporting or self.pending_total > 0
        if self.along:
            self.along.value()[].controls(left,bottom,rail,CHROME,PANEL,PAPER,ACCENT,self.journal.writable())
            h.end()
            return keep_loading or exporting or self.pending_total > 0
        if self.blending:
            self.blending.value()[].controls(left,bottom,rail,CHROME,PANEL,PAPER,ACCENT,self.journal.writable())
            h.end()
            return keep_loading or exporting or self.pending_total > 0
        if self.sampler:
            self.sampler.value()[].controls(self.sample_color(),left,bottom,rail,CHROME,PANEL,PAPER,ACCENT)
            h.end()
            return keep_loading or exporting or self.pending_total > 0
        if self.opacity_draft:
            op.controls(self.opacity_draft,style.opacity,self.mode_draft,style.mode,left,bottom,rail,CHROME,PANEL,PAPER,ACCENT,self.journal.writable())
            h.end()
            return keep_loading or exporting or self.pending_total > 0
        if self.contour_draft:
            self.contour_draft.value().controls(left,bottom,rail,CHROME,PANEL,PAPER,ACCENT,self.journal.writable())
            h.end()
            return keep_loading or exporting or self.pending_total > 0
        if self.knife:
            self.knife.value().controls(left,bottom,rail,CHROME,PANEL,PAPER,ACCENT,self.journal.writable())
            h.end()
            return keep_loading or exporting or self.pending_total > 0
        if self.anchors_draft:
            self.anchors_draft.value()[].controls(left,bottom,rail,CHROME,PANEL,PAPER,ACCENT,self.journal.writable())
            h.end()
            return keep_loading or exporting or self.pending_total > 0
        if self.redraw:
            self.redraw.value()[].controls(left,bottom,rail,CHROME,PANEL,PAPER,ACCENT,self.journal.writable())
            h.end()
            return keep_loading or exporting or self.pending_total > 0
        if self.simplify_draft:
            self.simplify_draft.value().controls(left,bottom,rail,CHROME,PANEL,PAPER,ACCENT,self.journal.writable())
            h.end()
            return keep_loading or exporting or self.pending_total > 0
        if self.paint_draft:
            self.paint_draft.value().controls(left,bottom,rail,CHROME,PANEL,PAPER,ACCENT,self.journal.writable())
            h.end()
            return keep_loading or exporting or self.pending_total > 0
        if self.width_draft:
            self.width_draft.value().controls(left,bottom,rail,CHROME,PANEL,PAPER,ACCENT,self.journal.writable(),self.width_stamp.ready())
            h.end()
            return keep_loading or exporting or self.pending_total > 0
        if self.transform_draft:
            self.transform_draft.value()[].controls(left,bottom,rail,CHROME,PANEL,PAPER,ACCENT,Bool(self.repeating))
            h.end()
            return keep_loading or selecting or exporting or self.pending_total > 0
        if drafting:
            self.pen.controls(left,bottom+8,rail,pen_idle,PANEL,PAPER,ACCENT,CHROME)
            h.end()
            return keep_loading or selecting or exporting or self.pending_total > 0
        if self.file_menu:
            self.file_controls(left, bottom, rail, idle)
            h.end()
            return keep_loading or selecting or exporting or self.pending_total > 0
        if self.showing_layers:
            if self.zoom_editing and not self.extent[].advance(self.studio,self.page_bounds()):
                keep_loading = True
            self.layer_controls(left, bottom, rail, idle)
            h.end()
            return keep_loading or selecting or exporting or self.pending_total > 0
        if self.choosing_match and self.selected_slot() >= 0:
            match_ui.controls(PaintReference(self.studio,self.selected_slot()),self.match_tolerance,self.match_weight_steps,
                              self.combination,left,bottom,rail,CHROME,PANEL,PAPER,ACCENT)
            h.end()
            return keep_loading or exporting or self.pending_total > 0
        if self.nodes.selected:
            if self.selection.enabled and self.selection.layout.shown and self.selected_slot() >= 0:
                self.selection.layout.controls(self.studio,selection_size,self.selected_slot(),left,bottom,rail,idle,self.journal.writable(),CHROME,PANEL,PAPER,ACCENT)
                h.end()
                return keep_loading or exporting or self.pending_total > 0
            if self.nodes.panel and not self.selection.enabled and self.nodes.slot >= 0:
                ref mark = self.studio.marks[self.nodes.slot]
                if mark.curve >= 0:
                    pp.controls(self.studio.curves[Int(mark.curve)],self.nodes.vertex,mark.filled,
                                self.nodes.tangent,left,bottom,rail,idle,self.journal.writable(),CHROME,PANEL,PAPER,ACCENT)
                    h.end()
                    return keep_loading or exporting or self.pending_total > 0
            var first = min(Float32(78), max(Float32(40), (rail-206)/3))
            var lasso = self.selection.enabled
            if lasso:
                choose.controls(self.selection.mode,self.selected_slot() >= 0,selecting,
                                Bool(self.matching) and self.matching.value().whole_layer,
                                left,bottom,rail,idle,CHROME,PANEL,PAPER,ACCENT)
            var box = lasso and self.selection.rectangular
            var loop = lasso and not box
            var compact = first < 68
            if not lasso and self.nodes.can_cycle(self.studio):
                h.button(BEHIND,left,bottom+8,first,44,"Cancel" if self.cycling else "Behind",
                         (icons.CANCEL if self.cycling else icons.LAYERS) if compact else "",
                         h.STYLE_TOOL,ACCENT,CHROME,14)
                h.control_state(BEHIND,idle or Bool(self.cycling),False)
            else:
                h.button(POINTS, left, bottom+8, first, 44, "Nodes", icons.EDIT_NODES if compact else "", h.STYLE_TOOL,
                         PANEL if lasso else ACCENT, PAPER if lasso else CHROME, 14)
                h.control_state(POINTS, idle, not lasso)
            h.button(LASSO, left+first+4, bottom+8, first, 44, "Lasso", icons.FREE_SELECT if compact else "", h.STYLE_TOOL,
                     ACCENT if loop else PANEL, CHROME if loop else PAPER, 14)
            h.control_state(LASSO, idle, loop)
            h.button(BOX_SELECT, left+2*first+8, bottom+8, first, 44, "Box", icons.BOX_SELECT if compact else "", h.STYLE_TOOL,
                     ACCENT if box else PANEL, CHROME if box else PAPER, 14)
            h.control_state(BOX_SELECT, idle, box)
            var hint = String("Tap a stroke") if self.nodes.slot < 0 else String("Drag point or width")
            if self.nodes.slot >= 0 and self.studio.marks[self.nodes.slot].filled:
                hint = "Drag a point"
            var target = self.selected_slot()
            if target >= 0 and not selecting:
                ref source = self.studio.marks[target]
                var traceable = not lasso and not source.filled and source.curve < 0 and len(source.points) >= 2
                var editable_path = not lasso and source.curve >= 0
                var outline = not lasso and not source.filled
                var fill_path = not lasso and source.curve < 0 and source.filled
                var tools = 7 if lasso else (6 if traceable or editable_path or fill_path else 5)
                var slots_needed = tools+Int(outline)
                var offer_again = Bool(self.last_transform) and rail+4 >= 48*Float32(slots_needed+1)
                var step_copy = (rail+4)/Float32(slots_needed+Int(offer_again))
                var narrow = step_copy < 88
                var y_copy = bottom-46
                h.rect(left-8, y_copy-6, rail+16, 56, 12, CHROME)
                var copy_ready = idle and self.journal.writable() and fits_copy
                h.button(DUPLICATE, left, y_copy, step_copy-4, 44, "Duplicate", icons.DUPLICATE if narrow else "", h.STYLE_TOOL, PANEL, PAPER, 14)
                h.button(MIRROR_X, left+step_copy, y_copy, step_copy-4, 44, "Mirror L/R", icons.MIRROR_HORIZONTALLY if narrow else "", h.STYLE_TOOL, PANEL, PAPER, 14)
                h.button(MIRROR_Y, left+2*step_copy, y_copy, step_copy-4, 44, "Mirror T/B", icons.MIRROR_VERTICALLY if narrow else "", h.STYLE_TOOL, PANEL, PAPER, 14)
                h.button(tp.SHOW, left+3*step_copy, y_copy, step_copy-4, 44,
                         "Transform", icons.TRANSFORM if narrow else "", h.STYLE_TOOL, PANEL, PAPER, 14)
                h.control_state(tp.SHOW, idle and self.journal.writable() and selection_size <= transform.APPLY_MARKS, False)
                var matching = Bool(self.matching) and not self.matching.value().whole_layer
                h.button(SELECT_SAME, left+4*step_copy, y_copy, step_copy-4, 44,
                         "Cancel" if matching else "Select same", (icons.CANCEL if matching else icons.SAMPLE_COLOR) if narrow else "",
                         h.STYLE_TOOL, PANEL, PAPER, 14)
                h.control_state(SELECT_SAME, idle or matching, False)
                if lasso:
                    h.button(ap.SHOW,left+5*step_copy,y_copy,step_copy-4,44,"Align","",h.STYLE_TOOL,ACCENT,CHROME,14)
                    h.control_state(ap.SHOW,idle and self.journal.writable(),False)
                    h.button(bk.SHOW,left+6*step_copy,y_copy,step_copy-4,44,"Bucket",
                             icons.FILL if narrow else "",h.STYLE_TOOL,PANEL,PAPER,14)
                    h.control_state(bk.SHOW,idle and self.journal.writable(),False)
                if editable_path:
                    h.button(pp.SHOW, left+5*step_copy, y_copy, step_copy-4, 44,
                             "Path", "", h.STYLE_TOOL, ACCENT, CHROME, 14)
                    h.control_state(pp.SHOW,idle and self.journal.writable(),False)
                if fill_path:
                    h.button(TO_PATH,left+5*step_copy,y_copy,step_copy-4,44,"To path",
                             icons.TRACE if step_copy < 64 else "",h.STYLE_TOOL,ACCENT,CHROME,14)
                    h.control_state(TO_PATH,idle and self.journal.writable() and self.studio.can_promote(target),False)
                if traceable:
                    h.button(PEN_COPY, left+5*step_copy, y_copy, step_copy-4, 44,
                             "Cancel" if self.tracing else "Pen copy", (icons.CANCEL if self.tracing else icons.TRACE) if step_copy < 72 else "", h.STYLE_TOOL, PANEL, PAPER, 14)
                    h.control_state(PEN_COPY, copy_ready or Bool(self.tracing), False)
                if outline:
                    h.button(OUTLINE_STROKE,left+Float32(tools)*step_copy,y_copy,step_copy-4,44,
                             "Outline",icons.OUTLINE if step_copy < 68 else "",h.STYLE_TOOL,PANEL,PAPER,14)
                    h.control_state(OUTLINE_STROKE,idle and self.journal.writable() and self.studio.can_expand(target),False)
                if offer_again:
                    var label = "Apply again" if self.last_transform.value().replace else "Copy again"
                    h.button(tp.AGAIN,left+rail+4-step_copy,y_copy,step_copy-4,44,
                             label if step_copy >= 80 else "Again","",h.STYLE_TOOL,ACCENT,CHROME,13)
                    h.control_state(tp.AGAIN,can_repeat,False)
                h.control_state(DUPLICATE, copy_ready, False)
                h.control_state(MIRROR_X, copy_ready, False)
                h.control_state(MIRROR_Y, copy_ready, False)
                # Stage the well separately so scrubbing a spectrum never
                # commits one million-object edit for each slider event.
                var x = left+3*first+12
                var color = self.selection_color
                if not color:
                    color = source.color | 255
                h.button(SELECTION_WELL, x, bottom+8, 44, 44, "Selection color", "",
                         h.STYLE_COLOR_WELL, color, PAPER, 0)
                h.control_state(SELECTION_WELL, idle and self.journal.writable(), False)
                var midpoint = editable_path and not self.studio.curves[Int(source.curve)].compound()
                var combinable = (lasso and selection_size == 2 and self.studio.can_combine(
                    self.selection.result.slots[1],self.selection.result.slots[0]))
                var joinable = lasso and selection_size == 2 and self.join_ends() >= 0
                var pressure = not lasso and source.curve < 0 and not source.filled
                var button = min(Float32(44), (rail-3*first-72)/3)
                var extra = (button+4)*Float32(2 if midpoint or pressure or joinable or combinable else 1)
                var room = left+rail-x-48-extra
                h.button(DELETE_SELECTION, left+rail-button, bottom+8, button, 44,
                         "Delete selection", icons.DELETE, h.STYLE_TOOL, PANEL, PAPER, 14)
                h.control_state(DELETE_SELECTION, idle and self.journal.writable(), False)
                var apply = String("Apply") if not lasso else String("Apply · ", len(self.selection.result.slots))
                h.button(APPLY_COLOR, x+48, bottom+8, room, 44,
                         apply, icons.CONFIRM if room < Float32(102 if lasso else 60) else "", h.STYLE_TOOL, ACCENT, CHROME, 14)
                h.control_state(APPLY_COLOR, idle and self.journal.writable() and self.selection_color != 0, False)
                if combinable:
                    h.button(ap.COMBINE,left+rail-2*button-4,bottom+8,button,44,
                             "Mix","",h.STYLE_TOOL,PANEL,PAPER,13)
                    h.control_state(ap.COMBINE,idle and self.journal.writable(),False)
                if joinable:
                    h.button(pp.JOIN,left+rail-2*button-4,bottom+8,button,44,
                             "Join","",h.STYLE_TOOL,PANEL,PAPER,13)
                    h.control_state(pp.JOIN,idle and self.journal.writable(),False)
                if pressure:
                    h.button(wp.SHOW,left+rail-2*button-4,bottom+8,button,44,
                             "Width",icons.BRUSH if button < 42 else "",h.STYLE_TOOL,PANEL,PAPER,13)
                    h.control_state(wp.SHOW,idle and self.journal.writable() and len(source.points) <= WIDTH_LIMIT,False)
                if midpoint:
                    h.button(INSERT_NODE, left+rail-2*button-4, bottom+8, button, 44,
                             "Insert here" if self.nodes.insertion.segment >= 0 else "Insert midpoint",
                             icons.INSERT, h.STYLE_TOOL, PANEL, PAPER, 14)
                    h.control_state(INSERT_NODE, idle and self.journal.writable(), False)
                h.end()
                return keep_loading or exporting or self.pending_total > 0
            if lasso:
                var n = len(self.selection.result.slots)
                hint = String("Drag a box" if box else "Loop around ink") if not n else String(n, " selected · Drag")
                if selecting:
                    hint = "Selecting…"
                elif self.selection.failed:
                    hint = "Try a smaller loop"
            h.text(2, left+3*first+16, bottom+8, rail-3*first-16, 44, hint, 13, weight=h.WEIGHT_BOLD, color=PAPER)
            h.end()
            return keep_loading or selecting or exporting or self.pending_total > 0
        if painting:
            if self.pixel.positioning:
                self.pixel.position_controls(self.studio,self.page.width,self.page.height,left,bottom,rail,
                                             idle and self.journal.writable(),CHROME,PANEL,PAPER,ACCENT)
                h.end()
                return keep_loading or exporting or self.pending_total > 0
            if self.pixel.job and (self.pixel.job.value()[].effect or self.pixel.job.value()[].gradient
                                   or self.pixel.job.value()[].guided
                                   or self.pixel.job.value()[].trace
                                   or self.pixel.job.value()[].edges or self.pixel.job.value()[].filters):
                self.pixel.job.value()[].controls(self.pixel.gradient,len(self.pixel.copied_effects),left,bottom,rail,style.alpha_locked,
                                                 CHROME,PANEL,PAPER,ACCENT)
                h.end()
                return keep_loading or exporting or self.pending_total > 0
            self.pixel.compact_spacing = rail < pixels.INLINE_SPACING
            self.pixel.compact_mask = rail < 480
            if self.pixel.panel:
                self.pixel.controls(left,bottom,rail,idle,self.journal.writable() and self.studio.pixel_editable(index),
                                    len(self.studio.layers) < MAX_LAYERS,CHROME,PANEL,PAPER,ACCENT)
            if self.pixel.mask_layer >= 0:
                h.text(2,left,bottom+8,112,44,String("Size ",Int(self.pixel.diameter)," px"),14,color=PAPER)
                h.slider(SIZE,left+112,bottom+8,rail-112,44,"Brush diameter",self.pixel.size_value(),ACCENT,PANEL)
                h.control_state(SIZE,idle,False)
                h.end()
                return keep_loading or exporting or self.pending_total > 0
            if self.eraser.selected:
                var d = self.eraser.diameter
                h.text(2,left,bottom+8,146,44,String("Pixel eraser · ",Int(d)),14,color=PAPER)
                h.slider(ERASE_SIZE,left+146,bottom+8,rail-146,44,"Eraser diameter",(d-4)/60,ACCENT,PANEL)
                h.control_state(ERASE_SIZE,idle,False)
                h.end()
                return keep_loading or exporting or self.pending_total > 0
        elif self.showing_brushes:
            self.brush_controls(left, bottom, rail, idle)
        elif self.preset == SHAPE_PRESET and not self.eraser.selected:
            self.shape.controls(left, bottom, rail, idle, PANEL, PAPER, ACCENT, CHROME)
        if self.eraser.selected:
            var cell = min(Float32(116),rail*0.29)
            for i in range(2):
                var chosen = self.eraser.cutting == (i == 1)
                var key = Int32(ERASE_WHOLE+i)
                h.button(key,left+cell*Float32(i),bottom+8,cell-4,44,
                         "Whole" if i == 0 else "Cut ink","",h.STYLE_TOOL,
                         ACCENT if chosen else PANEL,CHROME if chosen else PAPER,14)
                h.control_state(key,idle,chosen)
            var start = left+2*cell
            var d = self.eraser.diameter
            h.text(2,start,bottom+8,42,44,String(Int(d)),14,align=h.ALIGN_CENTER,color=PAPER)
            h.slider(ERASE_SIZE,start+44,bottom+8,rail-2*cell-44,44,
                     "Eraser diameter",(d-4)/60,ACCENT,PANEL)
            h.control_state(ERASE_SIZE,idle,False)
            h.end()
            return keep_loading or selecting or exporting or self.pending_total > 0
        var step = min(Float32(48), max(Float32(36), (rail-100)/(SWATCH_COUNT+1)))
        for i in range(SWATCH_COUNT):
            var x = left + Float32(i)*step
            var chosen = not self.nodes.selected and not self.eraser.selected and self.studio.color == pigment(i)
            if chosen:
                h.ellipse(x+2, bottom+32-step/2, step-4, step-4, PAPER)
                h.ellipse(x+4, bottom+34-step/2, step-8, step-8, CHROME)
            elif i == 0:
                h.ellipse(x+5, bottom+35-step/2, step-10, step-10, 0x767F98FF)
            h.button(Int32(SWATCH+i), x, bottom+30-step/2, step, step, color_name(i), "",
                     h.STYLE_SWATCH, pigment(i), PAPER, (step-12)/2)
            h.control_state(Int32(SWATCH+i), idle, chosen)
        var well = left + step*SWATCH_COUNT
        h.button(COLOR_WELL, well, bottom+8, 44, 44, "Ink color", "",
                 h.STYLE_COLOR_WELL, self.studio.color, PAPER, 0)
        h.control_state(COLOR_WELL, idle, False)
        var start = well + 54
        if not painting and self.shape.letters.selected and self.preset == SHAPE_PRESET and not self.showing_brushes:
            h.text(8,start,bottom+8,left+rail-start,44,"Outlines",13,color=PAPER)
            h.end()
            return keep_loading or selecting or exporting or self.pending_total > 0
        if painting and self.pixel.bucket:
            h.slider(pixels.ALPHA,start,bottom+8,max(Float32(20),left+rail-start),44,
                     "Fill opacity",Float32(self.pixel.alpha-1)/254,ACCENT,PANEL)
            h.control_state(pixels.ALPHA,idle,False)
            h.end()
            return keep_loading or exporting or self.pending_total > 0
        var d = Float32(self.pixel.diameter if painting else self.studio.diameter)
        var tool_size = max(Float32(12), d) if self.eraser.selected else d
        if painting:
            h.text(2,start,bottom+8,30,44,String(Int(d)),14,align=h.ALIGN_CENTER,color=PAPER)
        else:
            h.ellipse(start+12-tool_size/2, bottom+30-tool_size/2, tool_size, tool_size, PAPER)
        h.slider(SIZE, start+32, bottom+8, max(Float32(20), left+rail-start-32), 44,
                 "Brush diameter", self.pixel.size_value() if painting else (d-1)/23, ACCENT, PANEL)
        h.control_state(SIZE, idle, False)
        h.end()
        return keep_loading or selecting or exporting or self.pending_total > 0

    def push_boundary(self, layer: Int, wire: Bool) -> Bool:
        ref boundary = self.studio.layers[layer].boundary
        if wire or not boundary.count():
            return False
        h.path_begin(boundary.even_odd)
        emit_path(boundary,self.page.x,self.page.y,self.page.scale)
        h.path_clip()
        return True

    def paint_plane(self, layer: Int, preview: Bool):
        var index = self.studio.layers[layer].plane
        var origin = self.studio.layers[layer].origin
        var transformed = (preview and layer == self.studio.current_layer and self.pixel.job
                           and self.pixel.job.value()[].ready and self.pixel.job.value()[].turn)
        if transformed:
            origin = self.pixel.job.value()[].preview_origin(origin)
        if preview and self.pixel.dragging and layer == self.studio.current_layer:
            origin = self.pixel.preview
        var x = Float64(origin.x)
        var y = Float64(origin.y)
        var target = PixelPresenter(self.page.x,self.page.y,self.page.scale,origin.x,origin.y,False)
        try:
            if transformed:
                self.pixel.job.value()[].turn.value().result.visit_tiles(
                    target,self.viewport.x0-x,self.viewport.y0-y,self.viewport.x1-x,self.viewport.y1-y,False)
                return
            if preview and layer == self.studio.current_layer and self.pixel.job and self.pixel.job.value()[].filters:
                self.studio.planes[index].visit_tiles(target,self.viewport.x0-x,self.viewport.y0-y,
                    self.viewport.x1-x,self.viewport.y1-y,True,self.pixel.job.value()[].filters.value().preview())
                return
            self.studio.planes[index].visit_tiles(target,self.viewport.x0-x,self.viewport.y0-y,
                                                 self.viewport.x1-x,self.viewport.y1-y,preview)
        except:
            # A lookup on a key just enumerated in a read-only directory.
            assert False, "Pixel tile disappeared during drawing"

    def paint_active_view(mut self, layer: Int, split: SplitView):
        if split.active():
            self.paint_comparison(layer,split)
            return
        # A host can immediately request the same view after dropping
        # its surfaces under memory pressure. Keep this redraw uncached.
        if self.layer_epoch == self.pixel.released_epoch:
            self.paint_plane(layer,True)
            return
        # Only retain committed projections on full screen redraws. Live
        # strokes, changed tiles, previews and export use the regular sink.
        var index = self.studio.layers[layer].plane
        var origin = self.studio.layers[layer].origin
        var x = Float64(origin.x)
        var y = Float64(origin.y)
        self.pixel.overviews[].set_target(BitmapPlacement(
            self.page.x,self.page.y,self.page.scale,origin.x,origin.y,False))
        try:
            if self.pixel.overviews[].draw(self.studio.planes[index],self.page.scale,
                    self.viewport.x0-x,self.viewport.y0-y,self.viewport.x1-x,self.viewport.y1-y):
                return
        except:
            assert False, "Pixel tile disappeared during drawing"
        self.paint_plane(layer,True)

    def paint_comparison(self, layer: Int, split: SplitView, previous: Optional[Float32] = None):
        # Clip the two sources independently. A transparent preview pixel
        # must reveal the layer below, never the unadjusted pixel.
        var origin = self.studio.layers[layer].origin
        var x = Float64(origin.x)
        var y = Float64(origin.y)
        var target = PixelPresenter(self.page.x,self.page.y,self.page.scale,origin.x,origin.y,Bool(previous))
        # Redraw either neighbor at a fractional, possibly rotated seam.
        var pad = 2.0/Float64(self.page.scale)
        for side in range(2):
            var area = split.region(self.viewport,side == 1,previous,pad)
            if area.is_empty():
                continue
            var box = split.region(self.viewport,side == 1)
            h.clip(self.page.x+Float32(box.x0)*self.page.scale,self.page.y+Float32(box.y0)*self.page.scale,
                   Float32(box.x1-box.x0)*self.page.scale,Float32(box.y1-box.y0)*self.page.scale,0)
            try:
                self.studio.planes[self.studio.layers[layer].plane].visit_tiles(
                    target,area.x0-x,area.y0-y,area.x1-x,area.y1-y,(side == 1) != split.swapped)
            except:
                assert False, "Pixel tile disappeared during comparison"
            h.pop_clip()

    def paint_active_pixels(mut self, layer: Int):
        var split = SplitView.full()
        if self.pixel.job:
            ref comparison = self.pixel.job.value()[].comparison
            if comparison.original():
                self.paint_plane(layer,False)
                return
            if comparison.split():
                split = comparison.view()
                if not self.pixel.job.value()[].ready:
                    # Let the adjustment finish before retaining either side.
                    self.paint_comparison(layer,split)
                    return
        if self.pixel.dragging or (self.pixel.job and self.pixel.job.value()[].ready
                and (self.pixel.job.value()[].turn or self.pixel.job.value()[].filters)):
            # Preserve the committed image during a move, transform or effects preview.
            self.paint_plane(layer,True)
            return
        var index = self.studio.layers[layer].plane
        # Only this layer uses the active image. Its count advances once per
        # update, independent of the lower and upper vector ordinals.
        var previous = self.pixel.cache_count if self.pixel.cache_epoch == self.layer_epoch else 0
        var dirty = self.studio.planes[index].needs_repaint()
        var prior = self.pixel.cache_split if previous else SplitView.full()
        self.page.push(inverse=True)
        if previous and split.must_rebuild(prior,dirty):
            # The damage directory describes a full preview. A commit can
            # discard pending tiles without dirtying them, so rebuild after
            # a split even when Apply removed all traces of the adjustment.
            if h.begin_active_ink_layer(self.layer_epoch,0) < 0:
                self.page.pop()
                self.paint_active_view(layer,split)
                return
            _ = h.end_active_ink_layer(0)
            self.pixel.cache_count = 0
            previous = 0
        var count = previous+Int(previous == 0 or dirty or prior != split)
        var skip = h.begin_active_ink_layer(self.layer_epoch,count)
        if skip < 0:
            self.page.pop()
            self.paint_active_view(layer,split)
            return
        if skip < count:
            self.page.push()
            if skip == 0:
                self.paint_active_view(layer,split)
            elif split.active():
                assert skip == previous, "Unexpected split cache prefix"
                self.paint_comparison(layer,split,prior.fraction)
            else:
                var origin = self.studio.layers[layer].origin
                var x = Float64(origin.x)
                var y = Float64(origin.y)
                var target = PixelPresenter(self.page.x,self.page.y,self.page.scale,origin.x,origin.y,True)
                try:
                    var updated = self.studio.planes[index].visit_updates(target,self.viewport.x0-x,
                        self.viewport.y0-y,self.viewport.x1-x,self.viewport.y1-y)
                    assert updated and skip == previous, "Unexpected pixel cache prefix"
                except:
                    assert False, "Pixel tile disappeared during refresh"
            self.page.pop()
        var ok = h.end_active_ink_layer(count)
        self.page.pop()
        if ok:
            self.studio.planes[index].presented()
            self.pixel.cache_epoch = self.layer_epoch
            self.pixel.cache_count = count
            self.pixel.cache_split = split
        else:
            # No image was published. Redraw directly and keep damage.
            self.paint_active_view(layer,split)

    def paint_range(self, first: Int, stop: Int, var skip: Int,
                    limited: Bool = False, inside_group: Bool = False,
                    exporting: Bool = False, finish: Int = -1) -> Int:
        var wire = self.outline_cache and not exporting
        # All refinements in this frame share a deadline. Never divide
        # a mark or a committed transparency group across publications.
        var remaining = PAINT_POINTS if self.interactive_paint or inside_group or self.paint_deadline == 0 else MAX_IDLE_POINTS
        var clock_check = 0
        var painted = False
        var base = 0
        for i in range(first, stop):
            ref layer = self.studio.layers[self.studio.order.at(i)]
            if finish >= 0 and base >= finish:
                return finish
            var limit = layer.paint_count() if finish < 0 else min(layer.paint_count(), finish-base)
            var start = min(skip, limit)
            skip -= start
            if not layer.style.visible or start == limit:
                base += limit
                continue
            if limited and (remaining <= 0 or (painted and self.paint_deadline > 0 and Int(perf_counter_ns()) >= self.paint_deadline)):
                return base + start
            if limited and self.interactive_paint and layer.style.grouped() and not inside_group:
                return base + start
            if layer.style.grouped() and not inside_group:
                h.begin_ink_group(layer.style.opacity,layer.style.mode)
            var clipped = self.push_boundary(self.studio.order.at(i),wire)
            if layer.plane >= 0:
                self.paint_plane(self.studio.order.at(i),not exporting)
                if clipped:
                    h.pop_clip()
                if layer.style.grouped() and not inside_group:
                    h.end_ink_opacity()
                painted = True
                base += limit
                continue
            var paused = False
            # Use the actual paper clip in document coordinates. Two view
            # points cover antialiasing, with a guard for Float32 transforms.
            var guard = 2.0/Float64(self.page.scale) + 1e-6*max(
                Float64(self.page.width), Float64(self.page.height))
            var pos = start
            var cursor = VisibilityCursor(layer.visibility, self.viewport, len(layer.slots), start, guard)
            var indexed = not cursor.all_visible
            while pos < limit:
                if indexed:
                    try:
                        pos = cursor.next(layer.visibility)
                        if pos < 0 or pos >= limit:
                            break
                    except:
                        # Fall back from the next unpainted position.
                        indexed = False
                ref mark = self.studio.marks[layer.slots[pos]]
                if not mark.hidden:
                    if limited and (inside_group or not layer.style.grouped()):
                        if remaining <= 0:
                            paused = True
                            break
                        if clock_check <= 0:
                            if painted and self.paint_deadline > 0 and Int(perf_counter_ns()) >= self.paint_deadline:
                                paused = True
                                break
                            clock_check = CLOCK_STRIDE
                        clock_check -= 1
                    var cost = (self.studio.curve_info[Int(mark.curve)].sample_count()
                                if mark.curve >= 0 else len(mark.points))
                    var converting = (mark.curve >= 0 and not exporting and self.width_draft
                                      and self.width_draft.value().edit.slot == layer.slots[pos])
                    var sculpting = (not exporting and self.redraw and self.redraw.value()[].ink
                        and self.redraw.value()[].available and not self.redraw.value()[].original
                        and self.redraw.value()[].slot == layer.slots[pos])
                    var reducing = (not exporting and self.simplify_draft and self.simplify_draft.value().count
                        and self.simplify_draft.value().available and not self.simplify_draft.value().original
                        and self.simplify_draft.value().slot == layer.slots[pos])
                    if reducing:
                        cost = len(self.simplify_draft.value().kept)
                    if sculpting:
                        cost = len(self.redraw.value()[].stroke)
                    if converting or (not exporting and self.width_draft and self.width_draft.value().changed
                                      and self.width_draft.value().edit.slot == layer.slots[pos]):
                        cost = len(self.width_draft.value().preview)
                    if (not exporting and self.contour_draft and self.contour_draft.value().available
                            and not self.contour_draft.value().original and self.contour_draft.value().slot == layer.slots[pos]):
                        cost = self.contour_draft.value().samples
                    if limited and self.interactive_paint and cost > PAINT_POINTS:
                        paused = True
                        break
                    var positioned = self.page
                    if mark.placement >= 0:
                        var delta = self.studio.offset(layer.slots[pos])
                        positioned.x += positioned.scale*Float32(delta.x)
                        positioned.y += positioned.scale*Float32(delta.y)
                    var displayed = mark.color
                    if not exporting and self.palette and not self.palette.value()[].original:
                        displayed = self.palette.value()[].mapping.paint(layer.slots[pos],mark.color)
                    if sculpting:
                        positioned.preview_stroke(self.redraw.value()[].stroke,mark.color,wire)
                    elif reducing:
                        positioned.preview_stroke(self.simplify_draft.value().kept,mark.color,wire)
                    elif converting and not wire:
                        positioned.draw_display(self.width_draft.value().preview,mark.color)
                    elif mark.curve >= 0:
                        var style = self.studio.path_paint(layer.slots[pos])
                        style.color = displayed
                        if not exporting and self.palette and not self.palette.value()[].original:
                            self.palette.value()[].mapping.preview(layer.slots[pos],style.outline,style.ramp)
                        if not exporting and not self.sampler and self.paint_draft and self.paint_draft.value().slot == layer.slots[pos]:
                            style = self.paint_draft.value().value
                        if (not exporting and self.mixing and self.mixing.value().showing()
                                and (self.mixing.value().hidden == layer.slots[pos]
                                     or self.mixing.value().target == layer.slots[pos])):
                            ref mix = self.mixing.value()
                            if mix.parts:
                                ref parts = mix.parts.value()
                                if mix.upper == layer.slots[pos]:
                                    for i in range(len(parts.front)):
                                        draw_path(parts.front[i],positioned.x,positioned.y,positioned.scale,
                                                  style.color,style.width,True,style.outline,style.ramp,wire)
                                else:
                                    for i in range(len(parts.back)):
                                        draw_path(parts.back[i],positioned.x,positioned.y,positioned.scale,
                                                  style.color,style.width,True,style.outline,style.ramp,wire)
                            elif mix.target == layer.slots[pos]:
                                draw_path(mix.path,positioned.x,positioned.y,positioned.scale,
                                          style.color,style.width,True,style.outline,style.ramp,wire)
                        elif (not exporting and self.contour_draft and self.contour_draft.value().available
                                and not self.contour_draft.value().original and self.contour_draft.value().slot == layer.slots[pos]):
                            if self.contour_draft.value().expands():
                                style.filled = True
                            draw_path(self.contour_draft.value().path, positioned.x, positioned.y,
                                      positioned.scale, style.color, style.width, style.filled, style.outline,style.ramp,wire)
                        elif (not exporting and self.knife and self.knife.value().visible()
                                and self.knife.value().slot == layer.slots[pos]):
                            ref blade_preview = self.knife.value()
                            for i in range(blade_preview.shown_count()):
                                draw_path(blade_preview.shown(i),positioned.x,positioned.y,positioned.scale,
                                          style.color,style.width,True,style.outline,style.ramp,wire)
                        elif (not exporting and self.anchors_draft and self.anchors_draft.value()[].slot == layer.slots[pos]):
                            draw_path(self.anchors_draft.value()[].shown(),positioned.x,positioned.y,
                                      positioned.scale,style.color,style.width,style.filled,style.outline,style.ramp,wire)
                        elif (not exporting and self.redraw and self.redraw.value()[].available
                                and not self.redraw.value()[].original and self.redraw.value()[].slot == layer.slots[pos]):
                            draw_path(self.redraw.value()[].path, positioned.x, positioned.y,
                                      positioned.scale, style.color, style.width, style.filled, style.outline,style.ramp,wire)
                        elif (not exporting and self.simplify_draft and self.simplify_draft.value().available
                                and not self.simplify_draft.value().original and self.simplify_draft.value().slot == layer.slots[pos]):
                            draw_path(self.simplify_draft.value().fit.value().path, positioned.x, positioned.y,
                                      positioned.scale, style.color, style.width, style.filled, style.outline,style.ramp,wire)
                        else:
                            draw_path(self.studio.curves[Int(mark.curve)], positioned.x, positioned.y,
                                      positioned.scale, style.color, style.width, style.filled, style.outline,style.ramp,wire)
                    elif wire:
                        positioned.centerline(mark.points,mark.filled)
                    elif mark.filled:
                        positioned.solid(mark.points, displayed)
                    elif exporting:
                        positioned.draw(mark.points, mark.color)
                    elif (self.width_draft and self.width_draft.value().edit.slot == layer.slots[pos]
                          and self.width_draft.value().trimming and self.width_draft.value().trimming.value().pieces):
                        ref pieces = self.width_draft.value().trimming.value().pieces.value()
                        positioned.draw_display(pieces.primary,mark.color)
                        if len(pieces.tail):
                            positioned.draw_display(pieces.tail,mark.color)
                    elif (self.width_draft and self.width_draft.value().changed
                          and self.width_draft.value().edit.slot == layer.slots[pos]):
                        positioned.draw_display(self.width_draft.value().preview,mark.color)
                    else:
                        positioned.draw_display(mark.points, displayed)
                    remaining -= cost
                    painted = True
                    if cost >= 256:
                        clock_check = 0
                pos += 1
            if clipped:
                h.pop_clip()
            if layer.style.grouped() and not inside_group:
                h.end_ink_opacity()
            if paused:
                return base+pos
            base += limit
        return base

    def paint_strip(mut self):
        var rows = self.raster.acquire(self.studio.revision)
        if rows <= 0:
            return
        var view = self.page
        var bounds = self.viewport
        self.page.x = 0
        self.page.y = 0
        self.page.scale = Float32(self.raster.scale)
        self.viewport = self.raster.viewport(rows, view.width)
        # The strip buffer starts transparent. Exclude the white paper,
        # viewport cache, tool overlays and live input from this pass.
        _ = self.paint_range(0, len(self.studio.layers), 0, exporting=True)
        self.page = view
        self.viewport = bounds
        self.raster.submit(rows)

    def file_controls(self, left: Float32, bottom: Float32, rail: Float32, idle: Bool):
        var panel = room.file_layout(self.paper_top, bottom)
        var row = panel.row
        var y = panel.top+8
        var step = row+panel.gap
        var mixed = self.studio.has_pixels()
        var ready = idle and self.studio.has_visible_art()
        h.rect(left-8, panel.top, rail+16, panel.height, 12, CHROME)
        h.button(COPY, left, y, rail, row,
                 "Save a copy without history", "", h.STYLE_TOOL, PANEL, PAPER, 15)
        h.control_state(COPY, idle and self.journal.status != log.SAVING, False)
        var can_switch = idle and (self.journal.status == log.READY or self.journal.status == log.READ_ONLY)
        var half = (rail+6)/2
        h.button(LIBRARY, left, y+step, half-6, row, "Drawings", "", h.STYLE_TOOL, PANEL, PAPER, 15)
        h.control_state(LIBRARY, can_switch, False)
        h.button(IMPORT, left+half, y+step, half-6, row, "Open artwork", "", h.STYLE_TOOL, PANEL, PAPER, 15)
        h.control_state(IMPORT, can_switch, False)
        h.button(EDITABLE, left, y+2*step, rail, row,
                 "Save editable SVG · keeps hidden data" if mixed else "Save editable SVG · includes hidden layers", "", h.STYLE_TOOL, ACCENT, CHROME, 14)
        h.control_state(EDITABLE, idle, False)
        var live = len(self.studio.marks)-self.studio.hidden_count
        # Count live artwork across all layers, including hidden layers.
        var layers = len(self.studio.layers)
        var counts = String("Loading marks…")
        if self.journal.status != log.WAITING:
            counts = String(live, " mark" if live == 1 else " marks", " · ",
                            layers, " layer" if layers == 1 else " layers")
            if mixed:
                if rail >= 500:
                    counts += " · Includes hidden and off-page pixels"
                else:
                    counts = "Includes off-page pixels"
        h.text(5, left+4, y+3*step, rail-96, row/2, counts, 12, color=PAPER)
        h.text(6, left+4, y+3*step+row/2, rail-96, row/2,
               room.journal_label(self.journal.remaining(), self.journal.status), 12, color=PAPER)
        h.button(PNG_SCALE, left+rail-80, y+3*step, 80, row, String(self.raster.scale, "× PNG"), "", h.STYLE_TOOL, PANEL, PAPER, 14)
        h.control_state(PNG_SCALE, idle, False)
        var first = (rail+6)*0.29 if mixed else half
        var last = (rail+6)*0.60 if mixed else half
        h.button(EXPORT, left, y+4*step, first-6, row, "Plain SVG", "", h.STYLE_TOOL, PANEL, PAPER, 15)
        if mixed:
            h.button(OPENRASTER, left+first, y+4*step, last-first-6, row, "OpenRaster", "", h.STYLE_TOOL, PANEL, PAPER, 13)
            h.control_state(OPENRASTER, idle, False)
        h.control_state(EXPORT, ready, False)
        var label = String("PNG  ", self.raster.pixels(self.page.width), "×", self.raster.pixels(self.page.height))
        h.button(PNG, left+last, y+4*step, rail-last, row, label, "", h.STYLE_TOOL, ACCENT, CHROME, 13)
        h.control_state(PNG, ready, False)

    def can_cache_live(self) -> Bool:
        # Only cache a prefix once fitting on lift is no longer possible.
        return (self.studio.active and (not self.behind or not self.studio.layers[self.studio.current_layer].style.grouped())
                and self.preset != FILL_PRESET and self.studio.color & 255 == 255
                and len(self.studio.live.points) > BATCH_THRESHOLD
                and (self.preset != BLOB_PRESET or len(self.studio.live.points) > OUTLINE_POINTS)
                and (self.preset != PENCIL_PRESET or len(self.studio.live.points) > MAX_PATH_KNOTS))

    def cached_range(mut self, first: Int, stop: Int, count: Int, image: Int,
                     appendable: Bool, inside_group: Bool = False, offset: Int = 0, insert_at: Int = -1):
        # Append display-only prefix ordinals after committed slots in the existing
        # active-layer image. The mutable tail includes every correctable sample.
        var separate = self.opacity_draft > 0 or self.studio.layers[self.studio.current_layer].style.grouped()
        var live_image = AUXILIARY_IMAGE if separate else PRIMARY_IMAGE
        var stable = 0
        if (image == live_image and self.can_cache_live()
                and self.studio.layers[self.studio.current_layer].style.visible
                and self.studio.layers[self.studio.current_layer].style.opacity > 0):
            stable = max(0, len(self.studio.live.points)-LIVE_PREFIX_MARGIN)//LIVE_PREFIX_CHUNK*LIVE_PREFIX_CHUNK
        if image != PRIMARY_IMAGE and count == 0 and stable == 0:
            return
        var promoting = self.prefix.slot >= 0 and image == self.prefix.image
        var cache_count = self.prefix.expected+1+stable if promoting else count+stable
        # Caches are screen-aligned. Composite with the parent rotation
        # undone, then reapply it only to marks drawn on the cache surface.
        self.page.push(inverse=True)
        var skip: Int
        if image == PRIMARY_IMAGE:
            skip = h.begin_ink_layer(self.layer_epoch, cache_count)
        elif image == AUXILIARY_IMAGE:
            skip = h.begin_active_ink_layer(self.layer_epoch, cache_count)
        else:
            skip = h.begin_upper_ink_layer(self.layer_epoch, cache_count)
        if skip >= 0:
            self.page.push()
        else:
            self.page.pop()
        var promoted = promoting and skip == self.prefix.expected
        var done: Int
        if promoting and skip > 0 and not promoted:
            self.page.pop()
            # Unrecognized prefix. Close the update and redraw from the model.
            if image == PRIMARY_IMAGE:
                _ = h.end_ink_layer(0)
            else:
                _ = h.end_active_ink_layer(0)
            self.page.pop()
            self.invalidate_prefix()
            _ = self.paint_range(first, stop, 0, False, inside_group, finish=count)
            return
        if promoted:
            ref mark = self.studio.marks[self.prefix.slot]
            var clipped = self.push_boundary(mark.layer,self.outline_cache)
            self.page.display_tail(mark.points, mark.color, self.prefix.points)
            if clipped:
                h.pop_clip()
            done = count
        elif insert_at >= 0:
            done = self.paint_inserted(first,insert_at,max(0,skip),count,skip >= 0)
        else:
            # The host counts only this image's ordinals, even when it starts
            # partway through a layer. Paint uses absolute range positions.
            done = self.paint_range(first, stop, offset+min(count, max(0, skip)), skip >= 0,
                                    inside_group, finish=offset+count)-offset
        if promoting:
            self.prefix.slot = -1
            self.prefix.points = 0
        if skip >= 0:
            var completed = done
            if done == count and stable > 0:
                var clipped = self.push_boundary(self.studio.current_layer,self.outline_cache)
                var prefix_from = 0 if promoting else max(0, skip-count)
                while prefix_from < stable:
                    var prefix_stop = min(stable, prefix_from+LIVE_PREFIX_CHUNK)
                    var arc = self.guides.detail.collect(self.studio.live,prefix_from,prefix_stop+1)
                    for i in range(self.mirror.count()):
                        var view = self.page
                        view.reflection = self.brush_image(i)
                        if len(arc):
                            view.display_tail(arc,self.studio.color,0,False)
                        else:
                            view.preview_prefix(self.studio.live,self.studio.color,prefix_from,prefix_stop)
                    prefix_from = prefix_stop
                if clipped:
                    h.pop_clip()
                completed = count+stable
                self.prefix = InkPrefix(self.layer_epoch, self.studio.revision, image,
                                        self.studio.current_layer, -1, stable, completed)
                self.live_prefix_from = stable
            if promoted:
                completed = cache_count
            self.page.pop()
            var ok: Bool
            if image == PRIMARY_IMAGE:
                ok = h.end_ink_layer(completed)
            elif image == AUXILIARY_IMAGE:
                ok = h.end_active_ink_layer(completed)
            else:
                ok = h.end_upper_ink_layer(completed)
            self.page.pop()
            if ok and promoted:
                # Convert virtual segment ordinals back to committed mark count.
                if not h.relabel_ink_layer(image, self.layer_epoch, completed, count+stable):
                    self.layer_epoch += 1
            if not ok:
                if image == live_image:
                    self.live_prefix_from = 0
                if insert_at >= 0:
                    done = self.paint_inserted(first,insert_at,0,count,False)
                else:
                    done = self.paint_range(first, stop, offset, False, inside_group, finish=offset+count)-offset
        if done < count:
            self.pending_total += count
            self.pending_from += done
            if appendable:
                # Keep new commits visible while the earlier marks refine.
                # Overlay inside the same opacity group, never over a duplicate.
                if self.overlay_start and self.overlay_start < count:
                    _ = self.paint_range(first, stop, max(done, self.overlay_start), False, inside_group, finish=count)
                else:
                    self.overlay_start = count
        elif appendable:
            self.overlay_start = 0

    def has_blend(self, first: Int) -> Bool:
        for i in range(first,len(self.studio.layers)):
            var style = self.studio.layers[self.studio.order.at(i)].style
            if style.visible and style.mode != BlendMode.NORMAL:
                return True
        return False

    def paint_upper(mut self, first: Int, image: Int):
        # Cache the largest reusable run. A blended layer needs the current
        # backdrop, so only its unblended source may occupy an upper image.
        var stop = len(self.studio.layers)
        var lo = first
        var hi = first
        var count = 0
        var i = first
        while i < stop:
            var start = i
            var total = 0
            while i < stop:
                ref layer = self.studio.layers[self.studio.order.at(i)]
                var blended = layer.style.visible and layer.style.mode != BlendMode.NORMAL
                if blended and i > start:
                    break
                total += layer.paint_count()
                i += 1
                if blended:
                    break
            if total > count:
                lo = start
                hi = i
                count = total
        if count == 0:
            return
        _ = self.paint_range(first,lo,0)
        var style = self.studio.layers[self.studio.order.at(lo)].style
        var source = style.visible and style.mode != BlendMode.NORMAL
        if source:
            h.begin_ink_group(style.opacity,style.mode)
        self.cached_range(lo,hi,count,image,False,source)
        if source:
            h.end_ink_opacity()
        _ = self.paint_range(hi,stop,0)

    def expensive_upper_stack(self, first: Int) -> Bool:
        # Probe once per camera or content change. This only selects a paint
        # strategy. A miss never discards artwork from the actual draw pass.
        var needed = UPPER_CACHE_THRESHOLD
        var remaining = UPPER_PROBE_LIMIT
        for i in range(first, len(self.studio.layers)):
            ref layer = self.studio.layers[self.studio.order.at(i)]
            if layer.style.visible and layer.plane >= 0:
                return True
            var n = len(layer.slots)
            if not layer.style.visible or not n:
                continue
            if n <= layer.visibility.count() and not layer.visibility.prefix_overlaps(self.viewport):
                continue
            var cursor = VisibilityCursor(layer.visibility, self.viewport, min(n, remaining))
            try:
                while True:
                    var pos = cursor.next(layer.visibility)
                    if pos < 0:
                        break
                    if not self.studio.marks[layer.slots[pos]].hidden:
                        needed -= 1
                        if needed <= 0:
                            return True
            except:
                return False
            remaining -= cursor.position
            if remaining <= 0:
                break
        return False

    def invalidate_prefix(mut self):
        self.prefix.slot = -1
        self.prefix.points = 0
        self.layer_epoch += 1

    def draw_batch(self, batch: Studio):
        for i in range(len(batch.marks)):
            ref mark = batch.marks[i]
            if mark.curve >= 0:
                var paint = batch.path_paint(i)
                draw_path(batch.curves[Int(mark.curve)],self.page.x,self.page.y,self.page.scale,
                          paint.color,paint.width,paint.filled,paint.outline,paint.ramp)
            elif mark.filled:
                self.page.solid(mark.points,mark.color)
            else:
                self.page.draw_display(mark.points,mark.color)

    def isolate_edit(self, slot: Int) -> Bool:
        return (len(self.studio.marks) >= UPPER_CACHE_THRESHOLD
                and self.studio.marks[slot].layer == self.studio.current_layer)

    def paint_between(self, index: Int, before: Int, inside: Bool):
        if self.bucket or (self.stamps and self.stamps.value()[].replacing and self.stamps.value()[].ready()):
            var clipped = self.push_boundary(self.studio.current_layer,self.outline_cache)
            if self.bucket:
                self.draw_batch(self.bucket.value()[].tool.batch)
            else:
                self.draw_batch(self.stamps.value()[].batch)
            if clipped:
                h.pop_clip()
        else:
            var end = self.palette.value()[].stop if self.palette else before+1
            _ = self.paint_range(index,index+1,before,False,inside,finish=end)

    def paint_inserted(self, index: Int, before: Int, var start: Int, count: Int, limited: Bool) -> Int:
        # One logical position covers the whole preview. A replacement
        # consumes the guide, while a bucket adds one position before it.
        if start < before:
            start = self.paint_range(index,index+1,start,limited,True,finish=before)
            if start < before:
                return start
        if start == before:
            self.paint_between(index,before,True)
            start += 1
        var added = 1 if self.bucket else 0
        return added+self.paint_range(index,index+1,start-added,limited,True,finish=count-added)

    def split_prefix(mut self, index: Int, count: Int) -> Bool:
        # A fourth image is optional. Try it before drawing anything in
        # the group so a miss can still use the progressive combined image.
        self.page.push(inverse=True)
        var skip = h.begin_split_ink_layer(self.layer_epoch,count)
        if skip < 0:
            self.page.pop()
            return False
        self.page.push()
        var done = self.paint_range(index,index+1,skip,True,True,finish=count)
        self.page.pop()
        var ok = h.end_split_ink_layer(done)
        self.page.pop()
        if ok and done < count:
            self.pending_total += count
            self.pending_from += done
        return ok

    def paint_isolated(mut self, slot: Int, index: Int):
        # The modal tool fixes paint order until it closes. A short palette
        # span can include intervening unselected marks in the same order.
        var active = self.studio.current_layer
        var stop = len(self.studio.layers)
        var before = self.palette.value()[].first if self.palette else paint_position(self.studio.layers[active].slots,slot)
        var resume = self.palette.value()[].stop if self.palette else (before if self.bucket else before+1)
        var after = len(self.studio.layers[active].slots)-resume
        var lower = 0
        var upper = 0
        for i in range(index):
            lower += self.studio.layers[self.studio.order.at(i)].paint_count()
        for i in range(index+1,stop):
            upper += self.studio.layers[self.studio.order.at(i)].paint_count()
        var style = self.studio.layers[active].style
        if not style.grouped():
            self.cached_range(0,index+1,lower+before,PRIMARY_IMAGE,False)
            self.paint_between(index,before,False)
            if self.has_blend(index+1):
                self.cached_range(index,index+1,after,AUXILIARY_IMAGE,False,offset=resume)
                self.paint_upper(index+1,OVERLAY_IMAGE)
            else:
                self.cached_range(index,stop,after+upper,AUXILIARY_IMAGE,False,offset=resume)
            return
        # Draw the shortest range directly when cheap. With four busy
        # ranges the preview can use an extra image inside the active group.
        var least = min(min(lower,upper),min(before,after))
        var combine = least > 16
        var direct_lower = not combine and lower == least
        var direct_upper = not combine and not direct_lower and upper == least
        if direct_lower:
            _ = self.paint_range(0,index,0)
        else:
            self.cached_range(0,index,lower,PRIMARY_IMAGE,False)
        h.begin_ink_group(style.opacity,style.mode)
        if combine:
            var split = self.split_prefix(index,before)
            var changed = self.split_preview != split
            self.split_preview = split
            # Auxiliary holds either the whole group or only its suffix.
            # Never interpret a partial count from one as the other.
            if changed or (self.batch_dirty and not split):
                # A zero count discards the old image without publishing
                # artwork. The next begin starts at ordinal zero.
                if h.begin_active_ink_layer(self.layer_epoch,0) >= 0:
                    _ = h.end_active_ink_layer(0)
            self.batch_dirty = False
            if split:
                self.paint_between(index,before,True)
                self.cached_range(index,index+1,after,AUXILIARY_IMAGE,False,True,resume)
            elif self.palette:
                self.cached_range(index,index+1,resume+after,AUXILIARY_IMAGE,False,True)
            else:
                self.cached_range(index,index+1,before+1+after,AUXILIARY_IMAGE,False,True,insert_at=before)
        else:
            var direct_before = not direct_lower and not direct_upper and before == least
            if direct_before:
                _ = self.paint_range(index,index+1,0,False,True,finish=before)
            else:
                self.cached_range(index,index+1,before,PRIMARY_IMAGE if direct_lower else AUXILIARY_IMAGE,False,True)
            self.paint_between(index,before,True)
            if direct_lower or direct_upper or direct_before:
                self.cached_range(index,index+1,after,OVERLAY_IMAGE if direct_upper else AUXILIARY_IMAGE,False,True,resume)
            else:
                _ = self.paint_range(index,index+1,resume,False,True)
        h.end_ink_opacity()
        if direct_upper:
            _ = self.paint_range(index+1,stop,0)
        elif upper:
            self.paint_upper(index+1,OVERLAY_IMAGE)

    def preview_slot(self) -> Int:
        if self.paint_draft:
            return self.paint_draft.value().slot
        if self.contour_draft:
            return self.contour_draft.value().slot
        if self.width_draft:
            return self.width_draft.value().edit.slot
        if self.knife:
            return self.knife.value().slot
        if self.anchors_draft:
            return self.anchors_draft.value()[].slot
        return self.redraw.value()[].slot if self.redraw else self.simplify_draft.value().slot

    def refresh_path_preview(mut self):
        var slot = self.preview_slot()
        if self.isolate_edit(slot):
            self.batch_dirty = True
        else:
            self.layer_epoch += 1

    def paint(mut self, dt: Float32):
        # Color and width controls need the painted artwork for comparison.
        # Include mode changes when a draft opens or closes in the cache key.
        var wire = (self.outlines and not self.bucket and not self.stamps and not self.along and not self.path_type and not self.palette and not self.paint_draft
                    and not self.width_draft and not self.opacity_draft
                    and not (self.contour_draft and self.contour_draft.value().expands()))
        if wire != self.outline_cache:
            self.outline_cache = wire
            self.invalidate_prefix()
        # A slow callback may include a missed frame. Keep the budget fixed.
        # A zero-delta startup tick still uses the small fixed point limit.
        self.interactive_paint = (self.shape.active or self.pen.active or self.studio.active or self.studio.pixel_target >= 0 or self.pixel.dragging or self.pixel.marquee.dragging or self.pixel.quick_drawing
            or self.eraser.active or self.nodes.active or self.selection.active or self.camera.navigating)
        var quantum = INTERACTIVE_NS if self.interactive_paint else IDLE_NS
        self.paint_deadline = Int(perf_counter_ns()) + quantum if dt > 0 else 0
        if self.prefix.slot >= 0 and (
            self.prefix.epoch != self.layer_epoch or self.prefix.revision != self.studio.revision
            or self.prefix.layer != self.studio.current_layer or self.prefix.slot >= len(self.studio.marks)
        ):
            self.invalidate_prefix()
        self.live_prefix_from = 0
        var active = self.studio.current_layer
        var index = self.studio.order.position(active)
        var style = self.studio.layers[active].style
        # Keep the active layer isolated for the whole gesture, even at
        # 100%. Slider ticks only recomposite cached images. Export reads Studio.
        var pixels = self.studio.is_pixel(active)
        if (pixels and self.pixel.cache_epoch == self.layer_epoch
                and not self.studio.planes[self.studio.layers[active].plane].tracks_updates()):
            # An overfull damage directory requires a clean target.
            self.layer_epoch += 1
        var separate = style.visible and (pixels or self.behind or style.grouped() or self.opacity_draft > 0)
        if self.opacity_draft:
            style.opacity = self.opacity_draft
            style.mode = self.mode_draft
        var stop = index if separate else index+1
        var count = 0
        for i in range(stop):
            count += self.studio.layers[self.studio.order.at(i)].paint_count()
        self.pending_total = 0
        self.pending_from = 0
        if self.pending_epoch != self.layer_epoch:
            self.overlay_start = 0
            self.split_preview = False
            self.pending_epoch = self.layer_epoch
            self.cache_upper = self.expensive_upper_stack(index+1)
        self.uncached_blob = -1
        if self.bucket or (self.stamps and self.stamps.value()[].replacing) or (self.palette and self.palette.value()[].first >= 0):
            self.paint_isolated(self.selection.result.slots[0],index)
            return
        if self.paint_draft or self.contour_draft or self.width_draft or self.knife or self.redraw or self.anchors_draft or self.simplify_draft:
            var slot = self.preview_slot()
            if self.isolate_edit(slot):
                self.paint_isolated(slot,index)
                return
        # Bake recent ink before adding a live prefix to the same image.
        var tail = self.recent.prepare(self.studio,self.layer_epoch,self.can_cache_live())
        # Leave the last mergeable silhouette out of the cache. A series
        # of strokes can grow it past the normal 16-node recent-mark cap.
        # Do not move a cache boundary while a live prefix owns ordinals.
        if (self.merging() and not self.prefix.points and not self.can_cache_live()
                and len(self.studio.layers[active].slots) >= UPPER_CACHE_THRESHOLD):
            self.uncached_blob = blob_target(self.studio)
            if self.uncached_blob >= 0:
                tail = max(tail,1)
        var boundary = len(self.studio.layers[active].slots)-tail
        if not separate:
            count -= tail
        self.cached_range(0, stop, count, PRIMARY_IMAGE, not separate)
        if separate and style.grouped():
            h.begin_ink_group(style.opacity,style.mode)
        if self.behind and self.studio.active and style.visible:
            self.paint_live()
        if separate and pixels:
            # The preview replaces committed tiles in place, including erasure.
            # Leave the lower and upper vector images intact throughout a stroke.
            self.paint_active_pixels(active)
        elif separate:
            self.cached_range(index, index+1, boundary, AUXILIARY_IMAGE, True, True)
        if tail:
            _ = self.paint_range(index, index+1, boundary, False, separate)
        if self.path_type and style.visible and not self.path_type.value()[].tool.editing:
            var clipped = self.push_boundary(active,self.outline_cache)
            draw_path(self.path_type.value()[].path,self.page.x,self.page.y,self.page.scale,
                      self.studio.color,self.studio.diameter,True)
            if clipped:
                h.pop_clip()
        var filling = Bool(self.stamps) and Bool(self.stamps.value()[].fill)
        if (self.along or self.stamps) and not filling and style.visible:
            var clipped = self.push_boundary(active,self.outline_cache)
            if self.along:
                self.draw_batch(self.along.value()[].batch)
            else:
                self.draw_batch(self.stamps.value()[].batch)
            if clipped:
                h.pop_clip()
        if self.blending and style.visible:
            var clipped = self.push_boundary(active,self.outline_cache)
            self.blending.value()[].draw(self.page.x,self.page.y,self.page.scale)
            if clipped:
                h.pop_clip()
        if not self.behind and self.studio.active and style.visible:
            self.paint_live()
        if self.pen.draft.count() >= 2 and style.visible:
            var clipped = self.push_boundary(active,self.outline_cache)
            draw_path(self.pen.draft,self.page.x,self.page.y,self.page.scale,self.studio.color,self.studio.diameter)
            if clipped:
                h.pop_clip()
        if self.shape.active and style.visible:
            var clipped = self.push_boundary(active,self.outline_cache)
            self.shape.preview(self.page.x, self.page.y, self.page.scale, self.studio.color, self.studio.diameter)
            if clipped:
                h.pop_clip()
        if separate and style.grouped():
            h.end_ink_opacity()
        if pixels and self.pixel.job and self.pixel.job.value()[].trace:
            # Match the new layer's stacking position and normal opacity.
            ref trace = self.pixel.job.value()[].trace.value()
            if trace.path:
                draw_path(trace.path.value(),self.page.x,self.page.y,self.page.scale,
                          self.studio.color,1,True,wire=self.outline_cache)
                trace.displayed = True
        if filling:
            # Pattern fill creates its own normal layer just above this one.
            ref draft = self.stamps.value()[]
            ref boundary = draft.fill.value().boundary
            h.path_begin(boundary.even_odd)
            emit_path(boundary,self.page.x,self.page.y,self.page.scale)
            h.path_clip()
            self.draw_batch(draft.batch)
            h.pop_clip()
        if not self.cache_upper:
            _ = self.paint_range(index+1, len(self.studio.layers), 0)
        else:
            self.paint_upper(index+1,OVERLAY_IMAGE if separate else AUXILIARY_IMAGE)

    def brush_image(self, index: Int) -> BrushImage:
        return self.mirror.image(index,self.rays.cx(self.mirror,self.page.width),
                                 self.rays.cy(self.mirror,self.page.height),self.rays.tilt(self.mirror))

    def show_symmetry(self) -> Bool:
        return self.mirror != Mirror.OFF and self.preset != PEN_PRESET and self.preset != SHAPE_PRESET

    def paint_live(self):
        var clipped = self.push_boundary(self.studio.current_layer,self.outline_cache)
        var arc = self.guides.detail.collect(self.studio.live,self.live_prefix_from,
                                             len(self.studio.live.points),True)
        var closing = (self.preset == PENCIL_PRESET and
                       self.pencil.near(self.studio.live.points,Float64(self.page.scale)))
        for i in range(self.mirror.count()):
            var view = self.page
            view.reflection = self.brush_image(i)
            if len(arc):
                view.draw_display(arc,self.studio.color)
                continue
            if (self.preset == BLOB_PRESET and self.presets[self.preset].response.roundness < 100
                    and len(self.studio.live.points) <= OUTLINE_POINTS):
                view.broad_preview(self.studio.live.points,self.studio.color,self.presets[self.preset].response.nib(),
                                   self.studio.live.predicted_points)
                continue
            if closing:
                if self.pencil.mode == PencilMode.SOLID:
                    view.solid(self.studio.live.points,self.studio.color)
                else:
                    view.closed_polyline(self.studio.live.points)
                    h.path_paint_rgba(0,self.studio.color,Float32(self.studio.diameter)*view.scale)
                continue
            view.preview(self.studio.live,self.studio.color,self.preset == FILL_PRESET,self.live_prefix_from)

        if clipped:
            h.pop_clip()

    def width_brush(self) -> Bool:
        return favorites.supported(self.preset)

    def adjustable_nib(self) -> Bool:
        return self.preset == favorites.ANGLE or self.preset == BLOB_PRESET

    def brush_controls(self, left: Float32, bottom: Float32, rail: Float32, idle: Bool):
        var y = bottom-98
        if self.tuning:
            self.favorites.controls(left,y-Float32(150 if self.adjustable_nib() and not self.wide_tune else 50),
                                    rail,idle,CHROME,PANEL,PAPER,ACCENT)
            self.presets[self.preset].response.controls(left,y,rail,idle,CHROME,PANEL,PAPER,ACCENT,self.adjustable_nib(),self.wide_tune,self.tune_page)
            return
        var lift = Float32(50 if self.compact_brushes else 0)
        var snap_height = Float32(50 if self.guides.enabled else 0)
        var extra = snap_height+Float32(50 if self.show_symmetry() else 0)
        if self.preset == PENCIL_PRESET or self.preset == BLOB_PRESET:
            extra += 50
        h.rect(left-8, y-8-lift-extra, rail+16, 120+lift+extra, 14, CHROME)
        if self.show_symmetry():
            self.rays.controls(self.mirror,left,y-lift-50-snap_height,rail,idle,CHROME,PANEL,PAPER,ACCENT)
        if self.preset == PENCIL_PRESET:
            pencil_ui.controls(self.pencil,self.sketch_shapes,left,y-lift-extra,rail,idle,CHROME,PANEL,PAPER,ACCENT)
        elif self.preset == BLOB_PRESET:
            var width = min(Float32(144),rail/3)
            h.button(MERGE_BLOB,left,y-lift-extra,width,44,"Merge","",h.STYLE_TOOL,
                     ACCENT if self.merge_blobs else PANEL,CHROME if self.merge_blobs else PAPER,14)
            h.control_state(MERGE_BLOB,idle,self.merge_blobs)
            var label = String("Matching top fill" if self.merging() else
                               "Separate for Mirror" if self.merge_blobs and self.mirror != Mirror.OFF else
                               "Separate behind" if self.merge_blobs and self.behind else
                               "Opaque fills only" if self.merge_blobs else "Separate shapes")
            h.text(8,left+width+12,y-lift-extra,rail-width-12,44,label,14,color=PAPER)
        if self.guides.enabled:
            self.guides.controls(left,y-lift-50,rail,idle,CHROME,PANEL,PAPER,ACCENT,self.width_brush())
        for i in range(len(self.presets)):
            # Keep both rows at five wide on a phone.
            var split = (len(self.presets)+1)//2
            var second = self.compact_brushes and i >= split
            var start = split if second else 0
            var stop = split if self.compact_brushes and not second else len(self.presets)
            var step = (rail+4)/Float32(stop-start)
            var row = y if second else y-lift
            var chosen = i == self.preset
            var bg = ACCENT if chosen else PANEL
            var fg = CHROME if chosen else PAPER
            h.button(Int32(PRESET+i), left+step*Float32(i-start), row, step-4, 44, self.presets[i].name,
                     "", h.STYLE_TOOL, bg, fg, 14)
            h.control_state(Int32(PRESET+i), idle, chosen)
        var label = Float32(48 if rail < 400 else 124)
        var amount = String("Smooth " if rail >= 400 else "",Int(self.studio.smooth*100+0.5),"%")
        if self.width_brush():
            var caption = String("Tune  ",amount) if rail >= 400 else String("Tune")
            h.button(rp.SHOW,left,y+50,label-4,44,caption,"",h.STYLE_TOOL,PANEL,PAPER,14)
            h.control_state(rp.SHOW,idle,False)
        else:
            h.text(4,left+8,y+50,label-8,44,amount,14,weight=h.WEIGHT_BOLD,color=PAPER)
        var active = self.mirror != Mirror.OFF and not self.mirror.rotating()
        var mode = "Stop" if self.mirror.rotating() else "Both" if self.mirror == Mirror.BOTH else "Flip X" if self.mirror == Mirror.X else "Flip Y" if self.mirror == Mirror.Y else "Mirror"
        h.button(MIRROR,left+rail-212,y+50,60,44,mode,"",h.STYLE_TOOL,
                 ACCENT if active else PANEL,CHROME if active else PAPER,14)
        h.control_state(MIRROR,idle and self.preset != PEN_PRESET and self.preset != SHAPE_PRESET,active)
        h.button(sample_ui.SHOW,left+rail-148,y+50,44,44,"Eyedropper",icons.SAMPLE_COLOR,
                 h.STYLE_TOOL,PANEL,PAPER,14)
        h.control_state(sample_ui.SHOW,idle,False)
        h.slider(SMOOTH,left+label,y+50,max(Float32(20),rail-label-218),44,
                 "Smoothing", Float32(self.studio.smooth), ACCENT, PANEL)
        h.control_state(SMOOTH, idle, False)
        h.button(SNAP, left+rail-96, y+50, 44, 44, "Snapping", icons.TARGET,
                 h.STYLE_TOOL, ACCENT if self.guides.enabled else PANEL, CHROME if self.guides.enabled else PAPER, 14)
        h.control_state(SNAP, idle, self.guides.enabled)
        h.button(FOCUS, left+rail-44, y+50, 44, 44, "Hide tools", icons.EXPAND,
                 h.STYLE_TOOL, PANEL, PAPER, 14)
        h.control_state(FOCUS, idle and self.journal.writable(), False)

    def choose_brush(mut self, next_index: Int):
        self.tuning = False
        self.tune_page = rp.TunePage.BASIC
        self.rays.picking = False
        self.presets[self.preset].color = self.studio.color
        self.presets[self.preset].diameter = self.studio.diameter
        self.presets[self.preset].smooth = self.studio.smooth
        if self.guides.assisting() and not favorites.supported(next_index):
            self.guides.mode = guide_ui.ART
        self.preset = next_index
        self.studio.color = self.presets[next_index].color
        self.studio.diameter = self.presets[next_index].diameter
        self.studio.smooth = self.presets[next_index].smooth
        self.studio.tip = self.presets[next_index].tip
        self.eraser.selected = False
        self.nodes = Nodes()

    def vector_panel_height(self) -> Float32:
        if not self.selection.enabled:
            return Float32(pp.PANEL_HEIGHT if self.nodes.panel else 52)
        ref layout = self.selection.layout
        if layout.shown:
            return Float32(154 if layout.combining else (54 if layout.transferring else 104))
        return 106

    def below_panel(self, x: Float32, y: Float32) -> Bool:
        return ((self.file_menu and y >= room.file_layout(self.paper_top, self.paper_bottom).top)
                or (not self.focused and self.selected_slot() >= 0
                    and y >= self.paper_bottom-self.vector_panel_height())
                or (not self.focused and self.selection.enabled and self.selected_slot() < 0
                    and y >= self.paper_bottom-52)
                or (self.showing_layers and self.layers_left <= x < self.layers_right and y >= self.layers_top)
                or (self.pixel.positioning and y >= self.paper_bottom-pixels.TURN_HEIGHT)
                or (self.pixel.panel and y >= self.paper_bottom-self.pixel.panel_height())
                or (self.showing_brushes and y >= self.paper_bottom-(Float32(256 if self.adjustable_nib() and not self.wide_tune else 156) if self.tuning else
                    Float32(156 if self.compact_brushes else 106)+Float32(50 if self.guides.enabled else 0)
                    +Float32(50 if self.show_symmetry() else 0)+Float32(50 if self.preset == PENCIL_PRESET or self.preset == BLOB_PRESET else 0)))
                or (not self.on_pixels() and self.preset == SHAPE_PRESET and not self.focused and not self.nodes.selected
                    and not self.showing_layers and not self.showing_brushes and not self.file_menu
                    and not self.eraser.selected and y >= self.paper_bottom-self.shape.height()))

    def quick_controls(mut self, width: Float32, top: Float32, bottom: Float32, idle: Bool):
        var rail = min(width-16,Float32(650))
        var left = (width-rail)/2
        var right = left+rail
        var keys = 1 << (shortcuts.KEY_ESCAPE-1)
        var undo = idle and self.pixel.quick.value()[].can_undo()
        var redo = idle and self.pixel.quick.value()[].can_redo()
        if undo:
            keys |= 1 << (shortcuts.KEY_UNDO-1)
        if redo:
            keys |= 1 << (shortcuts.KEY_REDO-1)
        if idle:
            keys |= 1 << (shortcuts.KEY_FIT-1)
        shortcuts.publish(keys)
        var title = String("Quick Mask · Red is excluded" if rail >= 482 else "Quick Mask")
        if self.pixel.quick_pending():
            title = "Preparing…" if self.pixel.quick.value()[].preparing() else "Finishing…"
        elif self.status != "Moxi Ink":
            title = self.status
        h.text(1,left,top,rail-184,44,title,14,weight=h.WEIGHT_BOLD,color=PAPER)
        h.button(UNDO,right-180,top,48,44,"Undo",icons.UNDO,h.STYLE_TOOL,PANEL,PAPER,14)
        h.control_state(UNDO,undo,False)
        h.button(REDO,right-128,top,48,44,"Redo",icons.REDO,h.STYLE_TOOL,PANEL,PAPER,14)
        h.control_state(REDO,redo,False)
        h.button(slots.CANCEL_QUICK,right-76,top,76,44,"Cancel","",h.STYLE_TOOL,PANEL,PAPER,14)
        h.control_state(slots.CANCEL_QUICK,not self.pixel.quick_drawing,False)
        self.pixel.compact_spacing = rail < pixels.INLINE_SPACING
        self.pixel.compact_mask = rail < 480
        self.pixel.controls(left,bottom,rail,idle,True,False,CHROME,PANEL,PAPER,ACCENT)
        h.text(2,left,bottom+8,112,44,String("Size ",Int(self.pixel.diameter)," px"),14,color=PAPER)
        h.slider(SIZE,left+112,bottom+8,rail-112,44,"Brush diameter",self.pixel.size_value(),ACCENT,PANEL)
        h.control_state(SIZE,idle,False)

    def page_bounds(self) -> InkBounds:
        return InkBounds(0,0,Float64(self.page.width),Float64(self.page.height))

    def zoom_subject(self, id: Int32) -> InkBounds:
        if id == nav.FIT_DRAWING:
            if self.extent[].matches(self.studio,self.page_bounds()):
                return self.extent[].drawing
        elif self.on_pixels():
            return self.pixel_subject(id)
        elif id == nav.FIT_LAYER and self.extent[].matches(self.studio,self.page_bounds()):
            return self.extent[].layer
        return InkBounds.empty()

    def pixel_subject(self, id: Int32) -> InkBounds:
        # The paper clips both layer pixels and selection guides. Work in
        # page space throughout, independent of the current camera.
        ref layer = self.studio.layers[self.studio.current_layer]
        ref plane = self.studio.planes[layer.plane]
        var box = InkBounds(Float64(layer.origin.x),Float64(layer.origin.y),
                            Float64(layer.origin.x+plane.width),Float64(layer.origin.y+plane.height))
        if id == nav.FIT_SELECTION:
            var bounds = self.pixel.marquee.region.frame_bounds()
            if bounds[0] >= bounds[2] or bounds[1] >= bounds[3]:
                return InkBounds.empty()
            box = InkBounds(bounds[0],bounds[1],bounds[2],bounds[3])
        return nav.on_page(box,self.page.width,self.page.height)

    def layer_controls(mut self, left: Float32, bottom: Float32, rail: Float32, idle: Bool):
        var index = self.studio.current_layer
        var n = len(self.studio.layers)
        var style = self.studio.layers[index].style
        var y = bottom-44
        var pos = self.studio.order.position(index)
        var extra = Float32(0)
        # Keep the destructive mask Apply action out of the zoom editor.
        var show_channels = self.on_pixels() and not self.zoom_editing
        if show_channels:
            extra = masks.height(self.studio.planes[self.studio.layers[index].plane].mask)+slots.ROW
        self.layers_top = y-108-extra
        self.layers_left = left-8
        self.layers_right = self.layers_left+rail+16
        h.rect(self.layers_left, self.layers_top, self.layers_right-self.layers_left, 212+extra, 12, CHROME)
        if show_channels:
            if self.pixel.job and (self.pixel.job.value()[].mask or self.pixel.job.value()[].saved):
                var label = "Cancel save" if self.pixel.job.value()[].saved else "Cancel mask"
                h.button(pixels.STOP_JOB,left,y-100-extra,rail,44,label,"",h.STYLE_TOOL,ACCENT,CHROME,14)
                h.control_state(pixels.STOP_JOB,True,False)
            else:
                self.pixel.slots.controls(self.studio.selections,self.pixel.marquee.region.active(),
                    idle,self.journal.writable(),left,y-100-slots.ROW,rail,PANEL,PAPER,ACCENT,CHROME)
                masks.controls(self.studio.planes[self.studio.layers[index].plane].mask,
                               self.pixel.marquee.region.active(),idle,
                               idle and self.journal.writable() and self.studio.pixel_editable(index),
                               style.alpha_locked,left,y-100-extra,rail,PANEL,PAPER,ACCENT,CHROME)
        var ready = idle and self.journal.writable()
        if self.zoom_editing:
            nav.focus_controls(left,y-100,rail,idle,not self.zoom_subject(nav.FIT_LAYER).is_empty(),
                               not self.zoom_subject(nav.FIT_DRAWING).is_empty(),self.on_pixels(),
                               not self.zoom_subject(nav.FIT_SELECTION).is_empty(),PANEL,PAPER)
        else:
            var add = min(Float32(100),rail/5)
            h.button(pixels.PLACE,left+rail-2*add,y-100,add-4,44,"+ Image","",h.STYLE_TOOL,PANEL,PAPER,14)
            h.control_state(pixels.PLACE,ready and self.image_budget() > 0,False)
            h.button(pixels.NEW_PIXELS,left+rail-add,y-100,add,44,"+ Pixels","",h.STYLE_TOOL,ACCENT,CHROME,14)
            h.control_state(pixels.NEW_PIXELS,ready and n < MAX_LAYERS,False)
            if n == 1:
                h.text(4,left+6,y-100,rail-2*add-12,44,"New pixel layer",14,color=PAPER)
            else:
                var width = (rail-2*add)/4
                h.button(LAYER_BOTTOM,left,y-100,width-4,44,"Bottom","",h.STYLE_TOOL,PANEL,PAPER,14)
                h.button(LAYER_LOWER,left+width,y-100,width-4,44,"Lower","",h.STYLE_TOOL,PANEL,PAPER,14)
                h.button(LAYER_RAISE,left+2*width,y-100,width-4,44,"Raise","",h.STYLE_TOOL,PANEL,PAPER,14)
                h.button(LAYER_TOP,left+3*width,y-100,width-4,44,"Top","",h.STYLE_TOOL,PANEL,PAPER,14)
                h.control_state(LAYER_BOTTOM,ready and pos > 0,False)
                h.control_state(LAYER_LOWER,ready and pos > 0,False)
                h.control_state(LAYER_RAISE,ready and pos+1 < n,False)
                h.control_state(LAYER_TOP,ready and pos+1 < n,False)
        if self.zoom_editing:
            h.button(VIEW_ZOOM,left,y-50,48,44,"Back","",h.STYLE_TOOL,PANEL,PAPER,14)
            h.text_field(ZOOM_FIELD,left+52,y-50,rail-232,44,self.zoom_text,"0.1–6400","Zoom percent",16,PAPER,CHROME,ACCENT)
            h.text(6,left+rail-178,y-50,18,44,"%",14,color=PAPER)
            h.button(ZOOM_SET,left+rail-158,y-50,54,44,"Apply","",h.STYLE_TOOL,ACCENT,CHROME,14)
            h.control_state(ZOOM_SET,idle and parse_zoom(self.zoom_text) > 0,False)
            h.button(ZOOM_ACTUAL,left+rail-100,y-50,48,44,"1:1","",h.STYLE_TOOL,PANEL,PAPER,14)
            h.button(nav.PAN,left+rail-48,y-50,48,44,"Pan","",h.STYLE_TOOL,PANEL,PAPER,14)
            h.control_state(nav.PAN,idle,False)
            h.control_state(ZOOM_ACTUAL,idle,False)
        else:
            var deg = self.camera.angle*90/QUARTER
            var caption = String("View ", Int(deg+Float32(0.5 if deg >= 0 else -0.5)), "°")
            var outline_width = Float32(92 if rail >= 420 else 68)
            var start = left+outline_width+66
            h.button(VIEW_OUTLINE,left,y-50,outline_width,44,"Preview" if self.outlines else "Outline","",h.STYLE_TOOL,
                     ACCENT if self.outlines else PANEL,CHROME if self.outlines else PAPER,14)
            h.control_state(VIEW_OUTLINE,idle,self.outlines)
            h.button(VIEW_ZOOM,left+outline_width+4,y-50,58,44,"Zoom","",h.STYLE_TOOL,PANEL,PAPER,14)
            h.control_state(VIEW_ZOOM,idle,False)
            if rail >= 500:
                h.text(6,start+4,y-50,96,44,caption,14,weight=h.WEIGHT_BOLD,color=PAPER)
                start += 98
            h.button(TURN_LEFT,start,y-50,48,44,"−90°","",h.STYLE_TOOL,PANEL,PAPER,14)
            h.control_state(TURN_LEFT,idle,False)
            h.slider(VIEW_ANGLE,start+54,y-50,left+rail-start-108,44,"View angle",(deg+180)/360,ACCENT,PANEL)
            h.control_state(VIEW_ANGLE,idle,False)
            h.button(TURN_RIGHT,left+rail-48,y-50,48,44,"+90°","",h.STYLE_TOOL,PANEL,PAPER,14)
            h.control_state(TURN_RIGHT,idle,False)
        h.button(LAYER_DOWN, left, y, 50, 44, "↓", "", h.STYLE_TOOL, PANEL, PAPER, 14)
        h.control_state(LAYER_DOWN, idle and pos > 0, False)
        h.button(LAYER_UP, left+54, y, 50, 44, "↑", "", h.STYLE_TOOL, PANEL, PAPER, 14)
        h.control_state(LAYER_UP, idle and pos+1 < n, False)
        var title = String("Pixels " if self.on_pixels() else "Layer " if rail >= 390 else "L", index+1, " · ", pos+1, "/", n)
        if self.on_pixels():
            var compact = rail < 392
            var width = Float32(56 if compact else 100)
            var fx_width = Float32(48 if compact else 88)
            var fx_x = left+rail-88-width-fx_width
            if rail >= 490:
                if self.studio.layers[index].pixel_name.byte_length():
                    var space = max(3,Int((fx_x-left-114)/9)-7)
                    title = String(pos+1,"/",n," · ",layer_caption(self.studio.layers[index].pixel_name,space))
                h.text(3,left+110,y,fx_x-left-114,44,title,14,weight=h.WEIGHT_BOLD,color=PAPER)
            var count = len(self.studio.planes[self.studio.layers[index].plane].effects)
            var label = String("FX" if compact else "Effects")
            if count:
                label += String(" ",count)
            h.button(fx.OPEN,fx_x,y,fx_width,44,label,"",h.STYLE_TOOL,PANEL,PAPER,14)
            h.control_state(fx.OPEN,ready and self.studio.pixel_editable(index),False)
            h.button(pixels.DUPLICATE,left+rail-84-width,y,width,44,"Copy" if compact else "Duplicate","",h.STYLE_TOOL,PANEL,PAPER,14)
            h.control_state(pixels.DUPLICATE,ready and n < MAX_LAYERS and self.studio.pixel_editable(index),False)
        elif self.studio.layers[index].boundary.count():
            var width = min(Float32(86),rail-194)
            if rail >= 396:
                h.text(3,left+110,y,rail-198-width,44,title,14,weight=h.WEIGHT_BOLD,color=PAPER)
            h.button(RELEASE,left+rail-84-width,y,width,44,"Release","",h.STYLE_TOOL,PANEL,PAPER,14)
            h.control_state(RELEASE,idle and self.journal.writable() and self.studio.editable(index),False)
        else:
            h.text(3, left+116, y, rail-202, 44, title, 14, weight=h.WEIGHT_BOLD, color=PAPER)
        h.button(NEW_LAYER, left+rail-78, y, 78, 44, "+ Layer", "", h.STYLE_TOOL, ACCENT, CHROME, 14)
        h.control_state(NEW_LAYER, idle and self.journal.writable() and n < MAX_LAYERS, False)
        var step = (rail+4)/5
        var show = String("Hide") if style.visible else String("Show")
        var lock = String("Unlock") if style.locked else String("Lock")
        var opacity = String("Opacity " if step >= 115 else "",style.opacity,"%")
        h.button(VISIBILITY, left, y+50, step-4, 44, show, "", h.STYLE_TOOL, PANEL, PAPER, 14)
        h.control_state(VISIBILITY, idle and self.journal.writable(), not style.visible)
        h.button(LOCK, left+step, y+50, step-4, 44, lock, "", h.STYLE_TOOL, PANEL, PAPER, 14)
        h.control_state(LOCK, idle and self.journal.writable(), style.locked)
        h.button(OPACITY, left+2*step, y+50, step-4, 44, opacity, "", h.STYLE_TOOL, PANEL, PAPER, 14)
        h.control_state(OPACITY, idle and self.journal.writable(), False)

        h.button(op.SHOW,left+3*step,y+50,step-4,44,"Adjust opacity" if step >= 128 else "Adjust",
                 "",h.STYLE_TOOL,PANEL,PAPER,14)
        h.control_state(op.SHOW,idle and self.journal.writable(),False)

        if self.on_pixels():
            var label = ("Unlock alpha" if style.alpha_locked else "Lock alpha") if step >= 108 else "Alpha"
            h.button(pixels.LOCK_ALPHA,left+4*step,y+50,step-4,44,label,"",h.STYLE_TOOL,
                     ACCENT if style.alpha_locked else PANEL,CHROME if style.alpha_locked else PAPER,14)
            h.control_state(pixels.LOCK_ALPHA,idle and self.journal.writable(),style.alpha_locked)
        else:
            h.button(DRAW_BEHIND,left+4*step,y+50,step-4,44,"Draw behind" if step >= 108 else "Below","",
                     h.STYLE_TOOL,ACCENT if self.behind else PANEL,CHROME if self.behind else PAPER,14)
            h.control_state(DRAW_BEHIND,idle and (self.behind or len(self.studio.layers[index].slots) <= STACK_LIMIT),self.behind)

    def layer_action(mut self, id: Int32):
        self.nodes.deselect()
        var index = self.studio.current_layer
        var style = self.studio.layers[index].style
        if id == LAYERS:
            self.showing_brushes = False
            self.pixel.slots.reset_mode()
            self.zoom_editing = False
            self.showing_layers = not self.showing_layers
            return
        if id == RELEASE:
            if not self.showing_layers or not self.journal.writable():
                return
            var record = log.release_record(index)
            if not self.journal.admit(len(record)):
                return
            try:
                self.studio.release_clip(index)
                self.journal.write(record^)
                self.layer_epoch += 1
                self.status = "Clip released"
            except:
                self.status = "Choose an editable clipped layer"
            return
        var pos = self.studio.order.position(index)
        if LAYER_BOTTOM <= Int(id) <= LAYER_TOP:
            if not self.showing_layers:
                return
            var target = (0 if id == LAYER_BOTTOM else len(self.studio.layers)-1 if id == LAYER_TOP
                          else pos-1 if id == LAYER_LOWER else pos+1)
            if self.journal.reorder(self.studio,index,target):
                self.layer_epoch += 1
                self.status = "Moxi Ink"
            return
        if id == LAYER_UP or id == LAYER_DOWN:
            var adjacent = pos + (1 if id == LAYER_UP else -1)
            if 0 <= adjacent < len(self.studio.layers):
                var next_index = self.studio.order.at(adjacent)
                if self.export_job.editable:
                    self.export_job.cancel()
                self.studio.current_layer = next_index
                self.layer_epoch += 1
            return
        if id == pixels.PLACE:
            if self.image_budget() > 0:
                docs.choose_image_layer()
            return
        if id == pixels.NEW_PIXELS or id == pixels.DUPLICATE:
            if self.showing_layers:
                try:
                    var created = (pixels.duplicate(self.studio,self.journal) if id == pixels.DUPLICATE
                                   else pixels.create(self.studio,self.journal,self.page.width,self.page.height))
                    if created:
                        self.layer_epoch += 1
                        self.showing_layers = False
                        self.eraser.selected = False
                        self.status = "Moxi Ink"
                except error:
                    self.status = String(error)
            return
        if id == NEW_LAYER:
            index = len(self.studio.layers)
            style = LayerStyle(True, False, 100)
        elif id == VISIBILITY:
            style.visible = not style.visible
        elif id == pixels.LOCK_ALPHA:
            if not self.showing_layers or not self.on_pixels():
                return
            style.alpha_locked = not style.alpha_locked
        elif id == LOCK:
            style.locked = not style.locked
        elif id == op.APPLY:
            style.opacity = self.opacity_draft
            style.mode = self.mode_draft
        elif id == OPACITY:
            style.opacity = 50 if style.opacity == 100 else (25 if style.opacity == 50 else 100)
        if self.journal.admit(log.STYLE_BYTES) and self.studio.change_layer(index, style):
            self.layer_epoch += 1
            if style.alpha_locked:
                self.eraser.selected = False
            self.journal.layer(index, style, self.page.width, self.page.height)
            self.status = "Moxi Ink"

    def handles(mut self, right: Float32):
        var delta = self.studio.offset(self.nodes.slot)
        var row = Int(self.studio.marks[self.nodes.slot].curve)
        if row >= 0:
            anchors(self.studio.curves[row],self.nodes.vertex,
                    self.page.x+Float32(delta.x)*self.page.scale,
                    self.page.y+Float32(delta.y)*self.page.scale,self.page.scale)
            var target = self.nodes.insertion
            if 0 <= target.segment < self.studio.curves[row].segment_count():
                var p = self.studio.curves[row]._segment(target.segment).at(target.t)
                var cx = self.page.x+Float32(p.x+delta.x)*self.page.scale
                var cy = self.page.y+Float32(p.y+delta.y)*self.page.scale
                h.ellipse(cx-8,cy-8,16,16,0xFFFFFFFF)
                h.stroke_ellipse(cx-7,cy-7,14,14,2,0x2059CDFF)
                h.rect(cx-4,cy-1,8,2,1,0x2059CDFF)
                h.rect(cx-1,cy-4,2,8,1,0x2059CDFF)
            return
        ref points = self.studio.marks[self.nodes.slot].points
        var last_x = Float32(-10000)
        var last_y = last_x
        for i in range(0, len(points), max(1, len(points)//512)):
            var x = self.page.px(delta.apply(points[i]))
            var y = self.page.py(delta.apply(points[i]))
            if (x-last_x)*(x-last_x)+(y-last_y)*(y-last_y) >= 18*18:
                h.stroke_ellipse(x-3, y-3, 6, 6, 3, PAPER)
                h.stroke_ellipse(x-3, y-3, 6, 6, 1.5, 0x2059CDFF)
                last_x = x
                last_y = y
        var v = delta.apply(points[self.nodes.vertex])
        var cx = self.page.px(v)
        var cy = self.page.py(v)
        if not self.nodes.active or not self.nodes.resizing:
            self.nodes.direction = -1 if cx+GRIP_OFFSET+12 > right else 1
        var gx = cx+Float32(self.nodes.direction)*GRIP_OFFSET
        if self.studio.marks[self.nodes.slot].filled:
            h.stroke_ellipse(cx-7, cy-7, 14, 14, 5, PAPER)
            h.stroke_ellipse(cx-7, cy-7, 14, 14, 3, 0x2059CDFF)
            return
        h.line(cx, cy, gx, cy, 3, PAPER)
        h.line(cx, cy, gx, cy, 1.5, 0x2059CDFF)
        h.stroke_ellipse(cx-7, cy-7, 14, 14, 5, PAPER)
        h.stroke_ellipse(cx-7, cy-7, 14, 14, 3, 0x2059CDFF)
        h.rect(gx-9, cy-9, 18, 18, 4, CHROME)
        h.rect(gx-7, cy-7, 14, 14, 3, ACCENT)

    def move_node(mut self, sample: InkSample, end: Bool):
        var aligned = self.guides.drag(self.studio, self.nodes, sample)
        if self.nodes.drag(self.studio, aligned):
            self.layer_epoch += 1
        if end and self.nodes.moved and self.nodes.slot >= 0:
            var curve = self.studio.marks[self.nodes.slot].curve >= 0
            var size = log.KNOT_BYTES if curve else log.POINT_BYTES
            if self.nodes.grip == EDGE:
                size = path_wire.PAIR_BYTES
            if not self.journal.admit(size):
                self.nodes.cancel(self.studio)
                self.layer_epoch += 1
                return
        if end and self.nodes.finish(self.studio):
            if self.nodes.grip == EDGE:
                var patch = self.studio.patches[self.studio.patch_cursor-1].after
                self.journal.write(path_wire.encode(self.nodes.slot,patch))
            elif self.studio.marks[self.nodes.slot].curve >= 0:
                self.journal.knot(self.studio.knot_edits[self.studio.knot_cursor-1])
            else:
                self.journal.point(self.studio.edits[self.studio.edit_cursor-1])
        elif end and self.nodes.moved:
            # Cancelled or rejected drags must drop any cached preview.
            self.layer_epoch += 1

    def on_pixels(self) -> Bool:
        return self.studio.is_pixel(self.studio.current_layer)

    def position_pixels(mut self, origin: PixelOrigin) raises:
        if pixels.reposition(self.studio,self.journal,origin):
            self.layer_epoch += 1
            self.status = "Moxi Ink"

    def restart_gradient(mut self, mapping: Bool = False) raises:
        # Repaint from the unmodified layer. Drag updates only move the guide.
        self.studio.cancel_pixels()
        self.studio.begin_pixels(self.studio.current_layer,self.pixel.marquee.region)
        if mapping:
            var next = pixels.PixelJob(self.studio,self.pixel.gradient)
            if self.pixel.job:
                next.comparison = self.pixel.job.value()[].comparison
                next.comparison.editing()
            self.pixel.job = OwnedPointer(next^)
            return
        var ramp = self.pixel.gradient.ramp(self.studio,self.pixel.alpha)
        self.pixel.job = OwnedPointer(pixels.PixelJob(self.studio,ramp))

    def adjustment_point(mut self, id: Int, x: Float32, y: Float32, source: Int,
                         begin: Bool, end: Bool, cancel: Bool):
        if self.pixel.job.value()[].picker:
            var inside = self.paper_top <= y < self.paper_bottom and self.page.contains(x,y)
            if self.pixel.job.value()[].picker.value().released(id,source,inside,begin,end,cancel):
                try:
                    self.pixel.job.value()[].pick_tone(self.studio,self.pixel.marquee.region,self.page.sample(id,x,y))
                except error:
                    self.pixel.abort(self.studio)
                    self.status = String(error)
            return
        # The curve graph sits above the divider. Either gesture retains
        # the contact until release, including when crossing the graph.
        if self.pixel.job.value()[].curves and not self.pixel.job.value()[].comparison.dragging():
            self.curve_point(id,x,y,source == nav.PEN,begin,end,cancel)
            if not self.pixel.job or self.pixel.job.value()[].curves.value().dragging:
                return
        if not self.pixel.job.value()[].comparison.split():
            return
        if begin and not (self.paper_top <= y < self.paper_bottom and self.page.contains(x,y)):
            return
        var split = self.pixel.job.value()[].comparison.view()
        var offset = self.page.y if split.horizontal else self.page.x
        var origin = offset+Float32(split.origin(self.viewport))*self.page.scale
        var length = Float32(split.extent(self.viewport))*self.page.scale
        var coordinate = self.page.view.inverse_y(x,y) if split.horizontal else self.page.view.inverse_x(x,y)
        self.pixel.job.value()[].comparison.point(id,source,coordinate,origin,length,begin,end,cancel)

    def curve_point(mut self, id: Int, x: Float32, y: Float32, pen: Bool,
                    begin: Bool, end: Bool, cancel: Bool):
        ref job = self.pixel.job.value()[]
        if not job.writer and job.curves.value().point(id,x,y,pen,begin,end,cancel):
            try:
                if job.filters:
                    job.filters.value().edit_curve(job.curves.value().spec)
                else:
                    job.preview_curves(self.studio,self.pixel.marquee.region)
            except error:
                self.pixel.abort(self.studio)
                self.status = String(error)

    def pixel_handle_point(mut self, id: Int, x: Float32, y: Float32, pen: Bool,
                         begin: Bool, end: Bool, cancel: Bool):
        if begin and not self.paper_top <= y < self.paper_bottom-pixels.PANEL_HEIGHT:
            return
        try:
            self.pixel.job.value()[].handle_point(self.studio,self.page.sample(id,x,y),
                Float64(self.page.scale),pen,begin,end,cancel)
        except error:
            self.pixel.abort(self.studio)
            self.status = String(error)

    def pixel_gradient_point(mut self, id: Int, x: Float32, y: Float32, pen: Bool,
                       begin: Bool, end: Bool, cancel: Bool):
        if self.pixel.job.value()[].writer or (begin and
                (not self.paper_top <= y < self.paper_bottom-gradients.PREVIEW_HEIGHT or not self.page.contains(x,y))):
            return
        var point = self.page.sample(id,x,y)
        if self.pixel.gradient.drag(point,Float64(self.page.scale),pen,begin,end,cancel):
            try:
                self.restart_gradient()
            except error:
                self.pixel.abort(self.studio)
                self.status = String(error)

    def pixel_to(mut self, point: InkSample, end: Bool, pen: TiltNib = TiltNib.fallback()):
        try:
            if self.pixel.quick_drawing:
                self.pixel.quick_to(point,end,pen)
                return
            if self.pixel.marquee.dragging:
                self.pixel.marquee.drag(point,end)
                return
            if self.pixel.dragging:
                self.pixel.drag(self.studio.layers[self.studio.current_layer].origin,point)
                if end:
                    self.pixel.dragging = False
                    var position = self.pixel.preview
                    self.position_pixels(position)
                return
            if self.pixel.choosing_seed:
                if point.valid():
                    self.pixel.gradient.handles[].axis.end = point
                if end:
                    self.pixel.choosing_seed = False
                    if not point.valid():
                        self.studio.cancel_pixels()
                        return
                    if self.pixel.marquee.picking_color():
                        self.pixel.job = OwnedPointer(pixels.PixelJob(self.studio,point,0,
                            self.pixel.marquee.tolerance,self.pixel.marquee.armed))
                    elif self.pixel.bucket and self.pixel.gradient.kind == gradients.GRADIENT:
                        var ramp = self.pixel.gradient.ramp(self.studio,self.pixel.alpha)
                        self.pixel.job = OwnedPointer(pixels.PixelJob(self.studio,ramp))
                    else:
                        var color = (self.studio.color & 0xFFFFFF00) | UInt32(self.pixel.alpha)
                        self.pixel.job = OwnedPointer(pixels.PixelJob(self.studio,point,color,self.pixel.threshold,
                                                                    pattern=self.pixel.gradient.pattern()))
                return
            self.pixel.draw(self.studio,point,end,pen)
            if end:
                self.pixel.finish(self.studio,self.journal)
        except error:
            self.pixel.abort(self.studio)
            self.status = String(error)

    def busy(self) -> Bool:
        return (Bool(self.pixel.job) or self.studio.pixel_target >= 0 or self.pixel.dragging or self.pixel.marquee.dragging or self.pixel.quick_drawing or Bool(self.path_type) or self.guides.rulers.active or self.shape.active or self.pen.active or self.studio.active or self.eraser.active
                or self.nodes.active or self.selection.active or Bool(self.tracing) or self.choosing_match or Bool(self.matching) or Bool(self.transform_draft)
                or Bool(self.bucket) or Bool(self.builder) or Bool(self.cycling) or Bool(self.palette) or Bool(self.mixing) or Bool(self.stamps) or Bool(self.along) or Bool(self.blending) or Bool(self.sampler) or Bool(self.width_draft) or Bool(self.paint_draft) or Bool(self.simplify_draft) or Bool(self.knife) or Bool(self.redraw) or Bool(self.anchors_draft) or Bool(self.contour_draft) or self.opacity_draft > 0)

    def select_to(mut self, point: InkSample, end: Bool):
        self.selection.drag(point, end)
        if end and self.selection.finish(self.studio, self.journal):
            self.layer_epoch += 1

    def cancel(mut self):
        self.pixel.abort(self.studio)
        self.guides.cancel_point()
        self.close_stamps()
        if self.guides.armed():
            self.guides.rulers.cancel()
            self.status = "Moxi Ink"
        self.rays.picking = False
        if self.bucket:
            self.bucket = None
            self.layer_epoch += 1
        self.builder = None
        if self.palette:
            self.palette = None
            self.layer_epoch += 1
        self.cycling = None
        self.along = None
        self.blending = None
        self.sampler = None
        if self.opacity_draft:
            self.opacity_draft = 0
            self.layer_epoch += 1
        if self.contour_draft:
            self.studio.refresh_bounds(self.contour_draft.value().slot)
            self.contour_draft = None
            self.layer_epoch += 1
        if self.mixing:
            if self.mixing.value().op == BooleanOp.DIVIDE:
                self.studio.refresh_bounds(self.mixing.value().lower)
            self.studio.refresh_bounds(self.mixing.value().target)
            self.mixing = None
            self.layer_epoch += 1
            self.status = "Moxi Ink"
        if self.knife:
            self.studio.refresh_bounds(self.knife.value().slot)
            self.knife = None
            self.layer_epoch += 1
        if self.anchors_draft:
            self.studio.refresh_bounds(self.anchors_draft.value()[].slot)
            self.anchors_draft = None
            self.layer_epoch += 1
        if self.redraw:
            self.studio.refresh_bounds(self.redraw.value()[].slot)
            self.redraw = None
            self.layer_epoch += 1
        if self.simplify_draft:
            self.studio.refresh_bounds(self.simplify_draft.value().slot)
            self.simplify_draft = None
            self.layer_epoch += 1
        if self.paint_draft:
            self.studio.refresh_bounds(self.paint_draft.value().slot)
            self.paint_draft = None
            self.layer_epoch += 1
        if self.width_draft:
            self.studio.refresh_bounds(self.width_draft.value().edit.slot)
            self.width_draft = None
            self.layer_epoch += 1
        self.transform_draft = None
        self.repeating = None
        self.tracing = None
        self.matching = None
        self.choosing_match = False
        if self.shape.active:
            self.shape.cancel()
        if self.pen.active:
            self.pen.back()
        if self.selection.active or self.selection.pending or self.selection.merging:
            self.selection.cancel()
        if self.nodes.active:
            self.nodes.cancel(self.studio)
            self.layer_epoch += 1
        if self.eraser.active:
            self.eraser.cancel(self.studio)
            self.layer_epoch += 1
        if self.studio.active:
            self.cancel_live()

    def begin(mut self, sample: InkSample, inverted: Bool = False, pen: TiltNib = TiltNib.fallback()) -> Bool:
        if self.busy() or not sample.valid():
            return False
        if self.on_pixels():
            try:
                if self.pixel.mirror.rays.picking and not inverted:
                    self.pixel.mirror.rays.place(self.pixel.mirror.mode,sample.x,sample.y)
                    return False
                if self.pixel.quick:
                    if self.pixel.quick_pending() or not self.journal.writable():
                        return False
                    self.pixel.begin_quick(self.studio,sample,inverted,self.page.width,self.page.height,self.page.scale,pen)
                    return True
                if self.pixel.picking and not inverted:
                    self.status = "Moxi Ink" if self.pixel.pick(self.studio,sample) else "No visible pixel"
                    return False
                if not self.journal.writable() or not self.studio.pixel_editable(self.studio.current_layer):
                    return False
                if (self.pixel.mask_layer < 0 and (inverted or self.eraser.selected)
                        and self.studio.layers[self.studio.current_layer].style.alpha_locked):
                    self.status = "Unlock alpha to erase"
                    return False
                self.export_job.cancel()
                self.raster.cancel()
                if self.pixel.marquee.picking_color() and not inverted:
                    self.studio.begin_pixels(self.studio.current_layer)
                    self.pixel.choosing_seed = True
                    return True
                if self.pixel.marquee.armed and not inverted:
                    self.pixel.marquee.begin(sample,self.page.scale)
                    return True
                if self.pixel.clone.choosing and not inverted:
                    self.status = "Moxi Ink" if self.pixel.clone.pick(self.studio,sample) else "Choose a point on the layer"
                    return False
                if self.pixel.positioning and not inverted:
                    self.pixel.start_move(self.studio.layers[self.studio.current_layer].origin,sample)
                    return True
                self.pixel.begin(self.studio,sample,inverted or self.eraser.selected,self.eraser.diameter,
                                 self.page.width,self.page.height,self.page.scale,pen)
                return True
            except error:
                self.pixel.abort(self.studio)
                self.status = String(error)
                return False
        if self.guides.armed() and self.showing_brushes:
            if inverted:
                return False
            var accepted = self.guides.rulers.begin(sample,Float64(self.page.scale))
            if not accepted:
                self.status = "Tap closer to a guide"
            return accepted
        if not self.journal.writable() or not self.studio.editable(self.studio.current_layer):
            return False
        if self.rays.picking and self.showing_brushes and self.show_symmetry() and not inverted:
            self.rays.place(self.mirror,sample.x,sample.y)
            self.status = "Moxi Ink"
            return False
        # Erasing and node drags mutate the preview before the history
        # revision changes. Never let a staged export observe that preview.
        if inverted or self.nodes.selected or self.eraser.selected:
            self.export_job.cancel()
            self.raster.cancel()
        if not inverted and self.selection.enabled:
            ref layout = self.selection.layout
            if layout.shown and layout.transferring:
                return False
            if layout.shown and layout.key_mode:
                try:
                    var sweep = InkSweep(sample.x,sample.y,sample.x,sample.y,8/Float64(self.page.scale))
                    var key = pick_key(self.studio,self.selection.result.slots,sweep)
                    if key >= 0:
                        layout.key = key
                        layout.key_bounds = self.studio.bounds(key)
                        self.status = "Moxi Ink"
                    else:
                        self.status = "Tap a selected object"
                except:
                    self.status = "Try a smaller selection"
                return False
            self.selection.begin(sample, Float64(self.page.scale))
            if not self.selection.moving:
                self.selection_color = 0
            return True
        if not inverted and self.nodes.selected:
            self.guides.showing = False
            self.nodes.begin(self.studio, sample, Float64(self.page.scale))
            self.selection_color = 0
            return True
        if not inverted and not self.eraser.selected:
            if self.preset == SHAPE_PRESET:
                self.showing_brushes = False
                self.showing_layers = False
                var corner = self.guides.target(self.studio, sample, Float64(self.page.scale))
                return len(self.studio.marks) < log.MAX_MARKS and self.shape.begin(corner)
            if self.preset == PEN_PRESET:
                self.showing_brushes = False
                self.showing_layers = False
                var target = self.guides.target(self.studio, sample, Float64(self.page.scale))
                return len(self.studio.marks) < log.MAX_MARKS and self.pen.begin(target, Float64(self.page.scale))
            if self.behind and len(self.studio.layers[self.studio.current_layer].slots) > STACK_LIMIT:
                self.status = "Layer full · Turn off Below"
                return False
            var profile = self.presets[self.preset].response
            self.guides.begin_stroke(sample,self.width_brush(),Float64(self.page.scale))
            # Explicit end lengths replace the Taper preset’s sample-count falloff.
            self.studio.tip = self.presets[self.preset].tip
            if self.studio.tip == BrushTip.TAPER and profile.taper.enabled():
                self.studio.tip = BrushTip.ROUND
            var started = (len(self.studio.marks) < log.MAX_MARKS
                           and self.studio.start(sample,self.preset == PENCIL_PRESET,profile.minimum,
                                                 profile.speed,Float64(self.page.scale),profile.steady,
                                                 profile.midpoint,profile.smooth_pressure))
            if started and self.preset == favorites.ANGLE:
                # Contact is a round dot. Fix the nib before the first tangent.
                self.studio.live.brush.nib = AngleNib(profile.angle,profile.roundness)
            if started and self.guides.ring.enabled():
                # Filtered positions would pull chords inside the guide.
                # Only change this live stroke, leaving the brush preset intact.
                self.studio.live.brush.smooth = 0
                self.studio.live.brush.steady = False
            return started
        var radius = Float64(self.eraser.diameter/2)/Float64(self.page.scale)
        if self.eraser.begin(self.studio, sample, radius):
            self.layer_epoch += 1
        return self.eraser.active

    def shape_to(mut self, sample: InkSample, end: Bool):
        try:
            var corner = self.guides.target(self.studio, sample, Float64(self.page.scale))
            self.shape.update(corner, self.page.scale, end)
            if end:
                self.shape.active = False
                if self.shape.path.count() >= 2:
                    var path = self.shape.path^
                    self.shape.path = BezierPath()
                    if not self.journal.admit_curve(path):
                        return
                    self.studio.append_curve(path^, self.studio.color, self.studio.diameter,
                                             self.studio.current_layer, filled=self.shape.use_fill())
                    self.journal.curve(self.studio, self.page.width, self.page.height)
                    self.status = "Moxi Ink"
        except:
            self.shape.cancel()
            self.status = "Shape could not be added"

    def pen_to(mut self, sample: InkSample, end: Bool):
        self.pen.drag(self.guides.adjusted(sample), Float64(self.page.scale))
        if end:
            self.pen.active = False
            if self.pen.closing:
                self.pen.closing = False
                self.finish_path(True)

    def finish_path(mut self, closed: Bool, filled: Bool = False):
        if self.pen.draft.count() < 2 or not self.journal.writable():
            return
        # Keep the original draft until the bounded spatial representation fits.
        var path = BezierPath()
        path._knots = self.pen.draft._knots.copy()
        if closed:
            connect(path,path.count()-1)
            path.set_closed(True)
        try:
            if not self.journal.admit_curve(path):
                return
            self.studio.append_curve(path^, self.studio.color, self.studio.diameter,
                                     self.studio.current_layer, filled=filled)
            self.journal.curve(self.studio, self.page.width, self.page.height)
            self.pen = Pen()
            self.status = "Moxi Ink"
        except:
            self.status = "Check the shape · Try Back"

    def sweep(mut self, sample: InkSample, end: Bool):
        if self.eraser.sweep(self.studio, sample):
            self.layer_epoch += 1
        if end and self.eraser.pending:
            self.eraser.seal(self.studio)
        elif end and self.eraser.active:
            self.finish_erase()

    def finish_erase(mut self):
        if self.eraser.cutting:
            if len(self.eraser.gaps):
                var command = cut_wire.encode(self.eraser.gaps)
                if self.journal.admit(len(command)):
                    try:
                        self.studio.cut_ink(self.eraser.gaps)
                        self.journal.write(command^)
                    except:
                        self.status = "Cut cancelled · Try fewer strokes"
            self.eraser.cancel(self.studio)
            return
        if not self.journal.admit_erase(len(self.eraser.hits)):
            self.eraser.cancel(self.studio)
            self.layer_epoch += 1
            return
        self.journal.erase(self.eraser.hits)
        self.eraser.finish(self.studio)

    def stroke_full(self) -> Bool:
        # Stop before the next vertex would make the entire mark unsavable.
        # Keep the stroke cancellable until lift, including late corrections.
        if not self.studio.active:
            return False
        var limit = log.mark_capacity(self.studio.current_layer)
        if self.behind and (self.preset == FILL_PRESET or self.studio.color & 255 != 255
                            or self.studio.layers[self.studio.current_layer].style.grouped()):
            # An opacity group cannot share the settled lower-layer image.
            limit = min(limit,MAX_SOURCE)
        return len(self.studio.live.samples) >= limit

    def cancel_live(mut self):
        if self.prefix.points:
            self.invalidate_prefix()
        self.studio.cancel()
        self.studio.live = LiveInk()

    def publish_brush_group(mut self, var stage: Studio, var mode: Mirror) -> Bool:
        # Preserve the original live samples until the entire edit fits.
        var layer = self.studio.current_layer
        var w = Float64(self.page.width)
        var hgt = Float64(self.page.height)
        try:
            var cx = self.rays.cx(mode,self.page.width)
            var cy = self.rays.cy(mode,self.page.height)
            var tilt: Optional[Int] = None
            if self.rays.custom(mode):
                tilt = self.rays.angle
            var data = symmetry_wire.encode(stage,mode,layer,w,hgt,self.behind,cx,cy,tilt)
            if mode != Mirror.OFF:
                expand_gesture(stage,mode,cx,cy,self.rays.tilt(mode))
            if not self.journal.admit(len(data)):
                return False
            self.journal.header(self.page.width,self.page.height)
            if not self.journal.writable():
                return False
            self.studio.active = False
            self.studio.append_group(stage^,layer,self.behind)
            if self.behind:
                self.layer_epoch += 1
            self.cancel_live()
            self.journal.write(data^)
            self.status = "Moxi Ink"
            return True
        except:
            self.studio.active = True
            return False

    def merging(self) -> Bool:
        return (self.merge_blobs and self.preset == BLOB_PRESET and self.mirror == Mirror.OFF
                and not self.behind and self.studio.color & 255 == 255)

    def retains_history_image(self, redo: Bool) -> Bool:
        if self.prefix.points or self.prefix.slot >= 0:
            return False
        if self.merging() and self.recent.retains_blob(self.studio,self.layer_epoch,self.uncached_blob,redo):
            return True
        return self.recent.retains(self.studio,self.layer_epoch,redo)

    def try_merge_blob(mut self, stroke: BezierPath) -> Bool:
        var slot = blob_target(self.studio)
        if slot < 0:
            return False
        try:
            var path = merge_blob(self.studio,slot,stroke)
            if not path.count():
                self.cancel_live()
                self.status = "Already filled"
                return True
            var data = simplify_wire.encode(slot,path,simplify_wire.REPLACE_FILL)
            if not self.journal.admit(len(data)):
                return False
            # The live samples still belong to the caller if capacity fails.
            self.studio.active = False
            self.studio.replace_fill(slot,path^)
            if self.uncached_blob != slot or self.recent.epoch != self.layer_epoch:
                self.invalidate_prefix()
            self.cancel_live()
            self.journal.write(data^)
            self.status = "Merged fill"
            return True
        except:
            self.studio.active = True
            return False

    def finish_brush_path(mut self, blob: Bool) -> Bool:
        # No publishing until admission and curve measurement both succeed.
        # If either fails, the ordinary mark still has all actual samples.
        try:
            var path = (self.presets[self.preset].response.nib().outline(self.studio.live.points,MAX_PATH_KNOTS) if blob else
                        pencil_path(self.studio.live.points,Float64(self.page.scale),self.studio.smooth,
                                    closure=self.pencil,shapes=self.sketch_shapes,
                                    samples=self.studio.live.samples))
            var filled = blob or (path.closed and self.pencil.mode == PencilMode.SOLID)
            if blob and self.merging() and self.try_merge_blob(path):
                return True
            if not path.count() or not self.journal.admit_curve(path):
                return False
            if self.behind or self.mirror != Mirror.OFF:
                var stage = Studio()
                stage.append_curve(path^,self.studio.color,self.studio.diameter,0,filled=filled)
                return self.publish_brush_group(stage^,self.mirror)
            self.studio.append_curve(path^,self.studio.color,self.studio.diameter,self.studio.current_layer,filled=filled)
        except:
            return False
        self.cancel_live()
        self.journal.curve(self.studio,self.page.width,self.page.height)
        self.status = "Separate fill" if blob and self.merging() else "Moxi Ink"
        return True

    def brush_limit(self, count: Int) -> Int:
        var limit = log.mark_capacity(self.studio.current_layer)
        if self.mirror != Mirror.OFF:
            limit = min(limit,self.mirror.source_limit())
        if self.behind:
            limit = min(limit,MAX_SOURCE)
        if self.preset == BLOB_PRESET:
            limit = min(limit,OUTLINE_POINTS)
        return min(limit,WIDTH_LIMIT) if count <= WIDTH_LIMIT else limit

    def refresh_rings(mut self):
        # Blob fits an outline with its own point and contour limits.
        if self.guides.ring.enabled() and self.preset != BLOB_PRESET:
            var limit = min(WIDTH_LIMIT,self.brush_limit(len(self.studio.live.points)))
            if self.presets[self.preset].response.taper.enabled():
                limit -= 2
            if self.guides.detail.refresh(self.guides.ring,self.studio.live,limit) and self.prefix.points:
                self.invalidate_prefix()

    def commit(mut self):
        self.refresh_rings()
        if self.guides.detail.actual:
            var size = len(self.studio.live.points)+self.guides.detail.actual
            var grouped = self.behind or self.mirror != Mirror.OFF
            if self.presets[self.preset].response.taper.enabled():
                size += 2
            if self.journal.admit_mark(size,self.studio.current_layer,grouped):
                var arc = self.guides.detail.collect(self.studio.live,0,len(self.studio.live.points))
                swap(arc,self.studio.live.points)
            # Cached ordinals refer to source samples, even on fallback.
            if self.prefix.points:
                self.invalidate_prefix()
        if self.width_brush() and self.presets[self.preset].response.taper.enabled():
            # Do not spend the last journal bytes on optional shoulders.
            var count = len(self.studio.live.points)
            var limit = self.brush_limit(count)
            var grouped = self.behind or self.mirror != Mirror.OFF
            if count < limit and not self.journal.admit_mark(min(limit,count+2),self.studio.current_layer,grouped):
                limit = count
            if self.presets[self.preset].response.taper.apply(self.studio.live.points,limit) and self.prefix.points:
                self.invalidate_prefix()
        var fallback = self.preset == PENCIL_PRESET or self.preset == BLOB_PRESET
        if fallback:
            if self.finish_brush_path(self.preset == BLOB_PRESET):
                return
            self.status = "Kept freehand ink"
        var filled = self.preset == FILL_PRESET
        if filled:
            # A tap places an editable spot. A sweep encloses the traced
            # region, with implicit closure shared by the renderer and SVG.
            ref points = self.studio.live.points
            var center = points[0]
            var tap = True
            for p in points:
                var dx = p.x-center.x
                var dy = p.y-center.y
                if (dx*dx+dy*dy)*Float64(self.page.scale)**2 > 4:
                    tap = False
                    break
            if tap:
                points.clear()
                for i in range(32):
                    var angle = Float64(i)*0.19634954084936207
                    points.append(InkVertex(center.x+cos(angle)*center.width/2,
                                            center.y+sin(angle)*center.width/2, 1))
            if not fill_valid(points):
                self.cancel_live()
                self.status = "Trace an area"
                return
        if self.mirror != Mirror.OFF:
            if len(self.studio.live.points) <= self.mirror.source_limit():
                var stage = Studio()
                stage.append_mark(Mark(self.studio.live.points.copy(),self.studio.color,0,filled))
                if self.publish_brush_group(stage^,self.mirror):
                    if fallback:
                        self.status = "Kept freehand ink"
                    return
            if self.prefix.points:
                self.invalidate_prefix()
            self.status = "Kept original only"
        if self.behind:
            # A failed reflection must never change the authored paint order.
            var points = List[InkVertex]()
            swap(points,self.studio.live.points)
            var stage = Studio()
            stage.append_mark(Mark(points^,self.studio.color,0,filled))
            if not self.publish_brush_group(stage^,Mirror.OFF):
                self.cancel_live()
                self.status = "Could not draw behind"
            elif self.mirror != Mirror.OFF:
                self.status = "Kept original only"
            elif fallback:
                self.status = "Kept freehand ink"
            return
        var record = self.journal.prepare_ink(self.studio,filled)
        if not len(record):
            self.cancel_live()
            return
        var slot = len(self.studio.marks)
        self.studio.commit(filled)
        if self.prefix.points:
            if (not self.outline_cache and self.prefix.slot < 0 and self.live_prefix_from == self.prefix.points
                    and self.prefix.epoch == self.layer_epoch and not filled
                    and self.prefix.layer == self.studio.current_layer
                    and len(self.studio.marks) == slot+1):
                self.prefix.slot = slot
                self.prefix.revision = self.studio.revision
            else:
                self.invalidate_prefix()
        self.journal.publish_ink(record^,self.page.width,self.page.height)

    def selected_slot(self) -> Int:
        if not self.nodes.selected:
            return -1
        if self.selection.enabled:
            if self.selection.pending or self.selection.merging or not len(self.selection.result.slots):
                return -1
            return self.selection.result.slots[0]
        return self.nodes.slot

    @staticmethod
    def delete_slots(mut studio: Studio, mut journal: log.Recovery, slots: List[Int]) -> Bool:
        var last = -1
        for i in slots:
            if i <= last or not studio.can_touch(i):
                return False
            last = i
        if last < 0 or not journal.admit_erase(len(slots)):
            return False
        for i in slots:
            studio.marks[i].hidden = True
        studio.finish_erase(slots)
        journal.erase(slots)
        return True

    def begin_match(mut self, properties: MatchSet):
        var slot = self.selected_slot()
        if slot < 0 or not self.studio.can_touch(slot):
            return
        try:
            self.matching = SamePaintScan.from_properties(
                self.studio, slot, properties, self.layer_epoch, tolerance=self.match_tolerance,
                weight_steps=self.match_weight_steps if properties.has(Attribute.WEIGHT) else 0
            )
            self.choosing_match = False
        except:
            self.status = "Choose a different property"

    def advance_match(mut self):
        # Input is modal until publication. Reset/open replaces the entire App,
        # so no scan survives a document change, even at the same revision.
        try:
            ref scan = self.matching.value()
            if scan.inverting():
                if not scan.advance(self.studio, self.layer_epoch, prior=self.selection.result.slots):
                    return
            elif not scan.advance_frame(self.studio, self.layer_epoch):
                return
            var result = self.matching.value().take_result(self.studio, self.layer_epoch)
            var box = not self.matching.value().whole_layer or self.selection.rectangular
            self.selection.clear()
            self.nodes = Nodes()
            self.nodes.selected = True
            self.selection.enabled = True
            self.selection.rectangular = box
            self.selection.result = result^
            self.selection_color = 0
            self.status = "Moxi Ink"
        except:
            self.status = "Selection cancelled"
        self.matching = None

    def begin_trace(mut self):
        var slot = self.selected_slot()
        if (slot < 0 or self.selection.enabled or not self.journal.writable()
                or len(self.studio.marks) >= log.MAX_MARKS):
            return
        try:
            self.tracing = TraceCopy(self.studio, slot, self.nodes.vertex, Float64(self.page.scale))
        except:
            self.status = "Choose a freehand line"

    def advance_trace(mut self):
        try:
            if not self.tracing.value().advance(self.studio):
                return
            var fitted = self.tracing.value().prepare(self.studio)
            if not self.journal.admit_curve(fitted.path):
                self.tracing = None
                return
            var anchor = fitted^.publish(self.studio)
            self.journal.curve(self.studio, self.page.width, self.page.height)
            self.nodes = Nodes()
            self.nodes.selected = True
            self.nodes.slot = len(self.studio.marks)-1
            self.nodes.vertex = anchor
            ref path = self.studio.curves[len(self.studio.curves)-1]
            self.nodes.knot = path._knots[anchor]
            self.selection_color = 0
            self.status = String("Pen copy · ", path.count(), " nodes")
        except:
            self.status = "Unable to fit stroke"
        self.tracing = None

    def can_repeat_transform(self) -> Bool:
        if (not self.last_transform or self.selected_slot() < 0 or not self.journal.writable()
                or not self.can_navigate() or self.on_pixels() or self.guides.placing
                or (self.selection.layout.shown if self.selection.enabled else self.nodes.panel)):
            return False
        var count = len(self.selection.result.slots) if self.selection.enabled else 1
        if self.last_transform.value().replace:
            return count <= transform.APPLY_MARKS
        return count <= replica.COPY_MARKS and len(self.studio.marks)+count <= log.MAX_MARKS

    def transform_again(mut self):
        if self.busy() or self.camera.navigating or not self.can_repeat_transform():
            return
        var last = self.last_transform.value()
        self.open_transform()
        if self.transform_draft:
            if not last.replace and not self.transform_draft.value()[].fits_copy:
                self.transform_draft = None
                self.status = "Select fewer marks"
                return
            self.transform_draft.value()[].recall(last)
            self.apply_transform(last.replace)

    def open_transform(mut self):
        var target = self.selected_slot()
        if target < 0 or not self.journal.writable():
            return
        try:
            var slots = List[Int]()
            if self.selection.enabled:
                if len(self.selection.result.slots) > transform.APPLY_MARKS:
                    raise Error("Too many marks")
                slots = self.selection.result.slots.copy()
            else:
                slots.append(target)
            self.transform_draft = OwnedPointer(tp.TransformPanel(self.studio,slots^,Float64(self.page.width),Float64(self.page.height)))
            self.status = "Moxi Ink"
        except:
            self.status = "Select fewer marks"

    def pick_pivot(mut self, x: Float32, y: Float32):
        if (self.repeating or self.transform_draft.value()[].mode == tp.GRID
                or self.transform_draft.value()[].individual()
                or not self.paper_top <= y < self.paper_bottom-Float32(self.transform_draft.value()[].panel_height()+7)
                or not self.page.contains(x,y)):
            return
        var p = self.page.sample(1,x,y)
        if p.valid():
            if self.transform_draft.value()[].mode == mp.SHOW:
                self.transform_draft.value()[].axis.x = p.x
                self.transform_draft.value()[].axis.y = p.y
                return
            if self.transform_draft.value()[].mode == tp.RADIAL:
                self.transform_draft.value()[].radial.x = p.x
                self.transform_draft.value()[].radial.y = p.y
                return
            self.transform_draft.value()[].pivot_x = p.x
            self.transform_draft.value()[].pivot_y = p.y
            self.transform_draft.value()[].custom = True

    def refresh_transform(mut self, slot: Int):
        if self.selection.enabled:
            self.selection.result.bounds = InkBounds.empty()
            for selected in self.selection.result.slots:
                self.selection.result.bounds = self.selection.result.bounds.union(self.studio.bounds(selected))
        else:
            self.nodes.clear_target()
            var row = Int(self.studio.marks[slot].curve)
            if row >= 0:
                self.nodes.knot = self.studio.curves[row]._knots[self.nodes.vertex]
            else:
                self.nodes.initial = self.studio.marks[slot].points[self.nodes.vertex]

    def apply_transform(mut self, replace: Bool):
        if not self.transform_draft or not self.journal.writable():
            return
        try:
            ref draft = self.transform_draft.value()[]
            if draft.revision != self.studio.revision:
                raise Error("Selection changed")
            if (replace and not draft.editable()) or (not replace and not draft.fits_copy):
                return
            if draft.mode == tp.GRID:
                self.repeating = OwnedPointer(RepeatDraft(self.studio,draft.slots,draft.grid.total(),
                    Float64(self.page.width),Float64(self.page.height),grid=draft.grid))
                return
            if draft.mode == tp.RADIAL:
                if not draft.changed():
                    return
                self.repeating = OwnedPointer(RepeatDraft(self.studio,draft.slots,draft.total,
                    Float64(self.page.width),Float64(self.page.height),radial=draft.radial))
                return
            var matrix = draft.matrix()
            if matrix.identity():
                return
            var settings = draft.remember(replace)
            var pivots = draft.pivots(self.studio)
            var limits = transform.TransformLimits.apply() if replace else transform.TransformLimits()
            var copied = transform.stage_transform(self.studio,draft.slots,matrix,limits,replacing=replace,pivots=pivots)
            if replace:
                var layer = self.studio.current_layer
                var command = transform_wire.encode(draft.slots,layer,matrix,pivots)
                if not self.journal.admit(len(command)):
                    return
                self.studio.replace_geometry(draft.slots,copied^,layer)
                self.journal.write(command^)
                self.layer_epoch += 1
                self.refresh_transform(draft.slots[0])
                self.status = "Moxi Ink"
            else:
                var data = transform.encode_transform(copied,self.studio.current_layer)
                if not self.journal.admit(len(data)):
                    return
                self.install_copy(copied^,data^)
            self.last_transform = settings
        except:
            self.status = "Transform failed · Select less"
        self.transform_draft = None
        self.repeating = None

    def advance_repeat(mut self):
        try:
            if not self.journal.writable():
                raise Error("Journal unavailable")
            ref job = self.repeating.value()[]
            if not job.advance(self.studio):
                return
            var copies = job.take(self.studio)
            var data = transform.encode_transform(copies, self.studio.current_layer)
            self.publish_copy(copies^, data^)
        except:
            self.status = "Repeat failed · Select less"
        self.repeating = None
        self.transform_draft = None

    def publish_copy(mut self, var copied: Studio, var data: List[UInt8]) raises:
        if self.journal.admit(len(data)):
            self.install_copy(copied^,data^)

    def install_copy(mut self, var copied: Studio, var data: List[UInt8], insertion: Int = 0, clip: Int = -1) raises:
        # A local stamp can be the first edit on a blank page. Admission
        # includes room for the header in that case.
        self.journal.header(self.page.width,self.page.height)
        if not self.journal.writable():
            raise Error("Cannot initialize drawing")
        var first = len(self.studio.marks)
        var layer = self.studio.current_layer
        var n = len(copied.marks)
        if clip >= 0:
            self.studio.draw_inside(clip,copied^)
            self.layer_epoch += 1
        else:
            self.studio.append_group(copied^,layer,insertion > 0,insertion,insertion > 0)
        self.journal.write(data^)
        self.selection.clear()
        self.nodes = Nodes()
        self.nodes.selected = True
        self.selection.enabled = True
        self.selection.rectangular = True
        for j in range(n):
            var i = self.studio.layers[layer].slots[insertion+j] if insertion else first+j
            self.selection.result.slots.append(i)
            self.selection.result.bounds = self.selection.result.bounds.union(self.studio.bounds(i))
        self.selection_color = 0
        self.status = "Moxi Ink"

    def repeat_selection(mut self, kind: replica.Repeat):
        var slot = self.selected_slot()
        if slot < 0 or not self.journal.writable():
            return
        var layer = self.studio.current_layer
        var w = Float64(self.page.width)
        var hgt = Float64(self.page.height)
        var step = 16.0/Float64(self.page.scale)
        try:
            var copied: Studio
            if self.selection.enabled:
                copied = replica.stage_copies(self.studio, self.selection.result.slots, kind, w, hgt, step)
            else:
                var one = List[Int]()
                one.append(slot)
                copied = replica.stage_copies(self.studio, one, kind, w, hgt, step)
            var data = replica.encode(copied, layer)
            self.publish_copy(copied^, data^)
        except:
            self.status = "Copy failed · Select less"

    def delete_selection(mut self):
        var target = self.selected_slot()
        if target < 0 or not self.journal.writable():
            return
        var changed: Bool
        if self.selection.enabled:
            changed = Self.delete_slots(self.studio, self.journal, self.selection.result.slots)
        else:
            var one = List[Int]()
            one.append(target)
            changed = Self.delete_slots(self.studio, self.journal, one)
        if changed:
            self.layer_epoch += 1
            self.selection.clear()
            self.nodes.deselect()
            self.selection_color = 0
            self.status = "Moxi Ink"

    def apply_color(mut self):
        var target = self.selected_slot()
        if target < 0 or not self.selection_color or not self.journal.writable():
            return
        var changed: Bool
        if self.selection.enabled:
            changed = self.journal.recolor(self.studio, self.selection.result.slots, self.selection_color)
        else:
            var one = List[Int]()
            one.append(target)
            changed = self.journal.recolor(self.studio, one, self.selection_color)
        if changed:
            self.layer_epoch += 1
            self.selection_color = 0
            self.status = "Moxi Ink"
        else:
            self.status = "Color unchanged"

    def arrange_action(mut self, id: Int, x: Float32):
        if not self.selection.enabled or self.selected_slot() < 0:
            return
        ref layout = self.selection.layout
        ref result = self.selection.result
        if id == ap.INSIDE:
            if (not layout.shown or not layout.transferring or not self.journal.writable()
                    or len(result.slots) != 1 or not self.studio.can_draw_inside(result.slots[0])):
                return
            var record = log.inside_record(result.slots[0])
            if not self.journal.admit(len(record)):
                return
            try:
                self.studio.draw_inside(result.slots[0])
                self.journal.write(record^)
                self.layer_epoch += 1
                self.selection.clear()
                self.selection.enabled = False
                self.selection_color = 0
                self.nodes = Nodes()
                self.status = String("Draw inside · Layer ",self.studio.current_layer+1)
            except:
                self.status = "Choose a smaller closed path"
            return
        if ap.LAYER <= id <= ap.CANCEL_LAYER:
            if not layout.shown or layout.key_mode or layout.combining:
                return
            if id == ap.LAYER or id == ap.CANCEL_LAYER:
                layout.transferring = id == ap.LAYER
                return
            var target = ap.destination(self.studio,id)
            if (not layout.transferring or not self.journal.writable() or target < 0
                    or len(result.slots) > STACK_LIMIT or not self.studio.can_touch(result.slots[0])):
                return
            var record = stack_wire.transfer(result.slots,target)
            if not self.journal.admit(len(record)):
                return
            try:
                self.studio.transfer(result.slots,target)
                self.journal.write(record^)
                self.layer_epoch += 1
                self.status = String("Moved to layer ",target+1)
                self.selection.mode = Combine.REPLACE
                layout.transferring = False
            except:
                self.status = "Check destination or drawing size"
            return
        if ap.BACK <= id <= ap.FRONT:
            if not layout.shown or layout.key_mode or not self.journal.writable() or len(result.slots) > STACK_LIMIT:
                return
            var depth = Depth(id-ap.BACK)
            var data = stack_wire.encode(result.slots,depth)
            if not self.journal.admit(len(data)):
                return
            try:
                if not self.studio.restack(result.slots,depth):
                    self.status = "Already at this edge"
                    return
                self.journal.write(data^)
                self.layer_epoch += 1
                self.status = "Moxi Ink"
            except:
                self.status = "Stack range or history limit"
            return
        if id < ap.START or id >= ap.KEY:
            layout.action(id,len(result.slots),x)
            self.status = "Tap a selected object" if layout.key_mode and layout.key < 0 else "Moxi Ink"
            if id == ap.SHOW and len(result.slots) > MAX_ARRANGE:
                self.status = "Align up to 65,536 objects"
            return
        if not layout.shown or not self.journal.writable() or (layout.key_mode and layout.key < 0):
            return
        try:
            var page = InkBounds.empty()
            if layout.page:
                page = InkBounds(0,0,Float64(self.page.width),Float64(self.page.height))
            var targets = arrange(self.studio,result.slots,Alignment(id-ap.START),layout.vertical,page,
                                  key=layout.key if layout.key_mode else -1,gap_units=layout.gap)
            if not len(targets):
                self.status = "Already aligned"
                return
            var data = arrange_wire.encode(targets,layout.vertical)
            if not self.journal.admit(len(data)):
                return
            if not self.studio.place_axis(targets,layout.vertical):
                self.status = "Cannot position selection"
                return
            self.journal.write(data^)
            self.layer_epoch += 1
            result.bounds = InkBounds.empty()
            for slot in result.slots:
                result.bounds = result.bounds.union(self.studio.bounds(slot))
            self.status = "Moxi Ink"
        except:
            self.status = "Try more space or fewer objects"

    def join_ends(self) -> Int:
        ref slots = self.selection.result.slots
        if not self.selection.enabled or len(slots) != 2:
            return -1
        return self.studio.join_ends(slots[1],slots[0])

    def select_result(mut self, slot: Int):
        self.layer_epoch += 1
        self.selection.clear()
        self.selection.enabled = False
        self.selection_color = 0
        self.nodes = Nodes()
        self.nodes.selected = True
        self.nodes.slot = slot
        self.nodes.knot = self.studio.curves[Int(self.studio.marks[slot].curve)]._knots[0]
        self.status = "Moxi Ink"

    def combine_action(mut self, id: Int):
        if (not self.selection.enabled or self.selected_slot() < 0
                or len(self.selection.result.slots) != 2 or not self.journal.writable()):
            return
        var upper = self.selection.result.slots[1]
        var lower = self.selection.result.slots[0]
        if not self.studio.can_combine(upper,lower):
            return
        if id == ap.COMBINE:
            self.selection.layout.action(id,2,0)
            self.status = ("Preview curves as lines" if self.studio.needs_linearization(upper,lower)
                           else "Two line paths · up to 256 nodes")
            return
        if not self.selection.layout.shown or not self.selection.layout.combining:
            return
        if id == ap.COMPOUND or id == ap.FLIP_FRONT:
            var reverse = id == ap.FLIP_FRONT
            var data = contour_wire.encode(upper,lower,contour_wire.FLIP_FRONT if reverse else contour_wire.COMPOUND)
            if not self.journal.admit(len(data)):
                return
            try:
                self.studio.make_compound(upper,lower,reverse)
                self.journal.write(data^)
                self.select_result(lower)
            except:
                self.status = "Cannot combine these paths"
            return
        if id == ap.BUILDER:
            try:
                self.builder = bu.Builder(self.studio,upper,lower,Float64(self.page.scale))
            except:
                self.status = "Check outlines · 256 nodes max"
            return
        var op = BooleanOp.DIVIDE if id == ap.DIVIDE else (BooleanOp.EXCLUDE if id == ap.EXCLUDE else BooleanOp(id-ap.UNION))
        if self.studio.needs_linearization(upper,lower):
            self.mixing = mix_ui.MixPanel(self.studio,upper,lower,op,Float64(self.page.scale))
            if op == BooleanOp.DIVIDE:
                self.studio.refresh_bounds(lower,True)
            self.studio.refresh_bounds(self.mixing.value().target,True)
            self.layer_epoch += 1
            return
        self.apply_mix(upper,lower,op,0)

    def bucket_action(mut self, id: Int, x: Float32):
        if self.bucket.value()[].library:
            self.bucket.value()[].swatch_action(id)
            return
        if id == bk.CANCEL:
            self.bucket = None
            self.layer_epoch += 1
            return
        ref draft = self.bucket.value()[]
        if draft.active:
            return
        if id == sw.SHOW:
            draft.removing = False
            draft.library = sw.Swatches()
        elif id == bk.SAME:
            draft.same = not draft.same
        elif bk.FIRST <= id < bk.CUSTOM:
            draft.choose(pigment(id-bk.FIRST))
            return
        elif id == bk.CUSTOM and x >= 0 and x <= 16777215:
            draft.custom = (UInt32(x) << 8) | 255
            draft.choose(draft.custom)
            return
        elif bk.GAPS <= id < bk.GAPS_END:
            var distance = bk.gap(id-bk.GAPS)
            try:
                draft.tool.set_gap(distance)
                draft.distance = distance
            except:
                draft.title = "Cannot bridge these gaps"
                return
        elif id == bk.REMOVE:
            draft.removing = not draft.removing
        elif id == bk.RESET:
            self.batch_dirty = True
            draft.tool.colors = List[UInt32](length=len(draft.tool.colors),fill=0)
            draft.tool.batch = Studio()
        elif id == bk.APPLY and len(draft.tool.batch.marks) and self.journal.writable():
            try:
                var positions = draft.tool.positions.copy()
                var n = len(draft.tool.batch.marks)
                var data = replica.encode(draft.tool.batch,self.studio.current_layer,True,draft.tool.first)
                if not self.journal.admit(len(data)):
                    return
                replica.decode(self.studio,data,behind=True)
                self.journal.write(data^)
                # Slots are global, but the insertion rotates just this layer.
                ref layer = self.studio.layers[self.studio.current_layer]
                for i in range(len(positions)):
                    self.selection.result.slots[i] = layer.slots[positions[i]+n]
                self.nodes.deselect()
                self.selection_color = 0
                self.layer_epoch += 1
                self.bucket = None
                self.status = "Moxi Ink"
            except:
                self.bucket.value()[].title = "Unable to add fills"
            return
        draft.refresh()

    def builder_action(mut self, id: Int):
        if id == bu.CANCEL:
            self.builder = None
            self.status = "Moxi Ink"
            return
        ref draft = self.builder.value()
        if draft.active:
            return
        if id == bu.ADD or id == bu.REMOVE:
            draft.removing = id == bu.REMOVE
        elif id == bu.CLEAR:
            draft.mask = 0
            draft.path = BezierPath()
            draft.refused = False
        elif (id == bu.COPY or id == bu.KEEP) and draft.path.count() and self.journal.writable():
            try:
                var copy = id == bu.COPY
                var curves = draft.graph.retains_curves()
                var data = builder_wire.encode(draft.upper,draft.lower,draft.path,copy,curves)
                if not self.journal.admit(len(data)):
                    return
                var path = draft.graph.merge(draft.mask)
                var slot = self.studio.build_shape(draft.upper,draft.lower,path^,copy,curves)
                self.journal.write(data^)
                self.builder = None
                self.select_result(slot)
            except:
                self.builder.value().refused = True

    def region_point(mut self, id: Int, x: Float32, y: Float32, stylus: Bool, begin: Bool,
                      end: Bool, cancel: Bool):
        var height = Float32(bk.HEIGHT if self.bucket else 52)
        var inside = self.paper_top <= y < self.paper_bottom-height and self.page.contains(x,y)
        if begin and not inside:
            return
        if self.bucket:
            if self.bucket.value()[].sample(self.page.sample(id,x,y),stylus,begin,end,cancel or not inside):
                self.batch_dirty = True
            return
        self.builder.value().sample(self.page.sample(id,x,y),stylus,begin,end,cancel)

    def mix_action(mut self, id: Int):
        ref draft = self.mixing.value()
        if id == mix_ui.CANCEL:
            self.cancel()
        elif mix_ui.FINE <= id <= mix_ui.COARSE or id == mix_ui.CURVES:
            draft.preview(self.studio,id)
            self.layer_epoch += 1
        elif id == mix_ui.COMPARE and draft.available:
            draft.original = not draft.original
            self.layer_epoch += 1
        elif id == mix_ui.APPLY and draft.showing() and self.journal.writable():
            var upper = draft.upper
            var lower = draft.lower
            var op = draft.op
            if draft.precision == mix_ui.CURVES:
                try:
                    if draft.parts:
                        var data = boolean_wire.division(upper,lower,draft.parts.value())
                        if not self.journal.admit(len(data)):
                            return
                        var parts = draft.parts.take()
                        self.cancel()
                        var slot = self.studio.install_division(upper,lower,parts^)
                        self.journal.write(data^)
                        self.select_result(slot)
                        return
                    var data = boolean_wire.resolved(upper,lower,op,draft.path)
                    if not self.journal.admit(len(data)):
                        return
                    var path = BezierPath()
                    swap(path,draft.path)
                    self.cancel()
                    var slot = self.studio.install_mix(upper,lower,op,path^)
                    self.journal.write(data^)
                    self.select_result(slot)
                except:
                    self.status = "Cannot apply curves"
                return
            var tolerance = draft.tolerance()
            self.cancel()
            self.apply_mix(upper,lower,op,tolerance)

    def apply_mix(mut self, upper: Int, lower: Int, op: BooleanOp, tolerance: Float64):
        var data = boolean_wire.encode(upper,lower,op,tolerance)
        if not self.journal.admit(len(data)):
            return
        try:
            var slot = self.studio.boolean_paths(upper,lower,op,tolerance)
            self.journal.write(data^)
            self.select_result(slot)
        except:
            self.status = "Empty or ambiguous result"

    def join_paths(mut self):
        var ends = self.join_ends()
        if ends < 0 or not self.journal.writable():
            return
        var upper = self.selection.result.slots[1]
        var lower = self.selection.result.slots[0]
        var data = contour_wire.encode(upper,lower,ends)
        if not self.journal.admit(len(data)):
            return
        try:
            self.studio.join_outlines(upper,lower,ends)
            self.journal.write(data^)
            self.select_result(upper)
        except:
            self.status = "Cannot join these paths"

    def path_action(mut self, id: Int):
        var slot = self.nodes.slot
        if (not self.nodes.selected or self.selection.enabled or not self.studio.can_touch(slot)
                or self.studio.marks[slot].curve < 0):
            return
        self.nodes.clear_target()
        if id == pp.SHOW or id == pp.DONE:
            self.nodes.panel = id == pp.SHOW
            return
        if not self.nodes.panel or not self.journal.writable():
            return
        if id == pp.FREE:
            self.nodes.tangent = Tangent.FREE
            return
        var row = Int(self.studio.marks[slot].curve)
        if id == pp.COPY_GUIDE:
            try:
                var offset = self.studio.offset(slot)
                var guide = PixelGuide(self.studio.curves[row],offset.x,offset.y)
                self.pixel.close()
                self.pixel.guide = OwnedPointer(guide^)
                self.selection.clear()
                self.layer_action(LAYERS)
                self.status = "Guide copied · Choose a pixel layer"
            except:
                self.status = "Choose a shorter or simpler guide"
            return
        if id == pp.SELECT_PIXELS:
            try:
                var offset = self.studio.offset(slot)
                var region = path_selection(self.studio.curves[row],offset.x,offset.y)
                self.pixel.close()
                self.pixel.marquee.action(pixels.DESELECT)
                self.pixel.marquee.region = region
                self.selection.clear()
                self.layer_action(LAYERS)
                self.status = "Moxi Ink"
            except:
                self.status = "Choose a simpler path with an interior"
            return
        if id == pt.SHOW:
            try:
                var delta = self.studio.offset(slot)
                self.path_type = OwnedPointer(pt.PathType(self.studio.curves[row],delta.x,delta.y))
            except:
                self.status = "Choose a simpler guide"
            return
        if id == pp.FILL_RULE:
            var data = contour_wire.encode(slot,0,contour_wire.FILL_RULE)
            if self.journal.admit(len(data)):
                try:
                    self.studio.toggle_fill_rule(slot)
                    self.journal.write(data^)
                    self.layer_epoch += 1
                    self.status = "Even-odd fill" if self.studio.curves[row].even_odd else "Nonzero fill"
                except:
                    self.status = "Cannot change fill rule"
            return
        if self.studio.curves[row].compound():
            if id != pp.BREAK_APART and id != pp.REVERSE_LOOP:
                return
            var reverse = id == pp.REVERSE_LOOP
            var data = contour_wire.encode(slot,self.nodes.vertex if reverse else 0,
                                           contour_wire.REVERSE_LOOP if reverse else contour_wire.BREAK_APART)
            if not self.journal.admit(len(data)):
                return
            try:
                if reverse:
                    self.nodes.vertex = self.studio.reverse_loop(slot,self.nodes.vertex)
                    self.nodes.knot = self.studio.curves[row]._knots[self.nodes.vertex]
                    self.layer_epoch += 1
                    self.status = "Moxi Ink"
                else:
                    self.studio.break_apart(slot)
                    self.select_result(slot)
                self.journal.write(data^)
            except:
                self.status = "Cannot edit these contours"
            return
        if id == pp.CUT:
            var data = contour_wire.encode(slot,self.nodes.vertex)
            if not self.journal.admit(len(data)):
                return
            try:
                var loop = self.studio.curves[row].closed
                self.studio.cut_outline(slot,self.nodes.vertex)
                self.journal.write(data^)
                self.layer_epoch += 1
                if loop:
                    self.nodes.vertex = 0
                self.nodes.knot = self.studio.curves[row]._knots[self.nodes.vertex]
                self.nodes.tangent = Tangent.FREE
                self.status = "Moxi Ink"
            except:
                self.status = "Cannot cut at this node"
            return
        var patch: PathPatch
        if id == pp.SMART:
            try:
                patch = smart_delete(self.studio.curves[row],self.nodes.vertex,0.5/Float64(self.page.scale))
            except:
                self.status = "Keep node · Curve would change"
                return
        else:
            patch = pp.change(self.studio.curves[row],self.nodes.vertex,id)
        if not patch.valid(self.studio.curves[row]):
            if id == pp.SMOOTH or id == pp.SYMMETRIC or id == pp.CORNER:
                self.nodes.tangent = pp.mode(id)
            self.status = "Geometry unchanged"
            return
        var command = path_wire.encode(slot,patch)
        if not self.journal.admit(len(command)):
            return
        if not self.studio.patch_path(slot,patch):
            self.status = "Cannot reshape this path"
            return
        self.journal.write(command^)
        self.layer_epoch += 1
        if id == pp.REVERSE:
            self.nodes.vertex = self.studio.curves[row].count()-1-self.nodes.vertex
        self.nodes.vertex = min(self.nodes.vertex,self.studio.curves[row].count()-1)
        self.nodes.knot = self.studio.curves[row]._knots[self.nodes.vertex]
        self.nodes.tangent = pp.mode(id)
        self.status = "Moxi Ink"

    def action(mut self, id: Int32, x: Float32):
        if self.busy() or self.camera.navigating:
            return
        if self.on_pixels():
            var show_channels = self.showing_layers and not self.zoom_editing
            if show_channels and id == slots.QUICK_MASK and self.journal.writable():
                try:
                    self.pixel.start_quick(self.page.width,self.page.height)
                    self.showing_layers = False
                    self.eraser.selected = False
                    self.focused = False
                    self.status = "Moxi Ink"
                except error:
                    self.status = String(error)
                return
            if self.pixel.quick:
                if id == slots.CANCEL_QUICK or (id == masks.DONE and not self.pixel.quick_pending()):
                    try:
                        self.pixel.finish_quick(id == masks.DONE)
                        self.status = "Moxi Ink"
                    except error:
                        self.status = String(error)
                    return
                if self.pixel.quick_pending():
                    return
                if id == UNDO or id == REDO:
                    if id == UNDO:
                        _ = self.pixel.quick.value()[].undo()
                    else:
                        _ = self.pixel.quick.value()[].redo()
                    return
                if id == masks.HIDE or id == masks.REVEAL:
                    self.pixel.reveal = id == masks.REVEAL
                    return
                if self.pixel.stroke_action(id,x):
                    return
                if id != pixels.PENCIL and id != pixels.SPACING and id != pixels.HARDNESS and id != pixels.ALPHA and id != SIZE:
                    return
            if (id == EDIT or id == POINTS or id == LASSO or id == BOX_SELECT or id == DRAW_BEHIND
                    or PRESET <= Int(id) < PRESET+len(self.presets)):
                return
            if id == ERASE and self.studio.layers[self.studio.current_layer].style.alpha_locked:
                return
            if (id == textures.CAPTURE and self.pixel.panel and self.pixel.mirror.pattern.expanded
                    and self.pixel.mask_layer < 0):
                try:
                    var sample = gradients.capture_pattern(self.studio,self.pixel.marquee.region)
                    self.pixel.mirror.pattern.install(sample)
                    self.status = "Moxi Ink"
                except error:
                    self.status = String(error)
                return
            if (self.pixel.panel and not self.pixel.bucket and not self.pixel.clone.active
                    and not self.pixel.retouching() and self.pixel.stroke_action(id,x)):
                self.pixel.picking = False
                self.pixel.marquee.armed = pixels.NO_MARQUEE
                self.status = "Moxi Ink"
                return
            if self.pixel.mask_layer >= 0:
                if id == masks.HIDE or id == masks.REVEAL:
                    self.pixel.reveal = id == masks.REVEAL
                    self.status = "Moxi Ink"
                    return
                if id == masks.DONE:
                    self.pixel.close()
                    self.status = "Moxi Ink"
                    return
            if self.showing_layers and id == fx.OPEN:
                if self.journal.writable() and self.studio.pixel_editable(self.studio.current_layer):
                    try:
                        self.pixel.close()
                        self.pixel.job = OwnedPointer(pixels.PixelJob(fx.EffectPanel(self.studio)))
                        self.showing_layers = False
                        self.eraser.selected = False
                        self.status = "Moxi Ink"
                    except error:
                        self.status = String(error)
                return
            if show_channels and slots.NEXT <= Int(id) <= slots.CLEAR:
                try:
                    if id == slots.NEXT or id == slots.MODE:
                        self.pixel.slots.cycle(id)
                    elif id == slots.RECALL:
                        var selected = self.pixel.slots.recall(self.studio.selections,self.pixel.marquee.region)
                        self.pixel.close()
                        self.pixel.marquee.region = selected
                        self.pixel.marquee.show_mask()
                        self.pixel.panel = True
                        self.showing_layers = False
                        self.eraser.selected = False
                    elif self.journal.writable():
                        self.export_job.cancel()
                        self.raster.cancel()
                        var save = slots.SelectionJob(self.studio,self.pixel.slots.slot,self.pixel.marquee.region,
                                                       self.page.width,self.page.height,id == slots.CLEAR)
                        self.pixel.job = OwnedPointer(pixels.PixelJob(save^))
                    self.status = "Moxi Ink"
                except error:
                    self.pixel.abort(self.studio)
                    self.status = String(error)
                return
            if show_channels and id == masks.PAINT:
                var layer = self.studio.current_layer
                if (self.journal.writable() and self.studio.pixel_editable(layer)
                        and self.studio.planes[self.studio.layers[layer].plane].mask.enabled):
                    self.pixel.close()
                    self.pixel.mask_layer = layer
                    self.pixel.reveal = False
                    self.pixel.panel = True
                    self.showing_layers = False
                    self.eraser.selected = False
                    self.status = "Moxi Ink"
                return
            if show_channels and masks.FROM_SELECTION <= Int(id) <= masks.SELECT:
                var layer = self.studio.current_layer
                try:
                    if id == masks.SELECT:
                        var origin = self.studio.layers[layer].origin
                        var mask = self.studio.planes[self.studio.layers[layer].plane].mask
                        self.pixel.marquee.region = mask.selection(origin.x,origin.y)
                        self.pixel.marquee.armed = pixels.NO_MARQUEE
                        self.pixel.marquee.show_mask()
                        self.pixel.panel = True
                        self.showing_layers = False
                        self.eraser.selected = False
                    elif self.journal.writable():
                        self.export_job.cancel()
                        self.raster.cancel()
                        self.studio.begin_pixels(layer)
                        self.pixel.job = OwnedPointer(pixels.PixelJob(self.studio,id,self.pixel.marquee.region))
                    self.status = "Moxi Ink"
                except error:
                    self.pixel.abort(self.studio)
                    self.status = String(error)
                return
            if id == pixels.MOVE:
                if self.journal.writable() and self.studio.pixel_editable(self.studio.current_layer):
                    var next = not self.pixel.positioning
                    self.pixel.close()
                    self.pixel.positioning = next
                    self.showing_layers = False
                    self.eraser.selected = False
                    self.status = "Moxi Ink"
                return
            if self.pixel.positioning and (pixels.TURN <= Int(id) <= pixels.SCALE
                                           or id == pixels.ROTATE or id == pixels.SHEAR or id == pixels.WARP
                                           or id == pixels.BOUNDS):
                if self.journal.writable():
                    try:
                        self.studio.begin_pixels(self.studio.current_layer)
                        self.pixel.job = OwnedPointer(pixels.PixelJob(
                            self.studio,id,self.pixel.marquee.region,self.page.width,self.page.height))
                        self.status = "Moxi Ink"
                    except error:
                        self.pixel.abort(self.studio)
                        self.status = String(error)
                return
            if self.pixel.positioning and (id == pixels.RESET or id == pixels.CENTER):
                if self.journal.writable():
                    var origin = PixelOrigin(0,0)
                    if id == pixels.CENTER:
                        var plane = self.studio.layers[self.studio.current_layer].plane
                        origin.x = (Int(self.page.width)-self.studio.planes[plane].width)//2
                        origin.y = (Int(self.page.height)-self.studio.planes[plane].height)//2
                    try:
                        self.position_pixels(origin)
                    except error:
                        self.status = String(error)
                return
            if id == pixels.STROKE_GUIDE or id == pixels.CLEAR_GUIDE or id == pixels.STROKE_SELECTION:
                var outline = id == pixels.STROKE_SELECTION
                if self.pixel.panel and (self.pixel.selection_stroke() if outline else self.pixel.guide_controls()):
                    if id == pixels.CLEAR_GUIDE:
                        self.pixel.guide = None
                        self.status = "Moxi Ink"
                    elif self.journal.writable():
                        try:
                            self.pixel.begin_guide(self.studio,self.page.width,self.page.height,outline)
                            self.status = "Moxi Ink"
                        except error:
                            self.pixel.abort(self.studio)
                            self.status = String(error)
                return
            if id == pixels.PENCIL and self.pixel.panel and not self.pixel.bucket and not self.pixel.clone.active:
                self.pixel.pencil = not self.pixel.pencil
                self.pixel.picking = False
                self.pixel.marquee.armed = pixels.NO_MARQUEE
                self.status = "Moxi Ink"
                return
            if id == pixels.SPACING and self.pixel.panel and (self.pixel.brush_mode() or self.pixel.clone.fixed()):
                self.pixel.space_dabs(x)
                return
            if id == pixels.HARDNESS and self.pixel.panel and not self.pixel.bucket:
                if self.pixel.clone.active or not self.pixel.pencil:
                    self.pixel.hardness = Int(h.clamp(x,0,1)*100+0.5)
                return
            if (id == pixels.RETOUCH or id == pixels.EXPOSURE or pixels.DODGE <= Int(id) <= pixels.BAND
                    or id == pixels.NO_ERASE or id == pixels.SMUDGE_FLOW):
                if (self.pixel.panel and not self.pixel.bucket and not self.pixel.clone.active
                        and (id == pixels.RETOUCH or self.pixel.retouching())
                        and self.journal.writable() and self.studio.pixel_editable(self.studio.current_layer)):
                    self.pixel.tone_action(id,x)
                    self.status = "Moxi Ink"
                return
            if (self.pixel.retouching() and (id == pixels.CLONE or id == pixels.SAMPLE
                    or id == pixels.FILL or id == pixels.ADJUST or id == pixels.ALPHA)):
                return
            if id == pixels.CLONE and self.pixel.panel:
                if self.journal.writable() and self.studio.pixel_editable(self.studio.current_layer):
                    self.pixel.clone.toggle(self.studio)
                    self.pixel.picking = False
                    self.pixel.bucket = False
                    self.pixel.marquee.armed = pixels.NO_MARQUEE
                    self.status = "Moxi Ink"
                return
            if self.pixel.clone.active:
                if (id == pixels.EXACT or id == pixels.HEAL or id == pixels.FIXED
                        or id == pixels.PERSPECTIVE or id == pixels.REDRAW):
                    self.pixel.clone.select(Int(id))
                    self.pixel.marquee.armed = pixels.NO_MARQUEE
                    self.status = "Moxi Ink"
                    return
                if (id == pixels.SOURCE or id == pixels.ALIGNED
                        or id == pixels.CLONE_LAYER or id == pixels.REGISTERED):
                    self.pixel.marquee.armed = pixels.NO_MARQUEE
                    self.pixel.clone.configure(self.studio,Int(id))
                    self.status = "Moxi Ink"
                    return
                if id == pixels.SAMPLE or id == pixels.FILL or id == pixels.ADJUST:
                    return
            if (id == gradients.MAP and self.pixel.panel and self.pixel.bucket
                    and self.pixel.gradient.kind == gradients.GRADIENT and self.journal.writable()
                    and self.studio.pixel_editable(self.studio.current_layer)):
                try:
                    self.pixel.marquee.armed = pixels.NO_MARQUEE
                    self.pixel.picking = False
                    self.restart_gradient(mapping=True)
                    self.status = "Moxi Ink"
                except error:
                    self.pixel.abort(self.studio)
                    self.status = String(error)
                return
            if (id == pixels.ADJUST or id == pixels.COPY_SELECTION) and self.pixel.panel and self.journal.writable():
                try:
                    self.studio.begin_pixels(self.studio.current_layer,self.pixel.marquee.region)
                    self.pixel.marquee.armed = pixels.NO_MARQUEE
                    self.pixel.picking = False
                    self.pixel.bucket = False
                    self.status = "Moxi Ink"
                    if id == pixels.COPY_SELECTION:
                        self.pixel.job = OwnedPointer(pixels.PixelJob(self.studio,self.pixel.marquee.region))
                    else:
                        self.pixel.job = OwnedPointer(pixels.PixelJob(self.studio))
                except error:
                    self.pixel.abort(self.studio)
                    self.status = String(error)
                return
            if self.pixel.marquee.armed == pixels.SELECT_POLYGON:
                if id == UNDO or id == REDO:
                    if id == UNDO:
                        self.pixel.marquee.action(pixels.OUTLINE_BACK)
                        self.status = "Moxi Ink"
                    return
                if id == pixels.OUTLINE_FINISH:
                    try:
                        self.pixel.marquee.finish_polygon()
                        self.status = "Moxi Ink"
                    except error:
                        self.status = String(error)
                    return
            if self.pixel.panel and ((id == pixels.SELECT_ALPHA and self.pixel.marquee.picking_color())
                    or ((id == pixels.EDGES or id == pixels.TO_PATH)
                        and self.pixel.marquee.region.active() and not self.pixel.marquee.armed)):
                if id == pixels.TO_PATH and len(self.studio.layers) >= MAX_LAYERS:
                    return
                if self.journal.writable() and self.studio.pixel_editable(self.studio.current_layer):
                    try:
                        self.export_job.cancel()
                        self.raster.cancel()
                        self.studio.begin_pixels(self.studio.current_layer)
                        if id == pixels.EDGES or id == pixels.TO_PATH:
                            self.pixel.job = OwnedPointer(pixels.PixelJob(self.pixel.marquee.region,
                                self.page.width,self.page.height,trace=id == pixels.TO_PATH))
                        else:
                            self.pixel.job = OwnedPointer(pixels.PixelJob(self.studio,select_alpha=True))
                        self.status = "Moxi Ink"
                    except error:
                        self.pixel.abort(self.studio)
                        self.status = String(error)
                return
            if id == pixels.SELECT_THRESHOLD and self.pixel.panel and self.pixel.marquee.picking_color():
                self.pixel.marquee.tolerance = Int(h.clamp(x,0,1)*255+0.5)
                return
            if self.pixel.panel and (pixels.SELECT_BOX <= Int(id) <= pixels.DESELECT
                                     or pixels.SELECT_MODE <= Int(id) <= pixels.SELECT_CONNECTED):
                self.pixel.marquee.action(id)
                self.pixel.picking = False
                self.status = "Moxi Ink"
                return
            if (self.pixel.panel and self.pixel.bucket and self.pixel.gradient.kind == gradients.GRADIENT
                    and gradients.STOPS <= Int(id) <= gradients.OPACITY):
                self.pixel.gradient.edit_stops(id,x,self.studio.color)
                self.pixel.marquee.armed = pixels.NO_MARQUEE
                self.pixel.picking = False
                self.status = "Moxi Ink"
                return
            if self.pixel.bucket and id == gradients.CAPTURE:
                try:
                    self.pixel.gradient.capture(self.studio,self.pixel.marquee.region)
                    self.pixel.marquee.armed = pixels.NO_MARQUEE
                    self.status = "Moxi Ink"
                except error:
                    self.status = String(error)
                return
            if self.pixel.bucket and (gradients.GRADIENT <= Int(id) <= gradients.FADE
                                      or id == gradients.SOLID or id == gradients.PATTERN):
                self.pixel.gradient.change(id,self.studio.color)
                self.pixel.marquee.armed = pixels.NO_MARQUEE
                self.status = "Moxi Ink"
                return
            if id == pixels.FILL and self.pixel.panel:
                self.pixel.marquee.armed = pixels.NO_MARQUEE
                self.pixel.gradient.handles[].editor.expanded = False
                self.pixel.gradient.kind = gradients.SOLID
                self.pixel.bucket = not self.pixel.bucket
                self.pixel.picking = False
                self.status = "Moxi Ink"
                return
            if id == pixels.FEATHER and self.pixel.panel and self.pixel.marquee.region.active():
                self.pixel.marquee.region.feather = Int(h.clamp(x,0,1)*pixels.MAX_FEATHER+0.5)
                return
            if id == pixels.THRESHOLD and self.pixel.bucket:
                self.pixel.threshold = Int(h.clamp(x,0,1)*255+0.5)
                return
            if id == pixels.SAMPLE and self.pixel.panel:
                self.pixel.bucket = False
                self.pixel.marquee.armed = pixels.NO_MARQUEE
                self.pixel.picking = not self.pixel.picking
                self.status = "Moxi Ink"
                return
            if id == pixels.ALPHA and self.pixel.panel:
                self.pixel.alpha = 1+Int(h.clamp(x,0,1)*254+0.5)
                return
            if id == SIZE:
                self.pixel.resize(x)
                return
            if id == BRUSHES:
                var opening = not self.pixel.panel and not self.eraser.selected
                self.pixel.close()
                self.pixel.panel = opening
                self.showing_layers = False
                self.eraser.selected = False
                self.status = "Moxi Ink"
                return
            if not ((self.pixel.mask_layer >= 0 and (id == UNDO or id == REDO))
                    or (self.pixel.bucket and (id == COLOR_WELL or SWATCH <= Int(id) < SWATCH+SWATCH_COUNT))):
                self.pixel.close()
        if self.guides.armed() and not guide_ui.ADD_X <= Int(id) <= guide_ui.REMOVE_LINE:
            self.guides.rulers.cancel()
            self.status = "Moxi Ink"
        if self.rays.picking and id != spokes.PLACE:
            self.rays.picking = False
            self.status = "Moxi Ink"
        if self.pen.draft.count():
            if id == PEN_CANCEL:
                self.pen = Pen()
            elif id == PEN_BACK or id == UNDO:
                self.pen.back()
            elif id == PEN_CLOSE or id == PEN_FINISH or id == PEN_FILL:
                self.finish_path(id != PEN_FINISH, id == PEN_FILL)
            return
        if not self.journal.writable() and (id == UNDO or id == REDO or id == NEW_LAYER or id == pixels.NEW_PIXELS
                                            or id == LOCK or id == pixels.LOCK_ALPHA or id == pixels.DUPLICATE or id == VISIBILITY or id == OPACITY
                                            or LAYER_BOTTOM <= Int(id) <= LAYER_TOP or id == RELEASE):
            return
        if id == palette_ui.SHOW:
            if (self.selection.enabled and not self.selection.pending and not self.selection.merging
                    and self.journal.writable() and self.selected_slot() >= 0):
                try:
                    self.palette = OwnedPointer(palette_ui.PalettePanel(
                        self.studio,self.selection.result.slots,len(self.studio.marks)>=UPPER_CACHE_THRESHOLD))
                    if self.palette.value()[].first >= 0:
                        self.layer_epoch += 1
                except:
                    self.status = "Choose an editable selection"
            return
        if id == bk.SHOW:
            if (self.selection.enabled and not self.selection.pending and not self.selection.merging
                    and self.journal.writable() and self.selected_slot() >= 0):
                try:
                    self.bucket = OwnedPointer(bk.BucketPanel(self.studio,self.selection.result.slots,
                                                               Float64(self.page.scale)))
                    self.layer_epoch += 1
                except error:
                    self.status = String(error)
            return
        if id == stamp_ui.SHOW:
            if (self.selection.enabled and not self.selection.pending and not self.selection.merging
                    and self.nodes.selected and self.journal.writable()):
                var center = self.page.sample(0,self.page.view.cx-self.camera.dx,
                                              (self.paper_top+self.paper_bottom)/2)
                self.stamps = OwnedPointer(stamp_ui.StampPanel(self.stamp_slot,center.x,center.y,Float64(self.page.scale)))
            return
        if choose.INVERT <= Int(id) <= choose.CLEAR:
            if not self.selection.enabled:
                return
            if id == choose.CLEAR:
                if self.selection.pending or self.selection.merging:
                    self.selection.cancel()
                else:
                    self.selection.clear()
                self.selection_color = 0
            elif not self.selection.pending and not self.selection.merging:
                if id == choose.ALL or id == choose.INVERT:
                    try:
                        if id == choose.INVERT:
                            self.matching = SamePaintScan.inverse(
                                self.studio, self.selection.result.slots, self.layer_epoch
                            )
                        else:
                            self.matching = SamePaintScan(self.studio,0,self.layer_epoch,whole_layer=True)
                    except:
                        self.status = "Cannot select this layer"
                else:
                    self.selection.mode = Combine(Int(id)-choose.REPLACE)
            return
        if id == BEHIND:
            if self.nodes.selected and not self.selection.enabled and self.nodes.can_cycle(self.studio):
                try:
                    self.cycling = self.nodes.behind(self.studio)
                except:
                    self.status = "Tap to select again"
            return
        if id == bp.SHOW:
            if self.selection.enabled and self.selection.layout.shown and self.journal.writable():
                ref slots = self.selection.result.slots
                if len(slots) == 3:
                    try:
                        self.blending = OwnedPointer(bp.BlendPanel.guided(self.studio,slots))
                    except error:
                        self.status = String(error)
                elif len(slots) == 2:
                    if compatible(self.studio,slots[0],slots[1]):
                        self.blending = OwnedPointer(bp.BlendPanel(self.studio,slots[0],slots[1]))
                    else:
                        self.status = "Use simple paths with like paint"
            return
        if (ap.SHOW <= Int(id) <= ap.GAPS or ap.KEY <= Int(id) <= ap.MORE or ap.BACK <= Int(id) <= ap.FRONT
                or ap.LAYER <= Int(id) <= ap.INSIDE):
            self.arrange_action(Int(id),x)
            return
        if ap.COMBINE <= Int(id) <= ap.MINUS_BACK or id == ap.EXCLUDE or id == ap.DIVIDE or id == ap.BUILDER or id == ap.COMPOUND or id == ap.FLIP_FRONT:
            self.combine_action(Int(id))
            return
        if id == OUTLINE_STROKE or id == TO_PATH:
            var slot = self.selected_slot()
            if self.selection.enabled or not self.journal.writable() or not self.studio.can_touch(slot):
                return
            if id == OUTLINE_STROKE and self.studio.marks[slot].curve >= 0:
                if self.studio.can_expand(slot):
                    self.contour_draft = contour.ContourPanel(self.studio,slot,self.nodes.vertex,False,stroke=True)
                    self.studio.refresh_bounds(slot,True)
                    self.layer_epoch += 1
                return
            try:
                if id == TO_PATH:
                    var data = simplify_wire.to_path(slot)
                    if not self.journal.admit(len(data)):
                        return
                    self.studio.promote_fill(slot)
                    self.journal.write(data^)
                else:
                    var outline = self.studio.outline_stroke(slot)
                    var data = simplify_wire.encode(slot,outline,simplify_wire.EXPAND)
                    if not self.journal.admit(len(data)):
                        return
                    self.studio.expand_stroke(slot,outline^)
                    self.journal.write(data^)
                self.nodes.vertex = 0
                self.nodes.knot = self.studio.curves[Int(self.studio.marks[slot].curve)]._knots[0]
                self.nodes.tangent = Tangent.FREE
                self.nodes.clear_target()
                self.layer_epoch += 1
                self.status = "Editable outline"
            except:
                self.status = "Cannot convert this fill" if id == TO_PATH else "Need a simple short stroke"
            return
        if id == pp.JOIN:
            self.join_paths()
            return
        if (id == pt.SHOW or pp.SHOW <= Int(id) <= pp.DONE or id == pp.REVERSE or id == pp.CUT or id == pp.SMART
                or id == pp.BREAK_APART or id == pp.REVERSE_LOOP or id == pp.FILL_RULE or id == pp.SELECT_PIXELS or id == pp.COPY_GUIDE):
            self.path_action(Int(id))
            return
        if id == sample_ui.SHOW:
            if self.showing_brushes:
                self.sampler = OwnedPointer(sample_ui.Sampler())
            return
        if id == op.SHOW:
            if self.showing_layers and self.journal.writable():
                self.mode_draft = self.studio.layers[self.studio.current_layer].style.mode
                self.opacity_draft = self.studio.layers[self.studio.current_layer].style.opacity
                self.layer_epoch += 1
            return
        if id == contour.SHOW or id == contour.OFFSET or id == dp.SHOW:
            var slot = self.nodes.slot
            if (self.nodes.panel and not self.selection.enabled and self.journal.writable()
                    and self.selected_slot() == slot and slot >= 0 and self.studio.marks[slot].curve >= 0):
                if id == dp.SHOW and self.studio.curves[Int(self.studio.marks[slot].curve)].compound():
                    return
                var dashes = Optional[dp.DashPanel](None)
                if id == dp.SHOW:
                    try:
                        if not self.studio.can_dash(slot):
                            raise Error("Select a simple stroke")
                        var row = Int(self.studio.marks[slot].curve)
                        dashes = dp.DashPanel(self.studio.curves[row],self.studio.curve_info[row].width)
                    except:
                        self.status = "Try a simpler or thinner stroke"
                        return
                self.contour_draft = contour.ContourPanel(self.studio,slot,self.nodes.vertex,id == contour.OFFSET,dashes^)
                self.studio.refresh_bounds(slot,True)
                self.layer_epoch += 1
            return
        if id == simple.SHOW or id == rd.SHOW or id == dist.SHOW or id == blade.SHOW or id == pts.SHOW:
            var slot = self.nodes.slot
            if (self.nodes.panel and not self.selection.enabled and self.journal.writable()
                    and self.selected_slot() == slot and slot >= 0 and self.studio.marks[slot].curve >= 0):
                var compound = self.studio.curves[Int(self.studio.marks[slot].curve)].compound()
                if id == blade.SHOW:
                    ref mark = self.studio.marks[slot]
                    ref path = self.studio.curves[Int(mark.curve)]
                    if mark.filled and path.closed and path.count() <= blade.MAX_SOURCE:
                        self.knife = blade.KnifePanel(slot,compound)
                        self.studio.refresh_bounds(slot,True)
                        self.layer_epoch += 1
                elif id == pts.SHOW:
                    try:
                        self.anchors_draft = OwnedPointer(pts.PointsPanel(self.studio,slot,self.nodes.vertex))
                        self.studio.refresh_bounds(slot,True)
                        self.layer_epoch += 1
                    except:
                        self.status = "Select a point on a path"
                elif id == rd.SHOW or id == dist.SHOW:
                    ref path = self.studio.curves[Int(self.studio.marks[slot].curve)]
                    self.redraw = OwnedPointer(rd.RedrawPanel(slot,compound,open_path=not path.closed))
                    if id == dist.SHOW:
                        self.redraw.value()[].adjust(dist.SHOW,0,self.studio,Float64(self.page.scale))
                    self.studio.refresh_bounds(slot,True)
                    self.layer_epoch += 1
                elif not compound:
                    self.start_simplify(slot,simple.MEDIUM,Float64(self.page.scale))
            return
        if id == paint_ui.SHOW:
            var slot = self.nodes.slot
            if (self.nodes.panel and not self.selection.enabled and self.journal.writable()
                    and self.selected_slot() == slot and slot >= 0 and self.studio.marks[slot].curve >= 0):
                self.paint_draft = paint_ui.PaintPanel(self.studio,slot)
                self.studio.refresh_bounds(slot,True)
                self.layer_epoch += 1
            return
        if id == wp.SHOW:
            var target = self.selected_slot()
            if target >= 0 and not self.selection.enabled and self.journal.writable():
                ref mark = self.studio.marks[target]
                if not mark.filled and mark.curve < 0:
                    try:
                        self.width_draft = wp.WidthPanel(target,mark.points,self.nodes.vertex)
                        self.studio.refresh_bounds(target,True)
                        self.layer_epoch += 1
                    except:
                        self.status = "Try a shorter stroke"
                elif not mark.filled and self.nodes.panel and not self.studio.curves[Int(mark.curve)].closed:
                    try:
                        var row = Int(mark.curve)
                        var samples = PathMeasure(self.studio.curves[row]).stroke(self.studio.curve_info[row].width)
                        var draft = wp.WidthPanel(target,samples,len(samples)//2)
                        draft.baseline = samples^
                        draft.action(wp.FIRST+Profile.BOTH.value,0,mark.points,self.width_stamp)
                        self.width_draft = draft^
                        self.studio.refresh_bounds(target,True)
                        self.layer_epoch += 1
                    except:
                        self.status = "Try a simpler path"
            return
        if id == tp.AGAIN:
            self.transform_again()
            return
        if id == tp.SHOW:
            self.open_transform()
            return
        if id == SELECT_SAME:
            self.combination = None
            self.match_weight_steps = 0
            self.match_tolerance = 0
            self.choosing_match = self.studio.can_touch(self.selected_slot())
            return
        if id == PEN_COPY:
            self.begin_trace()
            return
        if id == SELECTION_WELL:
            if self.selected_slot() >= 0 and x >= 0 and x <= 16777215:
                self.selection_color = (UInt32(x) << 8) | 255
            return
        if DUPLICATE <= Int(id) <= MIRROR_Y:
            self.repeat_selection(replica.Repeat(Int(id)-DUPLICATE))
            return
        if id == DELETE_SELECTION:
            self.delete_selection()
            return
        if id == APPLY_COLOR:
            self.apply_color()
            return
        if (id == EDIT or id == LASSO or id == BOX_SELECT or id == POINTS or id == UNDO or id == REDO
                or LAYERS <= Int(id) <= OPACITY or LAYER_BOTTOM <= Int(id) <= LAYER_TOP or id == RELEASE):
            self.selection_color = 0
        if id == INSERT_NODE:
            var slot = self.nodes.slot
            if not self.journal.writable() or not self.nodes.selected or self.selection.enabled or not self.studio.can_touch(slot):
                return
            var row = Int(self.studio.marks[slot].curve)
            if row < 0:
                return
            # A tap near an edge places the node there. Selecting an anchor
            # retains midpoint insertion, including at the last open endpoint.
            var location = self.nodes.insertion
            var segment = location.segment
            if segment < 0:
                segment = min(self.nodes.vertex, self.studio.curves[row].segment_count()-1)
            var command = log.Recovery.split_command(slot,segment,location.t)
            if not self.journal.admit(len(command)):
                return
            if self.studio.split_segment(slot,segment,location.t):
                self.journal.write(command^)
                self.nodes.clear_target()
                self.nodes.tangent = Tangent.FREE
                self.nodes.vertex = segment+1
                self.nodes.knot = self.studio.curves[row]._knots[segment+1]
                self.layer_epoch += 1
            else:
                self.status = "Cannot insert another node"
            return
        if id == FILES:
            if self.raster.active() or self.export_job.active():
                self.raster.cancel()
                self.export_job.cancel()
            elif files.hosted_file_export_status() != files.FILE_EXPORT_PENDING:
                self.file_menu = not self.file_menu
                self.showing_layers = False
                self.showing_brushes = False
            return
        if id == PNG_SCALE and self.file_menu:
            self.raster.scale = 1 if self.raster.scale == 4 else 2*self.raster.scale
            return
        self.file_menu = False
        if id == COPY:
            if (self.journal.status != log.WAITING and self.journal.status != log.SAVING
                    and not self.export_job.active() and not self.raster.active()):
                docs.save_copy()
            return
        if id == LIBRARY or id == IMPORT:
            if (self.journal.status == log.READY or self.journal.status == log.READ_ONLY) and not (
                    self.export_job.active() or self.raster.active()):
                if id == IMPORT:
                    docs.choose_import()
                else:
                    docs.show_library()
            return
        if (id == PNG and self.studio.has_visible_art() and not self.export_job.active()
                and not self.raster.active() and files.hosted_file_export_status() == files.FILE_EXPORT_IDLE):
            if not self.raster.begin(self.page.width, self.page.height, self.studio.revision):
                self.status = "PNG unavailable"
            return
        if id == FOCUS and self.journal.writable():
            self.focused = not self.focused
            self.showing_layers = False
            self.showing_brushes = False
            return
        if (id == BRUSHES or id == EDIT or id == ERASE or id == POINTS or id == LASSO or id == BOX_SELECT
                or PRESET <= Int(id) < PRESET+len(self.presets) or SWATCH <= Int(id) < SWATCH+SWATCH_COUNT):
            self.selection.clear()
            self.selection.enabled = id == LASSO or id == BOX_SELECT
            self.selection.rectangular = id == BOX_SELECT
        if id == POINTS or id == LASSO or id == BOX_SELECT:
            self.nodes = Nodes()
            self.nodes.selected = True
            self.eraser.selected = False
            self.showing_layers = False
            self.showing_brushes = False
        elif (id == pixels.LOCK_ALPHA or id == pixels.PLACE or id == pixels.NEW_PIXELS or id == pixels.DUPLICATE
              or LAYERS <= Int(id) <= OPACITY or LAYER_BOTTOM <= Int(id) <= LAYER_TOP or id == RELEASE):
            self.selection.clear()
            self.layer_action(id)
        elif id == BRUSHES:
            self.showing_layers = False
            self.showing_brushes = not self.showing_brushes and not self.eraser.selected and not self.nodes.selected
            self.choose_brush(self.preset)
        elif id == DRAW_BEHIND and self.showing_layers:
            self.behind = not self.behind
            self.layer_epoch += 1
            self.status = "Moxi Ink"
        elif id == MERGE_BLOB and self.showing_brushes and not self.tuning and self.preset == BLOB_PRESET:
            self.merge_blobs = not self.merge_blobs
        elif self.showing_brushes and self.preset == PENCIL_PRESET and id == pencil_ui.SHAPES:
            self.sketch_shapes = not self.sketch_shapes
        elif self.showing_brushes and self.preset == PENCIL_PRESET and pencil_ui.OPEN <= Int(id) <= pencil_ui.RADIUS:
            pencil_ui.change(self.pencil,Int(id))
        elif id == MIRROR:
            self.mirror = Mirror.OFF if self.mirror.rotating() else Mirror((self.mirror.value+1)%4)
            self.status = "Mirror both axes" if self.mirror == Mirror.BOTH else "Mirror left/right" if self.mirror == Mirror.X else "Mirror up/down" if self.mirror == Mirror.Y else "Moxi Ink"
        elif ((spokes.RADIAL <= Int(id) <= spokes.RESET or id == spokes.ANGLE or id == spokes.PAIR) and self.showing_brushes
              and not self.tuning and self.show_symmetry()):
            self.mirror = self.rays.action(Int(id),self.mirror,x)
            self.status = (("Tap rotation center" if self.mirror.rotating() else "Tap mirror pivot")
                           if self.rays.picking else "Moxi Ink")
        elif id == SNAP:
            self.guides.enabled = not self.guides.enabled
            self.status = "Snap on" if self.guides.enabled else "Moxi Ink"
        elif (self.guides.accepts(Int(id)) and self.guides.enabled and self.showing_brushes
              and not self.tuning and self.width_brush()):
            self.status = self.guides.ruler_action(Int(id),x,self.page.width,self.page.height)
            if self.guides.placing:
                self.showing_brushes = False
                self.camera.tracking = False
        elif ((guide_ui.ART <= Int(id) <= guide_ui.COARSER or guide_ui.LINES <= Int(id) <= guide_ui.BACK)
              and self.guides.enabled and self.showing_brushes and not self.tuning
              and not self.guides.assisting()):
            self.status = self.guides.action(Int(id))
        elif (favorites.FIRST <= Int(id) <= favorites.CLEAR and self.tuning
              and self.showing_brushes and self.width_brush()):
            var current = favorites.Favorite(self.preset,self.studio.color,self.studio.diameter,
                                             self.studio.smooth,self.presets[self.preset].response)
            var recalled = self.favorites.action(Int(id),current,self.status)
            if recalled:
                var item = recalled.value()
                self.choose_brush(item.tool)
                self.studio.color = item.color
                self.studio.diameter = item.diameter
                self.studio.smooth = item.smooth
                self.presets[item.tool].response = item.response
                self.tuning = True
        elif ((rp.ENDS <= Int(id) <= rp.CLEAR_ENDS or rp.TIPS <= Int(id) <= rp.END_TIP)
              and self.tuning and self.showing_brushes and self.width_brush()):
            ref brush = self.presets[self.preset].response
            if id == rp.ENDS and self.tune_page != rp.TunePage.CURVE:
                self.tune_page = rp.TunePage.ENDS if self.tune_page == rp.TunePage.BASIC else rp.TunePage.BASIC
                self.status = "Taper on lift" if self.tune_page == rp.TunePage.ENDS else "Moxi Ink"
            elif self.tune_page.at_ends():
                if id == rp.TIPS:
                    self.tune_page = rp.TunePage.TIPS if self.tune_page == rp.TunePage.ENDS else rp.TunePage.ENDS
                elif (id == rp.CLEAR_ENDS or
                      (self.tune_page == rp.TunePage.ENDS and rp.START_LENGTH <= Int(id) <= rp.END_LENGTH) or
                      (self.tune_page == rp.TunePage.TIPS and rp.START_TIP <= Int(id) <= rp.END_TIP)):
                    brush.action(Int(id),x)
                if self.tune_page == rp.TunePage.TIPS:
                    self.status = ("Set a taper length first" if not brush.taper.enabled() else
                                   "Tip widths · start length off" if not brush.taper.start else
                                   "Tip widths · end length off" if not brush.taper.end else
                                   "Tip widths · start to end")
                else:
                    self.status = "Taper on lift"
        elif ((rp.CURVE <= Int(id) <= rp.FIRM or id == rp.SMOOTH_PRESSURE)
              and self.tuning and self.showing_brushes and self.width_brush()):
            if id == rp.CURVE and not self.tune_page.at_ends():
                self.tune_page = rp.TunePage.CURVE if self.tune_page == rp.TunePage.BASIC else rp.TunePage.BASIC
                self.status = "Width at half pressure" if self.tune_page == rp.TunePage.CURVE else "Moxi Ink"
            elif self.tune_page == rp.TunePage.CURVE:
                ref settings = self.presets[self.preset].response
                settings.action(Int(id),x)
                if id == rp.SMOOTH_PRESSURE:
                    self.status = "Smoothed pressure" if settings.smooth_pressure else "Raw pressure"
                else:
                    self.status = "Width at half pressure"
        elif ((id == rp.ANGLE or id == rp.ROUNDNESS) and self.tuning and self.showing_brushes
              and self.adjustable_nib()):
            self.presets[self.preset].response.action(Int(id),x)
        elif (rp.SHOW <= Int(id) <= rp.DONE or id == rp.STEADY) and self.showing_brushes and self.width_brush():
            if (id == rp.SHOW and not self.tuning) or (id == rp.DONE and self.tuning):
                self.tuning = id == rp.SHOW
                self.tune_page = rp.TunePage.BASIC
                self.status = self.favorites.refresh() if self.tuning else String("Moxi Ink")
            elif self.tuning and self.tune_page == rp.TunePage.BASIC:
                self.presets[self.preset].response.action(Int(id),x,angled=self.preset == favorites.ANGLE)
        elif id == SMOOTH:
            self.studio.smooth = Float64(h.clamp(x, 0, 1))
        elif PRESET <= Int(id) < PRESET+len(self.presets):
            self.choose_brush(Int(id)-PRESET)
            if self.preset == PEN_PRESET or self.preset == SHAPE_PRESET:
                self.showing_brushes = False
        elif lt.TYPE <= Int(id) <= lt.LAST and self.preset == SHAPE_PRESET:
            self.shape.letters.action(Int(id),x)
        elif (SHAPE_FIRST <= Int(id) <= SHAPE_FILL or SHAPE_POLYGON <= Int(id) <= SHAPE_LAST
              or ARC_FIRST <= Int(id) <= ARC_REVERSE or SPIRAL <= Int(id) <= SPIRAL_LAST
              or id == ROUNDNESS or id == TWIST):
            self.shape.action(Int(id),x)
        elif self.showing_layers and self.zoom_editing and (
                id == nav.FIT or id == nav.FIT_LAYER or id == nav.FIT_DRAWING or id == nav.FIT_SELECTION):
            if id == nav.FIT:
                self.camera.reset()
            else:
                var box = self.zoom_subject(id)
                if box.is_empty():
                    return
                self.camera.frame_area(box,self.page.width,self.page.height,
                                       self.hand.width,self.paper_bottom-self.paper_top)
            self.zoom_editing = False
            self.showing_layers = False
        elif self.showing_layers and self.zoom_editing and id == nav.PAN:
            self.showing_layers = False
            self.zoom_editing = False
            self.hand.enter(self.camera)
        elif self.showing_layers and id == VIEW_ZOOM:
            self.extent[] = DrawingExtent()
            self.zoom_editing = not self.zoom_editing
            self.zoom_text = zoom_label(self.page.scale)
        elif self.showing_layers and self.zoom_editing and (id == ZOOM_ACTUAL or id == ZOOM_SET):
            var scale = Float32(1) if id == ZOOM_ACTUAL else parse_zoom(self.zoom_text)
            if scale > 0:
                self.camera.set_scale(scale)
                self.zoom_editing = False
                self.showing_layers = False
        elif self.showing_layers and id == VIEW_OUTLINE:
            self.outlines = not self.outlines
        elif self.showing_layers and (id == VIEW_ANGLE or id == TURN_LEFT or id == TURN_RIGHT):
            if id == VIEW_ANGLE:
                self.camera.turn((x*4-2)*QUARTER,True)
            else:
                self.camera.turn(self.camera.angle+Float32(1 if id == TURN_RIGHT else -1)*QUARTER,False)
        elif id == nav.FIT_SELECTION:
            self.frame_selection()
        elif id == ZOOM:
            self.zoom_editing = False
            self.camera.toggle()
        elif id == EDIT:
            self.showing_layers = False
            self.showing_brushes = False
            self.nodes.selected = not self.nodes.selected
            self.nodes.deselect()
            self.eraser.selected = False
        elif self.eraser.selected and (id == ERASE_WHOLE or id == ERASE_CUT):
            self.eraser.cutting = id == ERASE_CUT
            self.status = "Moxi Ink"
        elif self.eraser.selected and id == ERASE_SIZE:
            self.eraser.diameter = Float32(Int(h.clamp(x,0,1)*60+0.5)+4)
        elif id == ERASE:
            self.showing_layers = False
            self.showing_brushes = False
            self.nodes = Nodes()
            self.eraser.selected = not self.eraser.selected
        elif id == UNDO and self.studio.cursor:
            if not self.journal.admit(log.HISTORY_BYTES):
                return
            self.selection.clear()
            self.nodes.deselect()
            var retained = self.retains_history_image(False)
            self.studio.undo()
            if not retained:
                self.layer_epoch += 1
            self.journal.history(log.UNDO_RECORD)
        elif id == REDO and self.studio.can_redo():
            if not self.journal.admit(log.HISTORY_BYTES):
                return
            self.selection.clear()
            self.nodes.deselect()
            var retained = self.retains_history_image(True)
            self.studio.redo()
            if not retained:
                self.layer_epoch += 1
            self.journal.history(log.REDO_RECORD)
        elif id == SIZE:
            self.studio.diameter = 1 + Float64(h.clamp(x, 0, 1))*23
        elif id == COLOR_WELL:
            if x >= 0 and x <= 16777215:
                self.nodes = Nodes()
                self.eraser.selected = False
                self.studio.color = (UInt32(x) << 8) | 255
        elif id >= SWATCH and id < SWATCH + SWATCH_COUNT:
            self.eraser.selected = False
            self.nodes = Nodes()
            self.studio.color = pigment(Int(id)-SWATCH)
        elif id == OPENRASTER and self.studio.has_pixels() and not self.raster.active() and not self.export_job.active():
            try:
                self.export_job.begin_ora(self.studio, self.page.width, self.page.height)
                _ = self.export_job.advance(self.studio)
            except error:
                self.status = String(error)
        elif (id == EDITABLE or (id == EXPORT and self.studio.has_visible_art())) and not self.raster.active():
            if self.export_job.active():
                self.export_job.cancel()
            elif not self.export_job.begin(self.studio, self.page.width, self.page.height, id == EDITABLE):
                self.status = "Export failed · Check storage"
            else:
                _ = self.export_job.advance(self.studio)

    def dismissible(self) -> Bool:
        return (self.file_menu or self.showing_layers or self.showing_brushes or self.pixel.panel or self.pixel.positioning
                or (self.on_pixels() and self.pixel.marquee.region.active())
                or self.focused or self.nodes.selected or self.pen.draft.count() > 0)

    def has_subject(self) -> Bool:
        if not self.can_navigate():
            return False
        if self.on_pixels():
            return (not self.pixel.quick and not self.pixel_subject(nav.FIT_SELECTION).is_empty()
                    and self.paper_bottom-self.paper_top > self.pixel_inset()+40)
        return self.selected_slot() >= 0 and self.vector_frame_height() > 0

    def vector_frame_margin(self) -> Float32:
        return min(Float32(20),min(self.hand.width,self.paper_bottom-self.paper_top)/8)

    def vector_frame_height(self) -> Float32:
        return self.paper_bottom-self.paper_top-self.vector_panel_height()-8-2*self.vector_frame_margin()

    def pixel_inset(self) -> Float32:
        if self.pixel.positioning:
            return Float32(pixels.TURN_HEIGHT)
        return self.pixel.panel_height() if self.pixel.panel else 0

    def frame_selection(mut self):
        if not self.has_subject():
            return
        if self.on_pixels():
            var inset = self.pixel_inset()
            self.camera.frame_area(self.pixel_subject(nav.FIT_SELECTION),self.page.width,self.page.height,
                                   self.hand.width,self.paper_bottom-self.paper_top-inset,inset)
            return
        # Use the existing selection union. Only measure an individual
        # node-editing target on demand, never on every frame.
        var box = self.selection.result.bounds if self.selection.enabled else self.studio.bounds(self.selected_slot())
        box = nav.on_page(box,self.page.width,self.page.height)
        if box.is_empty():
            self.status = "Selection outside page"
            return
        # Reserve space for selection handles and the rows of editing tools.
        self.camera.frame_area(box,self.page.width,self.page.height,self.hand.width-2*self.vector_frame_margin(),
                               self.vector_frame_height(),self.vector_panel_height()+8)

    def can_navigate(self) -> Bool:
        return not (self.focused or self.file_menu or self.showing_layers or self.showing_brushes
                    or self.pen.draft.count() or self.eraser.finishing or self.camera.tracking or self.contacts.active())

    def shortcut(mut self, key: Int32):
        if (self.studio.active or self.studio.pixel_target >= 0 or self.pixel.dragging or self.pixel.marquee.dragging or self.pixel.quick_drawing or self.shape.active or self.eraser.active) and key == shortcuts.KEY_ESCAPE:
            self.cancel()
            return
        if self.pixel.quick:
            if key == shortcuts.KEY_ESCAPE:
                self.action(slots.CANCEL_QUICK,0)
            elif key == shortcuts.KEY_UNDO or key == shortcuts.KEY_REDO:
                self.action(Int32(UNDO if key == shortcuts.KEY_UNDO else REDO),0)
            elif key == shortcuts.KEY_FIT and not self.busy() and not self.camera.navigating:
                self.camera.reset()
            return
        if self.guides.armed() and key == shortcuts.KEY_ESCAPE:
            self.guides.rulers.cancel()
            self.status = "Moxi Ink"
            return
        if self.busy() or self.camera.navigating:
            return
        if key == shortcuts.KEY_ESCAPE:
            if self.pen.draft.count():
                self.action(PEN_CANCEL, 0)
            elif self.file_menu:
                self.file_menu = False
            elif self.pixel.marquee.armed == pixels.SELECT_POLYGON or self.pixel.marquee.picking_color():
                self.pixel.marquee.action(pixels.OUTLINE_CANCEL)
                self.status = "Moxi Ink"
            elif self.pixel.panel or self.pixel.positioning:
                self.pixel.close()
            elif self.showing_layers or self.showing_brushes:
                self.showing_layers = False
                self.showing_brushes = False
            elif self.focused:
                self.focused = False
            elif self.on_pixels() and self.pixel.marquee.region.active():
                self.pixel.marquee.action(pixels.DESELECT)
            elif self.selection.pending or self.selection.merging:
                self.selection.cancel()
            elif self.selection.layout.transferring:
                self.selection.layout.transferring = False
            elif self.selection.layout.shown:
                self.selection.layout.shown = False
            elif self.nodes.panel:
                self.nodes.panel = False
            elif self.nodes.selected:
                self.action(EDIT, 0)
        elif key == shortcuts.KEY_PEN:
            self.action(Int32(PRESET+PEN_PRESET), 0)
            self.showing_layers = False
        elif key == shortcuts.KEY_BOX:
            self.action(BOX_SELECT, 0)
        elif key == shortcuts.KEY_DELETE:
            self.action(DELETE_SELECTION, 0)
        elif key == shortcuts.KEY_DUPLICATE:
            self.action(DUPLICATE, 0)
        elif key == shortcuts.KEY_AGAIN:
            self.action(tp.AGAIN, 0)
        elif key == shortcuts.KEY_UNDO:
            self.action(UNDO, 0)
        elif key == shortcuts.KEY_REDO:
            self.action(REDO, 0)
        elif key == shortcuts.KEY_BRUSH:
            if self.on_pixels():
                self.pixel.close()
                self.eraser.selected = False
            else:
                self.action(Int32(PRESET+self.preset), 0)
            self.showing_brushes = False
            self.showing_layers = False
        elif key == shortcuts.KEY_ERASER:
            if not self.eraser.selected:
                self.action(ERASE, 0)
        elif key == shortcuts.KEY_NODES:
            self.action(POINTS, 0)
        elif key == shortcuts.KEY_FIT:
            self.camera.reset()
        elif key == shortcuts.KEY_SELECTION:
            self.frame_selection()
        elif shortcuts.KEY_HAND <= Int(key) <= shortcuts.KEY_ACTUAL and self.can_navigate():
            self.hand.shortcut(self.camera,self.page.scale,key)
            if self.hand.active:
                self.pixel.favorites = None
        elif key == shortcuts.KEY_LAYERS:
            self.focused = False
            self.action(LAYERS, 0)
        elif key == shortcuts.KEY_FOCUS:
            self.action(FOCUS, 0)
        elif key == shortcuts.KEY_EXPORT and not self.export_job.active():
            self.action(EXPORT, 0)

    def trim(mut self):
        # A scan borrows visibility ordinals. Leave it intact until it finishes
        # or is cancelled. Stroke samples, layer state and undo never go away.
        self.release_requested = Bool(self.eraser.pending) or Bool(self.selection.pending) or Bool(self.selection.merging) or Bool(self.matching)
        if not self.release_requested:
            self.studio.release_visibility()

    def corner_point(mut self, id: Int, x: Float32, y: Float32, stylus: Bool, begin: Bool, end: Bool, cancel: Bool):
        ref draft = self.contour_draft.value()
        if draft.expands() or draft.distance or (begin and not self.paper_top <= y < self.paper_bottom-152):
            return
        var p = self.page.sample(id,x,y)
        if begin and not p.valid():
            return
        var delta = self.studio.offset(draft.slot)
        if draft.point(self.studio,p.x-delta.x,p.y-delta.y,Float64(self.page.scale),
                       id,stylus,begin,end,cancel or not p.valid()):
            self.refresh_path_preview()

    def contour_action(mut self, id: Int, x: Float32):
        ref draft = self.contour_draft.value()
        if id == contour.CANCEL:
            self.cancel()
        elif draft.drag:
            return
        elif id == contour.APPLY or (id == contour.COPY and draft.distance):
            if not draft.available or draft.original or not self.journal.writable():
                return
            var slot = draft.slot
            if draft.expands():
                try:
                    var record = simplify_wire.encode(slot,draft.path,simplify_wire.EXPAND if draft.stroke else simplify_wire.DASHES)
                    if not self.journal.admit(len(record)):
                        return
                    simplify_wire.decode(self.studio,record)
                    self.journal.write(record^)
                    self.contour_draft = None
                    self.select_result(slot)
                except:
                    self.status = "Cannot expand this stroke"
                return
            var spec = draft.spec
            var distance = draft.distance
            var duplicate = id == contour.COPY
            if distance and draft.resolved:
                try:
                    var record = offset_wire.resolved(slot,draft.path,duplicate)
                    if not self.journal.admit(len(record)):
                        return
                    offset_wire.decode(self.studio,record)
                    self.journal.write(record^)
                    self.cancel()
                    self.select_result(len(self.studio.marks)-1 if duplicate else slot)
                except:
                    self.status = "Cannot offset this path"
                return
            var data = offset_wire.encode(slot,distance,duplicate) if distance else corner_wire.encode(slot,spec)
            self.cancel()
            if not self.journal.admit(len(data)):
                return
            try:
                if distance:
                    self.studio.offset_path(slot,distance,duplicate)
                    self.journal.write(data^)
                    self.select_result(len(self.studio.marks)-1 if duplicate else slot)
                    return
                self.studio.shape_corners(slot,spec)
                self.journal.write(data^)
                self.nodes.vertex = max(0,spec.vertex)
                self.nodes.knot = self.studio.curves[Int(self.studio.marks[slot].curve)]._knots[self.nodes.vertex]
                self.nodes.tangent = Tangent.FREE
                self.nodes.clear_target()
                self.status = "Moxi Ink"
            except:
                self.status = "Cannot offset this path" if distance else "Cannot trim this path"
        else:
            draft.adjust(id,x,self.studio)
            self.refresh_path_preview()

    def knife_action(mut self, id: Int, x: Float32):
        ref draft = self.knife.value()
        var slot = draft.slot
        if id == blade.CANCEL:
            self.cancel()
        elif draft.active:
            return
        elif id == blade.TIP and draft.erasing:
            draft.tuning = not draft.tuning
        elif draft.tuning and (id == rp.ANGLE or id == rp.ROUNDNESS or id == rp.RESET):
            draft.tip.action(id,x)
            draft.preview(self.studio,Float64(self.page.scale))
            self.refresh_path_preview()
        elif id == blade.NEXT_CUT:
            draft.keep()
        elif id == blade.UNDO_CUT:
            draft.undo_cut()
            self.refresh_path_preview()
        elif id == blade.ERASE or (draft.erasing and (id == blade.DIAMETER or id == blade.PRESSURE)):
            if id == blade.ERASE:
                if draft.erase_only or len(draft.cuts) or draft.tuning:
                    return
                draft.erasing = not draft.erasing
            elif id == blade.PRESSURE:
                draft.pressure = not draft.pressure
            elif x >= 0 and x <= 1:
                draft.diameter = blade.MIN_DIAMETER+Int(Float32(blade.MAX_DIAMETER-blade.MIN_DIAMETER)*x+0.5)
            draft.preview(self.studio,Float64(self.page.scale))
            self.refresh_path_preview()
        elif id == blade.FREEHAND or id == blade.STRAIGHT:
            draft.straight = id == blade.STRAIGHT
            draft.preview(self.studio,Float64(self.page.scale))
            self.refresh_path_preview()
        elif id == blade.COMPARE and draft.shown_count():
            draft.original = not draft.original
            self.refresh_path_preview()
        elif id == blade.APPLY and draft.can_apply() and self.journal.writable():
            try:
                var erase = draft.erasing
                var data = (simplify_wire.encode(slot,draft.shown(0),simplify_wire.REPLACE_FILL) if erase else
                            knife_wire.encode(slot,draft.pieces))
                if not self.journal.admit(len(data)):
                    draft.title = "Cannot save · Retry after saving"
                    return
                var pieces = List[BezierPath]()
                if draft.base_visible():
                    pieces.append(draft.cuts.pop())
                else:
                    swap(pieces,draft.pieces)
                self.cancel()
                if erase:
                    self.studio.replace_fill(slot,pieces.pop())
                else:
                    self.studio.knife(slot,pieces^)
                self.journal.write(data^)
                self.nodes.vertex = 0
                self.nodes.knot = self.studio.curves[Int(self.studio.marks[slot].curve)]._knots[0]
                self.nodes.tangent = Tangent.FREE
                self.nodes.clear_target()
                self.status = "Moxi Ink"
            except error:
                self.cancel()
                self.status = String(error)

    def points_action(mut self, id: Int, value: Float32):
        if id == pts.CANCEL:
            self.cancel()
            return
        ref draft = self.anchors_draft.value()[]
        if draft.active:
            return
        if id != pts.APPLY or draft.turning or draft.rounding:
            var transform = Bool(draft.turning) or Bool(draft.rounding) or id == pc.SHOW
            draft.action(self.studio,id,value)
            if (transform or pts.MEAN_X <= id <= pts.RESET or pts.LEFT <= id <= pts.SPACE_Y
                    or pts.inserts_point(id) or pts.reshapes_point(id)):
                self.refresh_path_preview()
            return
        var slot = draft.slot
        if not draft.edit.changed:
            return
        try:
            var grown = draft.edit.path.count() != self.studio.curves[Int(self.studio.marks[slot].curve)].count()
            var data = (simplify_wire.encode(slot,draft.edit.path,simplify_wire.WARP) if grown
                        else anchor_wire.encode(self.studio,slot,draft.edit))
            if not self.journal.admit(len(data)):
                draft.message = "Cannot save · Retry after saving"
                return
            if grown:
                simplify_wire.decode(self.studio,data)
            else:
                anchor_wire.decode(self.studio,data)
            self.nodes.vertex = draft.edit.focus
            self.journal.write(data^)
            self.cancel()
            self.nodes.knot = self.studio.curves[Int(self.studio.marks[slot].curve)]._knots[self.nodes.vertex]
            self.nodes.tangent = Tangent.FREE
            self.nodes.clear_target()
            self.status = "Moxi Ink"
        except:
            self.anchors_draft.value()[].message = "Cannot apply this point edit"

    def redraw_point(mut self, id: Int, x: Float32, y: Float32, stylus: Bool, begin: Bool,
                     end: Bool, cancel: Bool, pressure: Float32, measured: Bool):
        ref draft = self.redraw.value()[]
        if begin and (not self.paper_top <= y < self.paper_bottom or (not draft.corners and not self.page.contains(x,y))):
            return
        if draft.edges:
            return
        if begin and y >= self.paper_bottom-Float32(rd.WARP_HEIGHT+6 if draft.push and not draft.corners else 54):
            return
        var before = draft.available
        draft.sample(self.studio,self.page.sample(id,x,y,pressure),Float64(self.page.scale),id,stylus,begin,end,cancel,measured)
        if before != draft.available or (draft.push and draft.available):
            self.refresh_path_preview()

    def redraw_action(mut self, id: Int, x: Float32):
        ref draft = self.redraw.value()[]
        var slot = draft.slot
        if id == rd.CANCEL:
            self.cancel()
        elif (id == rd.WARP or id == rd.PRESSURE or id == rd.RADIUS or id == rd.STRENGTH
              or dist.SHOW <= id <= dist.BACK
              or edges.SHOW <= id <= edges.SHUFFLE
              or rd.MODE <= id < rd.MODE+rd.MODES or id == rd.CHOOSE_END or id == rd.STRAIGHT
              or (id == rd.OTHER and draft.can_extend)):
            draft.adjust(id,x,self.studio,Float64(self.page.scale))
            self.refresh_path_preview()
        elif id == rd.OTHER and draft.edit and draft.edit.value().source.closed:
            draft.edit.value().wrap = not draft.edit.value().wrap
            draft.preview(self.studio)
            self.refresh_path_preview()
        elif id == rd.COMPARE and draft.available and not draft.active:
            draft.original = not draft.original
            self.refresh_path_preview()
        elif id == rd.APPLY and draft.available and not draft.active and not draft.original and self.journal.writable():
            if draft.ink:
                var data = width_wire.ink(slot,draft.stroke,width_wire.WARP_INK)
                if not self.journal.admit(len(data)):
                    draft.title = "Cannot save · Retry after saving"
                    return
                try:
                    self.studio.warp_stroke(slot,draft.stroke.copy())
                    self.journal.write(data^)
                    self.cancel()
                    self.nodes.vertex = 0
                    self.nodes.clear_target()
                    self.status = "Moxi Ink"
                except:
                    draft.title = "Cannot reshape this stroke"
                return
            if draft.extending:
                var operation = simplify_wire.PREPEND if draft.at_start else simplify_wire.APPEND
                var piece = BezierPath()
                swap(piece,draft.piece)
                self.apply_replacement(slot,piece^,operation)
                return
            var path = BezierPath()
            swap(path,draft.path)
            self.apply_replacement(slot,path^,simplify_wire.WARP if draft.push else simplify_wire.REDRAW)

    def start_simplify(mut self, slot: Int, choice: Int, scale: Float64):
        try:
            self.simplify_draft = simple.SimplifyPanel(self.studio,slot,choice,scale)
            self.studio.refresh_bounds(slot,True)
            self.layer_epoch += 1
        except:
            self.cancel()
            self.status = "Cannot simplify this path"

    def preview_point(mut self, id: Int, x: Float32, y: Float32, stylus: Bool, begin: Bool,
                      end: Bool, cancel: Bool, pressure: Float32 = 0, measured: Bool = False):
        if self.knife:
            ref knife = self.knife.value()
            if begin and (not self.paper_top <= y < self.paper_bottom-Float32(106 if knife.erasing else 54)
                          or not self.page.contains(x,y)):
                return
            var base = knife.base_visible()
            var was = knife.visible()
            knife.sample(self.studio,self.page.sample(id,x,y,pressure),Float64(self.page.scale),id,stylus,begin,end,cancel,measured)
            if was != knife.visible() or base != knife.base_visible() or (end and knife.visible()):
                self.refresh_path_preview()
            return
        if self.anchors_draft:
            var height = Float32(100 if self.anchors_draft.value()[].turning else 54)
            if begin and (not self.paper_top <= y < self.paper_bottom-height or not self.page.contains(x,y)):
                return
            if self.anchors_draft.value()[].sample(self.studio,self.page.sample(id,x,y,pressure),
                                                        Float64(self.page.scale),stylus,begin,end,cancel,measured):
                self.refresh_path_preview()
            return
        if self.redraw:
            self.redraw_point(id,x,y,stylus,begin,end,cancel,pressure,measured)
            return
        if begin and (not self.paper_top <= y < self.paper_bottom-Float32(simple.BRUSH_HEIGHT)
                      or not self.page.contains(x,y)):
            return
        try:
            if self.simplify_draft.value().sample(self.studio,self.page.sample(id,x,y),
                                                   id,stylus,begin,end,cancel):
                self.refresh_path_preview()
        except:
            self.cancel()
            self.status = "Cannot simplify this path"

    def simplify_action(mut self, id: Int, x: Float32):
        ref draft = self.simplify_draft.value()
        var slot = draft.slot
        if id == simple.CANCEL:
            self.cancel()
        elif draft.active:
            return
        elif simple.FINE <= id <= simple.BOLD or id == simple.BRUSH or id == simple.CLEAR or id == simple.RADIUS:
            try:
                draft.adjust(self.studio,id,x)
                self.refresh_path_preview()
            except:
                self.cancel()
                self.status = "Cannot simplify this path"
        elif id == simple.COMPARE and draft.available:
            draft.original = not draft.original
            self.refresh_path_preview()
        elif id == simple.APPLY and draft.available and not draft.original and self.journal.writable():
            if draft.count:
                var data = width_wire.reduction(slot,draft.count,draft.mask)
                if not self.journal.admit(len(data)):
                    self.cancel()
                    return
                try:
                    self.studio.simplify_stroke(slot,draft.mask)
                    self.journal.write(data^)
                    self.cancel()
                    self.nodes.vertex = 0
                    self.nodes.clear_target()
                    self.status = "Moxi Ink"
                except:
                    self.cancel()
                    self.status = "Cannot simplify this stroke"
                return
            var path = BezierPath()
            swap(path,draft.fit.value().path)
            self.apply_replacement(slot,path^,simplify_wire.RECORD)

    def apply_replacement(mut self, slot: Int, var path: BezierPath, operation: UInt8):
        try:
            var data = simplify_wire.encode(slot,path,operation)
            if not self.journal.admit(len(data)):
                if self.redraw:
                    if self.redraw.value()[].extending:
                        swap(path,self.redraw.value()[].piece)
                    else:
                        swap(path,self.redraw.value()[].path)
                    self.redraw.value()[].title = "Cannot save · Retry after saving"
                else:
                    self.cancel()
                return
            self.cancel()
            if operation == simplify_wire.WARP:
                self.studio.warp_path(slot,path^)
            elif operation == simplify_wire.PREPEND or operation == simplify_wire.APPEND:
                self.studio.extend_path(slot,path,operation == simplify_wire.PREPEND)
            elif operation == simplify_wire.REDRAW:
                self.studio.redraw_path(slot,path^)
            else:
                self.studio.simplify_path(slot,path^)
            self.journal.write(data^)
            ref updated = self.studio.curves[Int(self.studio.marks[slot].curve)]
            self.nodes.vertex = updated.count()-1 if operation == simplify_wire.APPEND else 0
            self.nodes.knot = updated._knots[self.nodes.vertex]
            self.nodes.tangent = Tangent.FREE
            self.nodes.clear_target()
            self.status = "Moxi Ink"
        except:
            self.cancel()
            self.status = "Cannot replace this path"

    def palette_action(mut self, id: Int, x: Float32):
        if id == palette_ui.CANCEL:
            self.cancel()
            return
        if not self.palette.value()[].mapping.ready():
            return
        if id != palette_ui.APPLY:
            if self.palette.value()[].action(id,x):
                if self.palette.value()[].first >= 0:
                    self.batch_dirty = True
                else:
                    self.layer_epoch += 1
            return
        if not self.journal.writable() or not self.palette.value()[].mapping.changed():
            return
        try:
            ref slots = self.selection.result.slots
            ref mapping = self.palette.value()[].mapping
            var command = color_wire.encode_palette(slots,mapping)
            if self.journal.admit(len(command)):
                if self.studio.remap(slots,mapping):
                    self.journal.write(command^)
                    self.status = "Moxi Ink"
                    self.selection_color = 0
                else:
                    self.status = "Cannot recolor selection"
        except:
            self.status = "Cannot save palette"
        self.cancel()

    def gradient_point(mut self, id: Int, x: Float32, y: Float32, stylus: Bool, begin: Bool,
                       end: Bool, cancel: Bool):
        if begin and (not self.paper_top <= y < self.paper_bottom-204 or not self.page.contains(x,y)):
            return
        ref draft = self.paint_draft.value()
        var offset = self.studio.offset(draft.slot)
        var p = self.page.sample(id,x,y)
        if draft.drag(id,stylus,begin,end,cancel,p.x-offset.x,p.y-offset.y,Float64(self.page.scale)):
            self.refresh_path_preview()

    def paint_action(mut self, id: Int, x: Float32):
        if self.paint_draft.value().grip != paint_ui.Grip.NONE and id != paint_ui.CANCEL:
            return
        if id == sample_ui.SHOW:
            self.sampler = OwnedPointer(sample_ui.Sampler(allow_style=True))
            self.refresh_path_preview()
        elif id == paint_ui.CANCEL:
            self.cancel()
        elif id == paint_ui.APPLY:
            var draft = self.paint_draft.value()
            if draft.original == draft.value or not self.journal.writable():
                return
            var data = paint_wire.encode(draft.slot,draft.value)
            self.cancel()
            if not self.journal.admit(len(data)):
                return
            try:
                self.studio.set_path_paint(draft.slot,draft.value)
                self.journal.write(data^)
                self.selection_color = 0
                self.status = "Moxi Ink"
            except:
                self.status = "Cannot apply paint"
        else:
            self.paint_draft.value().action(id,x)
            self.refresh_path_preview()

    def advance_cycle(mut self):
        try:
            if not self.cycling.value().advance_frame(self.studio):
                return
            var slot = self.cycling.value().slot
            if slot >= 0:
                self.nodes.select_behind(self.studio,slot)
                self.selection_color = 0
                self.status = "Moxi Ink"
            else:
                self.status = "Only object here"
        except:
            self.status = "Tap to select again"
        self.cycling = None

    def stamp_point(mut self, id: Int, x: Float32, y: Float32, stylus: Bool, begin: Bool,
                    end: Bool, cancel: Bool, force: Float32 = 1, measured: Bool = False):
        ref draft = self.stamps.value()[]
        # Clear unpins the selected path. Ignore stray touches on the art
        # while deciding whether to replace the guide.
        if draft.from_path:
            return
        if begin and (not self.paper_top <= y < self.paper_bottom-stamp_ui.PANEL-6 or not self.page.contains(x,y)):
            return
        var p = self.page.sample(id,x,y)
        if draft.trail:
            draft.trail.value().point(p.x,p.y,id,stylus,begin,end,cancel or not p.valid(),force,measured)
            if end or cancel:
                draft.refresh()
        elif begin and p.valid() and not cancel:
            draft.position(p.x,p.y)

    def close_stamps(mut self):
        if self.stamps and self.stamps.value()[].replacing:
            self.layer_epoch += 1
        self.stamps = None

    def stamp_action(mut self, id: Int, x: Float32):
        if id == stamp_ui.DONE:
            self.close_stamps()
            return
        ref draft = self.stamps.value()[]
        if id != stamp_ui.PLACE:
            var was = draft.replacing
            draft.adjust(id,x,self.studio,self.selection.result.slots)
            self.batch_dirty = draft.replacing
            if was != draft.replacing:
                self.layer_epoch += 1
            self.stamp_slot = draft.slot
            return
        var layer = self.studio.current_layer
        if not self.journal.writable() or not self.studio.editable(layer) or not draft.ready():
            return
        try:
            var insertion = 0
            if draft.replacing:
                insertion = 1+paint_position(self.studio.layers[layer].slots,self.selection.result.slots[0])
            var clip = draft.fill.value().slot if draft.fill else -1
            var data = replica.encode(draft.batch,layer,draft.replacing,insertion,draft.replacing,clip)
            if not self.journal.admit(len(data)):
                draft.title = "Cannot save · Retry after saving"
                return
            var batch = Studio()
            swap(batch,draft.batch)
            self.install_copy(batch^,data^,insertion,clip)
        except:
            self.stamps.value()[].preview()
            self.stamps.value()[].title = "Cannot place stamp"
            return
        self.close_stamps()

    def along_action(mut self, id: Int, x: Float32):
        if id == route_ui.CANCEL:
            self.along = None
            return
        ref draft = self.along.value()[]
        if id != route_ui.ADD:
            draft.adjust(id,x,self.studio)
            return
        if not self.journal.writable() or not len(draft.batch.marks):
            return
        try:
            var data = replica.encode(draft.batch,self.studio.current_layer)
            if not self.journal.admit(len(data)):
                draft.title = "Cannot save · Retry or reduce copies"
                return
            var batch = Studio()
            swap(batch,draft.batch)
            self.install_copy(batch^,data^)
        except:
            self.along.value()[].preview(self.studio)
            self.along.value()[].title = "Cannot add · Try fewer copies"
            return
        self.along = None

    def blend_action(mut self, id: Int, x: Float32):
        if id == bp.CANCEL:
            self.blending = None
            return
        ref draft = self.blending.value()[]
        if id != bp.APPLY:
            draft.adjust(id,x,self.studio)
            return
        if not self.journal.writable() or not len(draft.batch.marks):
            return
        var batch = Studio()
        swap(batch,draft.batch)
        self.blending = None
        try:
            var data = replica.encode(batch,self.studio.current_layer)
            self.publish_copy(batch^,data^)
        except:
            self.status = "Blend too large"

    def sample_color(self) -> UInt32:
        return self.paint_draft.value().color() if self.paint_draft else self.studio.color

    def tap_sample(mut self, x: Float32, y: Float32):
        if self.sampler.value()[].library or self.sampler.value()[].saved:
            return
        if self.paper_top <= y < self.paper_bottom and self.page.contains(x,y):
            var p = self.page.sample(1,x,y)
            self.sampler.value()[].begin(self.studio,p.x,p.y)

    def saved_style_action(mut self, id: Int):
        ref sampler = self.sampler.value()[]
        if not self.paint_draft or sampler.probe or sampler.mode != sample_ui.STYLE:
            return
        ref draft = self.paint_draft.value()
        if not sampler.saved:
            try:
                sampler.saved = styles.Library(capture_style(self.studio,draft.slot,draft.value))
            except:
                sampler.incompatible = True
        elif id == styles.BACK:
            sampler.saved = None
        else:
            var picked = sampler.saved.value().action(id)
            if picked:
                try:
                    var value = picked.value().fit(self.studio,draft.slot)
                    draft.replace_style(value)
                    self.sampler = None
                    self.refresh_path_preview()
                    self.status = "Moxi Ink"
                except:
                    sampler.saved.value().message = "Style needs a compatible path"

    def advance_sample(mut self):
        var current = self.sample_color()
        var color = self.sampler.value()[].advance(self.studio,current)
        if color:
            self.finish_sample(color.value(),self.sampler.value()[].mode == sample_ui.STYLE)

    def finish_sample(mut self, color: UInt32, style: Bool):
        if self.paint_draft:
            if style:
                try:
                    self.paint_draft.value().sample_style(self.studio,self.sampler.value()[].source)
                except:
                    self.sampler.value()[].incompatible = True
                    return
            else:
                self.paint_draft.value().set_color(color)
            self.refresh_path_preview()
        else:
            self.studio.color = color
            self.showing_brushes = False
        self.sampler = None
        self.status = "Moxi Ink"

    def width_point(mut self, id: Int, x: Float32, y: Float32, stylus: Bool, begin: Bool, end: Bool, cancel: Bool):
        ref draft = self.width_draft.value()
        if draft.library:
            return
        var inset = Float32(52) if draft.trimming else draft.inset
        if begin and not self.paper_top <= y < self.paper_bottom-inset:
            return
        var slot = draft.edit.slot
        var delta = self.studio.offset(slot)
        var p = self.page.sample(id,x,y)
        if draft.trimming:
            if begin and p.valid() and self.page.contains(x,y):
                draft.trimming.value().pick(p.x-delta.x,p.y-delta.y,Float64(self.page.scale),self.studio.marks[slot].points)
                self.refresh_path_preview()
            return
        if begin and not p.valid():
            return
        if draft.point(p.x-delta.x,p.y-delta.y,Float64(self.page.scale),id,stylus,begin,end,cancel or not p.valid(),
                       self.studio.marks[slot].points,self.width_stamp):
            self.refresh_path_preview()

    def width_action(mut self, id: Int, x: Float32):
        ref draft = self.width_draft.value()
        if draft.library:
            if id == profiles.BACK:
                draft.library = None
                return
            var recalled = draft.library.value().action(id,draft.preview)
            if recalled:
                draft.library = None
                draft.recalled = recalled.take()
                draft.number = id-profiles.FIRST+1
                draft.action(wp.RECALL,0,self.studio.marks[draft.edit.slot].points,self.width_stamp)
                self.refresh_path_preview()
            return
        if id == wp.CANCEL:
            self.cancel()
            return
        if draft.drag:
            return
        if draft.trimming:
            ref trim = draft.trimming.value()
            var target = draft.edit.slot
            if id != wp.APPLY:
                trim.action(id,self.studio.marks[target].points)
                self.refresh_path_preview()
                return
            if not trim.pieces or not self.journal.writable():
                return
            if not self.journal.admit(trim_wire.SIZE):
                self.cancel()
                return
            var span = trim.span()
            self.width_draft = None
            try:
                self.studio.trim_stroke(target,span)
                self.nodes.clear_target()
                self.journal.write(trim_wire.encode(target,span))
                self.status = "Moxi Ink"
            except:
                self.studio.refresh_bounds(target)
                self.status = "Trim limit reached"
            self.layer_epoch += 1
            return
        if draft.borrowed and (id == wp.REDUCE or id == wp.WARP or id == trim_ui.SHOW):
            return
        if id == wp.REDUCE and not len(draft.baseline) and not draft.changed and len(draft.preview) > 3:
            var slot = draft.edit.slot
            self.width_draft = None
            self.start_simplify(slot,simple.MEDIUM,Float64(self.page.scale))
            return
        if id == wp.WARP and not len(draft.baseline) and not draft.changed:
            var slot = draft.edit.slot
            self.width_draft = None
            self.redraw = OwnedPointer(rd.RedrawPanel(slot,False,True))
            self.layer_epoch += 1
            return
        if id == trim_ui.SHOW and not draft.has_detail() and not len(draft.baseline) and draft.distinct and not draft.changed:
            draft.trimming = trim_ui.TrimPanel()
            return
        if id == profiles.SHOW and draft.available and draft.distinct:
            draft.library = profiles.Library()
            return
        if id == wp.CAPTURE and draft.available and draft.distinct:
            try:
                self.width_stamp.capture(draft.preview)
                self.cancel()
                self.status = "Width copied"
            except:
                self.status = "Cannot copy width"
            return
        if id != wp.APPLY:
            draft.action(id,x,self.studio.marks[draft.edit.slot].points,self.width_stamp)
            self.refresh_path_preview()
            return
        if not draft.available or not self.journal.writable():
            return
        if len(draft.baseline):
            var target = draft.edit.slot
            var record = width_wire.ink(target,draft.preview)
            if not self.journal.admit(len(record)):
                return
            try:
                self.studio.to_ink(target,draft.preview.copy())
            except:
                self.status = "Cannot convert this path"
                return
            self.journal.write(record^)
            self.width_draft = None
            self.nodes = Nodes()
            self.nodes.selected = True
            self.nodes.slot = target
            self.status = "Pressure ink"
            self.layer_epoch += 1
            return
        if not draft.changed:
            return
        if len(draft.splits):
            var target = draft.edit.slot
            var record = width_wire.detail(draft.edit,draft.splits)
            if not self.journal.admit(len(record)):
                self.cancel()
                return
            try:
                self.studio.detail_stroke(draft.edit,draft.splits)
                self.journal.write(record^)
                self.nodes = Nodes()
                self.nodes.selected = True
                self.nodes.slot = target
                self.status = "Moxi Ink"
            except:
                self.studio.refresh_bounds(target)
                self.status = "Width detail limit reached"
            self.width_draft = None
            self.layer_epoch += 1
            return
        var data = width_wire.encode(draft.edit)
        if not self.journal.admit(len(data)):
            self.cancel()
            return
        var slot = draft.edit.slot
        var taken = WidthEdit(slot,List[Float64]())
        swap(taken,draft.edit)
        self.width_draft = None
        if self.studio.edit_widths(taken^):
            self.journal.write(data^)
            self.status = "Moxi Ink"
        else:
            self.studio.refresh_bounds(slot)
            self.status = "Width history full"
        self.layer_epoch += 1

    def type_point(mut self, id: Int, x: Float32, y: Float32, stylus: Bool, begin: Bool,
                   end: Bool, cancel: Bool):
        if begin and (not self.paper_top <= y < self.paper_bottom-pt.INSET or not self.page.contains(x,y)):
            return
        var p = self.page.sample(id,x,y)
        self.path_type.value()[].point(id,stylus,p.x,p.y,Float64(self.page.scale),begin,end,cancel or not p.valid())

    def type_action(mut self, id: Int, x: Float32):
        ref draft = self.path_type.value()[]
        if id == lt.CANCEL and (not draft.tool.editing or not draft.tool.selected):
            self.path_type = None
            self.status = "Moxi Ink"
            return
        if draft.dragging:
            return
        if id != pt.APPLY:
            draft.adjust(id,x)
            return
        if draft.tool.editing or not draft.path.count() or not self.studio.can_touch(self.nodes.slot):
            return
        try:
            if len(self.studio.marks) >= log.MAX_MARKS or not self.journal.admit_curve(draft.path):
                draft.title = "Not enough room for lettering"
                return
            # Keep the preview intact until both admission and geometry validation pass.
            var path = BezierPath()
            path._knots = draft.path._knots.copy()
            path.set_closed(True)
            self.studio.append_curve(path^,self.studio.color,self.studio.diameter,
                                     self.studio.current_layer,filled=True)
            self.journal.curve(self.studio,self.page.width,self.page.height)
            self.layer_epoch += 1
            self.nodes.panel = False
            self.status = "Added outlines"
        except:
            draft.title = "Cannot add lettering"
            return
        self.path_type = None

    def text_input(mut self, id: Int32, value: String):
        if (id == WIDTH_PX or id == HEIGHT_PX) and self.pixel.job and self.pixel.job.value()[].resample:
            try:
                self.pixel.job.value()[].size_input(self.studio,id,value)
            except error:
                self.pixel.abort(self.studio)
                self.status = String(error)
        elif id == ZOOM_FIELD and self.showing_layers and self.zoom_editing:
            self.zoom_text = value if value.byte_length() <= 12 else String()
        elif id == lt.FIELD:
            if self.path_type:
                self.path_type.value()[].tool.input(value)
            else:
                self.shape.letters.input(value)

    def place_point(mut self, id: Int, x: Float32, y: Float32, pen: Bool,
                    begin: Bool, end: Bool, cancel: Bool):
        if begin:
            if (not self.paper_top <= y < self.paper_bottom
                    or (self.guides.mode != guide_ui.TWO_POINT and not self.page.contains(x,y))
                    or (self.guides.dragging and (self.stylus or not pen))):
                return
            self.guides.dragging = True
            self.stylus = pen
            self.pointer = id
        if not self.guides.dragging or self.stylus != pen or self.pointer != id:
            return
        var sample = self.page.sample(0,x,y)
        if cancel or not sample.valid():
            self.guides.cancel_point()
            return
        self.guides.place(sample,self.page.width,self.page.height,self.page.scale,end)

    def input(mut self, kind: Int32, id: Int32, x: Float32, y: Float32):
        self.contacts.pointer(kind,id)
        if kind == h.MEMORY_PRESSURE:
            self.pixel.overviews[].release()
            self.pixel.released_epoch = self.layer_epoch
            self.trim()
            return
        if self.journal.status == log.WAITING:
            return
        if self.hand.active:
            if kind == h.ACTION or kind == h.SEMANTIC_ACTION:
                self.hand.action(self.camera,self.page.scale,id)
            elif kind == h.SHORTCUT and (id == shortcuts.KEY_ESCAPE or not self.contacts.active()):
                self.hand.shortcut(self.camera,self.page.scale,id)
            elif kind == h.POINTER_CANCEL:
                if self.hand.source != nav.PEN:
                    self.hand.point(self.camera,Contact(Int(id),x,y),self.hand.source,False,False,True)
            elif (kind == h.POINTER_DOWN or kind == h.POINTER_MOVE or kind == h.POINTER_UP
                    or kind == h.TOUCH_BEGIN or kind == h.TOUCH_UPDATE or kind == h.TOUCH_END):
                var begin = kind == h.POINTER_DOWN or kind == h.TOUCH_BEGIN
                var touch = kind == h.TOUCH_BEGIN or kind == h.TOUCH_UPDATE or kind == h.TOUCH_END
                if not begin or self.paper_top <= y < self.paper_bottom:
                    self.hand.point(self.camera,Contact(Int(id),x,y),nav.TOUCH if touch else nav.MOUSE,
                                    begin,kind == h.POINTER_UP or kind == h.TOUCH_END,False)
            return
        if self.guides.placing:
            if ((kind == h.SHORTCUT and id == shortcuts.KEY_ESCAPE) or
                    ((kind == h.ACTION or kind == h.SEMANTIC_ACTION) and id == guide_ui.CANCEL_POINT)):
                self.guides.cancel_point()
            elif (kind == h.POINTER_DOWN or kind == h.TOUCH_BEGIN or kind == h.POINTER_MOVE
                    or kind == h.TOUCH_UPDATE or kind == h.POINTER_UP or kind == h.TOUCH_END or kind == h.POINTER_CANCEL):
                self.place_point(Int(id),x,y,False,kind == h.POINTER_DOWN or kind == h.TOUCH_BEGIN,
                                 kind == h.POINTER_UP or kind == h.TOUCH_END,kind == h.POINTER_CANCEL)
            return
        if self.path_type:
            if kind == h.SHORTCUT and id == shortcuts.KEY_ESCAPE:
                self.type_action(lt.CANCEL,0)
            elif kind == h.ACTION or kind == h.SEMANTIC_ACTION:
                self.type_action(Int(id),x)
            elif (kind == h.POINTER_DOWN or kind == h.TOUCH_BEGIN or kind == h.POINTER_MOVE
                    or kind == h.TOUCH_UPDATE or kind == h.POINTER_UP or kind == h.TOUCH_END or kind == h.POINTER_CANCEL):
                self.type_point(Int(id),x,y,False,kind == h.POINTER_DOWN or kind == h.TOUCH_BEGIN,
                                kind == h.POINTER_UP or kind == h.TOUCH_END,kind == h.POINTER_CANCEL)
            return
        if self.shape.letters.editing:
            if kind == h.SHORTCUT and id == shortcuts.KEY_ESCAPE:
                self.shape.letters.action(lt.CANCEL,0)
            elif kind == h.ACTION or kind == h.SEMANTIC_ACTION:
                self.shape.letters.action(Int(id),x)
            return
        if self.choosing_match:
            if kind == h.ACTION or kind == h.SEMANTIC_ACTION:
                if match_ui.FIRST <= Int(id) <= match_ui.LAST:
                    var attr = Attribute(Int(id)-match_ui.FIRST)
                    if self.combination:
                        self.combination = self.combination.value().toggled(attr)
                    else:
                        self.begin_match(MatchSet.single(attr))
                elif Int(id) == match_ui.COMBINE:
                    if self.combination:
                        self.combination = None
                    else:
                        self.combination = MatchSet(0)
                elif Int(id) == match_ui.SELECT and self.combination:
                    var chosen = self.combination.value()
                    if chosen.bits:
                        self.begin_match(chosen)
                elif Int(id) == match_ui.BACK:
                    self.choosing_match = False
                else:
                    self.match_weight_steps = match_ui.adjusted(self.match_weight_steps,Int(id),x,True)
                    self.match_tolerance = match_ui.adjusted(self.match_tolerance,Int(id),x)
            elif ((kind == h.SHORTCUT and id == shortcuts.KEY_ESCAPE)
                  or kind == h.POINTER_DOWN or kind == h.TOUCH_BEGIN):
                self.choosing_match = False
            return
        if self.cycling:
            if ((kind == h.SHORTCUT and id == shortcuts.KEY_ESCAPE)
                    or ((kind == h.ACTION or kind == h.SEMANTIC_ACTION) and id == BEHIND)):
                self.cycling = None
            return
        if self.bucket or self.builder:
            if kind == h.SHORTCUT and id == shortcuts.KEY_ESCAPE:
                if self.bucket:
                    self.bucket_action(bk.CANCEL,0)
                else:
                    self.builder_action(bu.CANCEL)
            elif kind == h.ACTION or kind == h.SEMANTIC_ACTION:
                if self.bucket:
                    self.bucket_action(Int(id),x)
                else:
                    self.builder_action(Int(id))
            elif (kind == h.POINTER_DOWN or kind == h.TOUCH_BEGIN or kind == h.POINTER_MOVE
                    or kind == h.TOUCH_UPDATE or kind == h.POINTER_UP or kind == h.TOUCH_END or kind == h.POINTER_CANCEL):
                self.region_point(Int(id),x,y,False,kind == h.POINTER_DOWN or kind == h.TOUCH_BEGIN,
                                   kind == h.POINTER_UP or kind == h.TOUCH_END,kind == h.POINTER_CANCEL)
            return
        if self.palette:
            if kind == h.SHORTCUT and id == shortcuts.KEY_ESCAPE:
                self.cancel()
            elif kind == h.ACTION or kind == h.SEMANTIC_ACTION:
                self.palette_action(Int(id),x)
            return
        if self.mixing:
            if kind == h.SHORTCUT and id == shortcuts.KEY_ESCAPE:
                self.cancel()
            elif kind == h.ACTION or kind == h.SEMANTIC_ACTION:
                self.mix_action(Int(id))
            return
        if self.stamps:
            if kind == h.SHORTCUT and id == shortcuts.KEY_ESCAPE:
                self.close_stamps()
            elif kind == h.ACTION or kind == h.SEMANTIC_ACTION:
                self.stamp_action(Int(id),x)
            elif (kind == h.POINTER_DOWN or kind == h.TOUCH_BEGIN or kind == h.POINTER_MOVE
                    or kind == h.TOUCH_UPDATE or kind == h.POINTER_UP or kind == h.TOUCH_END or kind == h.POINTER_CANCEL):
                self.stamp_point(Int(id),x,y,False,kind == h.POINTER_DOWN or kind == h.TOUCH_BEGIN,
                                 kind == h.POINTER_UP or kind == h.TOUCH_END,kind == h.POINTER_CANCEL)
            return
        if self.along:
            if kind == h.SHORTCUT and id == shortcuts.KEY_ESCAPE:
                self.along = None
            elif kind == h.ACTION or kind == h.SEMANTIC_ACTION:
                self.along_action(Int(id),x)
            return
        if self.blending:
            if kind == h.SHORTCUT and id == shortcuts.KEY_ESCAPE:
                self.blending = None
            elif kind == h.ACTION or kind == h.SEMANTIC_ACTION:
                self.blend_action(Int(id),x)
            return
        if self.sampler:
            if kind == h.POINTER_DOWN or kind == h.TOUCH_BEGIN:
                self.tap_sample(x,y)
            elif ((kind == h.SHORTCUT and id == shortcuts.KEY_ESCAPE)
                  or ((kind == h.ACTION or kind == h.SEMANTIC_ACTION) and id == sample_ui.CANCEL)):
                self.sampler = None
                if self.paint_draft:
                    self.refresh_path_preview()
            elif kind == h.ACTION or kind == h.SEMANTIC_ACTION:
                if self.sampler.value()[].saved:
                    self.saved_style_action(Int(id))
                elif self.sampler.value()[].library:
                    if Int(id) == sw.BACK:
                        self.sampler.value()[].library = None
                    else:
                        var current = self.sample_color()
                        var picked = self.sampler.value()[].library.value().action(Int(id),current)
                        if picked:
                            self.finish_sample(picked.value(),False)
                elif id == styles.SHOW:
                    self.saved_style_action(Int(id))
                elif id == sw.SHOW and not self.sampler.value()[].probe:
                    self.sampler.value()[].library = sw.Swatches()
                else:
                    self.sampler.value()[].choose(Int(id))
            return
        if self.opacity_draft:
            if kind == h.SHORTCUT and id == shortcuts.KEY_ESCAPE:
                self.cancel()
            elif kind == h.ACTION or kind == h.SEMANTIC_ACTION:
                if id == op.APPLY or id == op.CANCEL:
                    var saved = self.studio.layers[self.studio.current_layer].style
                    if (id == op.APPLY and self.journal.writable() and
                            (saved.opacity != self.opacity_draft or saved.mode != self.mode_draft)):
                        self.layer_action(op.APPLY)
                    self.cancel()
                else:
                    self.mode_draft = op.cycle(self.mode_draft,id)
                    self.opacity_draft = op.adjust(self.opacity_draft,id,x)
            return
        if self.contour_draft:
            if kind == h.SHORTCUT and id == shortcuts.KEY_ESCAPE:
                self.cancel()
            elif kind == h.ACTION or kind == h.SEMANTIC_ACTION:
                self.contour_action(Int(id),x)
            elif (kind == h.POINTER_DOWN or kind == h.TOUCH_BEGIN or kind == h.POINTER_MOVE
                    or kind == h.TOUCH_UPDATE or kind == h.POINTER_UP or kind == h.TOUCH_END or kind == h.POINTER_CANCEL):
                self.corner_point(Int(id),x,y,False,kind == h.POINTER_DOWN or kind == h.TOUCH_BEGIN,
                                  kind == h.POINTER_UP or kind == h.TOUCH_END,kind == h.POINTER_CANCEL)
            return
        if self.knife or self.redraw or self.anchors_draft or self.simplify_draft:
            if kind == h.SHORTCUT and id == shortcuts.KEY_ESCAPE:
                self.cancel()
            elif kind == h.ACTION or kind == h.SEMANTIC_ACTION:
                if self.knife:
                    self.knife_action(Int(id),x)
                elif self.anchors_draft:
                    self.points_action(Int(id),x)
                elif self.redraw:
                    self.redraw_action(Int(id),x)
                else:
                    self.simplify_action(Int(id),x)
            elif (kind == h.POINTER_DOWN or kind == h.TOUCH_BEGIN or kind == h.POINTER_MOVE
                    or kind == h.TOUCH_UPDATE or kind == h.POINTER_UP or kind == h.TOUCH_END or kind == h.POINTER_CANCEL):
                self.preview_point(Int(id),x,y,False,kind == h.POINTER_DOWN or kind == h.TOUCH_BEGIN,
                                  kind == h.POINTER_UP or kind == h.TOUCH_END,kind == h.POINTER_CANCEL)
            return
        if self.paint_draft:
            if kind == h.SHORTCUT and id == shortcuts.KEY_ESCAPE:
                self.cancel()
            elif kind == h.ACTION or kind == h.SEMANTIC_ACTION:
                self.paint_action(Int(id),x)
            elif (kind == h.POINTER_DOWN or kind == h.TOUCH_BEGIN or kind == h.POINTER_MOVE
                    or kind == h.TOUCH_UPDATE or kind == h.POINTER_UP or kind == h.TOUCH_END or kind == h.POINTER_CANCEL):
                self.gradient_point(Int(id),x,y,False,kind == h.POINTER_DOWN or kind == h.TOUCH_BEGIN,
                                    kind == h.POINTER_UP or kind == h.TOUCH_END,kind == h.POINTER_CANCEL)
            return
        if self.width_draft:
            if kind == h.SHORTCUT and id == shortcuts.KEY_ESCAPE:
                self.cancel()
            elif kind == h.ACTION or kind == h.SEMANTIC_ACTION:
                self.width_action(Int(id),x)
            elif (kind == h.POINTER_DOWN or kind == h.TOUCH_BEGIN or kind == h.POINTER_MOVE
                    or kind == h.TOUCH_UPDATE or kind == h.POINTER_UP or kind == h.TOUCH_END or kind == h.POINTER_CANCEL):
                self.width_point(Int(id),x,y,False,kind == h.POINTER_DOWN or kind == h.TOUCH_BEGIN,
                                 kind == h.POINTER_UP or kind == h.TOUCH_END,kind == h.POINTER_CANCEL)
            return
        if self.transform_draft:
            if kind == h.SHORTCUT and id == shortcuts.KEY_ESCAPE:
                self.cancel()
            elif kind == h.ACTION or kind == h.SEMANTIC_ACTION:
                if id == tp.CANCEL:
                    self.cancel()
                elif self.repeating:
                    return
                elif id == route_ui.SHOW and self.transform_draft.value()[].along:
                    try:
                        self.along = OwnedPointer(route_ui.AlongPanel(self.studio,self.transform_draft.value()[].slots))
                        self.transform_draft = None
                    except:
                        self.status = "Choose a simpler guide"
                elif id == tp.RECALL and self.last_transform:
                    self.transform_draft.value()[].recall(self.last_transform.value())
                elif id == tp.COPY or id == tp.APPLY:
                    self.apply_transform(id == tp.APPLY)
                else:
                    self.transform_draft.value()[].action(id, x)
            elif kind == h.POINTER_DOWN or kind == h.TOUCH_BEGIN:
                self.pick_pivot(x,y)
            return
        if self.matching:
            if (((kind == h.ACTION or kind == h.SEMANTIC_ACTION) and (id == SELECT_SAME or id == choose.ALL))
                    or (kind == h.SHORTCUT and id == shortcuts.KEY_ESCAPE)):
                self.cancel()
            return
        if self.tracing:
            if (((kind == h.ACTION or kind == h.SEMANTIC_ACTION) and id == PEN_COPY)
                    or (kind == h.SHORTCUT and id == shortcuts.KEY_ESCAPE)):
                self.cancel()
            return
        if self.pixel.job:
            var action = kind == h.ACTION or kind == h.SEMANTIC_ACTION
            if kind == h.SHORTCUT and id == shortcuts.KEY_ESCAPE and self.pixel.job.value()[].picker:
                self.pixel.job.value()[].picker = None
                return
            if (action and id == pixels.STOP_JOB) or (kind == h.SHORTCUT and id == shortcuts.KEY_ESCAPE):
                self.cancel()
            elif self.pixel.job.value()[].saved:
                return
            elif (self.pixel.job.value()[].gradient or self.pixel.job.value()[].adjustment_contacts()
                    or self.pixel.job.value()[].showing_handles()) and (
                    kind == h.POINTER_DOWN or kind == h.TOUCH_BEGIN or kind == h.POINTER_MOVE
                    or kind == h.TOUCH_UPDATE or kind == h.POINTER_UP or kind == h.TOUCH_END or kind == h.POINTER_CANCEL):
                if self.pixel.job.value()[].showing_handles():
                    self.pixel_handle_point(Int(id),x,y,False,kind == h.POINTER_DOWN or kind == h.TOUCH_BEGIN,
                                          kind == h.POINTER_UP or kind == h.TOUCH_END,kind == h.POINTER_CANCEL)
                    return
                if self.pixel.job.value()[].adjustment_contacts():
                    var touch = kind == h.TOUCH_BEGIN or kind == h.TOUCH_UPDATE or kind == h.TOUCH_END
                    self.adjustment_point(Int(id),x,y,nav.TOUCH if touch else nav.MOUSE,
                                          kind == h.POINTER_DOWN or kind == h.TOUCH_BEGIN,
                                          kind == h.POINTER_UP or kind == h.TOUCH_END,kind == h.POINTER_CANCEL)
                    return
                self.pixel_gradient_point(Int(id),x,y,False,kind == h.POINTER_DOWN or kind == h.TOUCH_BEGIN,
                                    kind == h.POINTER_UP or kind == h.TOUCH_END,kind == h.POINTER_CANCEL)
            elif action and not self.pixel.gradient.handles[].dragging() and not self.pixel.job.value()[].dragging_handle():
                try:
                    if self.pixel.job.value()[].picker_action(id):
                        return
                    if self.pixel.job.value()[].filters:
                        ref job = self.pixel.job.value()[]
                        ref filters = job.filters.value()
                        if filters.bake or (job.curves and job.curves.value().dragging):
                            return
                        if id == pixels.APPLY_ADJUST:
                            if filters.confirming:
                                filters.begin_bake(self.studio)
                                self.pixel.job.value()[].ready = False
                            elif not filters.original and filters.initial != filters.draft:
                                filters.publish(self.studio,self.journal)
                                self.pixel.job = None
                                self.layer_epoch += 1
                        else:
                            filters.change(self.studio,job.curves,self.pixel.copied_effects,id,x)
                        return
                    var mapping = self.pixel.job.value()[].mapping()
                    if ((self.pixel.job.value()[].gradient or mapping) and not self.pixel.job.value()[].writer
                            and self.pixel.gradient.change_preview(id,x,self.studio.color,mapping)):
                        self.restart_gradient(mapping)
                        return
                    if self.pixel.job.value()[].trace and id == pixels.APPLY_ADJUST:
                        if self.pixel.job.value()[].trace.value().publish(self.studio,self.journal):
                            self.pixel.job = None
                            self.pixel.close()
                            self.eraser.selected = False
                            self.select_result(len(self.studio.marks)-1)
                        return
                    if self.pixel.job.value()[].edges and id == pixels.APPLY_ADJUST:
                        if self.pixel.job.value()[].apply_edges(self.studio,self.pixel.marquee):
                            self.pixel.job = None
                        return
                    if self.pixel.job.value()[].bounds and id != pixels.APPLY_TURN:
                        if self.pixel.job.value()[].bounds.value().change(id):
                            self.pixel.job.value()[].rebuild_bounds(self.studio)
                        return
                    if self.pixel.job.value()[].resample and id != pixels.APPLY_TURN:
                        self.pixel.job.value()[].change_resample(self.studio,id,x)
                    elif self.pixel.job.value()[].turn:
                        if id == pixels.APPLY_TURN and self.pixel.job.value()[].can_apply_turn():
                            self.pixel.job.value()[].publish_turn(self.studio,self.journal)
                            self.pixel.job = None
                            self.layer_epoch += 1
                    else:
                        self.pixel.job.value()[].change(self.studio,self.pixel.marquee.region,id,x)
                except error:
                    self.pixel.abort(self.studio)
                    self.status = String(error)
            return
        if self.eraser.finishing:
            if (((kind == h.ACTION or kind == h.SEMANTIC_ACTION) and id == ERASE)
                    or (kind == h.SHORTCUT and id == shortcuts.KEY_ESCAPE)):
                self.cancel()
            return
        var touch = Contact(Int(id), x, y)
        if self.camera.tracking and self.camera.first.id == Int(id):
            if kind == h.TOUCH_UPDATE:
                _ = self.history_tap.update(touch, perf_counter_ns())
                self.camera.first = touch
            elif kind == h.TOUCH_END or kind == h.POINTER_CANCEL:
                self.camera.tracking = False
        if kind == h.SHORTCUT:
            self.shortcut(id)
        elif kind == h.ACTION or kind == h.SEMANTIC_ACTION:
            self.action(id, x)
        elif self.camera.navigating:
            if kind == h.TOUCH_BEGIN:
                self.history_tap.join(touch, perf_counter_ns())
            elif kind == h.TOUCH_UPDATE:
                _ = self.history_tap.update(touch, perf_counter_ns())
                if not self.history_tap.possible:
                    self.camera.move(touch)
            elif kind == h.TOUCH_END or kind == h.POINTER_CANCEL:
                var taps = self.history_tap.update(touch, perf_counter_ns(), True, kind == h.POINTER_CANCEL)
                if not self.history_tap.possible:
                    self.camera.end(Int(id))
                    if not self.history_tap.held:
                        self.camera.navigating = False
                    if taps == UNDO_FINGERS or taps == REDO_FINGERS:
                        self.camera.navigating = False
                        self.action(Int32(UNDO if taps == UNDO_FINGERS else REDO), 0)
        elif kind == h.TOUCH_BEGIN or kind == h.POINTER_DOWN:
            if self.file_menu:
                if not self.below_panel(x, y):
                    self.file_menu = False
                return
            if not self.paper_top <= y < self.paper_bottom or self.below_panel(x, y):
                return
            if kind == h.TOUCH_BEGIN:
                if self.busy() and self.stylus:
                    return
                # Navigation is available on locked layers and in the margins.
                if self.camera.tracking and self.camera.first.id != Int(id):
                    self.cancel()
                    self.history_tap.join(touch, perf_counter_ns())
                    self.camera.begin(touch)
                    return
                self.history_tap.start(touch, perf_counter_ns())
                self.camera.tracking = True
                self.camera.first = Contact(Int(id), x, y)
            if self.page.contains(x, y) and self.begin(self.pointer_sample(1,x,y)):
                self.camera.first = Contact(Int(id), x, y)
                self.stylus = False
                self.pointer = Int(id)
                self.status = "Moxi Ink"
        elif self.busy() and not self.stylus and self.pointer == Int(id):
            self.camera.first = Contact(Int(id), x, y)
            if kind == h.POINTER_CANCEL:
                self.cancel()
            elif kind == h.TOUCH_UPDATE or kind == h.POINTER_MOVE or kind == h.TOUCH_END or kind == h.POINTER_UP:
                if self.studio.pixel_target >= 0 or self.pixel.dragging or self.pixel.marquee.dragging or self.pixel.quick_drawing:
                    self.pixel_to(self.pointer_sample(1,x,y),kind == h.TOUCH_END or kind == h.POINTER_UP)
                    return
                if self.guides.rulers.active:
                    self.guides.rulers.drag(self.page.sample(1,x,y),kind == h.TOUCH_END or kind == h.POINTER_UP)
                    return
                if self.shape.active:
                    self.shape_to(self.page.sample(1,x,y), kind == h.TOUCH_END or kind == h.POINTER_UP)
                    return
                if self.pen.active:
                    self.pen_to(self.page.sample(1,x,y), kind == h.TOUCH_END or kind == h.POINTER_UP)
                    return
                if self.selection.active:
                    self.select_to(self.page.sample(1, x, y), kind == h.TOUCH_END or kind == h.POINTER_UP)
                    return
                if self.nodes.active:
                    self.move_node(self.page.sample(1, x, y), kind == h.TOUCH_END or kind == h.POINTER_UP)
                    return
                if self.eraser.active:
                    self.sweep(self.page.sample(1, x, y), kind == h.TOUCH_END or kind == h.POINTER_UP)
                    return
                var n = len(self.studio.live.samples)
                var point = self.guides.project(self.pointer_sample(n+1,x,y),self.studio.live)
                var last = self.studio.live.samples[n-1]
                if (point.x != last.x or point.y != last.y) and not self.stroke_full():
                    if not self.studio.live.append(point):
                        self.cancel_live()
                        return
                if kind == h.TOUCH_END or kind == h.POINTER_UP:
                    self.commit()

    def pointer_sample(self, id: Int, x: Float32, y: Float32) -> InkSample:
        # Mouse and touch callbacks have no hardware timestamp.
        var time: Float64 = 0
        if (self.pixel.mirror.size.speed if self.on_pixels() else self.presets[self.preset].response.speed) != 0:
            time = Float64(perf_counter_ns())*1e-9
        return self.page.sample(id,x,y,1,time)

    def append_ink(mut self, original: InkSample, event: h.InkInput, predicted: Bool = False) -> Bool:
        var sample = self.guides.project(original,self.studio.live,predicted)
        if self.preset == TILT_PRESET:
            if predicted:
                return self.tilt.append_prediction(self.studio.live, sample, Float64(event.altitude),
                                                   Float64(event.azimuth-self.page.view.angle), event.flags)
            return self.tilt.append(self.studio.live, sample, Float64(event.altitude), Float64(event.azimuth-self.page.view.angle), event.flags)
        if predicted:
            return self.studio.live.append_prediction(sample)
        return self.studio.live.append(sample)

    def pixel_tip(self, event: h.InkInput) -> TiltNib:
        if not self.on_pixels() or not self.pixel.mirror.nib.shape.active():
            return TiltNib.fallback()
        return tilt_nib(Float64(event.altitude),Float64(event.azimuth-self.page.view.angle),event.flags)

    def ink_input(mut self, event: h.InkInput):
        self.contacts.ink(event)
        if self.hand.active:
            if event.phase == h.INK_CANCEL or ((event.flags & h.INK_PREDICTED) == 0 and
                    (event.phase == h.INK_UPDATE or event.phase == h.INK_END or
                     (event.phase == h.INK_BEGIN and self.paper_top <= event.y < self.paper_bottom))):
                self.hand.point(self.camera,Contact(Int(event.pointer_id),event.x,event.y),nav.PEN,
                                event.phase == h.INK_BEGIN,event.phase == h.INK_END,event.phase == h.INK_CANCEL)
            return
        if self.pixel.job and (self.pixel.job.value()[].gradient or self.pixel.job.value()[].adjustment_contacts()
                               or self.pixel.job.value()[].showing_handles()):
            if event.phase == h.INK_CANCEL or ((event.flags & h.INK_PREDICTED) == 0 and
                    (event.phase == h.INK_BEGIN or event.phase == h.INK_UPDATE or event.phase == h.INK_END)):
                var inverted = (event.flags & h.INK_INVERTED) != 0
                if not inverted or event.phase != h.INK_BEGIN:
                    if self.pixel.job.value()[].showing_handles():
                        self.pixel_handle_point(Int(event.pointer_id),event.x,event.y,True,event.phase == h.INK_BEGIN,
                                              event.phase == h.INK_END,event.phase == h.INK_CANCEL or inverted)
                        return
                    if self.pixel.job.value()[].adjustment_contacts():
                        self.adjustment_point(Int(event.pointer_id),event.x,event.y,nav.PEN,event.phase == h.INK_BEGIN,
                                              event.phase == h.INK_END,event.phase == h.INK_CANCEL or inverted)
                        return
                    self.pixel_gradient_point(Int(event.pointer_id),event.x,event.y,True,event.phase == h.INK_BEGIN,
                                        event.phase == h.INK_END,event.phase == h.INK_CANCEL or inverted)
            return
        if self.guides.placing:
            if event.phase == h.INK_CANCEL or ((event.flags & h.INK_PREDICTED) == 0 and
                    (event.phase == h.INK_BEGIN or event.phase == h.INK_UPDATE or event.phase == h.INK_END)):
                var inverted = (event.flags & h.INK_INVERTED) != 0
                if not inverted or event.phase != h.INK_BEGIN:
                    self.place_point(Int(event.pointer_id),event.x,event.y,True,event.phase == h.INK_BEGIN,
                                     event.phase == h.INK_END,event.phase == h.INK_CANCEL or inverted)
            return
        if self.path_type:
            if event.phase == h.INK_CANCEL or ((event.flags & h.INK_PREDICTED) == 0 and
                    (event.phase == h.INK_BEGIN or event.phase == h.INK_UPDATE or event.phase == h.INK_END)):
                var inverted = (event.flags & h.INK_INVERTED) != 0
                self.type_point(Int(event.pointer_id),event.x,event.y,True,event.phase == h.INK_BEGIN,
                                event.phase == h.INK_END,event.phase == h.INK_CANCEL or inverted)
            return
        if self.shape.letters.editing:
            return
        if self.choosing_match:
            if event.phase == h.INK_BEGIN and (event.flags & h.INK_PREDICTED) == 0:
                self.choosing_match = False
            return
        if self.stamps:
            if event.phase == h.INK_CANCEL or ((event.flags & h.INK_PREDICTED) == 0 and
                    (event.phase == h.INK_BEGIN or event.phase == h.INK_UPDATE or event.phase == h.INK_END)):
                var inverted = (event.flags & h.INK_INVERTED) != 0
                if not inverted or event.phase != h.INK_BEGIN:
                    self.stamp_point(Int(event.pointer_id),event.x,event.y,True,event.phase == h.INK_BEGIN,
                                     event.phase == h.INK_END,event.phase == h.INK_CANCEL or inverted,
                                     event.pressure,(event.flags & h.INK_PRESSURE) != 0)
            return
        if self.bucket or self.builder:
            if event.phase == h.INK_CANCEL or ((event.flags & h.INK_PREDICTED) == 0 and
                    (event.phase == h.INK_BEGIN or event.phase == h.INK_UPDATE or event.phase == h.INK_END)):
                var inverted = (event.flags & h.INK_INVERTED) != 0
                if not inverted or event.phase != h.INK_BEGIN:
                    self.region_point(Int(event.pointer_id),event.x,event.y,True,event.phase == h.INK_BEGIN,
                                       event.phase == h.INK_END,event.phase == h.INK_CANCEL or inverted)
            return
        if self.sampler:
            if event.phase == h.INK_BEGIN and (event.flags & h.INK_INVERTED) == 0:
                self.tap_sample(event.x,event.y)
            return
        if self.paint_draft:
            if event.phase == h.INK_CANCEL or ((event.flags & h.INK_PREDICTED) == 0 and
                    (event.phase == h.INK_BEGIN or event.phase == h.INK_UPDATE or event.phase == h.INK_END)):
                var inverted = (event.flags & h.INK_INVERTED) != 0
                if not inverted or event.phase != h.INK_BEGIN:
                    self.gradient_point(Int(event.pointer_id),event.x,event.y,True,event.phase == h.INK_BEGIN,
                                        event.phase == h.INK_END,event.phase == h.INK_CANCEL or inverted)
            return
        if self.knife or self.redraw or self.anchors_draft or self.simplify_draft:
            if event.phase == h.INK_CANCEL or ((event.flags & h.INK_PREDICTED) == 0 and
                    (event.phase == h.INK_BEGIN or event.phase == h.INK_UPDATE or event.phase == h.INK_END)):
                var inverted = (event.flags & h.INK_INVERTED) != 0
                if not inverted or event.phase != h.INK_BEGIN:
                    self.preview_point(Int(event.pointer_id),event.x,event.y,True,event.phase == h.INK_BEGIN,
                                      event.phase == h.INK_END,event.phase == h.INK_CANCEL or inverted,
                                      event.pressure,(event.flags & h.INK_PRESSURE) != 0)
            return
        if self.width_draft or self.contour_draft:
            if event.phase == h.INK_CANCEL or ((event.flags & h.INK_PREDICTED) == 0 and
                    (event.phase == h.INK_BEGIN or event.phase == h.INK_UPDATE or event.phase == h.INK_END)):
                var inverted = (event.flags & h.INK_INVERTED) != 0
                if not inverted or event.phase != h.INK_BEGIN:
                    if self.contour_draft:
                        self.corner_point(Int(event.pointer_id),event.x,event.y,True,event.phase == h.INK_BEGIN,
                                          event.phase == h.INK_END,event.phase == h.INK_CANCEL or inverted)
                    else:
                        self.width_point(Int(event.pointer_id),event.x,event.y,True,event.phase == h.INK_BEGIN,
                                         event.phase == h.INK_END,event.phase == h.INK_CANCEL or inverted)
            return
        if self.transform_draft and event.phase == h.INK_BEGIN and (event.flags & h.INK_INVERTED) == 0:
            self.pick_pivot(event.x,event.y)
            return
        if self.palette or self.mixing or self.cycling or self.along or self.blending or self.opacity_draft or self.contour_draft or self.paint_draft or self.width_draft or self.transform_draft or self.tracing or self.matching or self.pixel.job or self.eraser.finishing or self.journal.status == log.WAITING:
            return
        if self.on_pixels() and (event.flags & h.INK_PREDICTED) != 0:
            return
        if event.phase == h.INK_BEGIN:
            if self.file_menu:
                if not self.below_panel(event.x, event.y):
                    self.file_menu = False
                return
            if (not self.paper_top <= event.y < self.paper_bottom or not self.page.contains(event.x, event.y)
                    or self.below_panel(event.x, event.y)):
                return
            self.camera.navigating = False
            self.camera.tracking = False
            if self.busy() and not self.stylus:
                # A palm can arrive before a pen. Transfer the intended tool
                # without committing the touch preview or painting a mark.
                var guide = self.guides.rulers.tool
                self.cancel()
                if guide != guide_ui.GuideAction.NONE:
                    self.guides.rulers.arm(guide)
            if self.begin(self.page.sample(Int(event.sample_id), event.x, event.y, event.pressure, event.timestamp),
                          (event.flags & h.INK_INVERTED) != 0,self.pixel_tip(event)):
                if self.preset == TILT_PRESET and self.studio.active:
                    _ = self.tilt.attach_start(self.studio.live, Float64(event.altitude), Float64(event.azimuth-self.page.view.angle), event.flags)
                self.stylus = True
                self.pointer = Int(event.pointer_id)
                self.status = "Moxi Ink"
            return
        if not self.busy() or not self.stylus or self.pointer != Int(event.pointer_id):
            return
        if event.phase == h.INK_CANCEL:
            self.cancel()
            return
        if self.studio.pixel_target >= 0 or self.pixel.dragging or self.pixel.marquee.dragging or self.pixel.quick_drawing:
            if event.phase == h.INK_UPDATE or event.phase == h.INK_END:
                self.pixel_to(self.page.sample(Int(event.sample_id),event.x,event.y,event.pressure,event.timestamp),
                              event.phase == h.INK_END,self.pixel_tip(event))
            return
        if self.guides.rulers.active:
            if (event.flags & h.INK_PREDICTED) == 0 and (event.phase == h.INK_UPDATE or event.phase == h.INK_END):
                self.guides.rulers.drag(self.page.sample(Int(event.sample_id),event.x,event.y),event.phase == h.INK_END)
            return
        if self.shape.active:
            if (event.flags & h.INK_PREDICTED) == 0 and (event.phase == h.INK_UPDATE or event.phase == h.INK_END):
                self.shape_to(self.page.sample(Int(event.sample_id),event.x,event.y),event.phase == h.INK_END)
            return
        if self.pen.active:
            if (event.flags & h.INK_PREDICTED) == 0 and (event.phase == h.INK_UPDATE or event.phase == h.INK_END):
                self.pen_to(self.page.sample(Int(event.sample_id),event.x,event.y),event.phase == h.INK_END)
            return
        if self.selection.active:
            if (event.flags & h.INK_PREDICTED) == 0 and (event.phase == h.INK_UPDATE or event.phase == h.INK_END):
                self.select_to(self.page.sample(Int(event.sample_id), event.x, event.y), event.phase == h.INK_END)
            return
        if self.nodes.active:
            if (event.flags & h.INK_PREDICTED) == 0 and (event.phase == h.INK_UPDATE or event.phase == h.INK_END):
                self.move_node(self.page.sample(Int(event.sample_id), event.x, event.y), event.phase == h.INK_END)
            return
        if self.eraser.active:
            if (event.flags & h.INK_PREDICTED) == 0 and (event.phase == h.INK_UPDATE or event.phase == h.INK_END):
                self.sweep(self.page.sample(Int(event.sample_id), event.x, event.y), event.phase == h.INK_END)
            return
        if event.phase == h.INK_PREDICTIONS_CLEAR:
            self.studio.live.clear_predictions()
            return
        var sample = self.page.sample(Int(event.sample_id), event.x, event.y, event.pressure, event.timestamp)
        if (event.flags & h.INK_PREDICTED) != 0:
            if not self.stroke_full():
                _ = self.append_ink(sample, event, True)
            return
        if event.phase == h.INK_END:
            var n = len(self.studio.live.samples)
            if self.studio.live.samples[n-1].id != sample.id and not self.stroke_full():
                if not self.append_ink(sample, event):
                    self.cancel_live()
                    return
            self.commit()
        elif event.phase == h.INK_UPDATE or event.phase == h.INK_ESTIMATE_UPDATE:
            if self.stroke_full() and sample.id > self.studio.live.samples[len(self.studio.live.samples)-1].id:
                return
            if not self.append_ink(sample, event) and event.phase == h.INK_UPDATE:
                self.cancel_live()
