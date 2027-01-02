"""Edit whole-layer color effects. Apply keeps the stack editable. Bake commits its visible colors."""
from moxi.compositing import BlendMode
import opacity_panel
from moxi import app_host as h
import moxi.pixel_adjustment as adjust
import gray_tools as gray
from moxi.pixel_color import GrayMode, GRAYSCALE, HUE, SATURATION, THRESHOLD
from moxi.pixel_effects import (LayerEffects, PixelEffect, PixelEffects, MAX_EFFECTS, FULL_OPACITY, BRIGHTNESS,
                                CONTRAST, NEGATIVE, EXPOSURE, TEMPERATURE, LEVELS, CURVES, MIXER, POSTERIZE, COLORIZE)
from curve_tools import CurvePanel
from moxi.pixel_curves import PixelCurves
from moxi.pixel_levels import PixelLevels, LevelPoint, RGB, RED
from moxi.pixel_mixer import PixelMixer
import mixer_tools
from moxi_vector.effect_input import EffectInput
import level_tools
from moxi.pixel_temperature import PixelTemperature
from moxi_vector.studio import Studio, BakeEffects
from recovery import Recovery
import pixel_wire
import exposure_tools as exposure
import threshold_tools as cutoff
import colorize_tools as tint
import temperature_tools as kelvin


comptime OPEN = 1280
comptime ADD = OPEN+1
comptime PREVIOUS = ADD+1
comptime NEXT = PREVIOUS+1
comptime TOGGLE = NEXT+1
comptime EARLIER = TOGGLE+1
comptime LATER = EARLIER+1
comptime REMOVE = LATER+1
comptime REVERT = REMOVE+1
comptime ORIGINAL = REVERT+1
comptime EDIT = ORIGINAL+1
comptime BACK = EDIT+1
comptime AMOUNT = BACK+1
comptime LOWER = AMOUNT+1
comptime RAISE = LOWER+1
comptime PICK = RAISE+1
# Preserve Bake and Opacity action IDs for native hosts.
comptime BASE_CHOICES = 12
comptime BAKE = PICK+BASE_CHOICES
comptime OPACITY = BAKE+1
comptime PICK_POSTERIZE = OPACITY+1
comptime CHOICES = BASE_CHOICES+2
comptime BLEND = 1460
comptime MODE = BLEND+1
comptime REUSE = MODE+BlendMode.COUNT
comptime DUPLICATE = REUSE+1
comptime COPY_ONE = DUPLICATE+1
comptime COPY_ALL = COPY_ONE+1
comptime PASTE = COPY_ALL+1
comptime REPLACE_ALL = PASTE+1


def _name(kind: Int) -> String:
    return ("Brightness" if kind == BRIGHTNESS else "Contrast" if kind == CONTRAST
            else "Invert RGB" if kind == NEGATIVE else "Exposure" if kind == EXPOSURE
            else "Hue" if kind == HUE else "Saturation" if kind == SATURATION
            else "Grayscale" if kind == GRAYSCALE else "Threshold" if kind == THRESHOLD
            else "Colorize" if kind == COLORIZE
            else "Mixer" if kind == MIXER else "Posterize" if kind == POSTERIZE
            else "Levels" if kind == LEVELS else "Curves" if kind == CURVES else "Kelvin")


def _value(item: PixelEffect) -> String:
    return String(item.amount,"°" if item.kind == HUE else "" if item.kind == THRESHOLD or item.kind == POSTERIZE else "%")


def _kind(i: Int) -> Int:
    assert 0 <= i < CHOICES
    return (BRIGHTNESS if i == 0 else CONTRAST if i == 1 else NEGATIVE if i == 2
            else EXPOSURE if i == 3 else TEMPERATURE if i == 4 else LEVELS if i == 5
            else CURVES if i == 6 else HUE if i == 7 else SATURATION if i == 8
            else GRAYSCALE if i == 9 else THRESHOLD if i == 10 else MIXER if i == 11
            else POSTERIZE if i == 12 else COLORIZE)


def _preset(kind: Int) raises -> PixelEffect:
    if kind == MIXER:
        return PixelEffect(PixelMixer())
    if kind == CURVES:
        return PixelEffect(PixelCurves())
    if kind == LEVELS:
        return PixelEffect(PixelLevels())
    if kind == TEMPERATURE:
        return PixelEffect(TEMPERATURE,0,temperature=PixelTemperature(5000,6500))
    return PixelEffect(kind,50 if kind == EXPOSURE else adjust.default_amount(kind))


