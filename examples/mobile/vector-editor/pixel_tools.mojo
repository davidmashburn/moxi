"""Pixel layer commands. Keep the vector presets intact when switching tools."""
from compare_tools import Comparison, SplitView
from bounds_tools import BoundsPanel, BOUNDS
from effect_tools import EffectPanel
from moxi.pixel_effects import PixelEffects
from moxi.host_pixels import BitmapPlacement
from moxi.pixel_overview_cache import OverviewCache
from std.memory import OwnedPointer
from std.time import perf_counter_ns
import moxi.pixel_levels as levels
from selection_tools import SelectionJob, SelectionSlots
from moxi.pixel_neighborhood import MAX_RADIUS, SHARPEN_RADIUS
from moxi.pixel_threshold import ThresholdOptions
from moxi.pixel_color import GrayMode
import gray_tools as gray
import threshold_tools as cutoff
import colorize_tools as tint
from moxi.pixel_colorize import PixelColorize
import color_to_alpha_tools as matte
from moxi.pixel_color_to_alpha import ColorToAlpha
import temperature_tools as kelvin
from moxi.pixel_temperature import PixelTemperature
import mixer_tools
from moxi.pixel_mixer import PixelMixer
import exposure_tools as exposure
import mask_tools as masks
from trace_tools import TracePanel, TO_PATH
from edge_tools import EdgePanel
from warp_tools import WARP, PANEL_HEIGHT
from moxi.pixel_warp import WarpCorners
from scale_tools import ResampleSettings, ROTATE, SHEAR, AXIS_Y
import level_tools
from curve_tools import CurvePanel
from moxi.pixel_curves import MAX_POINTS
import moxi.pixel_tone as tones
import moxi.pixel_transform as turns
import moxi.pixel_adjustment as adjust
import gradient_tools as gradients
from moxi.pixel_pattern import PixelPattern
from moxi.pixel_gradient import GradientRamp, PixelGradient
from moxi.pixel_flood import ColorSelection, PixelFlood
from std.math import ceil, floor, sqrt
from moxi import tool_icons as icons
from moxi import app_host as h
import moxi.pixel_marquee as modes
from moxi.pixel_quick_mask import QuickMask
import selection_tools as slots
from moxi.pixel_preview import MaskPreview
from moxi_vector.clone_layers import CloneLayers
from clone_grid import CloneGrid
from moxi.pixel_lasso import MAX_LASSO_POINTS, PixelVertex
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_heal import PixelHeal
from moxi.pixel_smudge import PixelSmudge
from moxi_vector.tilt import TiltNib
from moxi_vector.pixel_guide import PixelGuide
from moxi_vector.guide_stroke import GuideBrush, GuideStroke
from moxi_vector.selection_trace import SelectionTrace
from moxi_vector.pixel_symmetry import PixelSymmetry, CONTINUOUS, MAX_SPACING
from moxi_vector.symmetry import Mirror
import pixel_favorites as favorites
from pixel_preset import PixelPreset, Spray
import spray_panel as sprays
import pixel_mirror as mirrors
import texture_panel
from moxi.pixel_brush import PixelBrush, MAX_DIAMETER
from moxi.pixel_tiles import MAX_SIDE, PixelPlane, TileBounds
from moxi_vector.studio import Studio, PixelOrigin
from moxi_vector.visibility import InkBounds
from moxi_vector.ink import InkSample
from recovery import Recovery
import pixel_wire


comptime NEW_PIXELS = 900
comptime SAMPLE = 901
comptime ALPHA = 902
comptime PLACE = 903
comptime LOCK_ALPHA = 904
comptime MOVE = 905
comptime RESET = 906
comptime CENTER = 907
comptime FILL = 908
comptime THRESHOLD = 909
comptime STOP_JOB = 910
comptime DUPLICATE = 911
comptime SELECT_BOX = 912
comptime SELECT_OVAL = 913
comptime INVERT = 914
comptime DESELECT = 915
comptime ADJUST = 916
comptime APPLY_ADJUST = 917
comptime GAUSSIAN = 1572
comptime SHARPEN_SIZE = 1573
comptime STRENGTH = 918
comptime FEATHER = 919
comptime MAX_FEATHER = 64
comptime PENCIL = 920
comptime HARDNESS = 921
comptime RETOUCH = 922
comptime EXPOSURE = 923
comptime ADJUST_TILES = 2
comptime CLONE = 924
comptime SOURCE = 925
comptime ALIGNED = 926
comptime COPY_SELECTION = 927
comptime TURN = 928
comptime LAST_TURN = TURN+turns.CROP
comptime TRIM = LAST_TURN+1
comptime SCALE = TRIM+1
comptime APPLY_TURN = SCALE+1
# The open-ended adjustment list must not move retouch or selection IDs.
comptime SPACING = 1080
comptime INLINE_SPACING = 620
comptime EFFECT = 1100
# Keep the original Posterize stepper actions stable as the picker grows.
comptime FEWER_LEVELS = EFFECT+adjust.POSTERIZE+1
comptime MORE_LEVELS = FEWER_LEVELS+1
comptime EQUALIZE_ACTION = MORE_LEVELS+1
comptime DODGE = APPLY_TURN+1
comptime SMUDGE = DODGE+tones.SHARPEN-tones.DODGE+1
comptime NO_ERASE = 1410
comptime SMUDGE_FLOW = 1411
comptime BAND = SMUDGE+1
comptime SELECT_MODE = BAND+1
comptime LAST_MODE = SELECT_MODE+modes.INTERSECT
comptime SHOW_MASK = LAST_MODE+1
comptime SELECT_LASSO = SHOW_MASK+1
comptime SELECT_POLYGON = SELECT_LASSO+1
comptime OUTLINE_BACK = SELECT_POLYGON+1
comptime OUTLINE_FINISH = OUTLINE_BACK+1
comptime OUTLINE_CANCEL = OUTLINE_FINISH+1
comptime SELECT_COLOR = OUTLINE_CANCEL+1
comptime SELECT_CONNECTED = SELECT_COLOR+1
comptime SELECT_THRESHOLD = SELECT_CONNECTED+1
comptime SELECT_ALPHA = 1002
comptime EDGES = SELECT_ALPHA+1
comptime EXACT = gradients.SPREAD+1
comptime STROKE_GUIDE = 1332
comptime CLEAR_GUIDE = STROKE_GUIDE+1
comptime STROKE_SELECTION = CLEAR_GUIDE+1
comptime PERSPECTIVE = 1260
comptime REDRAW = PERSPECTIVE+1
comptime FIXED = REDRAW+1
comptime REGISTERED = FIXED+1
comptime CLONE_LAYER = REGISTERED+1
comptime RESTART = 0
comptime HEAL = EXACT+1
comptime MASK_FRAME_NS = 2_000_000
comptime NO_RETOUCH = 0
comptime POSITION_MIN = 412
comptime TURN_HEIGHT = 52
comptime NO_MARQUEE = 0
comptime TOOL_HEIGHT = 102
comptime FILL_ROWS = 128
comptime ENCODE_TILES = 4
comptime OFFSCREEN_BATCHES = 192
comptime MAX_BATCHES = 24


def create(mut book: Studio, mut journal: Recovery, width: Float32, height: Float32) raises -> Bool:
    var w = Int(ceil(width))
    var ht = Int(ceil(height))
    var record = pixel_wire.create(len(book.layers),w,ht)
    if not journal.admit(len(record)):
        return False
    journal.header(width,height)
    if not journal.writable():
        return False
    book.add_pixel_layer(w,ht)
    journal.write(record^)
    return True


def duplicate(mut book: Studio, mut journal: Recovery) raises -> Bool:
    var layer = book.current_layer
    var record = pixel_wire.duplicate(layer)
    if not journal.admit(len(record)):
        return False
    book.duplicate_pixels(layer)
    journal.write(record^)
    return True


def reposition(mut book: Studio, mut journal: Recovery, origin: PixelOrigin) raises -> Bool:
    var layer = book.current_layer
    if book.layers[layer].origin == origin:
        return False
    var record = pixel_wire.move(layer,origin)
    if not journal.admit(len(record)):
        return False
    book.move_pixels(layer,origin)
    journal.write(record^)
    return True


def _shift(start: Int, delta: Float64) -> Int:
    return max(-MAX_SIDE,min(MAX_SIDE,start+Int(floor(delta+0.5))))


def _publish(mut book: Studio, mut journal: Recovery, var record: List[UInt8]) raises -> Bool:
    if not len(record) or not journal.admit(len(record)):
        book.cancel_pixels()
        return False
    if not book.commit_pixels():
        return False
    journal.write(record^)
    return True


def transform_label(kind: Int) -> String:
    return ("Flip X" if kind == turns.FLIP_X else "Flip Y" if kind == turns.FLIP_Y
            else "Rotate left" if kind == turns.LEFT else "Rotate right" if kind == turns.RIGHT else "Crop")


def retouch_label(id: Int) -> String:
    if id == SMUDGE:
        return "Smudge"
    var kind = tones.DODGE+id-DODGE
    if kind == tones.BLUR:
        return "Blur"
    if kind == tones.SHARPEN:
        return "Sharpen"
    return "Dodge" if kind == tones.DODGE else "Burn"


def adjustment_label(kind: Int) -> String:
    return ("Brightness" if kind == adjust.BRIGHTNESS else "Contrast" if kind == adjust.CONTRAST
            else "Grayscale" if kind == adjust.GRAYSCALE else "Invert RGB" if kind == adjust.NEGATIVE
            else "Clear" if kind == adjust.CLEAR else "Hue" if kind == adjust.HUE
            else "Saturation" if kind == adjust.SATURATION else "Threshold" if kind == adjust.THRESHOLD
            else "Blur" if kind == adjust.BLUR else "Sharpen" if kind == adjust.SHARPEN
            else "Levels" if kind == adjust.LEVELS else "Curves" if kind == adjust.CURVES
            else "Exposure" if kind == adjust.EXPOSURE else "Mixer" if kind == adjust.MIXER
            else "Colorize" if kind == adjust.COLORIZE
            else "Equalize" if kind == adjust.EQUALIZE
            else "Posterize" if kind == adjust.POSTERIZE
            else "To alpha" if kind == adjust.COLOR_TO_ALPHA else "Kelvin")


def adjustment_amount(effect: adjust.PixelAdjustment) -> String:
    if effect.kind == adjust.COLORIZE:
        return String(effect.colorize.hue,"°")
    if effect.kind == adjust.COLOR_TO_ALPHA:
        return String(effect.removal.transparent,"–",effect.removal.opaque)
    if effect.kind == adjust.TEMPERATURE:
        return String(effect.temperature.original," → ",effect.temperature.intended," K")
    if effect.kind == adjust.EXPOSURE:
        return exposure.ev(effect.amount)
    if effect.kind == adjust.POSTERIZE:
        return String(effect.amount," levels")
    if effect.kind == adjust.BLUR:
        return String(effect.amount," px")
    return String(effect.amount,"°" if effect.kind == adjust.HUE else "" if effect.kind == adjust.THRESHOLD else "%")


def display_mask(mut image: MaskPreview, region: PixelMarquee, x: Float32, y: Float32, scale: Float32,
                 left: Float64, top: Float64, right: Float64, bottom: Float64) -> Bool:
    image.prepare(region,max(0,Int(floor(left))),max(0,Int(floor(top))),
                  Int(ceil(right)),Int(ceil(bottom)))
    if not image.width:
        return False
    if not image.ready():
        var deadline = Int(perf_counter_ns())+MASK_FRAME_NS
        while not image.advance(1):
            if Int(perf_counter_ns()) >= deadline:
                return True
    h.bitmap_bytes(image.pixels,image.width,image.height,
                   x+Float32(image.left)*scale,y+Float32(image.top)*scale,
                   Float32(image.span_x)*scale,Float32(image.span_y)*scale)
    return False

