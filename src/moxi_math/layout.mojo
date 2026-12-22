"""Recursive math geometry; one publication for drawing, caret, hit and semantics."""
from std.collections import List, Dict
from std.math import abs
from moxi.geometry import Point, Rect
from moxi.text_boundary import next_text_boundary
from .model import MathDocument, MathKind, ScriptSlot
from .editor import MathPosition
from .font import MathFont, MathGlyph, MathConstant

struct _Measure(ImplicitlyCopyable):
    var width: Float32
    var height: Float32
    var baseline: Float32
    var glyphs: List[MathGlyph]
    var rules: List[Rect]
    var positions: List[Point]
    var sizes: List[Float32]
    var visible: List[Bool]
    var columns: List[Float32]
    var missing: Bool
    def __init__(out self):
        self.width = 0
        self.height = 0
        self.baseline = 0
        self.glyphs = List[MathGlyph]()
        self.rules = List[Rect]()
        self.positions = List[Point]()
        self.sizes = List[Float32]()
        self.visible = List[Bool]()
        self.columns = List[Float32]()
        self.missing = False
    def __init__(out self, *, copy: Self):
        self.width = copy.width
        self.height = copy.height
        self.baseline = copy.baseline
        self.glyphs = copy.glyphs.copy()
        self.rules = copy.rules.copy()
        self.positions = copy.positions.copy()
        self.sizes = copy.sizes.copy()
        self.visible = copy.visible.copy()
        self.columns = copy.columns.copy()
        self.missing = copy.missing

struct MathRegion(ImplicitlyCopyable):
    var id: Int
    var bounds: Rect
    var baseline: Float32
    var label: String
    var value: String
    var diagnostic: Bool
    def __init__(out self, id: Int, bounds: Rect, baseline: Float32, label: String, value: String, diagnostic: Bool = False):
        self.id = id
        self.bounds = bounds
        self.baseline = baseline
        self.label = label
        self.value = value
        self.diagnostic = diagnostic

struct MathCaret(ImplicitlyCopyable):
    var position: MathPosition
    var bounds: Rect
    def __init__(out self, position: MathPosition, bounds: Rect):
        self.position = position
        self.bounds = bounds

struct _StructureHit(ImplicitlyCopyable):
    var owner: Int
    var bounds: Rect
    def __init__(out self, owner: Int, bounds: Rect):
        self.owner = owner
        self.bounds = bounds

struct MathSnapshot(ImplicitlyCopyable):
    var _structure_hits: List[_StructureHit]
    var glyphs: List[MathGlyph]
    var rules: List[Rect]
    var regions: List[MathRegion]
    var carets: List[MathCaret]
    var parents: Dict[Int, Int]
    var prescript_bases: Dict[Int, Int]
    var width: Float32
    var height: Float32
    var baseline: Float32
    var generation: Int
    var measured_nodes: Int
    def __init__(out self):
        self.glyphs = List[MathGlyph]()
        self.rules = List[Rect]()
        self._structure_hits = List[_StructureHit]()
        self.regions = List[MathRegion]()
        self.carets = List[MathCaret]()
        self.parents = Dict[Int, Int]()
        self.prescript_bases = Dict[Int, Int]()
        self.width = 0
        self.height = 0
        self.baseline = 0
        self.generation = 0
        self.measured_nodes = 0
    def __init__(out self, *, copy: Self):
        self.glyphs = copy.glyphs.copy()
        self.rules = copy.rules.copy()
        self._structure_hits = copy._structure_hits.copy()
        self.regions = copy.regions.copy()
        self.carets = copy.carets.copy()
        self.parents = copy.parents.copy()
        self.prescript_bases = copy.prescript_bases.copy()
        self.width = copy.width
        self.height = copy.height
        self.baseline = copy.baseline
        self.generation = copy.generation
        self.measured_nodes = copy.measured_nodes
    def bounds(self, id: Int) -> Rect:
        for region in self.regions:
            if region.id == id:
                return region.bounds
        return Rect(0, 0, 1, 24)
    def caret(self, position: MathPosition) -> Rect:
        for stop in self.carets:
            if stop.position.id == position.id and stop.position.offset == position.offset:
                return stop.bounds
        var box = self.bounds(position.id)
        return Rect(box.x + box.width, box.y, 1.5, box.height)
    def structure_at(self, point: Point) -> Int:
        """Prefer the innermost painted decoration. Drag endpoints still use hit()."""
        for i in range(len(self._structure_hits)-1, -1, -1):
            if self._structure_hits[i].bounds.contains(point):
                return self._structure_hits[i].owner
        return -1
    def hit(self, point: Point) -> MathPosition:
        var best = MathPosition()
        var distance: Float32 = 1e30
        for stop in self.carets:
            var r = stop.bounds
            var dx = abs(point.x-r.x)
            var dy = max(Float32(0), max(r.y-point.y, point.y-r.y-r.height))
            var score = dx*dx + dy*dy*4
            if score < distance:
                distance = score
                best = stop.position
        return best
    def vertical(self, position: MathPosition, direction: Int, preferred_x: Float32 = -1) -> MathPosition:
        var from_rect = self.caret(position)
        var x = from_rect.x if preferred_x < 0 else preferred_x
        var best = position
        var score: Float32 = 1e30
        var cy = from_rect.y+from_rect.height/2
        var ancestors=Dict[Int, Bool]()
        var ancestor=position.id
        while ancestor in self.parents:
            ancestor=self.parents.get(ancestor,-1)
            ancestors[ancestor]=True
        for stop in self.carets:
            # An enclosing expression's outside caret is not a neighboring line.
            if stop.position.id in ancestors:
                continue
            var dy = stop.bounds.y+stop.bounds.height/2-cy
            if dy*Float32(direction) > 2:
                var distance = abs(stop.bounds.x-x)*2 + abs(dy)
                if distance < score:
                    score = distance
                    best = stop.position
        return best