struct EffectPanel(Movable):
    var layer: Int
    var revision: UInt64
    var initial: LayerEffects
    var draft: LayerEffects
    var index: Int
    var picking: Bool
    var choosing_mode: Bool
    var reusing: Bool
    var copied: Int
    var editing: Bool
    var original: Bool
    var source_kelvin: Bool
    var confirming: Bool
    var input: Optional[EffectInput]
    var level_channel: Int
    var bake: Optional[BakeEffects]

    def __init__(out self, book: Studio) raises:
        var layer = book.current_layer
        if not book.pixel_editable(layer):
            raise Error("Choose an unlocked visible pixel layer")
        var stack = book.planes[book.layers[layer].plane].effects
        self.layer = layer
        self.revision = book.revision
        self.confirming = False
        self.input = None
        self.level_channel = RGB
        self.bake = None
        self.initial = stack
        self.draft = stack
        self.index = max(0,len(stack)-1)
        self.choosing_mode = False
        self.reusing = False
        self.copied = 0
        self.picking = not len(stack)
        self.editing = False
        self.original = False
        self.source_kelvin = False

    def reading(self) -> Bool:
        return self.input and not self.input.value().histogram.ready

    def preview(self) -> LayerEffects:
        return LayerEffects() if self.original else self.draft

    def can_bake(self) -> Bool:
        return (not self.original and not self.picking and not self.editing and not self.choosing_mode
                and not self.reusing and not self.bake and len(self.initial) > 0 and self.draft == self.initial)

    def begin_bake(mut self, book: Studio) raises:
        if (not self.confirming or not self.can_bake() or book.current_layer != self.layer
                or self.revision != book.revision):
            raise Error("Layer changed during preview")
        self.bake = BakeEffects(book,self.layer)

    def advance(mut self, mut book: Studio, mut journal: Recovery, tiles: Int) raises -> Bool:
        if not self.bake.value().advance(book,tiles):
            return False
        var record = pixel_wire.bake(self.layer)
        if journal.admit(len(record)):
            self.bake.take().publish(book)
            journal.write(record^)
        return True

    def publish(self, mut book: Studio, mut journal: Recovery) raises:
        if book.current_layer != self.layer or self.revision != book.revision:
            raise Error("Layer changed during preview")
        var record = pixel_wire.effect_change(self.layer,self.draft)
        if journal.admit(len(record)):
            book.set_effects(self.layer,self.draft,self.revision)
            journal.write(record^)

    def picking_levels(self) raises -> Bool:
        return self.editing and self.input and self.draft.recipe().get(self.index).kind == LEVELS

    def pick_level(mut self, book: Studio, point: LevelPoint, x: Int, y: Int) raises -> Bool:
        var stack = self.draft.recipe()
        var item = stack.get(self.index)
        var spec = item.levels()
        if not spec.pick(point,self.input.value().sample(book,x,y)):
            return False
        stack.replace(self.index,PixelEffect(spec,enabled=item.enabled,opacity=item.opacity,mode=item.mode))
        self.original = False
        self.draft = LayerEffects(stack)
        return True

    def edit_curve(mut self, spec: PixelCurves) raises:
        var stack = self.draft.recipe()
        var item = stack.get(self.index)
        if not self.editing or item.kind != CURVES:
            raise Error("Select a curve before editing points")
        stack.replace(self.index,PixelEffect(spec,enabled=item.enabled,opacity=item.opacity,mode=item.mode))
        self.draft = LayerEffects(stack)

    def _reuse(mut self, mut saved: PixelEffects, id: Int32) raises:
        var count = len(self.draft)
        if id == BACK:
            self.reusing = False
            return
        if id == COPY_ALL or id == COPY_ONE:
            saved = self.draft.recipe() if id == COPY_ALL else self.draft.recipe().single(self.index)
            self.copied = len(saved)
        elif id == DUPLICATE and count < MAX_EFFECTS:
            var items = self.draft.recipe()
            self.draft = LayerEffects(items.inserting(self.index+1,items.single(self.index)))
            self.index += 1
            self.original = False
        elif id == PASTE and len(saved) and count+len(saved) <= MAX_EFFECTS:
            self.draft = LayerEffects(self.draft.recipe().inserting(count,saved))
            self.index = len(self.draft)-1
            self.original = False
            self.picking = False
        elif id == REPLACE_ALL and len(saved):
            self.draft = LayerEffects(saved)
            self.index = len(saved)-1
            self.original = False
        else:
            return
        self.reusing = False

    def change(mut self, book: Studio, mut curves: Optional[CurvePanel], mut saved: PixelEffects,
               id: Int32, x: Float32) raises:
        self.copied = 0
        if self.bake:
            return
        if self.confirming:
            if id == BACK:
                self.confirming = False
            return
        if self.choosing_mode:
            if id == BACK:
                self.choosing_mode = False
            elif MODE <= Int(id) < MODE+BlendMode.COUNT:
                var recipe = self.draft.recipe()
                var chosen = recipe.get(self.index)
                chosen.mode = BlendMode(Int(id)-MODE)
                recipe.replace(self.index,chosen)
                self.draft = LayerEffects(recipe)
                self.original = False
                self.choosing_mode = False
            return
        if self.reusing or (self.picking and id == PASTE):
            self._reuse(saved,id)
            return
        if id == BAKE:
            self.confirming = self.can_bake()
            return
        if id == REVERT or id == BACK:
            self.input = None
            curves = None
        elif curves:
            if curves.value().change(id,x):
                self.edit_curve(curves.value().spec)
            return
        if id == REVERT:
            self.draft = self.initial
            self.index = max(0,len(self.draft)-1)
            self.original = False
            self.picking = not len(self.draft)
            self.editing = False
            return
        if id == BACK:
            self.picking = False
            self.editing = False
            return
        var stack = self.draft.recipe()
        if self.picking:
            if len(stack) == MAX_EFFECTS:
                return
            if id == tint.EFFECT:
                stack.append(_preset(COLORIZE))
            elif id == PICK_POSTERIZE:
                stack.append(_preset(POSTERIZE))
            elif PICK <= Int(id) < PICK+BASE_CHOICES:
                stack.append(_preset(_kind(Int(id)-PICK)))
            else:
                return
            self.index = len(stack)-1
            self.picking = False
        elif id == ADD:
            self.picking = len(stack) < MAX_EFFECTS
            self.original = False
            return
        elif id == ORIGINAL:
            self.original = not self.original
            return
        elif not len(stack):
            return
        else:
            var item = stack.get(self.index)
            if self.editing:
                if item.kind == LEVELS:
                    if level_tools.CHANNEL <= Int(id) < level_tools.RESET:
                        self.level_channel = Int(id)-level_tools.CHANNEL
                        return
                    var spec = item.levels()
                    if not level_tools.change(spec,self.level_channel,id,x,self.input.value().histogram):
                        return
                    item = PixelEffect(spec,enabled=item.enabled,opacity=item.opacity,mode=item.mode)
                elif item.kind == MIXER:
                    if not mixer_tools.OUTPUT <= Int(id) <= mixer_tools.RESET_ALL:
                        return
                    if id < mixer_tools.RESET:
                        self.level_channel = RED+Int(id)-mixer_tools.OUTPUT
                        return
                    var mixer = item.mixer()
                    mixer_tools.change(mixer,self.level_channel,id,x)
                    item = PixelEffect(mixer,enabled=item.enabled,opacity=item.opacity,mode=item.mode)
                elif item.kind == EXPOSURE and exposure.LOWER <= Int(id) <= exposure.BLACK:
                    exposure.change(item.amount,item.black,id,x)
                elif item.kind == GRAYSCALE and gray.METHOD <= Int(id) < gray.END:
                    item.gray_mode = GrayMode(Int(id)-gray.METHOD)
                elif item.kind == THRESHOLD:
                    cutoff.change(item.amount,item.threshold,id,x)
                elif item.kind == COLORIZE:
                    tint.change(item.colorize,id,x)
                elif item.kind == TEMPERATURE and kelvin.ORIGINAL <= Int(id) <= kelvin.RESET:
                    if id == kelvin.ORIGINAL or id == kelvin.INTENDED:
                        self.source_kelvin = id == kelvin.ORIGINAL
                        return
                    kelvin.change(item.temperature,self.source_kelvin,id,x)
                elif (item.kind != EXPOSURE and item.kind != TEMPERATURE
                      and (id == AMOUNT or id == LOWER or id == RAISE)):
                    var low = adjust.minimum(item.kind)
                    var high = adjust.maximum(item.kind)
                    if id == AMOUNT:
                        item.amount = low+Int(h.clamp(x,0,1)*Float32(high-low)+0.5)
                    else:
                        item.amount = max(low,min(high,item.amount+(1 if id == RAISE else -1)))
                else:
                    return
                stack.replace(self.index,item)
            elif id == REUSE:
                self.reusing = True
                return
            elif id == BLEND:
                self.choosing_mode = True
                return
            elif id == OPACITY:
                item.opacity = Int(h.clamp(x,0,1)*Float32(FULL_OPACITY)+0.5)
                stack.replace(self.index,item)
            elif id == PREVIOUS or id == NEXT or id == EARLIER or id == LATER:
                var target = self.index+(-1 if id == PREVIOUS or id == EARLIER else 1)
                if not 0 <= target < len(stack):
                    return
                if id == EARLIER or id == LATER:
                    stack.move(self.index,target)
                self.index = target
            elif id == TOGGLE:
                item.enabled = not item.enabled
                stack.replace(self.index,item)
            elif id == REMOVE:
                stack.remove(self.index)
                self.index = max(0,min(self.index,len(stack)-1))
            elif id == EDIT:
                if item.kind == LEVELS or item.kind == CURVES:
                    self.input = EffectInput(book,stack,self.index)
                    self.level_channel = RGB
                    if item.kind == CURVES:
                        curves = CurvePanel()
                        curves.value().spec = item.curves()
                elif item.kind == MIXER:
                    self.level_channel = RED
                self.source_kelvin = False
                self.editing = True
            else:
                return
        self.original = False
        self.draft = LayerEffects(stack)

    def title(self) -> String:
        if self.bake:
            return "Baking effects…"
        if self.confirming:
            return "Bake entire layer?"
        if self.reusing:
            return "Reuse effects"
        if self.copied:
            return String("Copied ",self.copied," effect" if self.copied == 1 else " effects")
        if self.choosing_mode:
            return "Effect blend mode"
        if self.original:
            return "Original · No effects"
        if self.picking:
            return "Add effect · Whole layer"
        return String("Layer effects · ",len(self.draft),"/",MAX_EFFECTS)

    def controls(self, mut curves: Optional[CurvePanel], saved: Int, left: Float32, bottom: Float32, rail: Float32, chrome: UInt32,
                 panel: UInt32, paper: UInt32, accent: UInt32):
        var show_opacity = len(self.draft) > 0 and not self.picking and not self.editing and not self.confirming and not self.reusing
        var compact = rail < 460
        var columns = 5 if rail >= 530 else 4 if rail >= 400 else 3
        var top = bottom-Float32(244 if compact and show_opacity else 194 if show_opacity else 144)
        if self.picking:
            top = bottom-Float32(44+50*((CHOICES+columns-1)//columns))
        if self.choosing_mode:
            top = bottom-Float32(294 if compact else 244)
        h.rect(left-8,top-8,rail+16,bottom-top+14,12,chrome)
        if self.confirming:
            h.text(4,left+4,top,rail-8,30,"Visible effects become pixels.",14,weight=h.WEIGHT_BOLD,color=paper)
            h.text(5,left+4,top+32,rail-8,30,"Hidden effects are removed.",14,color=paper)
            h.text(6,left+4,top+64,rail-8,30,"The layer mask stays editable.",14,color=paper)
            if not self.bake:
                h.button(BACK,left,top+100,rail,44,"Back","",h.STYLE_TOOL,panel,paper,14)
                h.control_state(BACK,True,False)
            return
        if self.reusing:
            var cell = (rail+4)/3
            var fits = saved > 0 and saved+len(self.draft) <= MAX_EFFECTS
            var note = String("Copy settings to use on another layer")
            if saved:
                note = String(saved," copied · ",MAX_EFFECTS-len(self.draft)," free slots")
            h.text(4,left+4,top,rail-8,44,note,14,weight=h.WEIGHT_BOLD,color=paper)
            for i in range(6):
                var id = Int32(DUPLICATE+i if i < 5 else BACK)
                var label = ("Duplicate" if id == DUPLICATE else "Copy one" if id == COPY_ONE
                             else "Copy all" if id == COPY_ALL else "Append" if id == PASTE
                             else "Replace all" if id == REPLACE_ALL else "Back")
                var enabled = (len(self.draft) < MAX_EFFECTS if id == DUPLICATE else fits if id == PASTE
                               else saved > 0 if id == REPLACE_ALL else True)
                h.button(id,left+cell*Float32(i%3),bottom-94+50*Float32(i//3),cell-4,44,
                         label,"",h.STYLE_TOOL,panel,paper,14)
                h.control_state(id,enabled,False)
            return
        if self.picking:
            if saved:
                h.text(4,left+4,top,rail-170,44,"Add effect",14,weight=h.WEIGHT_BOLD,color=paper)
                h.button(PASTE,left+rail-164,top,84,44,String("Paste ",saved),"",h.STYLE_TOOL,panel,paper,14)
                h.control_state(PASTE,saved+len(self.draft) <= MAX_EFFECTS,False)
            else:
                h.text(4,left+4,top,rail-84,44,"Add effect to entire layer",14,weight=h.WEIGHT_BOLD,color=paper)
            h.button(BACK,left+rail-76,top,76,44,"Back","",h.STYLE_TOOL,panel,paper,14)
            h.control_state(BACK,True,False)
            for i in range(CHOICES):
                var row = i//columns
                var cell = (rail+4)/Float32(min(columns,CHOICES-row*columns))
                var kind = _kind(i)
                var id = Int32(tint.EFFECT if kind == COLORIZE else PICK_POSTERIZE if kind == POSTERIZE else PICK+i)
                var label = _name(kind)
                h.button(id,left+cell*Float32(i%columns),top+50*Float32(1+row),cell-4,44,label,"",h.STYLE_TOOL,panel,paper,14)
                h.control_state(id,True,False)
            return
        var count = len(self.draft)
        var item = PixelEffect(BRIGHTNESS,0)
        if count:
            try:
                item = self.draft.recipe().get(self.index)
            except:
                assert False, "Missing selected effect"
        if self.choosing_mode:
            var cols = 3 if compact else 4
            var width = (rail+4)/Float32(cols)
            for i in range(BlendMode.COUNT):
                var mode = BlendMode(i)
                var selected = item.mode == mode
                var id = Int32(MODE+i)
                h.button(id,left+width*Float32(i%cols),top+50*Float32(i//cols),width-4,44,
                         opacity_panel.label(mode),"",h.STYLE_TOOL,accent if selected else panel,
                         chrome if selected else paper,14)
                h.control_state(id,True,selected)
            var inset = width if compact else Float32(0)
            h.button(BACK,left+inset,bottom-44,rail-inset,44,"Back","",h.STYLE_TOOL,panel,paper,14)
            h.control_state(BACK,True,False)
            return
        if self.editing:
            if curves:
                top = bottom-Float32(244 if rail >= 460 else 344)
                h.rect(left-8,top-8,rail+16,bottom-top+14,12,chrome)
                curves.value().controls(self.input.value().histogram,True,left,bottom,rail,
                                        chrome,panel,paper,accent)
            elif item.kind == LEVELS:
                top = bottom-Float32(294 if rail >= 490 else 394)
                h.rect(left-8,top-8,rail+16,bottom-top+14,12,chrome)
                level_tools.controls(item.levels(),self.level_channel,self.input.value().histogram,
                                     True,left,bottom,rail,chrome,panel,paper,accent)
            elif item.kind == MIXER:
                top = bottom-294
                h.rect(left-8,top-8,rail+16,308,12,chrome)
                mixer_tools.controls(item.mixer(),self.level_channel,True,left,bottom,rail,chrome,panel,paper,accent)
            elif item.kind == THRESHOLD:
                top = bottom-cutoff.height(rail)-50
                h.rect(left-8,top-8,rail+16,bottom-top+14,12,chrome)
                cutoff.controls(item.amount,item.threshold,True,True,left,bottom,rail,chrome,panel,paper,accent)
            elif item.kind == COLORIZE:
                top = bottom-244
                h.rect(left-8,top-8,rail+16,258,12,chrome)
                tint.controls(item.colorize,True,left,bottom,rail,chrome,panel,paper,accent)
            elif item.kind == TEMPERATURE:
                top = bottom-244
                h.rect(left-8,top-8,rail+16,258,12,chrome)
                kelvin.controls(item.temperature,self.source_kelvin,True,left,bottom,rail,chrome,panel,paper,accent)
            elif item.kind == EXPOSURE:
                top = bottom-194
                h.rect(left-8,top-8,rail+16,208,12,chrome)
                exposure.controls(item.amount,item.black,True,left,bottom,rail,chrome,panel,paper,accent)
            else:
                if item.kind == GRAYSCALE:
                    top = bottom-gray.height(rail)-144
                    h.rect(left-8,top-8,rail+16,bottom-top+14,12,chrome)
                    gray.controls(item.gray_mode,True,left,top+50,rail,chrome,panel,paper,accent)
                var base = bottom-144
                var low = adjust.minimum(item.kind)
                var high = adjust.maximum(item.kind)
                h.button(LOWER,left,base+50,52,44,"−1","",h.STYLE_TOOL,panel,paper,14)
                h.control_state(LOWER,item.amount > low,False)
                h.button(RAISE,left+rail-52,base+50,52,44,"+1","",h.STYLE_TOOL,panel,paper,14)
                h.control_state(RAISE,item.amount < high,False)
                var prefix = "Levels " if item.kind == POSTERIZE else "Amount "
                h.text(5,left+60,base+50,rail-120,44,String(prefix,_value(item)),14,color=paper)
                h.slider(AMOUNT,left,base+100,rail,44,"Effect amount",Float32(item.amount-low)/Float32(high-low),accent,panel)
                h.control_state(AMOUNT,True,False)
            var label = _name(item.kind)
            if item.kind == MIXER:
                label += String(" · ",level_tools.name(self.level_channel)," output")
            h.text(4,left+4,top,rail-84,44,String(label,"" if item.enabled else " · Hidden"),
                   14,weight=h.WEIGHT_BOLD,color=paper)
            h.button(BACK,left+rail-76,top,76,44,"Done","",h.STYLE_TOOL,panel,paper,14)
            h.control_state(BACK,not curves or not curves.value().dragging,False)
            return
        var title = String("No effects")
        if count:
            title = String(self.index+1,"/",count,"  ",_name(item.kind))
            if not item.enabled:
                title += " · Off"
            elif item.kind == EXPOSURE:
                title += String(" ",exposure.ev(item.amount))
            elif item.kind == GRAYSCALE:
                title += String(" ",gray.name(item.gray_mode)," ",_value(item))
            elif item.kind == THRESHOLD:
                title += String(" ",cutoff.summary(item.amount,item.threshold))
            elif item.kind == COLORIZE:
                title += String(" ",item.colorize.hue,"°")
            elif item.kind == TEMPERATURE:
                title += String(" ",item.temperature.intended," K")
            elif item.kind != LEVELS and item.kind != CURVES and item.kind != MIXER:
                title += String(" ",_value(item))
        h.button(PREVIOUS,left,top,48,44,"Prev","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(PREVIOUS,self.index > 0,False)
        h.text(4,left+56,top,rail-112,44,title,14,weight=h.WEIGHT_BOLD,color=paper)
        h.button(NEXT,left+rail-48,top,48,44,"Next","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(NEXT,self.index+1 < count,False)
        var step = (rail+4)/5
        for i in range(5):
            var id = Int32(ADD if not i else TOGGLE+i-1)
            var label = ("+ Add" if id == ADD else ("Hide" if item.enabled else "Show") if id == TOGGLE
                         else "Earlier" if id == EARLIER else "Later" if id == LATER else "Remove")
            var enabled = (count < MAX_EFFECTS if id == ADD else self.index > 0 if id == EARLIER
                           else self.index+1 < count if id == LATER else count > 0)
            h.button(id,left+step*Float32(i),top+50,step-4,44,label,"",h.STYLE_TOOL,panel,paper,13)
            h.control_state(id,enabled,False)
        var cell = (rail+4)/4
        h.button(REVERT,left,top+100,cell-4,44,"Revert","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(REVERT,self.draft != self.initial,False)
        h.button(ORIGINAL,left+cell,top+100,cell-4,44,"Original","",h.STYLE_TOOL,
                 accent if self.original else panel,chrome if self.original else paper,14)
        h.control_state(ORIGINAL,count > 0,self.original)
        h.button(EDIT,left+2*cell,top+100,cell-4,44,"Edit","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(EDIT,count > 0,False)
        h.button(BAKE,left+3*cell,top+100,cell-4,44,"Bake","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(BAKE,self.can_bake(),False)
        if show_opacity:
            var width = rail-80 if compact else Float32(156)
            h.button(BLEND,left,top+150,width,44,String("Blend · ",opacity_panel.label(item.mode)),
                     "",h.STYLE_TOOL,panel,paper,14)
            h.control_state(BLEND,True,False)
            h.button(REUSE,left+width+4,top+150,76,44,"Reuse","",h.STYLE_TOOL,panel,paper,14)
            h.control_state(REUSE,True,False)
            var inset = Float32(0 if compact else 240)
            h.text(5,left+inset+4,bottom-44,110,44,String("Opacity ",item.opacity,"%"),14,color=paper)
            h.slider(OPACITY,left+inset+116,bottom-44,rail-inset-116,44,"Effect opacity",
                     Float32(item.opacity)/Float32(FULL_OPACITY),accent,panel)
            h.control_state(OPACITY,True,False)