struct PixelJob(Movable):
    """Incremental edits. Adjustments wait for approval after preview."""
    var filters: Optional[EffectPanel]
    var bounds: Optional[BoundsPanel]
    var resample: Optional[ResampleSettings]
    var trim: Optional[turns.PixelTrim]
    var turn: Optional[turns.PixelTransform]
    var extraction: Optional[pixel_wire.SelectionCopy]
    var saved: Optional[SelectionJob]
    var mask: Optional[masks.MaskJob]
    var guided: Optional[GuideStroke]
    var trace: Optional[TracePanel]
    var edges: Optional[EdgePanel]
    var search: Optional[ColorSelection]
    var gradient: Optional[PixelGradient]
    var fill: Optional[PixelFlood]
    var effect: Optional[adjust.PixelAdjustment]
    var effect_view: InkBounds
    var methods_open: Bool
    var range_open: Bool
    var comparison: Comparison
    var picker: Optional[level_tools.TonePicker]
    var original_temperature: Bool
    var level_channel: Int
    # The same graph can drive a pixel adjustment or a layer effect.
    var curves: Optional[CurvePanel]
    var ready: Bool
    var writer: Optional[pixel_wire.PatchWriter]

    def __init__(out self):
        self.filters = None
        self.trim = None
        self.turn = None
        self.extraction = None
        self.fill = None
        self.search = None
        self.effect_view = InkBounds.uncullable()
        self.effect = None
        self.ready = False
        self.writer = None
        self.bounds = None
        self.resample = None
        self.methods_open = False
        self.range_open = False
        self.comparison = Comparison()
        self.picker = None
        self.original_temperature = False
        self.level_channel = levels.RGB
        self.curves = None
        self.gradient = None
        self.saved = None
        self.mask = None
        self.guided = None
        self.trace = None
        self.edges = None

    def __init__(out self, region: PixelMarquee, width: Float32, height: Float32,
                 trace: Bool = False) raises:
        self = Self()
        if trace:
            self.trace = TracePanel(region,width,height)
        else:
            self.edges = EdgePanel(region,width,height)

    def mapping(self) -> Bool:
        return self.effect and self.effect.value().kind == adjust.GRADIENT_MAP

    def __init__(out self, book: Studio, tool: gradients.GradientTool) raises:
        self = Self()
        ref plane = book.planes[book.layers[book.pixel_target].plane]
        self.effect = adjust.PixelAdjustment(plane,adjust.GRADIENT_MAP,0,ramp=tool.map_colors(book.color))

    def __init__(out self, book: Studio, ramp: GradientRamp) raises:
        self = Self()
        self.gradient = PixelGradient(book.planes[book.layers[book.pixel_target].plane],ramp)

    def __init__(out self, book: Studio, point: InkSample, source: UInt32, tolerance: Int,
                 selection: Int32 = NO_MARQUEE, pattern: PixelPattern = PixelPattern()) raises:
        self = Self()
        ref layer = book.layers[book.pixel_target]
        var x = Int(floor(point.x))-layer.origin.x
        var y = Int(floor(point.y))-layer.origin.y
        if selection == SELECT_COLOR or selection == SELECT_CONNECTED:
            self.search = ColorSelection(book.planes[layer.plane],x,y,selection == SELECT_CONNECTED,tolerance)
        else:
            self.fill = PixelFlood(book.planes[layer.plane],x,y,source,tolerance,pattern=pattern)

    def __init__(out self, book: Studio, select_alpha: Bool = False) raises:
        self = Self()
        ref plane = book.planes[book.layers[book.pixel_target].plane]
        if select_alpha:
            self.search = ColorSelection(plane)
        else:
            self.effect = adjust.PixelAdjustment(plane,adjust.BRIGHTNESS,adjust.default_amount(adjust.BRIGHTNESS))

    def __init__(out self, book: Studio, region: PixelMarquee) raises:
        self = Self()
        self.extraction = pixel_wire.SelectionCopy(book,region)

    def __init__(out self, var panel: EffectPanel):
        self = Self()
        self.filters = panel^
        self.ready = True

    def __init__(out self, var saved: SelectionJob):
        self = Self()
        self.saved = saved^

    def __init__(out self, var stroke: pixel_wire.PaintChange):
        self = Self()
        self.mask = masks.MaskJob(stroke^)

    def __init__(out self, book: Studio, command: Int32, region: PixelMarquee,
                 page_width: Float32 = 0, page_height: Float32 = 0) raises:
        self = Self()
        ref layer = book.layers[book.pixel_target]
        ref source = book.planes[layer.plane]
        if masks.FROM_SELECTION <= Int(command) <= masks.INVERT:
            self.mask = masks.MaskJob(book,command,region)
            return
        if command == BOUNDS:
            self.bounds = BoundsPanel(layer.origin,source.width,source.height,page_width,page_height)
            self.rebuild_bounds(book)
            return
        if command == TRIM:
            if region.active():
                raise Error("Deselect before trimming the whole layer")
            self.trim = turns.PixelTrim(source)
        elif command != SCALE and command != ROTATE and command != SHEAR and command != WARP:
            var kind = Int(command)-TURN
            var box = TileBounds(0,0,0,0)
            if kind == turns.CROP:
                box = turns.crop_bounds(source,region.local(layer.origin.x,layer.origin.y))
            self.turn = turns.PixelTransform(source,kind,book.pixel_budget-book.pixel_bytes(),box)
        if command == SCALE or command == ROTATE or command == SHEAR or command == WARP:
            self.resample = ResampleSettings(source.width,source.height,Int(command))
            self.rebuild_preview(book)
        if self.turn and not self.preview_origin(layer.origin).valid():
            raise Error("Move this layer closer to the page first")

    def apply_edges(mut self, mut book: Studio, mut marquee: MarqueeTool) -> Bool:
        ref edges = self.edges.value()
        if not edges.displayed:
            return False
        marquee.region = edges.region
        marquee.show_mask()
        swap(marquee.preview.value()[],edges.preview)
        book.cancel_pixels()
        return True

    def showing_handles(self) -> Bool:
        return (self.resample and not self.resample.value().choosing_pin
                and (self.resample.value().mode == WARP or self.resample.value().grips.enabled))

    def dragging_handle(self) -> Bool:
        return self.resample and (self.resample.value().handles.dragging or self.resample.value().grips.dragging)

    def handle_point(mut self, book: Studio, point: InkSample, scale: Float64, pen: Bool,
                   begin: Bool, end: Bool, cancel: Bool) raises:
        ref layer = book.layers[book.pixel_target]
        ref source = book.planes[layer.plane]
        if self.resample.value().drag(point,scale,layer.origin,source.width,source.height,
                                      pen,begin,end,cancel):
            self.rebuild_preview(book)

    def advance_turn(mut self, source: PixelPlane) raises:
        try:
            var count = ADJUST_TILES if self.resample else ENCODE_TILES
            self.ready = self.turn.value().advance(source,count)
        except error:
            if self.resample and self.resample.value().mode == SCALE:
                # A valid size can exceed the tile or payload budget.
                # Release the partial plane and let the user edit either side.
                self.turn = None
                self.ready = True
                self.resample.value().preview_error = "Scale · Try a smaller size"
                return
            if not self.bounds or not self.bounds.value().choice:
                raise error^
            # A failed preview cannot be published. Keep both controls
            # so the user can try the cheaper frame without auto-clipping.
            self.turn = None
            self.ready = True

    def rebuild_bounds(mut self, book: Studio) raises:
        self.turn = None
        self.ready = False
        ref source = book.planes[book.layers[book.pixel_target].plane]
        self.turn = turns.PixelTransform(source,turns.BOUNDARY,book.pixel_budget-book.pixel_bytes(),
                                         self.bounds.value().box())

    def size_input(mut self, book: Studio, id: Int32, text: String) raises:
        ref source = book.planes[book.layers[book.pixel_target].plane]
        if self.resample.value().input(id,text,source.width,source.height):
            self.rebuild_preview(book)

    def can_apply_turn(self) -> Bool:
        return (self.ready and Bool(self.turn) and not self.dragging_handle()
                and (not self.resample or (not self.resample.value().warning
                                           and not self.resample.value().choosing_pin)))

    def change_resample(mut self, book: Studio, id: Int32, value: Float32) raises:
        ref source = book.planes[book.layers[book.pixel_target].plane]
        var pin = self.resample.value().grips.pin
        if self.resample.value().change(id,value,source.width,source.height):
            self.rebuild_preview(book)
        elif self.resample.value().grips.pin != pin:
            # Repin the pending or finished result in place. A rejected
            # placement has no preview, so retry it at the new origin.
            if self.turn:
                self._pin_preview(book.layers[book.pixel_target].origin)
            else:
                self.rebuild_preview(book)

    def rebuild_preview(mut self, book: Studio) raises:
        # Drop the previous result before allocating the next preview.
        self.turn = None
        ref layer = book.layers[book.pixel_target]
        ref source = book.planes[layer.plane]
        ref spec = self.resample.value()
        if spec.mode == WARP:
            var frame = spec.handles.frame
            self.ready = frame == WarpCorners.rectangle(source.width,source.height)
            if not self.ready:
                var kind = turns.WARP_NEAREST if spec.nearest else turns.WARP
                self.turn = turns.PixelTransform(source,kind,book.pixel_budget-book.pixel_bytes(),frame=frame)
            return
        if spec.mode == ROTATE or spec.mode == SHEAR:
            self.ready = spec.amount == 0
            if not self.ready:
                var mode = turns.ROTATE_NEAREST if spec.nearest else turns.ROTATE
                if spec.mode == SHEAR:
                    if spec.axis == AXIS_Y:
                        mode = turns.SHEAR_Y_NEAREST if spec.nearest else turns.SHEAR_Y
                    else:
                        mode = turns.SHEAR_X_NEAREST if spec.nearest else turns.SHEAR_X
                self.turn = turns.PixelTransform(source,mode,book.pixel_budget-book.pixel_bytes(),
                                                 degrees=spec.amount if spec.mode == ROTATE else 0,
                                                 shear=spec.amount if spec.mode == SHEAR else 0)
                if not self.preview_origin(layer.origin).valid():
                    raise Error("Move this layer closer to the page first")
            return
        spec.preview_error = String()
        var w = spec.target_width
        var h = spec.target_height
        self.ready = w == source.width and h == source.height
        if not self.ready:
            self.turn = turns.PixelTransform(source,turns.NEAREST if spec.nearest else turns.SMOOTH,
                book.pixel_budget-book.pixel_bytes(),width=w,height=h)
            self._pin_preview(layer.origin)

    def _pin_preview(mut self, origin: PixelOrigin) raises:
        self.turn.value().pin(self.resample.value().grips.pin)
        if not self.preview_origin(origin).valid():
            self.turn = None
            self.ready = True
            self.resample.value().preview_error = "Scale · Move layer closer first"

    def preview_origin(self, var origin: PixelOrigin) -> PixelOrigin:
        origin.x += self.turn.value().dx
        origin.y += self.turn.value().dy
        return origin

    def publish_turn(mut self, mut book: Studio, mut journal: Recovery) raises:
        var layer = book.pixel_target
        var record = pixel_wire.transform(layer,self.turn.value())
        book.cancel_pixels()
        if journal.admit(len(record)):
            pixel_wire.finish_turn(book,layer,self.turn.take())
            journal.write(record^)

    def title(self) -> String:
        if self.picker:
            if self.curves and self.picker.value().retry:
                var channel = self.picker.value().curve_channel.value()
                if len(self.curves.value().spec[channel]) == MAX_POINTS:
                    return "Curve full · Pick an existing point"
            return self.picker.value().title()
        if self.comparison.original():
            return "Original · Return to preview to apply"
        if self.filters:
            return self.filters.value().title()
        if self.saved:
            return String("Saving selection ",self.saved.value().slot+1,"…")
        if self.mask:
            if self.mask.value().transfer:
                return "Applying layer mask…"
            return "Preparing layer mask…" if self.mask.value().snapshot else "Saving layer mask…"
        if self.guided:
            if self.guided.value().selection:
                return "Saving stroke…" if self.writer else "Preview · Stroke selection" if self.ready else "Stroking selection…"
            return "Saving stroke…" if self.writer else "Preview · Stroke guide" if self.ready else "Stroking guide…"
        if self.trace:
            return "Selection to path"
        if self.edges:
            return "Preview · Selection edges" if self.edges.value().displayed else "Updating selection…"
        if self.resample:
            ref spec = self.resample.value()
            if spec.choosing_pin:
                return "Scale · Choose fixed point"
            if spec.warning:
                return spec.warning
            if spec.grips.dragging:
                return String("Release · Scale ",spec.grips.trial_width," × ",spec.grips.trial_height)
            if spec.preview_error:
                return spec.preview_error
            if spec.mode == WARP:
                if spec.handles.dragging:
                    return "Perspective · Release to preview"
                if spec.handles.rejected:
                    return "Perspective · Invalid corners"
                if not self.turn:
                    return "Perspective · Original"
            if not self.turn:
                if spec.mode == SHEAR:
                    return "Shear · Original" if spec.limit else "Shear · Layer size limit"
                return "Rotate · Original angle" if spec.mode == ROTATE else "Scale · Original size"
            ref result = self.turn.value().result
            var action = ("Warp " if spec.mode == WARP else "Rotate " if spec.mode == ROTATE else
                          "Shear " if spec.mode == SHEAR else "Scale ")
            return String("Preview · " if self.ready else "Preparing · ",action,result.width," × ",result.height)
        if self.bounds:
            if not self.turn:
                return "Grow unavailable" if self.bounds.value().grow else "Fit unavailable"
            ref result = self.turn.value().result
            return String("Bounds · " if self.ready else "Preparing · ",result.width," × ",result.height)
        if self.trim and not self.turn:
            return "Finding visible pixels…"
        if self.turn:
            ref turn = self.turn.value()
            var label = String("Preview · " if self.ready else "Preparing · ","Trim" if self.trim else transform_label(turn.kind))
            if turn.kind == turns.CROP:
                label += String(" ",turn.result.width," × ",turn.result.height)
            return label^
        if self.search:
            return "Selecting alpha…" if self.search.value().alpha else "Selecting pixels…"
        if self.extraction:
            return "Copying selection…"
        if self.mapping():
            return "Saving gradient map…" if self.writer else "Gradient Map" if self.ready else "Mapping colors…"
        if self.gradient:
            return "Saving gradient…" if self.writer else "Drag ends or line" if self.ready else "Drawing gradient…"
        if self.fill:
            return "Saving fill…" if self.writer else "Filling…"
        if self.curves:
            ref panel = self.curves.value()
            return String("Saving " if self.writer else "Release to preview · " if panel.dragging else
                          "Preview · " if self.ready else "Updating · ","Curves ",level_tools.name(panel.channel))
        if self.effect.value().kind == adjust.MIXER:
            return String("Saving " if self.writer else "Preview · " if self.ready else "Updating · ",
                          "Mixer · ",level_tools.name(self.level_channel)," output")
        ref effect = self.effect.value()
        return String("Saving " if self.writer else "Preview · " if self.ready else "Updating · ",
                      ("Gaussian blur" if effect.kind == adjust.BLUR else "Unsharp mask")
                      if effect.gaussian else adjustment_label(effect.kind)," ",
                      String(gray.name(effect.gray_mode)," ",effect.amount,"%") if effect.kind == adjust.GRAYSCALE else
                      String(effect.amount,"% · ",effect.sharpen_radius," px") if effect.kind == adjust.SHARPEN else
                      cutoff.summary(effect.amount,effect.threshold) if effect.kind == adjust.THRESHOLD else
                      level_tools.name(self.level_channel) if effect.kind == adjust.LEVELS else adjustment_amount(effect))

    def adjustment_contacts(self) -> Bool:
        return self.picker or self.curves or self.comparison.split()

    def compare_enabled(self) -> Bool:
        return not self.picker and not (self.curves and self.curves.value().dragging)

    def picker_action(mut self, id: Int32) raises -> Bool:
        if self.picker:
            if id == level_tools.BACK:
                self.picker = None
            else:
                self.picker.value().choose(id)
            return True
        if id != level_tools.PICK:
            return False
        if self.curves:
            if not self.writer and not self.curves.value().dragging:
                self.comparison.cancel_drag()
                self.picker = level_tools.TonePicker(self.curves.value().channel)
        elif ((self.previewing_effect() and self.effect.value().kind == adjust.LEVELS)
                or (self.filters and self.filters.value().picking_levels())):
            self.comparison.cancel_drag()
            self.picker = level_tools.TonePicker()
        return True

    def pick_tone(mut self, mut book: Studio, region: PixelMarquee, point: InkSample) raises:
        var mode = self.picker.value().mode
        var layer = book.current_layer
        var x = Int(floor(point.x))-book.layers[layer].origin.x
        var y = Int(floor(point.y))-book.layers[layer].origin.y
        self.picker.value().retry = True
        if self.curves:
            var plane = book.layers[layer].plane
            if not book.planes[plane].contains(x,y):
                return
            var rgba = (self.filters.value().input.value().sample(book,x,y) if self.filters else
                        book.planes[plane].sample(x,y,False))
            var channel = self.picker.value().curve_channel.value()
            var count = len(self.curves.value().spec[channel])
            var index = self.curves.value().spec.pick(channel,rgba)
            if index < 0:
                return
            self.curves.value().channel = channel
            self.curves.value().selected = index
            # Reselecting a point does not change the transfer function.
            if count != len(self.curves.value().spec[channel]):
                if self.filters:
                    self.filters.value().edit_curve(self.curves.value().spec)
                else:
                    self.preview_curves(book,region)
        elif self.filters:
            if not self.filters.value().pick_level(book,mode,x,y):
                return
        else:
            var plane = book.layers[layer].plane
            var spec = self.effect.value().levels
            if not book.planes[plane].contains(x,y) or not spec.pick(mode,book.planes[plane].sample(x,y,False)):
                return
            self.comparison.editing()
            if spec != self.effect.value().levels:
                self._restart_preview(book,region)
                self.effect.value().remap(book.planes[plane],spec)
        self.picker = None

    def _restart_preview(mut self, mut book: Studio, region: PixelMarquee) raises:
        # Each preview starts from the same original samples.
        book.cancel_pixels()
        book.begin_pixels(book.current_layer,region)
        self.ready = False

    def preview_curves(mut self, mut book: Studio, region: PixelMarquee) raises:
        self.comparison.editing()
        book.cancel_pixels()
        book.begin_pixels(book.current_layer,region)
        self.ready = False
        ref plane = book.planes[book.layers[book.pixel_target].plane]
        if self.effect.value().kind == adjust.CURVES:
            self.effect.value().remap(plane,curves=self.curves.value().spec)
        else:
            self.effect = adjust.PixelAdjustment(plane,adjust.CURVES,0,curves=self.curves.value().spec)

    def change(mut self, mut book: Studio, region: PixelMarquee, id: Int32, value: Float32) raises:
        if self.trace:
            if self.trace.value().change(id,value):
                self.ready = False
            return
        if self.edges:
            if self.edges.value().change(id,value):
                self.ready = False
            return
        if (not self.effect and not self.gradient and not self.guided) or self.writer:
            return
        if self.curves and self.curves.value().dragging:
            return
        if self.effect and self.comparison.change(id,value):
            return
        if id == APPLY_ADJUST:
            if self.ready and not self.comparison.original():
                self.comparison = Comparison()
                self.writer = pixel_wire.PatchWriter(book)
                if self.effect:
                    self.writer.value().prefer_command(book,self.effect.value())
                self.ready = False
            return
        if not self.effect or self.mapping():
            return
        if self.curves:
            if self.curves.value().change(id,value):
                self.preview_curves(book,region)
            return
        var kind = self.effect.value().kind
        var amount: Int
        var spec = self.effect.value().levels
        var black = 0
        var mixer = PixelMixer()
        var temperature = PixelTemperature()
        var removal = ColorToAlpha()
        var radius = SHARPEN_RADIUS
        var gaussian = False
        var method = GrayMode.LUMA
        var threshold = ThresholdOptions()
        var colorize = PixelColorize()
        if kind == adjust.GRAYSCALE and (id == gray.OPEN or id == gray.BACK):
            self.methods_open = id == gray.OPEN
            return
        if kind == adjust.THRESHOLD and (id == cutoff.OPEN or id == cutoff.BACK):
            self.range_open = id == cutoff.OPEN
            return
        if kind == adjust.GRAYSCALE and gray.METHOD <= Int(id) < gray.END:
            method = GrayMode(Int(id)-gray.METHOD)
            amount = self.effect.value().amount
        elif kind == adjust.THRESHOLD and (id == STRENGTH or cutoff.CHANNEL <= Int(id) <= cutoff.LAST):
            amount = self.effect.value().amount
            threshold = self.effect.value().threshold
            cutoff.change(amount,threshold,Int32(cutoff.LOW) if id == STRENGTH else id,value)
        elif kind == adjust.COLORIZE and tint.HUE <= Int(id) <= tint.RESET:
            colorize = self.effect.value().colorize
            tint.change(colorize,id,value)
            amount = 0
        elif kind == adjust.COLOR_TO_ALPHA and matte.WHITE <= Int(id) <= matte.OPAQUE:
            removal = self.effect.value().removal
            matte.change(removal,book.color,id,value)
            amount = 0
        elif kind == adjust.TEMPERATURE and kelvin.ORIGINAL <= Int(id) <= kelvin.RESET:
            if id == kelvin.ORIGINAL or id == kelvin.INTENDED:
                self.original_temperature = id == kelvin.ORIGINAL
                return
            temperature = self.effect.value().temperature
            kelvin.change(temperature,self.original_temperature,id,value)
            amount = 0
        elif kind == adjust.MIXER and mixer_tools.OUTPUT <= Int(id) <= mixer_tools.RESET_ALL:
            if id < mixer_tools.RESET:
                self.level_channel = levels.RED+Int(id)-mixer_tools.OUTPUT
                return
            mixer = self.effect.value().mixer
            mixer_tools.change(mixer,self.level_channel,id,value)
            amount = 0
        elif kind == adjust.EXPOSURE and exposure.LOWER <= Int(id) <= exposure.BLACK:
            amount = self.effect.value().amount
            black = self.effect.value().black
            exposure.change(amount,black,id,value)
        elif kind == adjust.LEVELS and level_tools.CHANNEL <= Int(id) < level_tools.RESET:
            self.level_channel = Int(id)-level_tools.CHANNEL
            return
        elif kind == adjust.LEVELS and (level_tools.RESET <= Int(id) <= level_tools.HIGH
                                      or id == level_tools.STRETCH or id == level_tools.AUTO):
            if not level_tools.change(spec,self.level_channel,id,value,self.effect.value().histogram):
                return
            amount = 0
        elif kind == adjust.SHARPEN and id == SHARPEN_SIZE:
            radius = 1+Int(h.clamp(value,0,1)*Float32(MAX_RADIUS-1)+0.5)
            amount = self.effect.value().amount
            gaussian = self.effect.value().gaussian
        elif (kind == adjust.BLUR or kind == adjust.SHARPEN) and id == GAUSSIAN:
            radius = self.effect.value().sharpen_radius
            amount = self.effect.value().amount
            gaussian = not self.effect.value().gaussian
        elif kind == adjust.POSTERIZE and (id == FEWER_LEVELS or id == MORE_LEVELS):
            var count = self.effect.value().amount+(1 if id == MORE_LEVELS else -1)
            amount = min(adjust.maximum(kind),max(adjust.minimum(kind),count))
        elif id == STRENGTH and kind != adjust.EXPOSURE and adjust.maximum(kind) > adjust.minimum(kind):
            radius = self.effect.value().sharpen_radius
            gaussian = self.effect.value().gaussian
            method = self.effect.value().gray_mode
            var low = adjust.minimum(kind)
            amount = low+Int(h.clamp(value,0,1)*Float32(adjust.maximum(kind)-low)+0.5)
        elif EFFECT <= Int(id) < FEWER_LEVELS or id == EQUALIZE_ACTION or id == tint.ADJUST:
            kind = (adjust.COLORIZE if id == tint.ADJUST else adjust.EQUALIZE if id == EQUALIZE_ACTION
                    else Int(id)-EFFECT)
            if kind == self.effect.value().kind:
                return
            if adjust.needs_unlocked_alpha(kind) and book.layers[book.current_layer].style.alpha_locked:
                return
            if kind == adjust.CURVES:
                self.curves = CurvePanel()
                self.preview_curves(book,region)
                return
            amount = adjust.default_amount(kind)
            self.level_channel = levels.RED if kind == adjust.MIXER else levels.RGB
            spec = levels.PixelLevels()
        else:
            return
        if (kind != adjust.LEVELS and amount == self.effect.value().amount and black == self.effect.value().black
                and radius == self.effect.value().sharpen_radius
                and gaussian == self.effect.value().gaussian
                and method == self.effect.value().gray_mode
                and threshold == self.effect.value().threshold
                and colorize == self.effect.value().colorize
                and temperature == self.effect.value().temperature and removal == self.effect.value().removal
                and mixer == self.effect.value().mixer and kind == self.effect.value().kind):
            return
        self.comparison.editing()
        self._restart_preview(book,region)
        ref plane = book.planes[book.layers[book.pixel_target].plane]
        if kind == adjust.LEVELS and self.effect.value().kind == kind:
            self.effect.value().remap(plane,spec)
        elif kind == adjust.EQUALIZE and self.effect.value().kind == kind:
            self.effect.value().equalize_strength(amount)
        else:
            self.effect = adjust.PixelAdjustment(plane,kind,amount,spec,black=black,mixer=mixer,
                                                 temperature=temperature,removal=removal,colorize=colorize,
                                                 threshold=threshold,gray_mode=method,gaussian=gaussian,
                                                 sharpen_radius=radius)

    def reading_input(self) -> Bool:
        return self.filters and self.filters.value().reading()

    def previewing_effect(self) -> Bool:
        return self.effect and not self.writer

    def advance_effect(mut self, mut plane: PixelPlane, origin: PixelOrigin, view: InkBounds,
                       deadline: Int) raises:
        ref edit = self.effect.value()
        var x = Float64(origin.x)
        var y = Float64(origin.y)
        # Keep visible damage bounded. Once only offscreen lookups remain,
        # use more of the same time budget with a hard stop for coarse clocks.
        for batch in range(OFFSCREEN_BATCHES):
            # Equalize can start a new pass within this same callback.
            edit.prioritize(plane,view.x0-x,view.y0-y,view.x1-x,view.y1-y,view != self.effect_view)
            self.effect_view = view
            if edit.advance(plane,ADJUST_TILES):
                self.ready = True
                return
            if Int(perf_counter_ns()) >= deadline:
                return
            if batch+1 >= MAX_BATCHES and not edit.offscreen_lookup(plane):
                return

    def advance(mut self, mut book: Studio, mut journal: Recovery, mut marquee: MarqueeTool,
                budget: Int, view: InkBounds) raises -> Bool:
        if self.ready:
            # Manual controls and Apply work while the histogram fills.
            if self.reading_input():
                var until = Int(perf_counter_ns())+budget
                for _ in range(MAX_BATCHES):
                    if (self.filters.value().input.value().advance(book,ENCODE_TILES)
                            or Int(perf_counter_ns()) >= until):
                        break
            return False
        var deadline = Int(perf_counter_ns())+budget
        if self.saved or self.filters:
            for _ in range(MAX_BATCHES):
                if self.filters:
                    if self.filters.value().advance(book,journal,ENCODE_TILES):
                        return True
                elif self.saved.value().advance(book,journal,ENCODE_TILES):
                    return True
                if Int(perf_counter_ns()) >= deadline:
                    break
            return False
        var plane = book.layers[book.pixel_target].plane
        if self.previewing_effect():
            self.advance_effect(book.planes[plane],book.layers[book.pixel_target].origin,view,deadline)
            return False
        for _ in range(MAX_BATCHES*4 if self.edges or self.trace else MAX_BATCHES):
            if self.trace:
                if self.trace.value().advance():
                    self.ready = True
                    break
            elif self.edges:
                if self.edges.value().advance():
                    self.ready = True
                    break
            elif self.mask:
                if self.mask.value().advance(book,journal,ENCODE_TILES):
                    return True
            elif self.turn:
                self.advance_turn(book.planes[plane])
                if self.ready:
                    break
            elif self.trim:
                if self.trim.value().advance(book.planes[plane],ENCODE_TILES):
                    self.turn = turns.PixelTransform(book.planes[plane],turns.CROP,
                        book.pixel_budget-book.pixel_bytes(),self.trim.value().bounds())
                    if not self.preview_origin(book.layers[book.pixel_target].origin).valid():
                        raise Error("Move this layer closer to the page first")
            elif self.search:
                if self.search.value().advance(book.planes[plane],FILL_ROWS):
                    var origin = book.layers[book.pixel_target].origin
                    var search = self.search.take()
                    book.cancel_pixels()
                    var snapshot = search^.finish(origin.x,origin.y,marquee.region.feather)
                    marquee.region = marquee.region.combined(snapshot,marquee.mode)
                    marquee.armed = NO_MARQUEE
                    marquee.show_mask()
                    return True
            elif self.extraction:
                if self.extraction.value().advance(book,ENCODE_TILES):
                    # Release the source transaction before adding a layer.
                    book.cancel_pixels()
                    var copy = self.extraction.take()
                    if journal.admit(len(copy.data)):
                        var record = copy^.publish(book)
                        journal.write(record^)
                    return True
            elif self.writer:
                if self.writer.value().advance(book,ENCODE_TILES):
                    var record = self.writer.value().finish(book)
                    _ = _publish(book,journal,record^)
                    return True
            elif self.guided:
                if self.guided.value().advance(book.planes[plane]):
                    self.ready = True
                    break
            elif self.gradient:
                if self.gradient.value().advance(book.planes[plane],ADJUST_TILES):
                    self.ready = True
                    break
            elif self.fill.value().advance(book.planes[plane],FILL_ROWS):
                self.writer = pixel_wire.PatchWriter(book)
            if Int(perf_counter_ns()) >= deadline:
                break
        return False

    def controls(mut self, tool: gradients.GradientTool, saved: Int, left: Float32, bottom: Float32, rail: Float32, locked: Bool,
                 chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        if self.picker:
            self.picker.value().controls(left,bottom,rail,chrome,panel,paper,accent)
            return
        if self.filters:
            self.filters.value().controls(self.curves,saved,left,bottom,rail,chrome,panel,paper,accent)
        elif self.guided:
            h.rect(left-8,bottom,rail+16,60,12,chrome)
        elif self.trace:
            self.trace.value().controls(left,bottom,rail,chrome,panel,paper,accent)
        elif self.edges:
            self.edges.value().controls(left,bottom,rail,chrome,panel,paper,accent)
        elif self.gradient or self.mapping():
            tool.preview(left,bottom,rail,not self.writer and not tool.handles[].dragging(),
                         chrome,panel,paper,accent,self.mapping())
        elif self.curves:
            self.curves.value().controls(self.effect.value().histogram,not self.writer,
                                         left,bottom,rail,chrome,panel,paper,accent)
        elif self.effect.value().kind == adjust.GRAYSCALE and self.methods_open:
            ref settings = self.effect.value()
            var top = bottom-gray.height(rail)-94
            h.rect(left-8,top-8,rail+16,bottom-top+14,12,chrome)
            h.text(4,left+4,top,rail-128,44,"Grayscale",14,weight=h.WEIGHT_BOLD,color=paper)
            h.button(gray.BACK,left+rail-120,top,120,44,"Adjustments","",h.STYLE_TOOL,panel,paper,14)
            h.control_state(gray.BACK,not self.writer,False)
            gray.controls(settings.gray_mode,not self.writer,left,top+50,rail,chrome,panel,paper,accent)
            h.text(5,left+6,bottom-44,60,44,adjustment_amount(settings),14,color=paper)
            h.slider(STRENGTH,left+66,bottom-44,rail-66,44,"Adjustment amount",Float32(settings.amount)/100,accent,panel)
            h.control_state(STRENGTH,not self.writer,False)
        elif self.effect.value().kind == adjust.THRESHOLD and self.range_open:
            ref settings = self.effect.value()
            var top = bottom-cutoff.height(rail)-50
            h.rect(left-8,top-8,rail+16,bottom-top+14,12,chrome)
            h.text(4,left+4,top,rail-128,44,cutoff.summary(settings.amount,settings.threshold),
                   14,weight=h.WEIGHT_BOLD,color=paper)
            h.button(cutoff.BACK,left+rail-120,top,120,44,"Adjustments","",h.STYLE_TOOL,panel,paper,14)
            h.control_state(cutoff.BACK,not self.writer,False)
            cutoff.controls(settings.amount,settings.threshold,False,not self.writer,
                            left,bottom,rail,chrome,panel,paper,accent)
        elif self.effect.value().kind == adjust.COLORIZE:
            tint.controls(self.effect.value().colorize,not self.writer,left,bottom,rail,chrome,panel,paper,accent)
        elif self.effect.value().kind == adjust.COLOR_TO_ALPHA:
            matte.controls(self.effect.value().removal,not self.writer,left,bottom,rail,chrome,panel,paper,accent)
        elif self.effect.value().kind == adjust.TEMPERATURE:
            kelvin.controls(self.effect.value().temperature,self.original_temperature,not self.writer,
                            left,bottom,rail,chrome,panel,paper,accent)
        elif self.effect.value().kind == adjust.MIXER:
            mixer_tools.controls(self.effect.value().mixer,self.level_channel,not self.writer,
                                 left,bottom,rail,chrome,panel,paper,accent)
        elif self.effect.value().kind == adjust.EXPOSURE:
            exposure.controls(self.effect.value().amount,self.effect.value().black,not self.writer,
                              left,bottom,rail,chrome,panel,paper,accent)
        elif self.effect.value().kind == adjust.LEVELS:
            level_tools.controls(self.effect.value().levels,self.level_channel,self.effect.value().histogram,
                                 not self.writer,
                                 left,bottom,rail,chrome,panel,paper,accent)
        else:
            comptime assert mixer_tools.RESET_ALL < level_tools.AUTO < kelvin.ORIGINAL
            comptime assert kelvin.RESET < mirrors.OPEN < mirrors.DONE < mirrors.STEADY < SPACING < mirrors.SOFT < mirrors.MINIMUM < EFFECT
            comptime assert adjust.COUNT == adjust.COLORIZE+1
            comptime assert EQUALIZE_ACTION < matte.WHITE < matte.OPAQUE < texture_panel.OPEN
            comptime assert texture_panel.COLOR < gradients.SOLID
            comptime assert SELECT_THRESHOLD < level_tools.CHANNEL
            var columns = 6 if rail >= 530 else 5 if rail >= 436 else 4
            var rows = (adjust.COUNT+columns-1)//columns
            var height = Float32(52+50*rows)
            h.rect(left-8,bottom-height,rail+16,height+6,12,chrome)
            ref effect = self.effect.value()
            for i in range(adjust.COUNT):
                var id = Int32(tint.ADJUST if i == adjust.COLORIZE else EQUALIZE_ACTION if i == adjust.EQUALIZE else EFFECT+i)
                var selected = effect.kind == i
                var row = i//columns
                var span = (rail+4)/Float32(min(columns,adjust.COUNT-row*columns))
                h.button(id,left+Float32(i%columns)*span,bottom-height+8+Float32(row)*50,span-4,44,
                         adjustment_label(i),"",h.STYLE_TOOL,accent if selected else panel,
                         chrome if selected else paper,14)
                h.control_state(id,not self.writer and not (adjust.needs_unlocked_alpha(i) and locked),selected)
            var low = adjust.minimum(effect.kind)
            var value = Float32(effect.amount-low)/Float32(adjust.maximum(effect.kind)-low)
            var poster = effect.kind == adjust.POSTERIZE
            var inset = Float32(130 if poster else 66)
            comptime assert cutoff.LAST < gray.OPEN
            var end = Float32(48 if poster else 84 if effect.kind == adjust.THRESHOLD else
                              104 if effect.kind == adjust.GRAYSCALE or effect.kind == adjust.BLUR else 0)
            var toggle = Float32(80 if effect.kind == adjust.SHARPEN and rail < 472 else 100)
            if effect.kind == adjust.BLUR or effect.kind == adjust.SHARPEN:
                h.button(GAUSSIAN,left+rail-toggle,bottom-44,toggle,44,"Gaussian","",h.STYLE_TOOL,
                         accent if effect.gaussian else panel,chrome if effect.gaussian else paper,14)
                h.control_state(GAUSSIAN,not self.writer,effect.gaussian)
            if effect.kind == adjust.GRAYSCALE:
                h.button(gray.OPEN,left+rail-100,bottom-44,100,44,"Method","",h.STYLE_TOOL,panel,paper,14)
                h.control_state(gray.OPEN,not self.writer,False)
            if effect.kind == adjust.THRESHOLD:
                h.button(cutoff.OPEN,left+rail-80,bottom-44,80,44,"Range","",h.STYLE_TOOL,panel,paper,14)
                h.control_state(cutoff.OPEN,not self.writer,False)
            if poster:
                h.button(FEWER_LEVELS,left,bottom-44,44,44,"−1","",h.STYLE_TOOL,panel,paper,14)
                h.control_state(FEWER_LEVELS,not self.writer and effect.amount > low,False)
                h.button(MORE_LEVELS,left+rail-44,bottom-44,44,44,"+1","",h.STYLE_TOOL,panel,paper,14)
                h.control_state(MORE_LEVELS,not self.writer and effect.amount < adjust.maximum(effect.kind),False)
            var label = adjustment_amount(effect)
            if effect.kind == adjust.SHARPEN:
                # Keep both sliders available while refining an edge.
                var available = rail-toggle-4
                var wide = available >= 472
                var size = String("Radius " if wide else "",effect.sharpen_radius," px")
                if wide:
                    label = String("Strength ",effect.amount,"%")
                inset = Float32(114 if wide else 52)
                var half = available/2-4
                end = rail-half
                var right = left+half+8
                h.text(5,right+6,bottom-44,inset-6,44,size,14,color=paper)
                h.slider(SHARPEN_SIZE,right+inset,bottom-44,half-inset,44,"Sharpen radius",
                         Float32(effect.sharpen_radius-1)/Float32(MAX_RADIUS-1),accent,panel)
                h.control_state(SHARPEN_SIZE,not self.writer,False)
            h.text(4,left+Float32(54 if poster else 6),bottom-44,Float32(76 if poster else inset-6),44,
                   label,14,color=paper)
            h.slider(STRENGTH,left+inset,bottom-44,rail-inset-end,44,"Adjustment amount",value,accent,panel)
            h.control_state(STRENGTH,not self.writer,False)
        var bake = self.filters and self.filters.value().confirming
        var action = rail/2-2
        if self.gradient or self.mapping():
            action = (rail-12-gradients.LIGHT_EXTRA)/4
            tool.color_controls(left+action+4,bottom+8,action,not self.writer and not tool.handles[].dragging(),
                                chrome,panel,paper,accent)
        h.button(STOP_JOB,left,bottom+8,action,44,"Cancel bake" if bake and not self.ready else "Cancel",
                 "",h.STYLE_TOOL,panel,paper,14)
        h.control_state(STOP_JOB,True,False)
        h.button(APPLY_ADJUST,left+rail-action,bottom+8,action,44,"Bake effects" if bake else "Create path" if self.trace else "Apply",
                 "",h.STYLE_TOOL,accent,chrome,14)
        h.control_state(APPLY_ADJUST,self.ready and not self.comparison.original() and not tool.handles[].dragging()
                        and (bake or not self.filters or (not self.filters.value().original
                             and self.filters.value().draft != self.filters.value().initial))
                        and (not self.trace or self.trace.value().displayed)
                        and (not self.edges or self.edges.value().displayed)
                        and not (self.curves and self.curves.value().dragging),False)


struct MarqueeTool(Movable):
    """A transient selection in page coordinates, shared by pixel layers."""
    var tolerance: Int
    var preview: Optional[OwnedPointer[MaskPreview]]
    var region: PixelMarquee
    var trail: List[PixelVertex]
    var spacing2: Float64
    var draft: PixelMarquee
    var mode: Int
    var armed: Int32
    var dragging: Bool
    var start: InkSample

    def __init__(out self):
        self.tolerance = 0
        self.preview = None
        self.region = PixelMarquee.all()
        self.mode = modes.REPLACE
        self.trail = List[PixelVertex]()
        self.spacing2 = 0
        self.draft = self.region
        self.armed = NO_MARQUEE
        self.dragging = False
        self.start = InkSample(0,0,0)

    def show_mask(mut self):
        # Keep the preview and its cached selection out of inline app state.
        self.preview = OwnedPointer(MaskPreview())

    def picking_color(self) -> Bool:
        return self.armed == SELECT_COLOR or self.armed == SELECT_CONNECTED

    def outlining(self) -> Bool:
        return self.armed == SELECT_LASSO or self.armed == SELECT_POLYGON

    def corners(self) -> Int:
        return len(self.trail) if self.armed == SELECT_POLYGON else 0

    def finish_polygon(mut self) raises:
        if self.corners() >= 3:
            var polygon = PixelMarquee.polygon(self.trail,self.region.feather)
            self.region = self.region.combined(polygon,self.mode)
            self.armed = NO_MARQUEE
            self.trail.clear()

    def action(mut self, id: Int32):
        if id == SHOW_MASK and self.region.active():
            if self.preview:
                self.preview = None
            else:
                self.show_mask()
        elif SELECT_MODE <= Int(id) <= LAST_MODE:
            if self.armed and self.region.active():
                self.mode = Int(id)-SELECT_MODE
        elif id == SELECT_COLOR or id == SELECT_CONNECTED:
            self.armed = id
        elif id == OUTLINE_BACK:
            if self.corners():
                _ = self.trail.pop()
        elif id == SELECT_BOX or id == SELECT_OVAL or id == SELECT_LASSO or id == SELECT_POLYGON:
            if id != SELECT_POLYGON or self.armed != SELECT_POLYGON:
                self.trail.clear()
                self.armed = NO_MARQUEE if self.armed == id else id
        else:
            self.armed = NO_MARQUEE
            if id == INVERT and self.region.active():
                self.region.inverted = not self.region.inverted
            elif id == DESELECT:
                self.preview = None
                self.mode = modes.REPLACE
                self.region = PixelMarquee.all()

    def begin(mut self, point: InkSample, scale: Float32):
        if self.armed != SELECT_POLYGON:
            self.trail.clear()
        if self.armed == SELECT_LASSO:
            self.trail.append(PixelVertex(point.x,point.y))
            # Keep subpixel detail at the current zoom, independent of page size.
            var spacing = 0.75/Float64(scale)
            self.spacing2 = spacing*spacing
        self.start = point
        self.draft = PixelMarquee.all()
        self.dragging = True

    def drag(mut self, point: InkSample, end: Bool) raises:
        if not point.valid():
            raise Error("Invalid selection bounds")
        if self.armed == SELECT_POLYGON:
            # Track a provisional point. Cancellation discards only this contact.
            self.start = point
            if end:
                self.dragging = False
                var vertex = PixelVertex(point.x,point.y)
                var n = self.corners()
                if n and self.trail[n-1] == vertex:
                    return
                if n == MAX_LASSO_POINTS:
                    raise Error("Too many corners. Finish or remove a point")
                self.trail.append(vertex)
            return
        if self.armed == SELECT_LASSO:
            var last = self.trail[len(self.trail)-1]
            var dx = point.x-last.x
            var dy = point.y-last.y
            if (dx != 0 or dy != 0) and (end or dx*dx+dy*dy >= self.spacing2):
                if len(self.trail) == MAX_LASSO_POINTS:
                    raise Error("Lasso too long. Try adding shorter outlines")
                self.trail.append(PixelVertex(point.x,point.y))
            if end and len(self.trail) >= 3:
                self.draft = PixelMarquee.polygon(self.trail,self.region.feather)
        else:
            self.draft = PixelMarquee(min(self.start.x,point.x),min(self.start.y,point.y),
                                      max(self.start.x,point.x),max(self.start.y,point.y),
                                      self.armed == SELECT_OVAL,False,self.region.feather)
        if end:
            if self.draft.active():
                self.region = self.region.combined(self.draft,self.mode)
            self.dragging = False
            self.armed = NO_MARQUEE

    def show_mask(mut self, x: Float32, y: Float32, scale: Float32,
                  left: Float64, top: Float64, right: Float64, bottom: Float64) -> Bool:
        if not self.preview or self.dragging or self.corners():
            return False
        return display_mask(self.preview.value()[],self.region,x,y,scale,left,top,right,bottom)

    def overlay(self, x: Float32, y: Float32, scale: Float32, light: UInt32, dark: UInt32):
        var drawing = self.dragging or self.corners() > 0
        if not drawing or self.mode != modes.REPLACE:
            for i in range(self.region.count()):
                self._outline(self.region.part(i),self.region.mode(i),x,y,scale,light,dark)
        if drawing:
            self._outline(self.draft,self.mode,x,y,scale,light,dark,self.outlining())
        if self.armed == SELECT_POLYGON:
            for i in range(len(self.trail)+Int(self.dragging)):
                var p = self._vertex(i)
                var u = x+Float32(p.x)*scale
                var v = y+Float32(p.y)*scale
                h.ellipse(u-4,v-4,8,8,dark)
                h.ellipse(u-3,v-3,6,6,light)

    def _vertex(self, i: Int) -> PixelVertex:
        if i < len(self.trail):
            return self.trail[i]
        return PixelVertex(self.start.x,self.start.y)

    def _outline(self, r: PixelMarquee, mode: Int, x: Float32, y: Float32,
                 scale: Float32, light: UInt32, dark: UInt32, live: Bool = False):
        if r.channel.active():
            # Only the mask preview describes a sampled selection accurately.
            return
        var count = (len(self.trail)+Int(self.armed == SELECT_POLYGON and self.dragging)
                     if live else r.lasso.count())
        if count < 2 and not r.active():
            return
        var left = x+Float32(r.left)*scale
        var top = y+Float32(r.top)*scale
        var w = Float32(r.right-r.left)*scale
        var height = Float32(r.bottom-r.top)*scale
        for i in range(2):
            var weight = Float32(3 if i == 0 else 1)
            var color = (dark if i == 0 else UInt32(0xB8F3CBFF) if mode == modes.ADD
                         else UInt32(0xFF9B87FF) if mode == modes.SUBTRACT
                         else UInt32(0x99CEFFFF) if mode == modes.INTERSECT else light)
            if count:
                h.path_begin()
                var start = 0
                for loop in range(1 if live else r.lasso.contour_count()):
                    var end = count if live else r.lasso.contour_end(loop)
                    for j in range(start,end):
                        var point = self._vertex(j) if live else r.lasso.point(j)
                        var u = x+Float32(point.x)*scale
                        var v = y+Float32(point.y)*scale
                        if j == start:
                            h.path_move(u,v)
                        else:
                            h.path_line(u,v)
                    h.path_close()
                    start = end
                h.path_paint_rgba(0,color,weight)
            elif r.ellipse:
                h.stroke_ellipse(left,top,w,height,weight,color)
            else:
                h.stroke_rounded_rect(left,top,w,height,0,weight,color)

    def color_controls(self, left: Float32, bottom: Float32, rail: Float32, idle: Bool, editable: Bool,
                       chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        var step = (rail+4)/3
        for i in range(3):
            var id = Int32(SELECT_COLOR if i == 0 else SELECT_CONNECTED if i == 1 else OUTLINE_CANCEL)
            var label = "By color" if i == 0 else "Contiguous" if i == 1 else "Cancel"
            var selected = id == self.armed
            h.button(id,left+Float32(i)*step,bottom-44,step-4,44,label,"",h.STYLE_TOOL,
                     accent if selected else panel,chrome if selected else paper,14)
            h.control_state(id,idle,selected)
        h.text(5,left+6,bottom-94,114,44,String("Threshold ",self.tolerance),14,color=paper)
        h.slider(SELECT_THRESHOLD,left+120,bottom-94,rail-232,44,"Selection threshold",
                 Float32(self.tolerance)/255,accent,panel)
        h.control_state(SELECT_THRESHOLD,idle,False)
        h.button(SELECT_ALPHA,left+rail-106,bottom-94,106,44,"Select alpha","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(SELECT_ALPHA,idle and editable,False)
        if self.region.active():
            self.mode_controls(left,bottom-144,rail,idle,chrome,panel,paper,accent)

    def outline_controls(self, left: Float32, bottom: Float32, rail: Float32, idle: Bool,
                         chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        var polygon = self.armed == SELECT_POLYGON
        var y = bottom-44
        if polygon:
            var half = (rail+4)/2
            h.button(OUTLINE_BACK,left,y,half-4,44,"Remove point","",h.STYLE_TOOL,panel,paper,14)
            h.control_state(OUTLINE_BACK,idle and self.corners() > 0,False)
            h.button(OUTLINE_FINISH,left+half,y,half-4,44,"Finish outline","",h.STYLE_TOOL,accent,chrome,14)
            h.control_state(OUTLINE_FINISH,idle and self.corners() >= 3,False)
            y -= 50
        var step = (rail+4)/3
        h.button(SELECT_LASSO,left,y,step-4,44,"Lasso","",h.STYLE_TOOL,
                 panel if polygon else accent,paper if polygon else chrome,14)
        h.control_state(SELECT_LASSO,idle,not polygon)
        h.button(SELECT_POLYGON,left+step,y,step-4,44,"Polygon","",h.STYLE_TOOL,
                 accent if polygon else panel,chrome if polygon else paper,14)
        h.control_state(SELECT_POLYGON,idle,polygon)
        h.button(OUTLINE_CANCEL,left+2*step,y,step-4,44,"Cancel outline","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(OUTLINE_CANCEL,idle,False)
        if self.region.active():
            self.mode_controls(left,y-50,rail,idle,chrome,panel,paper,accent)

    def mode_controls(self, left: Float32, y: Float32, rail: Float32, idle: Bool,
                      chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        var span = (rail+4)/Float32(LAST_MODE-SELECT_MODE+1)
        for i in range(modes.REPLACE,modes.INTERSECT+1):
            var id = Int32(SELECT_MODE+i)
            var title = ("Replace" if i == modes.REPLACE else "Add" if i == modes.ADD
                         else "Subtract" if i == modes.SUBTRACT else "Intersect")
            var selected = self.mode == i
            h.button(id,left+Float32(i)*span,y,span-4,44,title,"",h.STYLE_TOOL,
                     accent if selected else panel,chrome if selected else paper,14)
            h.control_state(id,idle,selected)

    def controls(self, left: Float32, y: Float32, rail: Float32, idle: Bool,
                 chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        var span = (rail+4)/6
        for i in range(6):
            var id = Int32(SELECT_BOX+i if i < 2 else SELECT_LASSO if i == 2 else
                           SELECT_COLOR if i == 3 else SELECT_BOX+i-2)
            var title = ("Rectangle" if id == SELECT_BOX else "Ellipse" if id == SELECT_OVAL
                         else "Lasso" if id == SELECT_LASSO else "By color" if id == SELECT_COLOR
                         else "Invert" if id == INVERT else "Deselect")
            var selected = self.armed == id or (id == INVERT and self.region.inverted)
            var icon = (icons.BOX_SELECT if id == SELECT_BOX and span < 84
                        else icons.ELLIPSE if id == SELECT_OVAL and span < 58
                        else icons.TARGET if id == SELECT_COLOR and span < 70
                        else icons.FREE_SELECT if id == SELECT_LASSO and span < 72
                        else icons.CANCEL if id == DESELECT and span < 70 else "")
            h.button(id,left+Float32(i)*span,y,span-4,44,title,icon,h.STYLE_TOOL,
                     accent if selected else panel,chrome if selected else paper,14)
            h.control_state(id,idle and (i < 4 or self.region.active()),selected)


struct CloneTool(ImplicitlyCopyable):
    """Source and destination share page coordinates, even on moved layers."""
    var active: Bool
    var choosing: Bool
    var alignment: Int
    var method: Int
    var grid: CloneGrid
    var has_offset: Bool
    var layers: CloneLayers
    var source_x: Int
    var source_y: Int
    var dx: Int
    var dy: Int
    var marker: PixelVertex
    var visible: Bool

    def __init__(out self, active: Bool = False):
        self.active = active
        self.choosing = active
        self.method = EXACT
        self.grid = CloneGrid()
        self.layers = CloneLayers()
        self.alignment = RESTART
        self.has_offset = False
        self.source_x = 0
        self.source_y = 0
        self.dx = 0
        self.dy = 0
        self.marker = PixelVertex(0,0)
        self.visible = False

    def toggle(mut self, book: Studio):
        self = CloneTool(not self.active)
        if self.active:
            self.layers = CloneLayers(book)

    def aligned(self) -> Bool:
        return self.alignment == ALIGNED

    def sources(self) -> Bool:
        return self.active and self.layers.available

    def reset_source(mut self):
        self.alignment = RESTART
        self.choosing = True
        self.visible = False
        self.has_offset = False

    def configure(mut self, book: Studio, id: Int):
        if id == CLONE_LAYER and self.sources():
            self.layers.advance(book)
            self.reset_source()
        elif id == REGISTERED and self.method == EXACT and self.sources() and self.layers.other():
            var enable = self.alignment != REGISTERED
            self.reset_source()
            if enable:
                self.alignment = REGISTERED
                self.choosing = False
        elif id == SOURCE and not self.laying_out():
            if self.alignment == REGISTERED:
                self.reset_source()
            self.choosing = True
        elif id == ALIGNED and not self.fixed():
            if self.alignment == REGISTERED:
                self.reset_source()
            self.alignment = RESTART if self.aligned() else ALIGNED
            self.has_offset = False

    def fixed(self) -> Bool:
        return self.active and self.method == FIXED

    def laying_out(self) -> Bool:
        return self.method == PERSPECTIVE and not self.grid.surface

    def title(self) -> String:
        if self.laying_out():
            return String("Tap plane corner ",self.grid.count+1," of 4")
        if self.choosing:
            return String("Tap a heal source" if self.method == HEAL else "Tap a clone source")
        if self.alignment == REGISTERED:
            return String("Clone · Registered")
        if self.fixed():
            return String("Clone · Fixed source")
        var label = String("Perspective" if self.method == PERSPECTIVE else "Heal" if self.method == HEAL else "Clone")
        return String(label," · Aligned" if self.aligned() else " · Restart at source")

    def select(mut self, id: Int):
        if id == self.method:
            return
        if self.alignment == REGISTERED:
            # Leaving Registered requires a new sample point.
            self.reset_source()
        if id == FIXED:
            self.alignment = RESTART
            self.has_offset = False
        if self.method == PERSPECTIVE or id == PERSPECTIVE:
            self.has_offset = False
            self.grid = CloneGrid()
        if id == REDRAW or id == PERSPECTIVE:
            self.choosing = True
            self.method = PERSPECTIVE
        else:
            self.method = id

    def controls(self, left: Float32, y: Float32, idle: Bool, chrome: UInt32,
                 panel: UInt32, paper: UInt32, accent: UInt32) -> Float32:
        var x = left
        var last = REDRAW if self.method == PERSPECTIVE else FIXED
        for id in [EXACT,HEAL,PERSPECTIVE,last]:
            var chosen = self.method == id
            var width = Float32(100 if id == PERSPECTIVE else 68 if id == REDRAW else 58)
            var label = String("Exact" if id == EXACT else "Heal" if id == HEAL else
                               "Perspective" if id == PERSPECTIVE else "Fixed" if id == FIXED else "Redraw")
            h.button(Int32(id),x,y,width,44,label^,"",h.STYLE_TOOL,
                     accent if chosen else panel,chrome if chosen else paper,14)
            h.control_state(Int32(id),idle,chosen)
            x += width+4
        return x-left+4

    def track(mut self, point: InkSample, stroke: PixelBrush, origin: PixelOrigin):
        var px = floor(point.x)+0.5
        var py = floor(point.y)+0.5
        if stroke.fixed():
            self.visible = True
            self.marker = PixelVertex(Float64(self.source_x)+0.5,Float64(self.source_y)+0.5)
        elif stroke.projection:
            var ok,sx,sy = stroke.projection.value().map(px-Float64(origin.x),py-Float64(origin.y))
            self.visible = ok
            self.marker = PixelVertex(sx+Float64(origin.x),sy+Float64(origin.y))
        else:
            self.visible = True
            self.marker = PixelVertex(px+Float64(stroke.offset_x),py+Float64(stroke.offset_y))

    def pick(mut self, book: Studio, point: InkSample) raises -> Bool:
        if self.laying_out():
            self.grid.add(PixelVertex(point.x,point.y))
            return True
        var x = Int(floor(point.x))
        var y = Int(floor(point.y))
        if not self.layers.contains(book,x,y):
            return False
        if self.grid.surface:
            self.grid.check(PixelVertex(Float64(x)+0.5,Float64(y)+0.5))
        self.source_x = x
        self.source_y = y
        self.choosing = False
        self.has_offset = False
        return True

    def start(self, point: InkSample, diameter: Float64, opacity: Int, hardness: Int,
              origin: PixelOrigin) raises -> PixelBrush:
        if self.alignment == REGISTERED:
            return PixelBrush.clone(diameter,UInt8(opacity),0,0,hardness)
        if self.fixed():
            return PixelBrush.fixed_clone(diameter,UInt8(opacity),self.source_x-origin.x,
                                          self.source_y-origin.y,hardness)
        var dx = self.dx if self.has_offset else self.source_x-Int(floor(point.x))
        var dy = self.dy if self.has_offset else self.source_y-Int(floor(point.y))
        var brush = PixelBrush.clone(diameter,UInt8(opacity),dx,dy,hardness)
        if self.grid.surface:
            var source = PixelVertex(Float64(self.source_x)+0.5,Float64(self.source_y)+0.5)
            brush.projection = self.grid.shift(source,dx,dy,origin)
        return brush

    def accept(mut self, stroke: PixelBrush):
        if self.aligned() and stroke.cloning:
            self.has_offset = True
            self.dx = stroke.offset_x
            self.dy = stroke.offset_y

    def overlay(self, x: Float32, y: Float32, scale: Float32, live: Bool, light: UInt32, dark: UInt32):
        if not self.active:
            return
        if self.method == PERSPECTIVE and not live:
            self.grid.overlay(x,y,scale,light,dark)
        if self.choosing or (live and not self.visible) or (not live and self.alignment == REGISTERED):
            return
        var px = x+Float32(self.marker.x if live else Float64(self.source_x)+0.5)*scale
        var py = y+Float32(self.marker.y if live else Float64(self.source_y)+0.5)*scale
        for i in range(2):
            var width = Float32(3 if i == 0 else 1)
            var color = dark if i == 0 else light
            h.stroke_ellipse(px-8,py-8,16,16,width,color)
            h.line(px-12,py,px+12,py,width,color)
            h.line(px,py-12,px,py+12,width,color)


struct PixelTools(Movable):
    var copied_effects: PixelEffects
    var overviews: OwnedPointer[OverviewCache[BitmapPlacement]]
    var quick: Optional[OwnedPointer[QuickMask]]
    var quick_drawing: Bool
    var slots: SelectionSlots
    var mask_layer: Int
    var reveal: Bool
    var stroke_reveal: Bool
    var spacing: Int
    var compact_spacing: Bool
    var compact_mask: Bool
    var clone: CloneTool
    var marquee: MarqueeTool
    var released_epoch: UInt64
    var cache_epoch: UInt64
    var cache_count: Int
    var cache_split: SplitView
    var retouch_id: Int
    var band: Int
    var exposure: Int
    var no_erase: Bool
    var smudge_flow: Int
    var rate: Int
    var heal: Optional[OwnedPointer[PixelHeal]]
    var smudge: Optional[OwnedPointer[PixelSmudge]]
    var favorites: Optional[favorites.Library]
    var mirror: mirrors.PixelMirror
    var tips: Optional[PixelSymmetry]
    var stroke: PixelBrush
    var panel: Bool
    var gradient: gradients.GradientTool
    var bucket: Bool
    var threshold: Int
    var choosing_seed: Bool
    var guide: Optional[OwnedPointer[PixelGuide]]
    var job: Optional[OwnedPointer[PixelJob]]
    var positioning: Bool
    var dragging: Bool
    var anchor: InkSample
    var preview: PixelOrigin
    var picking: Bool
    var alpha: Int
    var pencil: Bool
    var hardness: Int
    var diameter: Float64

    def __init__(out self):
        self.copied_effects = PixelEffects()
        self.overviews = OwnedPointer(OverviewCache[BitmapPlacement](BitmapPlacement(0,0,1,0,0,False)))
        self.quick = None
        self.quick_drawing = False
        self.slots = SelectionSlots()
        self.mask_layer = -1
        self.reveal = False
        self.stroke_reveal = False
        self.spacing = CONTINUOUS
        self.compact_spacing = False
        self.compact_mask = False
        self.clone = CloneTool()
        self.marquee = MarqueeTool()
        self.released_epoch = 0
        self.cache_epoch = 0
        self.cache_count = 0
        self.cache_split = SplitView.full()
        self.positioning = False
        self.dragging = False
        self.gradient = gradients.GradientTool()
        self.bucket = False
        self.threshold = 0
        self.choosing_seed = False
        self.guide = None
        self.job = None
        self.anchor = InkSample(0,0,0)
        self.preview = PixelOrigin(0,0)
        self.retouch_id = NO_RETOUCH
        self.band = tones.MIDTONES
        self.exposure = 35
        self.no_erase = False
        self.smudge_flow = 0
        self.rate = 80
        self.heal = None
        self.smudge = None
        self.stroke = PixelBrush.start(1,0)
        self.favorites = None
        self.mirror = mirrors.PixelMirror()
        self.tips = None
        self.panel = False
        self.picking = False
        self.alpha = 255
        self.pencil = False
        self.hardness = 100
        self.diameter = 12

    def abort(mut self, mut book: Studio):
        if self.favorites:
            self.favorites.value().disarm()
        self.tips = None
        if self.quick_drawing:
            self.quick.value()[].cancel_stroke()
            self.quick_drawing = False
        self.mirror.rays.picking = False
        self.gradient.handles[].cancel()
        self.heal = None
        self.smudge = None
        self.marquee.dragging = False
        self.job = None
        self.dragging = False
        self.choosing_seed = False
        book.cancel_pixels()

    def mirroring(self) -> Bool:
        return (self.mirror.mode != Mirror.OFF and not self.bucket and not self.retouching()
                and not self.clone.active and not self.picking and not self.marquee.armed
                and not self.positioning and not self.job)

    def retouching(self) -> Bool:
        return self.retouch_id != NO_RETOUCH

    def tonal(self) -> Bool:
        return self.retouch_id == DODGE or self.retouch_id == DODGE+tones.BURN-tones.DODGE

    def amount(self) -> Int:
        return self.rate if self.retouch_id == SMUDGE else self.exposure

    def band_name(self) -> String:
        return ("Shadows" if self.band == tones.SHADOWS else
                "Highlights" if self.band == tones.HIGHLIGHTS else "Midtones")

    def tone_title(self) -> String:
        if self.retouch_id == SMUDGE and self.smudge_flow:
            return String("Smudge · Rate ",self.rate,"% · Flow ",self.smudge_flow,"%")
        var label = retouch_label(self.retouch_id)
        if self.tonal():
            label += String(" · ",self.band_name())
        return String(label," · ",self.amount(),"%")

    def tone_action(mut self, id: Int32, x: Float32):
        if id == RETOUCH:
            self.retouch_id = NO_RETOUCH if self.retouching() else DODGE
            self.picking = False
            self.marquee.armed = NO_MARQUEE
        elif id == NO_ERASE:
            if self.retouch_id == SMUDGE:
                self.no_erase = not self.no_erase
        elif id == SMUDGE_FLOW:
            if self.retouch_id == SMUDGE and x >= 0 and x <= 1:
                self.smudge_flow = Int(x*100+0.5)
        elif id == EXPOSURE:
            var value = Int(h.clamp(x,0,1)*100+0.5)
            if self.retouch_id == SMUDGE:
                self.rate = value
            else:
                self.exposure = value
        elif id == BAND:
            self.band = (self.band+1)%(tones.HIGHLIGHTS+1)
        else:
            self.retouch_id = Int(id)

    def close(mut self):
        self.quick = None
        self.quick_drawing = False
        self.favorites = None
        self.mirror.close()
        self.mask_layer = -1
        self.retouch_id = NO_RETOUCH
        self.clone = CloneTool()
        self.marquee.preview = None
        self.marquee.armed = NO_MARQUEE
        self.gradient.handles[].editor.expanded = False
        self.gradient.kind = gradients.SOLID
        self.bucket = False
        self.positioning = False
        self.panel = False
        self.picking = False

    def position_controls(self, book: Studio, page_width: Float32, page_height: Float32,
                          left: Float32, bottom: Float32, rail: Float32,
                          idle: Bool, chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        var origin = self.preview if self.dragging else book.layers[book.current_layer].origin
        h.rect(left-8,bottom-TURN_HEIGHT,rail+16,TURN_HEIGHT+6,12,chrome)
        if self.job:
            ref job = self.job.value()[]
            if job.turn:
                origin = job.preview_origin(origin)
            var half = (rail+4)/2
            var y = bottom-44
            if job.bounds:
                job.bounds.value().controls(left,y,rail,chrome,panel,paper,accent)
                y = bottom+8
            elif job.resample:
                job.resample.value().controls(left,bottom,rail,chrome,panel,paper,accent)
                y = bottom+8
            h.button(STOP_JOB,left,y,half-4,44,"Cancel transform","",h.STYLE_TOOL,panel,paper,14)
            h.control_state(STOP_JOB,True,False)
            var confirm = job.bounds.value().confirm() if job.bounds else String("Apply transform")
            h.button(APPLY_TURN,left+half,y,half-4,44,confirm,"",h.STYLE_TOOL,accent,chrome,14)
            h.control_state(APPLY_TURN,job.can_apply_turn(),False)
            if job.resample or job.bounds:
                return
        else:
            var active = self.marquee.region.active()
            var last = turns.RIGHT if active and not self.marquee.region.can_crop() else turns.CROP
            var cell_width = (rail+4)/Float32(last+2)
            var enabled = idle and book.planes[book.layers[book.current_layer].plane].tile_count() > 0
            h.button(SCALE,left+Float32(last+1)*cell_width,bottom-44,cell_width-4,44,
                     "Scale","",h.STYLE_TOOL,panel,paper,14)
            h.control_state(SCALE,enabled,False)
            for kind in range(turns.FLIP_X,last+1):
                var trim = kind == turns.CROP and not active
                var id = Int32(TRIM if trim else TURN+kind)
                var icon = ""
                if cell_width < 98 and (kind == turns.LEFT or kind == turns.RIGHT):
                    icon = icons.ROTATE_LEFT if kind == turns.LEFT else icons.ROTATE_RIGHT
                h.button(id,left+Float32(kind)*cell_width,bottom-44,cell_width-4,44,
                         "Trim" if trim else transform_label(kind),icon,h.STYLE_TOOL,panel,paper,14)
                h.control_state(id,enabled,False)
        # On the narrowest screens show the origin in the title.
        var cell = min(Float32(104),max(Float32(52),(rail-96)/6))
        if rail < POSITION_MIN:
            cell = rail/6
        var space = rail-2*cell-4
        if not self.job:
            space -= 4*cell
            ref source = book.planes[book.layers[book.current_layer].plane]
            var enabled = idle and source.tile_count() > 0
            var matches = (not origin.x and not origin.y and source.width == Int(ceil(page_width))
                           and source.height == Int(ceil(page_height)))
            h.button(BOUNDS,left+rail-6*cell,bottom+8,cell-4,44,"Bounds",icons.EXPAND if cell < 68 else "",
                     h.STYLE_TOOL,panel,paper,14)
            h.control_state(BOUNDS,idle and not matches,False)
            h.button(WARP,left+rail-5*cell,bottom+8,cell-4,44,"Warp","",h.STYLE_TOOL,panel,paper,14)
            h.control_state(WARP,enabled,False)
            h.button(SHEAR,left+rail-4*cell,bottom+8,cell-4,44,"Shear","",h.STYLE_TOOL,panel,paper,14)
            h.control_state(SHEAR,enabled and (source.width < MAX_SIDE or source.height < MAX_SIDE),False)
            h.button(ROTATE,left+rail-3*cell,bottom+8,cell-4,44,"Rotate","",h.STYLE_TOOL,panel,paper,14)
            h.control_state(ROTATE,enabled,False)
        if space <= 0:
            pass
        elif space < 150:
            h.text(2,left,bottom+8,space,22,String("X ",origin.x),14,color=paper)
            h.text(3,left,bottom+30,space,22,String("Y ",origin.y),14,color=paper)
        else:
            h.text(2,left,bottom+8,space,44,String("X ",origin.x,"   Y ",origin.y),14,color=paper)
        h.button(CENTER,left+rail-2*cell,bottom+8,cell-4,44,"Center","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(CENTER,idle,False)
        h.button(RESET,left+rail-cell,bottom+8,cell,44,"Reset","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(RESET,idle and origin != PixelOrigin(0,0),False)

    def start_move(mut self, origin: PixelOrigin, point: InkSample):
        self.dragging = True
        self.anchor = point
        self.preview = origin

    def drag(mut self, origin: PixelOrigin, point: InkSample) raises:
        if not point.valid():
            raise Error("Invalid layer position")
        self.preview = PixelOrigin(_shift(origin.x,point.x-self.anchor.x),
                                   _shift(origin.y,point.y-self.anchor.y))

    def size_value(self) -> Float32:
        return Float32(sqrt((self.diameter-1)/(MAX_DIAMETER-1)))

    def resize(mut self, value: Float32):
        # Keep fine control at the small end and reach a broad wash.
        var v = Float64(h.clamp(value,0,1))
        self.diameter = 1+floor(v*v*(MAX_DIAMETER-1)+0.5)

    def stroke_controls(self) -> Bool:
        return (self.brush_mode() and not self.quick and self.mask_layer < 0
                and not self.mirror.expanded and not self.marquee.armed and not self.picking)

    def guide_controls(self) -> Bool:
        return Bool(self.guide) and self.stroke_controls()

    def selection_stroke(self) -> Bool:
        return self.marquee.region.active() and self.stroke_controls()

    def begin_guide(mut self, mut book: Studio, width: Float32, height: Float32, selection: Bool) raises:
        var layer = book.current_layer
        var origin = book.layers[layer].origin
        var brush = PixelBrush.start(self.diameter,(book.color & 0xFFFFFF00) | UInt32(self.alpha),
                                     pencil=self.pencil,hardness=self.hardness,texture=self.mirror.pattern.brush)
        var mode = self.mirror.mode
        var job = PixelJob()
        var jitter = self.mirror.nib.jitter.stroke()
        var ink = GuideBrush(brush,origin.x,origin.y,mode,
                             self.mirror.rays.cx(mode,width),self.mirror.rays.cy(mode,height),
                             self.mirror.rays.tilt(mode),self.spacing,self.mirror.air.settings(),self.mirror.nib.shape,
                             jitter=jitter,fade=self.mirror.nib.fade.brush)
        if selection:
            # Use the selection as the centerline. Clipping to it would lose half the mark.
            var trace = SelectionTrace(self.marquee.region,Int(ceil(width)),Int(ceil(height)))
            job.guided = GuideStroke(trace^,ink^)
            book.begin_pixels(layer)
        else:
            job.guided = GuideStroke(self.guide.value()[],ink^)
            book.begin_pixels(layer,self.marquee.region)
        self.job = OwnedPointer(job^)

    def brush_mode(self) -> Bool:
        return not self.bucket and not self.clone.active and not self.retouching()

    def space_dabs(mut self, fraction: Float32):
        self.spacing = Int(h.clamp(fraction,0,1)*MAX_SPACING+0.5)

    def spacing_control(self, left: Float32, y: Float32, width: Float32, idle: Bool,
                        panel: UInt32, paper: UInt32, accent: UInt32):
        var auto = (self.clone.fixed() or self.mirror.air.active() or self.mirror.nib.active()
                    or (self.brush_mode() and self.mirror.pattern.brush.tip.active()))
        var label = String("Spacing ",self.spacing,"%") if self.spacing else String(
            "Auto spacing" if auto else "Spacing off")
        h.text(7,left,y,104,44,label^,14,color=paper)
        h.slider(SPACING,left+104,y,width-104,44,"Brush spacing",Float32(self.spacing)/MAX_SPACING,accent,panel)
        h.control_state(SPACING,idle,False)

    def split_selection_row(self) -> Bool:
        if self.selection_stroke():
            return self.compact_spacing
        return self.compact_mask and self.marquee.region.active() and not self.marquee.armed

    def brush_preset(self) -> PixelPreset:
        ref air = self.mirror.air
        ref nib = self.mirror.nib
        var spray = (Spray.TIMED if air.mode == sprays.TIMED else
                     Spray.MOVING if air.mode == sprays.MOVING else Spray.OFF)
        return PixelPreset(Int(self.diameter),self.pencil,self.hardness,self.alpha,self.spacing,
                           self.mirror.steady,self.mirror.size,nib.opacity,nib.jitter.amount,
                           nib.shape,nib.fade.brush,spray,air.flow,air.rate)

    def apply_preset(mut self, brush: PixelPreset):
        self.diameter = Float64(brush.diameter)
        self.pencil = brush.pencil
        self.hardness = brush.hardness
        self.alpha = brush.alpha
        self.spacing = brush.spacing
        self.mirror.steady = brush.steady
        self.mirror.size = brush.size
        self.mirror.nib.opacity = brush.opacity
        self.mirror.nib.jitter.amount = brush.jitter
        self.mirror.nib.shape = brush.shape
        self.mirror.nib.fade.brush = brush.fade
        self.mirror.air.mode = (sprays.TIMED if brush.spray == Spray.TIMED else
                                sprays.MOVING if brush.spray == Spray.MOVING else sprays.OFF)
        self.mirror.air.flow = brush.flow
        self.mirror.air.rate = brush.rate

    def stroke_action(mut self, id: Int32, x: Float32) -> Bool:
        if self.favorites:
            if id == favorites.BACK or Int(id) == mirrors.DONE:
                self.favorites = None
                if Int(id) == mirrors.DONE:
                    self.mirror.close()
                return True
            if favorites.FIRST <= Int(id) <= favorites.CLEAR:
                var current = self.brush_preset()
                var picked = self.favorites.value().action(Int(id),current)
                if picked:
                    self.apply_preset(picked.value())
                    self.favorites = None
                return True
            return False
        if (id == favorites.SHOW and self.mirror.expanded and not self.mirror.nib.expanded
                and not self.mirror.air.expanded and not self.mirror.pattern.expanded):
            self.mirror.rays.picking = False
            self.favorites = favorites.Library()
            return True
        return self.mirror.action(id,x)

    def editing_stops(self) -> Bool:
        return self.bucket and self.gradient.kind == gradients.GRADIENT and self.gradient.handles[].editor.expanded

    def panel_height(self) -> Float32:
        if self.editing_stops():
            return 152
        if self.favorites:
            return Float32(favorites.HEIGHT)
        if self.mirror.nib.expanded:
            return Float32(mirrors.HEIGHT+100)
        if self.mirror.pattern.expanded:
            return Float32(mirrors.HEIGHT+50)
        if self.mirror.air.expanded:
            return Float32(mirrors.HEIGHT)
        if self.mirror.expanded:
            return Float32(mirrors.HEIGHT+50+50*Int(self.compact_spacing))
        if self.quick or self.mask_layer >= 0:
            return Float32(TOOL_HEIGHT+50*Int(self.compact_mask)+50*Int(self.compact_spacing))
        if self.marquee.picking_color():
            return Float32(102+50*Int(self.marquee.region.active()))
        if self.marquee.outlining():
            return Float32(52+50*Int(self.marquee.armed == SELECT_POLYGON)+50*Int(self.marquee.region.active()))
        return Float32(TOOL_HEIGHT+50*Int(self.marquee.region.active())+50
                       +50*Int(self.split_selection_row())+50*Int(self.guide_controls())+50*Int(self.clone.sources())
                       +50*Int(self.retouch_id == SMUDGE)
                       +50*Int(self.retouching() or ((self.brush_mode() or self.clone.active) and self.compact_spacing)))

    def mask_controls(self, left: Float32, bottom: Float32, rail: Float32, idle: Bool,
                      chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        var cell = (rail+4)/5
        var y = bottom-self.panel_height()+8
        self.mirror.button(left+3*cell,y,cell-4,idle,chrome,panel,paper,accent)
        for i in range(4):
            var active = (not self.reveal if i == 0 else self.reveal if i == 1 else self.pencil if i == 2 else False)
            var id = Int32(masks.HIDE if i == 0 else masks.REVEAL if i == 1 else PENCIL if i == 2 else masks.DONE)
            var label = String("Hide" if i == 0 else "Reveal" if i == 1 else "Pencil" if i == 2 else "Done")
            if self.quick:
                label = String("Remove" if i == 0 else "Add" if i == 1 else "Pencil" if i == 2 else "Use")
            h.button(id,left+Float32(i if i < 3 else 4)*cell,y,cell-4,44,label,"",h.STYLE_TOOL,
                     accent if active else panel,chrome if active else paper,14)
            h.control_state(id,idle,active)
        var size = (rail-24)/3
        if self.compact_spacing:
            size = rail if self.compact_mask else (rail-12)/2
            self.spacing_control(left,y+100,rail,idle,panel,paper,accent)
        else:
            self.spacing_control(left+size+12,y+50,size,idle,panel,paper,accent)
        var hard = 100 if self.pencil else self.hardness
        h.text(6,left,y+50,112,44,String("Hardness ",hard,"%"),14,color=paper)
        h.slider(HARDNESS,left+112,y+50,size-112,44,"Brush hardness",Float32(hard)/100,accent,panel)
        h.control_state(HARDNESS,idle and not self.pencil and not self.mirror.pattern.brush.tip.active(),False)
        var x = left+rail-size
        var opacity_y = bottom-44 if self.compact_mask else y+50
        h.text(4,x,opacity_y,106,44,String("Opacity ",(self.alpha*100+127)//255,"%"),14,color=paper)
        h.slider(ALPHA,x+106,opacity_y,size-106,44,"Mask opacity",Float32(self.alpha-1)/254,accent,panel)
        h.control_state(ALPHA,idle,False)

    def controls(self, left: Float32, bottom: Float32, rail: Float32, idle: Bool, editable: Bool, can_add: Bool,
                 chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        if self.job:
            h.rect(left-8,bottom-52,rail+16,58,12,chrome)
            var label = ("Cancel mask" if self.job.value()[].mask else
                         "Cancel search" if self.job.value()[].search else
                         "Cancel copy" if self.job.value()[].extraction else "Cancel fill")
            h.button(STOP_JOB,left,bottom-44,110,44,label,"",h.STYLE_TOOL,accent,chrome,14)
            h.control_state(STOP_JOB,True,False)
            return
        var height = self.panel_height()
        h.rect(left-8,bottom-height,rail+16,height+6,12,chrome)
        if self.editing_stops():
            self.gradient.stop_controls(left,bottom,rail,idle,chrome,panel,paper,accent)
            return
        if self.favorites:
            self.favorites.value().controls(left,bottom,rail,Int32(mirrors.DONE),idle,chrome,panel,paper,accent)
            return
        if self.mirror.expanded:
            self.mirror.controls(left,bottom,rail,idle,self.compact_spacing,
                                 not self.quick and self.mask_layer < 0,chrome,panel,paper,accent)
            if self.mirror.pattern.expanded and self.mirror.pattern.brush.tip.active():
                self.spacing_control(left,bottom-94,rail,idle,panel,paper,accent)
            return
        if self.quick or self.mask_layer >= 0:
            self.mask_controls(left,bottom,rail,idle,chrome,panel,paper,accent)
            return
        if self.marquee.picking_color():
            self.marquee.color_controls(left,bottom,rail,idle,editable,chrome,panel,paper,accent)
            return
        if self.marquee.outlining():
            self.marquee.outline_controls(left,bottom,rail,idle,chrome,panel,paper,accent)
            return
        if self.bucket:
            self.gradient.controls(left,bottom-height+8,rail,idle,chrome,panel,paper,accent)
        else:
            var y = bottom-height+8
            if self.guide_controls():
                var half = (rail+4)/2
                h.button(STROKE_GUIDE,left,y,half-4,44,"Stroke guide","",h.STYLE_TOOL,accent,chrome,14)
                h.control_state(STROKE_GUIDE,idle and editable,False)
                h.button(CLEAR_GUIDE,left+half,y,half-4,44,"Clear guide","",h.STYLE_TOOL,panel,paper,14)
                h.control_state(CLEAR_GUIDE,idle,False)
                y += 50
            var symmetry = self.brush_mode()
            var compact = symmetry and rail < 410
            var pencil = self.pencil and not self.clone.active
            var start = Float32(156)
            if self.clone.active:
                if self.clone.sources():
                    var other = self.clone.layers.other()
                    var registered = self.clone.alignment == REGISTERED
                    var label = String("Raw layer ",self.clone.layers.source+1) if other else String("From this layer")
                    var exact = self.clone.method == EXACT
                    h.button(CLONE_LAYER,left,y,rail-118 if exact else rail,44,label^,"",h.STYLE_TOOL,panel,paper,14)
                    h.control_state(CLONE_LAYER,idle,False)
                    if exact:
                        h.button(REGISTERED,left+rail-114,y,114,44,"Registered","",h.STYLE_TOOL,
                                 accent if registered else panel,chrome if registered else paper,14)
                        h.control_state(REGISTERED,idle and other,registered)
                    y += 50
                start = self.clone.controls(left,y,idle,chrome,panel,paper,accent)
                if self.compact_spacing:
                    start = 0
                    y += 50
            else:
                h.button(PENCIL,left,y,Float32(56 if compact else 70),44,"Pencil","",h.STYLE_TOOL,
                         accent if pencil else panel,chrome if pencil else paper,14)
                h.control_state(PENCIL,idle,pencil)
                var active = self.retouching()
                h.button(RETOUCH,left+Float32(60 if compact else 74),y,Float32(66 if compact else 74),44,"Retouch","",h.STYLE_TOOL,
                         accent if active else panel,chrome if active else paper,14)
                h.control_state(RETOUCH,idle and editable,active)
            if compact:
                self.mirror.button(left+130,y,56,idle,chrome,panel,paper,accent)
                start = 192
            elif symmetry:
                self.mirror.button(left+152,y,66,idle,chrome,panel,paper,accent)
                start = 224
            var end = rail
            if symmetry:
                if self.compact_spacing:
                    self.spacing_control(left,y+50,rail,idle,panel,paper,accent)
                else:
                    end -= 222
                    self.spacing_control(left+end+12,y,210,idle,panel,paper,accent)
            elif self.clone.fixed():
                var width = min(Float32(210),rail/2-6)
                end -= width+12
                self.spacing_control(left+end+12,y,width,idle,panel,paper,accent)
            if end >= start+186:
                h.text(6,left+start,y,110,44,String("Hardness ",100 if pencil else self.hardness,"%"),14,color=paper)
                start += 110
            elif end >= start+136:
                h.text(6,left+start,y,68,44,"Hardness",14,color=paper)
                start += 68
            else:
                h.text(6,left+start,y,40,44,"Hard",14,color=paper)
                start += 40
            h.slider(HARDNESS,left+start,y,end-start,44,"Brush hardness",
                     Float32(1) if pencil else Float32(self.hardness)/100,accent,panel)
            h.control_state(HARDNESS,idle and not pencil and not (symmetry and self.mirror.pattern.brush.tip.active()),False)
        if self.marquee.region.active() and self.marquee.armed:
            self.marquee.mode_controls(left,bottom-144,rail,idle,chrome,panel,paper,accent)
        elif self.marquee.region.active():
            var radius = self.marquee.region.feather
            h.text(5,left+6,bottom-144,112,44,String("Feather ",radius," px"),14,color=paper)
            var masked = Bool(self.marquee.preview)
            h.button(SHOW_MASK,left+rail-64,bottom-144,64,44,"Mask","",h.STYLE_TOOL,
                     accent if masked else panel,chrome if masked else paper,14)
            h.control_state(SHOW_MASK,idle,masked)
            h.button(EDGES,left+rail-134,bottom-144,66,44,"Edges","",h.STYLE_TOOL,panel,paper,14)
            h.control_state(EDGES,idle and editable,False)
            h.slider(FEATHER,left+118,bottom-144,rail-258,44,"Feather radius",
                     Float32(radius)/MAX_FEATHER,accent,panel)
            h.control_state(FEATHER,idle,False)
        var split = self.split_selection_row()
        var copying = self.marquee.region.active()
        var tracing = copying and not self.marquee.armed
        var width = (rail-4)/2 if split else Float32(106 if rail >= 530 else 44)
        var path_width = width if split else Float32(86)
        var stroke = self.selection_stroke()
        var stroke_width = Float32(126)
        if stroke and split:
            width = Float32(104 if rail >= 304 else 44)
            path_width = Float32(72)
            stroke_width = rail-width-path_width-8
        var extra = (width+4 if copying else 0)+(path_width+4 if tracing else 0)+(stroke_width+4 if stroke else 0)
        self.marquee.controls(left,bottom-94,rail if split else rail-extra,idle,chrome,panel,paper,accent)
        if copying:
            var y = bottom-194 if split else bottom-94
            h.button(COPY_SELECTION,left+rail-width,y,width,44,"Copy to layer",
                     icons.DUPLICATE if width == 44 else "",h.STYLE_TOOL,panel,paper,14)
            h.control_state(COPY_SELECTION,idle and editable and can_add,False)
            if tracing:
                if stroke:
                    h.button(STROKE_SELECTION,left+rail-extra+4,y,stroke_width,44,"Stroke selection","",h.STYLE_TOOL,panel,paper,14)
                    h.control_state(STROKE_SELECTION,idle and editable,False)
                h.button(TO_PATH,left+rail-width-4-path_width,y,path_width,44,"To path","",h.STYLE_TOOL,panel,paper,14)
                h.control_state(TO_PATH,idle and editable and can_add,False)
        if self.retouching():
            var span = (rail+4)/Float32(BAND-DODGE)
            for tool in range(DODGE,BAND):
                var id = Int32(tool)
                var on = self.retouch_id == tool
                h.button(id,left+Float32(tool-DODGE)*span,bottom-height+58,span-4,44,
                         retouch_label(tool),"",h.STYLE_TOOL,accent if on else panel,
                         chrome if on else paper,14)
                h.control_state(id,idle,on)
            if self.retouch_id == SMUDGE:
                var y = bottom-height+108
                h.button(NO_ERASE,left,y,90,44,"No erase","",h.STYLE_TOOL,
                         accent if self.no_erase else panel,chrome if self.no_erase else paper,14)
                h.control_state(NO_ERASE,idle,self.no_erase)
                h.text(7,left+98,y,82,44,String("Flow ",self.smudge_flow,"%"),14,color=paper)
                h.slider(SMUDGE_FLOW,left+180,y,rail-180,44,"Smudge flow",Float32(self.smudge_flow)/100,accent,panel)
                h.control_state(SMUDGE_FLOW,idle,False)
            var start = Float32(0)
            if self.tonal():
                h.button(BAND,left,bottom-44,92,44,self.band_name(),"",h.STYLE_TOOL,panel,paper,14)
                h.control_state(BAND,idle,False)
                start += 98
            var label = String("Rate" if self.retouch_id == SMUDGE else "Exposure" if self.tonal() else "Strength")
            h.text(4,left+start,bottom-44,110,44,String(label," ",self.amount(),"%"),14,color=paper)
            start += 110
            h.slider(EXPOSURE,left+start,bottom-44,rail-start,44,label,
                     Float32(self.amount())/100,accent,panel)
            h.control_state(EXPOSURE,idle,False)
            return
        if self.clone.active:
            var picking = self.clone.choosing and not self.clone.laying_out()
            h.button(SOURCE,left,bottom-44,74,44,"Source","",h.STYLE_TOOL,
                     accent if picking else panel,chrome if picking else paper,14)
            h.control_state(SOURCE,idle and not self.clone.laying_out(),picking)
            h.button(ALIGNED,left+78,bottom-44,76,44,"Aligned","",h.STYLE_TOOL,
                     accent if self.clone.aligned() else panel,chrome if self.clone.aligned() else paper,14)
            h.control_state(ALIGNED,idle and not self.clone.fixed(),self.clone.aligned())
        else:
            var icon = icons.CANCEL if self.picking else icons.SAMPLE_COLOR
            h.button(SAMPLE,left,bottom-44,44,44,"Cancel" if self.picking else "Sample pixel",icon,
                     h.STYLE_TOOL,accent if self.picking else panel,chrome if self.picking else paper,14)
            h.control_state(SAMPLE,idle,self.picking)
            h.button(FILL,left+48,bottom-44,44,44,"Fill","",h.STYLE_TOOL,
                     accent if self.bucket else panel,chrome if self.bucket else paper,14)
            h.control_state(FILL,idle,self.bucket)
            h.button(ADJUST,left+96,bottom-44,60,44,"Adjust","",h.STYLE_TOOL,panel,paper,14)
            h.control_state(ADJUST,idle and editable,False)
        if self.bucket and self.gradient.kind == gradients.GRADIENT:
            comptime assert gray.END <= gradients.MAP
            h.button(gradients.MAP,left+160,bottom-44,64,44,"Map","",h.STYLE_TOOL,panel,paper,14)
            h.control_state(gradients.MAP,idle and editable,False)
            var width = min(Float32(92),rail-228)
            h.button(gradients.STOPS,left+228,bottom-44,width,44,"Stops","",h.STYLE_TOOL,panel,paper,14)
            h.control_state(gradients.STOPS,idle,False)
            if rail >= 380:
                if self.gradient.fade:
                    h.text(4,left+328,bottom-44,rail-328,44,"To clear",14,color=paper)
                else:
                    h.ellipse(left+328,bottom-34,24,24,paper)
                    h.ellipse(left+330,bottom-32,20,20,self.gradient.second)
            return
        h.button(CLONE,left+160,bottom-44,64,44,"Clone","",h.STYLE_TOOL,
                 accent if self.clone.active else panel,chrome if self.clone.active else paper,14)
        h.control_state(CLONE,idle and editable,self.clone.active)
        var start = Float32(232)
        if rail >= 380:
            var label = String(self.threshold) if self.bucket else String((self.alpha*100+127)//255,"%")
            h.text(4,left+start,bottom-44,48,44,label,14,color=paper)
            start += 48
        if self.bucket:
            h.slider(THRESHOLD,left+start,bottom-44,rail-start,44,"Fill threshold",
                     Float32(self.threshold)/255,accent,panel)
            h.control_state(THRESHOLD,idle,False)
        else:
            h.slider(ALPHA,left+start,bottom-44,rail-start,44,"Pixel brush opacity",
                     Float32(self.alpha-1)/254,accent,panel)
            h.control_state(ALPHA,idle and not self.picking,False)

    def pick(mut self, mut book: Studio, point: InkSample) raises -> Bool:
        self.picking = False
        ref layer = book.layers[book.current_layer]
        if not layer.style.visible or layer.plane < 0:
            return False
        var x = Int(floor(point.x))-layer.origin.x
        var y = Int(floor(point.y))-layer.origin.y
        if not book.planes[layer.plane].contains(x,y):
            return False
        var color = book.planes[layer.plane].sample(x,y)
        if not (color & 255):
            return False
        book.color = color | 255
        self.alpha = Int(color & 255)
        return True

    def start_quick(mut self, width: Float32, height: Float32) raises:
        comptime assert gradients.CAPTURE < slots.QUICK_MASK
        var session = QuickMask(self.marquee.region,Int(ceil(width)),Int(ceil(height)))
        self.close()
        self.quick = OwnedPointer(session^)
        self.panel = True
        self.reveal = True

    def finish_quick(mut self, use: Bool) raises:
        if use and self.quick.value()[].changed():
            self.marquee.region = self.quick.value()[].selection()
        self.close()
        self.panel = True
        if self.marquee.region.active():
            self.marquee.show_mask()

    def quick_pending(self) -> Bool:
        return self.quick and not self.quick_drawing and self.quick.value()[].busy()

    def advance_quick(mut self, budget: Int) raises -> Bool:
        var deadline = Int(perf_counter_ns())+budget
        ref q = self.quick.value()[]
        while not q.advance(16):
            if Int(perf_counter_ns()) >= deadline:
                return False
        return True

    def quick_overlay(mut self, x: Float32, y: Float32, scale: Float32, left: Float64,
                      top: Float64, right: Float64, bottom: Float64) raises:
        ref q = self.quick.value()[]
        if q.preparing():
            return
        var x0 = max(0,Int(floor(left)))
        var y0 = max(0,Int(floor(top)))
        var x1 = min(q.plane.width,Int(ceil(right)))
        var y1 = min(q.plane.height,Int(ceil(bottom)))
        if x0 >= x1 or y0 >= y1:
            return
        _ = q.refresh(x0,y0,x1,y1)
        ref image = q.overlay
        h.bitmap_bytes(image.pixels,image.width,image.height,
                       x+Float32(x0)*scale,y+Float32(y0)*scale,
                       Float32(image.span_x)*scale,Float32(image.span_y)*scale)

    def begin_quick(mut self, book: Studio, point: InkSample, inverted: Bool,
                    width: Float32, height: Float32, scale: Float32, pen: TiltNib = TiltNib.fallback()) raises:
        self.tips = None
        self.quick.value()[].begin(self.reveal != inverted)
        self.quick_drawing = True
        self.stroke = PixelBrush.start(self.diameter,UInt32(self.alpha),False,self.pencil,self.hardness)
        self.start_tips(book,width,height,scale)
        self.quick_to(point,False,pen)

    def quick_to(mut self, point: InkSample, end: Bool, pen: TiltNib = TiltNib.fallback()) raises:
        ref q = self.quick.value()[]
        if self.tips:
            self.tips.value().draw(q.plane,point.x,point.y,point.pressure,end,UInt64(perf_counter_ns()),pen,point.time)
        else:
            self.stroke.draw(q.plane,point.x,point.y,point.pressure)
        if end:
            q.end()
            _ = q.advance(4)
            self.quick_drawing = False
            self.tips = None

    def spray_frame(mut self, mut book: Studio) raises -> Bool:
        if not self.tips or not self.tips.value().needs_frames():
            return False
        if self.quick_drawing:
            self.tips.value().hold(self.quick.value()[].plane,UInt64(perf_counter_ns()))
        elif book.pixel_target >= 0 and not self.job:
            var plane = book.layers[book.pixel_target].plane
            self.tips.value().hold(book.planes[plane],UInt64(perf_counter_ns()))
        else:
            return False
        return True

    def start_tips(mut self, book: Studio, width: Float32, height: Float32, scale: Float32) raises:
        self.favorites = None
        var opacity = self.mirror.nib.opacity
        var jitter = self.mirror.nib.jitter.stroke()
        var fade = self.mirror.nib.fade.brush
        var shape = self.mirror.nib.shape
        var air = self.mirror.air.settings()
        self.stroke.texture = self.mirror.pattern.brush
        if self.mirroring():
            var origin = PixelOrigin(0,0) if self.quick else book.layers[book.pixel_target].origin
            var mode = self.mirror.mode
            var x = self.mirror.rays.cx(mode,width)-Float64(origin.x)
            var y = self.mirror.rays.cy(mode,height)-Float64(origin.y)
            self.tips = PixelSymmetry(self.stroke,mode,x,y,self.mirror.rays.tilt(mode),self.spacing,
                                      self.mirror.steady,Float64(scale),self.mirror.size,air,shape,opacity,jitter,fade)
        # Called only for paint, masks and erasing. An inverted pen
        # can erase without switching away from another selected tool.
        elif (self.spacing or self.mirror.steady or self.mirror.size.active() or air.active()
              or shape.active() or opacity.active() or jitter.active() or fade.active() or self.stroke.texture.tip.active()):
            self.tips = PixelSymmetry(self.stroke,Mirror.OFF,0,0,spacing=self.spacing,
                                      steady=self.mirror.steady,scale=Float64(scale),size=self.mirror.size,air=air,
                                      shape=shape,opacity=opacity,jitter=jitter,fade=fade)

    def begin(mut self, mut book: Studio, point: InkSample, erase: Bool, size: Float32,
              width: Float32, height: Float32, scale: Float32, pen: TiltNib = TiltNib.fallback()) raises:
        self.tips = None
        book.begin_pixels(book.current_layer,self.marquee.region)
        if self.mask_layer >= 0:
            if self.mask_layer != book.current_layer:
                raise Error("Choose the layer mask again")
            self.stroke_reveal = self.reveal != erase
            book.planes[book.layers[self.mask_layer].plane].begin_mask(self.stroke_reveal)
            self.stroke = PixelBrush.start(self.diameter,UInt32(self.alpha),False,self.pencil,self.hardness)
            self.start_tips(book,width,height,scale)
            self.draw(book,point,pen=pen)
            return
        if self.bucket and not erase:
            self.gradient.handles[].axis.start = point
            self.gradient.handles[].axis.end = point
            self.choosing_seed = True
            return
        if self.retouch_id == SMUDGE and not erase:
            self.stroke = PixelBrush.start(1,0)
            self.smudge = OwnedPointer(PixelSmudge(self.diameter,self.rate,self.hardness,self.pencil,
                                                   no_erase=self.no_erase,flow=self.smudge_flow,foreground=book.color))
        elif self.retouching() and not erase:
            var tone = tones.PixelTone(tones.DODGE+self.retouch_id-DODGE,self.band,self.exposure)
            self.stroke = PixelBrush.retouch(self.diameter,tone,self.hardness,self.pencil)
        elif self.clone.active and not erase:
            var origin = book.layers[book.current_layer].origin
            if self.clone.fixed() and self.clone.layers.other():
                _ = self.clone.layers.source_plane(book)
                origin = book.layers[self.clone.layers.source].origin
            self.stroke = self.clone.start(point,self.diameter,self.alpha,self.hardness,origin)
            if self.clone.fixed():
                self.tips = PixelSymmetry(self.stroke,Mirror.OFF,0,0,spacing=self.spacing)
            elif self.clone.method == HEAL:
                # Keep the crosshair and Aligned offset in page coordinates.
                # Only the healing brush needs a local-to-local translation.
                var dx = self.stroke.offset_x
                var dy = self.stroke.offset_y
                if self.clone.layers.other():
                    _ = self.clone.layers.source_plane(book)
                    var source = book.layers[self.clone.layers.source].origin
                    dx += origin.x-source.x
                    dy += origin.y-source.y
                self.heal = OwnedPointer(PixelHeal(self.diameter,UInt8(self.alpha),dx,dy,self.hardness))
        else:
            self.stroke = PixelBrush.start(Float64(size) if erase else self.diameter,
                                           (book.color & 0xFFFFFF00) | UInt32(self.alpha),erase,
                                           self.pencil and not erase,100 if erase else self.hardness)
            self.start_tips(book,width,height,scale)
        self.draw(book,point,pen=pen)

    def draw(mut self, mut book: Studio, point: InkSample, end: Bool = False,
             pen: TiltNib = TiltNib.fallback()) raises:
        var plane = book.layers[book.pixel_target].plane
        var origin = book.layers[book.pixel_target].origin
        var x = point.x-Float64(origin.x)
        var y = point.y-Float64(origin.y)
        if self.smudge:
            self.smudge.value()[].draw(book.planes[plane],x,y,point.pressure)
            return
        if self.heal:
            if self.clone.layers.other():
                var src = self.clone.layers.source_plane(book)
                self.heal.value()[].draw_from(book.planes,plane,src,x,y,point.pressure)
            else:
                self.heal.value()[].draw(book.planes[plane],x,y,point.pressure)
        elif self.tips and self.stroke.fixed() and self.clone.layers.other():
            var src = self.clone.layers.source_plane(book)
            self.tips.value().draw_from(book.planes,plane,src,x,y,point.pressure)
        elif self.tips:
            self.tips.value().draw(book.planes[plane],x,y,point.pressure,end,UInt64(perf_counter_ns()),pen,point.time)
        elif self.stroke.cloning and self.clone.layers.other():
            self.clone.layers.draw(book,self.stroke,x,y,point.pressure)
        else:
            self.stroke.draw(book.planes[plane],x,y,point.pressure)

        if self.stroke.cloning:
            self.clone.track(point,self.stroke,origin)

    def finish(mut self, mut book: Studio, mut journal: Recovery) raises:
        self.tips = None
        if self.mask_layer >= 0:
            var stroke = book.planes[book.layers[book.pixel_target].plane].seal_mask()
            if not stroke.tiles():
                book.cancel_pixels()
                return
            var edit = pixel_wire.PaintChange(book,book.pixel_target,stroke,self.stroke_reveal)
            # Finish a small mark before the next pointer down, even if the
            # host delivers both taps between frames. Yield larger strokes.
            var job = PixelJob(edit^)
            if not job.mask.value().advance(book,journal,ENCODE_TILES):
                self.job = OwnedPointer(job^)
            return
        if self.smudge:
            self.smudge.value()[].finish(book.planes[book.layers[book.pixel_target].plane])
            self.smudge = None
        if self.heal:
            var plane = book.layers[book.pixel_target].plane
            if self.clone.layers.other():
                var src = self.clone.layers.source_plane(book)
                self.heal.value()[].finish_from(book.planes,plane,src)
            else:
                self.heal.value()[].finish(book.planes[plane])
            self.heal = None
        # Encode before publishing so an oversize stroke leaves redo intact.
        var record = pixel_wire.encode(book)
        if _publish(book,journal,record^):
            self.clone.accept(self.stroke)