struct MathLayout(ImplicitlyCopyable):
    var cache: Dict[String, _Measure]
    var snapshot: MathSnapshot
    var font: MathFont
    var last_text: String
    var last_ids: String
    var last_size: Float32
    var measured: Int
    def __init__(out self):
        self.cache = Dict[String, _Measure]()
        self.snapshot = MathSnapshot()
        self.font = MathFont()
        self.last_text = ""
        self.last_ids = ""
        self.last_size = 0
        self.measured = 0
    def __init__(out self, *, copy: Self):
        self.cache = copy.cache.copy()
        self.snapshot = copy.snapshot
        self.font = copy.font
        self.last_text = copy.last_text
        self.last_ids = copy.last_ids
        self.last_size = copy.last_size
        self.measured = copy.measured
    def _key(self, doc: MathDocument, i: Int, size: Float32) -> String:
        return doc.print_node(i) + "|" + String(size)
    def _text(self, text: String, size: Float32) -> _Measure:
        var b = _Measure()
        b.glyphs = self.font.shape(text, size)
        b.baseline = size*.8
        var descent = size*.2
        for g in b.glyphs:
            b.width = max(b.width, g.x + max(g.advance, self.font.metric(g.id, size, 3)+self.font.metric(g.id,size,4)))
            b.baseline = max(b.baseline, self.font.metric(g.id,size,1)-g.y)
            descent = max(descent,self.font.metric(g.id,size,2)+g.y)
            b.missing = b.missing or g.id == 0
        b.width = max(b.width, size*.4)
        b.height = b.baseline+descent
        for j in range(len(b.glyphs)):
            b.glyphs[j].y += b.baseline
        return b^
    def _append_stretch(self, mut box: _Measure, cp: Int, size: Float32, height: Float32, x: Float32, y: Float32) -> Float32:
        var glyphs = self.font.stretch(cp, size, height)
        var width: Float32 = 0
        for g in glyphs:
            width = max(width,g.advance)
            var item = g
            item.x += x
            item.y += y
            box.glyphs.append(item)
        return width
    def _measure(mut self, doc: MathDocument, i: Int, size: Float32) raises -> _Measure:
        var key = self._key(doc,i,size)
        if key in self.cache:
            return self.cache[key]
        self.measured += 1
        var n = doc.nodes[i]
        var b = _Measure()
        var small = max(Float32(9), size*self.font.constant(MathConstant.SCRIPT_SCALE,size))
        var gap = size*.18
        if n.kind == MathKind.TOKEN or n.kind == MathKind.ERROR:
            var display=n.text if n.text != "" else "□"
            if n.kind==MathKind.ERROR and display.count_codepoints()>160:
                display=String(display[codepoint=0:160])+"… [full literal in Text]"
            b = self._text(display, size)
            b.missing = b.missing or n.kind == MathKind.ERROR
        elif n.kind == MathKind.HOLE:
            b.width=size*.55; b.height=size; b.baseline=size*.8
        else:
            var children = List[_Measure]()
            for j in range(len(n.children)):
                var child_size = size
                if n.kind == MathKind.SCRIPTS and j > 0:
                    child_size = small
                elif n.kind == MathKind.ROOT and j == 0:
                    child_size = small*.8
                elif (n.kind == MathKind.SUM or n.kind == MathKind.INTEGRAL) and j < 3:
                    child_size = small
                b.sizes.append(child_size)
                var visible = doc.slot_exists(i, j)
                b.visible.append(visible)
                if visible:
                    children.append(self._measure(doc,n.children[j],child_size))
                else:
                    children.append(_Measure())
                b.positions.append(Point(0,0))
            if n.kind == MathKind.ROW:
                for c in children:
                    b.baseline=max(b.baseline,c.baseline)
                var descent: Float32 = size*.2
                for j in range(len(children)):
                    var c=children[j]
                    b.positions[j]=Point(b.width,b.baseline-c.baseline)
                    var token=doc.nodes[n.children[j]].text
                    var space=gap if token in "+−-=<>≤≥×*" and token != "" else Float32(0)
                    var ownership_gap: Float32=0
                    var child=doc.nodes[n.children[j]]
                    if j>0 and child.kind==MathKind.SCRIPTS and len(child.children)==ScriptSlot.COUNT:
                        if doc.slot_exists(n.children[j],ScriptSlot.LEFT_SUB) or doc.slot_exists(n.children[j],ScriptSlot.LEFT_SUPER):
                            # Keep a prescript closer to its own base than the preceding sibling.
                            ownership_gap=gap
                    b.positions[j].x += space+ownership_gap
                    b.width += c.width+space*2+ownership_gap
                    descent=max(descent,c.height-c.baseline)
                b.height=b.baseline+descent
                if len(children)==0:
                    b.width=size*.5; b.height=size; b.baseline=size*.8
            elif n.kind == MathKind.FRACTION:
                var a=children[0]; var d=children[1]
                var rule=max(Float32(.7),self.font.constant(MathConstant.FRACTION_RULE,size))
                var above=max(gap,self.font.constant(MathConstant.NUM_GAP,size))
                var below=max(gap,self.font.constant(MathConstant.DEN_GAP,size))
                b.width=max(a.width,d.width)+gap*2
                b.positions[0]=Point((b.width-a.width)/2,0)
                b.rules.append(Rect(0,a.height+above,b.width,rule))
                b.positions[1]=Point((b.width-d.width)/2,a.height+above+rule+below)
                b.height=b.positions[1].y+d.height
                b.baseline=a.height+above+rule/2+self.font.constant(MathConstant.AXIS,size)
            elif n.kind == MathKind.SCRIPTS:
                var base=children[ScriptSlot.BASE]; var sub=children[ScriptSlot.SUB]; var sup=children[ScriptSlot.SUPER]
                var under=children[ScriptSlot.UNDER]; var over=children[ScriptSlot.OVER]
                var left_sub=_Measure(); var left_sup=_Measure()
                var has_left_sub=False; var has_left_sup=False
                if len(children)==ScriptSlot.COUNT:
                    left_sub=children[ScriptSlot.LEFT_SUB]; left_sup=children[ScriptSlot.LEFT_SUPER]
                    has_left_sub=b.visible[ScriptSlot.LEFT_SUB]; has_left_sup=b.visible[ScriptSlot.LEFT_SUPER]
                var above=max(base.baseline-size*.3,max(max(sup.height,left_sup.height)*.65,self.font.constant(MathConstant.SUPER_SHIFT,size)))
                var below=max(base.height-base.baseline-small*.2,max(max(sub.height,left_sub.height)*.45,self.font.constant(MathConstant.SUB_SHIFT,size)))
                var min_gap=self.font.constant(MathConstant.SCRIPT_GAP,size)
                if b.visible[ScriptSlot.SUB] and b.visible[ScriptSlot.SUPER]:
                    below=max(below,-above+sup.height-sup.baseline+min_gap+sub.baseline)
                if has_left_sub and has_left_sup:
                    below=max(below,-above+left_sup.height-left_sup.baseline+min_gap+left_sub.baseline)
                var top=over.height+gap if b.visible[ScriptSlot.OVER] else Float32(0)
                if b.visible[ScriptSlot.SUPER] or has_left_sup:
                    top+=max(Float32(0),above+max(sup.baseline,left_sup.baseline)-base.baseline)
                var base_x=max(Float32(0),(max(over.width,under.width)-base.width)/2)
                var side_gap=size*.06
                if has_left_sub or has_left_sup:
                    base_x=max(base_x,max(left_sub.width,left_sup.width)+side_gap)
                b.positions[ScriptSlot.BASE]=Point(base_x,top)
                var italic: Float32=0
                if len(base.glyphs)>0:
                    italic=self.font.metric(base.glyphs[len(base.glyphs)-1].id,size,5)
                var script_x=base_x+base.width+italic+side_gap
                b.width=base_x+base.width
                b.height=top+base.height
                if b.visible[ScriptSlot.SUPER]:
                    b.positions[ScriptSlot.SUPER]=Point(script_x,top+base.baseline-above-sup.baseline)
                    b.width=max(b.width,script_x+sup.width)
                    b.height=max(b.height,b.positions[ScriptSlot.SUPER].y+sup.height)
                if b.visible[ScriptSlot.SUB]:
                    b.positions[ScriptSlot.SUB]=Point(script_x,top+base.baseline+below-sub.baseline)
                    b.width=max(b.width,script_x+sub.width)
                    b.height=max(b.height,b.positions[ScriptSlot.SUB].y+sub.height)
                if has_left_sup:
                    b.positions[ScriptSlot.LEFT_SUPER]=Point(base_x-side_gap-left_sup.width,top+base.baseline-above-left_sup.baseline)
                    b.height=max(b.height,b.positions[ScriptSlot.LEFT_SUPER].y+left_sup.height)
                if has_left_sub:
                    b.positions[ScriptSlot.LEFT_SUB]=Point(base_x-side_gap-left_sub.width,top+base.baseline+below-left_sub.baseline)
                    b.height=max(b.height,b.positions[ScriptSlot.LEFT_SUB].y+left_sub.height)
                if b.visible[ScriptSlot.OVER]:
                    b.positions[ScriptSlot.OVER]=Point(base_x+(base.width-over.width)/2,0)
                    b.width=max(b.width,b.positions[ScriptSlot.OVER].x+over.width)
                if b.visible[ScriptSlot.UNDER]:
                    b.positions[ScriptSlot.UNDER]=Point(base_x+(base.width-under.width)/2,b.height+gap)
                    b.width=max(b.width,b.positions[ScriptSlot.UNDER].x+under.width)
                    b.height=b.positions[ScriptSlot.UNDER].y+under.height
                b.baseline=top+base.baseline
            elif n.kind == MathKind.ROOT:
                var index=children[0]; var body=children[1]
                var rule=max(Float32(.7),self.font.constant(MathConstant.RADICAL_RULE,size))
                var top=max(index.height*.4,gap)
                var root_gap=max(gap,self.font.constant(MathConstant.RADICAL_GAP,size))
                var radical_width=self._append_stretch(b,0x221a,size,body.height+root_gap+rule,index.width*.6,top)
                b.positions[0]=Point(0,top+body.height*.2)
                b.positions[1]=Point(index.width*.6+radical_width,top+root_gap+rule)
                b.width=b.positions[1].x+body.width+gap
                b.height=b.positions[1].y+body.height
                b.baseline=b.positions[1].y+body.baseline
                b.rules.append(Rect(b.positions[1].x,top,b.width-b.positions[1].x,rule))
            elif n.kind == MathKind.GROUP or n.kind == MathKind.FUNCTION:
                var c=children[0]
                var prefix: Float32=0
                if n.kind == MathKind.FUNCTION:
                    var name=self._text(n.text,size)
                    b.glyphs=name.glyphs.copy()
                    prefix=name.width+gap
                var left=0x28; var right=0x29
                if n.kind == MathKind.GROUP:
                    for cp in n.text.codepoints():
                        left=Int(cp); break
                    for cp in n.extra.codepoints():
                        right=Int(cp); break
                var width=self._append_stretch(b,left,size,c.height+gap*2,prefix,0)
                b.positions[0]=Point(prefix+width+gap,gap)
                var right_width=self._append_stretch(b,right,size,c.height+gap*2,b.positions[0].x+c.width+gap,0)
                b.width=b.positions[0].x+c.width+gap+right_width
                b.height=c.height+gap*2
                b.baseline=c.baseline+gap
                if n.kind == MathKind.FUNCTION:
                    for j in range(len(b.glyphs)):
                        if b.glyphs[j].x<prefix:
                            b.glyphs[j].y += b.baseline-size*.8
            elif n.kind == MathKind.MATRIX:
                var cols=len(doc.nodes[n.children[0]].children)
                for _ in range(cols):
                    b.columns.append(0)
                for row in n.children:
                    for col in range(cols):
                        var c=self._measure(doc,doc.nodes[row].children[col],size)
                        b.columns[col]=max(b.columns[col],c.width)
                var total: Float32=gap*2+max(Float32(2),size*.08)*2
                for w in b.columns:
                    total+=w
                total+=Float32(cols-1)*gap*2
                var y=gap
                for j in range(len(n.children)):
                    var c=children[j]
                    b.positions[j]=Point(size*.5,y)
                    y+=c.height+gap
                b.height=y
                b.baseline=b.height/2+self.font.constant(MathConstant.AXIS,size)
                var left=self._append_stretch(b,0x5b,size,b.height,0,0)
                for j in range(len(b.positions)):
                    b.positions[j].x=left+gap
                var right=self._append_stretch(b,0x5d,size,b.height,left+total,0)
                b.width=left+total+right
            elif n.kind == MathKind.SUM or n.kind == MathKind.INTEGRAL:
                var variable=children[0]; var lower=children[1]; var upper=children[2]; var body=children[3]
                var op_size=size*1.5
                var op=self._text("∑" if n.kind==MathKind.SUM else "∫",op_size)
                var equals=self._text("=",small)
                var left=max(op.width,max(upper.width,lower.width))
                if n.kind==MathKind.SUM:
                    left=max(left,variable.width+equals.width+lower.width+gap*2)
                var op_y=upper.height+gap
                for g in op.glyphs:
                    var glyph=g
                    glyph.x+=(left-op.width)/2
                    glyph.y+=op_y
                    b.glyphs.append(glyph)
                b.positions[2]=Point((left-upper.width)/2,0)
                var bottom=op_y+op.height+gap
                b.positions[1]=Point((left-lower.width)/2,bottom)
                b.positions[3]=Point(left+gap,max(Float32(0),op_y+op.baseline-body.baseline))
                b.width=left+gap+body.width
                b.baseline=b.positions[3].y+body.baseline
                if n.kind==MathKind.SUM:
                    b.positions[0]=Point(0,bottom)
                    b.positions[1]=Point(variable.width+equals.width+gap*2,bottom)
                    for g in equals.glyphs:
                        var glyph=g
                        glyph.x+=variable.width+gap
                        glyph.y+=bottom
                        b.glyphs.append(glyph)
                else:
                    var differential=self._text("d",size)
                    for g in differential.glyphs:
                        var glyph=g
                        glyph.x+=b.width+gap
                        glyph.y+=b.baseline-differential.baseline
                        b.glyphs.append(glyph)
                    b.positions[0]=Point(b.width+gap+differential.width+gap/2,b.baseline-variable.baseline)
                    b.width=b.positions[0].x+variable.width
                b.height=max(bottom+max(variable.height,lower.height),b.positions[3].y+body.height)
        # Contain visible children and real font ink, including negative bearings.
        var min_x: Float32=0
        var min_y: Float32=0
        var max_x=b.width
        var max_y=b.height
        for j in range(len(n.children)):
            if b.visible[j]:
                var child=self.cache[self._key(doc,n.children[j],b.sizes[j])]
                min_x=min(min_x,b.positions[j].x)
                min_y=min(min_y,b.positions[j].y)
                max_x=max(max_x,b.positions[j].x+child.width)
                max_y=max(max_y,b.positions[j].y+child.height)
        for glyph in b.glyphs:
            min_x=min(min_x,glyph.x+self.font.metric(glyph.id,glyph.size,3))
            min_y=min(min_y,glyph.y-self.font.metric(glyph.id,glyph.size,1))
            max_x=max(max_x,glyph.x+self.font.metric(glyph.id,glyph.size,3)+self.font.metric(glyph.id,glyph.size,4))
            max_y=max(max_y,glyph.y+self.font.metric(glyph.id,glyph.size,2))
        if min_x<0 or min_y<0:
            for j in range(len(b.glyphs)):
                b.glyphs[j].x-=min_x; b.glyphs[j].y-=min_y
            for j in range(len(b.positions)):
                b.positions[j].x-=min_x; b.positions[j].y-=min_y
            for j in range(len(b.rules)):
                b.rules[j].x-=min_x; b.rules[j].y-=min_y
            b.baseline-=min_y
        b.width=max_x-min_x; b.height=max_y-min_y
        if n.kind != MathKind.TOKEN and n.kind != MathKind.ERROR and n.kind != MathKind.HOLE:
            # Reserve distinct hit targets for the expression's outside edges.
            var inset=max(Float32(2),size*.08)
            for j in range(len(b.glyphs)):
                b.glyphs[j].x+=inset
            for j in range(len(b.positions)):
                b.positions[j].x+=inset
            for j in range(len(b.rules)):
                b.rules[j].x+=inset
            b.width+=inset*2
        self.cache[key]=b
        return b^

    def _emit_boundaries(mut self, id: Int, x: Float32, y: Float32, width: Float32, height: Float32, baseline: Float32, size: Float32):
        var caret_height=min(height,size)
        var caret_y=y+max(Float32(0),min(height-caret_height,baseline-size*.8))
        self.snapshot.carets.append(MathCaret(MathPosition(id,0),Rect(x,caret_y,1.5,caret_height)))
        self.snapshot.carets.append(MathCaret(MathPosition(id,1),Rect(x+width,caret_y,1.5,caret_height)))

    def _emit(mut self, doc: MathDocument, i: Int, size: Float32, x: Float32, y: Float32, parent_id: Int = -1) raises:
        var n=doc.nodes[i]
        var b=self.cache[self._key(doc,i,size)]
        self.snapshot.parents[n.id]=parent_id
        self.snapshot.regions.append(MathRegion(n.id,Rect(x,y,b.width,b.height),y+b.baseline,role_label(n.kind),n.text,b.missing))
        if n.kind==MathKind.SCRIPTS and len(n.children)==ScriptSlot.COUNT:
            for slot in range(ScriptSlot.LEFT_SUB,ScriptSlot.COUNT):
                if b.visible[slot]:
                    self.snapshot.prescript_bases[doc.nodes[n.children[slot]].id]=doc.nodes[n.children[ScriptSlot.BASE]].id
        for g in b.glyphs:
            var placed=g
            placed.x+=x; placed.y+=y
            self.snapshot.glyphs.append(placed)
            if len(n.children) > 0:
                # Only the owner's own glyphs (delimiters, radical, name, operator).
                # Child text is emitted separately and retains its caret targets.
                var top = self.font.metric(g.id,g.size,1)
                var ink = Rect(placed.x+self.font.metric(g.id,g.size,3), placed.y-top,
                           self.font.metric(g.id,g.size,4), top+self.font.metric(g.id,g.size,2))
                self.snapshot._structure_hits.append(_StructureHit(n.id,ink))
        for rule in b.rules:
            var line = Rect(x+rule.x,y+rule.y,rule.width,rule.height)
            self.snapshot.rules.append(line)
            # Keep thin bars clickable without widening into exterior carets.
            var pad = max(Float32(0), (4-line.height)/2)
            self.snapshot._structure_hits.append(_StructureHit(n.id,Rect(line.x,line.y-pad,line.width,line.height+2*pad)))
        if n.kind==MathKind.ROOT:
            # The radical's ink box can overlap the index or radicand.
            # Reserve both slots through the trailing caret. Nested decorations
            # emitted below still take precedence over these masks.
            for slot in range(2):
                if b.visible[slot]:
                    var child=self.cache[self._key(doc,n.children[slot],b.sizes[slot])]
                    self.snapshot._structure_hits.append(_StructureHit(-1,Rect(
                        x+b.positions[slot].x,y+b.positions[slot].y,child.width+1.5,child.height)))
        if n.kind==MathKind.HOLE:
            self.snapshot.carets.append(MathCaret(MathPosition(n.id,-1),Rect(x,y,1.5,b.height)))
            self.snapshot.carets.append(MathCaret(MathPosition(n.id,0),Rect(x+b.width/2,y,1.5,b.height)))
            self.snapshot.carets.append(MathCaret(MathPosition(n.id,-2),Rect(x+b.width,y,1.5,b.height)))
        elif n.kind==MathKind.TOKEN or n.kind==MathKind.ERROR:
            var offset=0
            while True:
                var caret_x: Float32=0
                if offset>0:
                    var prefix=String(n.text[codepoint=0:offset])
                    var bytes=prefix.byte_length()
                    for glyph in b.glyphs:
                        if glyph.cluster<bytes:
                            caret_x=max(caret_x,glyph.x+glyph.advance)
                self.snapshot.carets.append(MathCaret(MathPosition(n.id,offset),Rect(x+caret_x,y,1.5,b.height)))
                if offset>=n.text.count_codepoints() or (n.kind==MathKind.ERROR and offset>=160):
                    break
                offset=next_text_boundary(n.text,offset)
        else:
            self._emit_boundaries(n.id,x,y,b.width,b.height,b.baseline,size)
        if n.kind==MathKind.MATRIX:
            for row_index in range(len(n.children)):
                var row=n.children[row_index]
                var row_box=self.cache[self._key(doc,row,size)]
                var row_y=y+b.positions[row_index].y
                var row_x=x+b.positions[row_index].x
                var inset=max(Float32(2),size*.08)
                var row_width=inset*2+Float32(len(b.columns)-1)*size*.36
                for width in b.columns:
                    row_width+=width
                self.snapshot.regions.append(MathRegion(doc.nodes[row].id,Rect(row_x,row_y,row_width,row_box.height),row_y+row_box.baseline,"matrix row",""))
                self.snapshot.parents[doc.nodes[row].id]=n.id
                self._emit_boundaries(doc.nodes[row].id,row_x,row_y,row_width,row_box.height,row_box.baseline,size)
                var col_x=row_x+inset
                for col in range(len(b.columns)):
                    var cell=doc.nodes[row].children[col]
                    var cell_box=self.cache[self._key(doc,cell,size)]
                    self._emit(doc,cell,size,col_x+(b.columns[col]-cell_box.width)/2,row_y+row_box.baseline-cell_box.baseline,doc.nodes[row].id)
                    col_x+=b.columns[col]+size*.36
        elif n.kind!=MathKind.TOKEN and n.kind!=MathKind.ERROR and n.kind!=MathKind.HOLE:
            for j in range(len(n.children)):
                if b.visible[j]:
                    self._emit(doc,n.children[j],b.sizes[j],x+b.positions[j].x,y+b.positions[j].y,n.id)
    def publish(mut self, doc: MathDocument, size: Float32 = 32, focused_id: Int = -1) raises:
        var text=doc.text()
        var ids=String("")
        for node in doc.nodes:
            ids+=String(node.id)+","
        if text==self.last_text and ids==self.last_ids and size==self.last_size:
            # Hosted apps may publish before the native math font session opens;
            # do not keep an empty glyph snapshot once the document has text.
            if len(self.snapshot.glyphs) > 0 or text == "":
                self.snapshot.measured_nodes=0
                return
            self.cache.clear()
        if len(self.cache)>40000:
            self.cache.clear()
        self.measured=0
        var b=self._measure(doc,doc.root,size)
        var generation=self.snapshot.generation+1
        self.snapshot=MathSnapshot()
        self.snapshot.width=b.width
        self.snapshot.height=b.height
        self.snapshot.baseline=b.baseline
        self.snapshot.generation=generation
        self._emit(doc,doc.root,size,0,0)
        self.snapshot.measured_nodes=self.measured
        self.last_text=text
        self.last_ids=ids
        self.last_size=size

def role_label(kind: MathKind) -> String:
    if kind==MathKind.FRACTION:
        return "fraction · numerator, denominator"
    if kind==MathKind.ROOT:
        return "radical · index, radicand"
    if kind==MathKind.SCRIPTS:
        return "scripts · base, subscript, superscript, under, over, left subscript, left superscript"
    if kind==MathKind.MATRIX:
        return "matrix · rows and cells"
    if kind==MathKind.SUM:
        return "sum · variable, lower, upper, body"
    if kind==MathKind.INTEGRAL:
        return "integral · variable, lower, upper, body"
    if kind==MathKind.HOLE:
        return "empty slot"
    if kind==MathKind.ERROR:
        return "malformed text · preserved literally"
    if kind==MathKind.TOKEN: return "math token"
    if kind==MathKind.ROW: return "expression row"
    if kind==MathKind.GROUP: return "delimited expression"
    if kind==MathKind.FUNCTION: return "function application"
    return "unsupported math node"
