"""Native math editor component and shared presentation. No backend dependency."""
from std.ffi import external_call
from moxi.host_capabilities import HAS_MATH_TYPESETTING
from moxi import ColumnView, Rect
from moxi.component import Component
from moxi.geometry import Point
from moxi.event import Event, DRAG_BEGIN_KIND, DRAG_UPDATE_KIND, DROP_KIND, POINTER_CANCEL_KIND, KEY_DOWN_KIND, TEXT_INPUT_KIND, POINTER_DOWN_KIND, POINTER_MOVE_KIND, POINTER_UP_KIND, SCROLL_KIND, COMPOSITION_UPDATE_KIND, COMPOSITION_END_KIND, KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN, KEY_HOME, KEY_END, KEY_BACKSPACE, KEY_DELETE, KEY_ESCAPE, MOD_COMMAND, MOD_SHIFT, MOD_OPTION
from moxi.style import Color, default_surface_style, default_label_style, default_text_input_style
from .editor import MathEditorState, MathPosition, MathCommand, symbol_for
from .commands import MathKeymap
from moxi.controls_text import TextInputState
from .layout import MathLayout, MathSnapshot
from .model import MathKind, ScriptSlot
from .input import MathDeleteHold, MATH_INPUT_CLIENT

comptime FRAGMENT_TYPE = "org.moxi.math.fragment.v1"
comptime FRAGMENT_PREFIX = "moxi-math/1\n"
comptime MAX_PASTE_BYTES = 1048576

comptime MATH_CANVAS = 500
comptime MATH_SOURCE = 501
comptime MATH_SEARCH = 502
comptime MATH_SYMBOL_BASE = 600
comptime MATH_COMMAND_BASE = 1000
comptime MATH_SAVE = 2000
comptime MATH_OPEN = 2001
comptime MATH_EXPAND = 2002
comptime MATH_DIFFERENTIATE = 2003
comptime MATH_APPLY = 2004
comptime MATH_CANCEL = 2005
comptime MATH_RESULT = 2006
comptime MATH_SCRATCH = 2007
comptime MATH_MAIN = 2008
comptime MATH_ZOOM_IN = 2009
comptime MATH_ZOOM_OUT = 2010
comptime MATH_EVALUATE = 2011
comptime MATH_SUBSTITUTE = 2012
comptime MATH_SCRIPTS_MENU = 2013

@fieldwise_init
struct MathToolPanel(ImplicitlyCopyable):
    var id: Int
    comptime CLOSED = Self(-1)
    comptime INSERT = Self(2100)
    comptime STRUCTURE = Self(2101)
    comptime SYMBOLS = Self(2102)
    comptime DOCUMENT = Self(2103)
    comptime COMPUTE = Self(2104)

comptime MATH_IDLE_BACKEND = "Computation is optional · editing remains available without it"

struct _MathInputTarget(ImplicitlyCopyable):
    """A queued marked range belongs to one revision and directed selection."""
    var revision: Int
    var caret: MathPosition
    var anchor: MathPosition
    var selected: Int
    var symbol_entry: Bool

    def __init__(out self, state: MathEditorState):
        self.revision = state.document.revision
        self.caret = state.caret
        self.anchor = state.selection_anchor
        self.selected = state.selected
        self.symbol_entry = state.symbol_entry

    def matches(self, state: MathEditorState) -> Bool:
        return (
            state.focused and not state.text_mode
            and self.revision == state.document.revision
            and self.caret.id == state.caret.id and self.caret.offset == state.caret.offset
            and self.anchor.id == state.selection_anchor.id and self.anchor.offset == state.selection_anchor.offset
            and self.selected == state.selected and self.symbol_entry == state.symbol_entry
        )


struct MathEditor(Component):
    var keymap: MathKeymap
    var search: TextInputState
    var state: MathEditorState
    var layout: MathLayout
    var title: String
    var viewport: Rect
    var zoom: Float32
    var scroll_x: Float32
    var preferred_x: Float32
    var pointer_down: Bool
    var delete_hold: MathDeleteHold
    var backend_status: String
    var pending_action: Int
    var scripts_menu_open: Bool
    var panel: MathToolPanel
    var block_label: String
    var workbench_controls: Bool
    var last_caret_id: Int
    var last_caret_offset: Int
    var last_revision: Int
    def __init__(out self, text: String = "?") raises:
        self.keymap=MathKeymap()
        self.search=TextInputState("")
        self.state=MathEditorState(text)
        self.layout=MathLayout()
        self.title="Formula Editor"
        self.viewport=Rect(20,220,1060,310)
        self.zoom=1
        self.scroll_x=0
        self.preferred_x = -1
        self.pointer_down=False
        self.delete_hold=MathDeleteHold()
        self.backend_status=MATH_IDLE_BACKEND
        self.pending_action = -1
        self.scripts_menu_open=False
        self.panel = MathToolPanel.CLOSED
        self.block_label = "Expression"
        self.workbench_controls=False
        self.last_caret_id = -1
        self.last_caret_offset = -1
        self.last_revision = -1
        comptime if HAS_MATH_TYPESETTING:
            self.layout.publish(self.state.document)
    def __init__(out self, *, copy: Self):
        self.keymap=copy.keymap
        self.search=copy.search
        self.state=copy.state
        self.layout=copy.layout
        self.title=copy.title
        self.viewport=copy.viewport
        self.zoom=copy.zoom
        self.scroll_x=copy.scroll_x
        self.preferred_x=copy.preferred_x
        self.pointer_down=copy.pointer_down
        self.delete_hold=copy.delete_hold
        self.backend_status=copy.backend_status
        self.pending_action=copy.pending_action
        self.scripts_menu_open=copy.scripts_menu_open
        self.panel = copy.panel
        self.block_label = copy.block_label
        self.workbench_controls=copy.workbench_controls
        self.last_caret_id=copy.last_caret_id
        self.last_caret_offset=copy.last_caret_offset
        self.last_revision=copy.last_revision
    def build(self, bounds: Rect) -> ColumnView:
        var view = ColumnView(bounds, 18, 6)
        view.set_surface_style(default_surface_style())
        var heading = default_label_style()
        heading.font_size = 26
        var small = default_label_style()
        small.font_size = 14
        view.add_label_styled(1, self.title, 36, heading)
        var compact = bounds.width < 560
        var toolbar = view.add_grid(2, 74, 3, 0, 6) if compact else view.add_row(2, 0, 36, 0, 6)
        var panels = [MathToolPanel.INSERT, MathToolPanel.STRUCTURE, MathToolPanel.SYMBOLS, MathToolPanel.DOCUMENT, MathToolPanel.COMPUTE]
        var titles: List[String] = ["Insert", "Structure", "Symbols", "Document", "Compute"]
        for i in range(len(panels)):
            var id = panels[i].id
            if id == MathToolPanel.COMPUTE.id and not self.workbench_controls:
                continue
            view.add_button_to(toolbar, id, titles[i], 34)
            if bounds.width >= 680:
                view.set_fixed_width(id, 98)
            view.set_expanded(id, self.panel.id == id)
            view.set_selected(id, self.panel.id == id)
            view.set_accessibility_value(id, "Open" if self.panel.id == id else "Closed")
        var mode_id = MATH_COMMAND_BASE + MathCommand.TEXT.value
        view.add_button_to(toolbar, mode_id, "Edit in 2D" if self.state.text_mode else "Edit as text", 34)
        if bounds.width >= 680:
            view.set_fixed_width(mode_id, 118)
        var panel_height: Float32 = 0
        var cols = 2 if compact else 3 if bounds.width < 900 else 5
        if self.panel.id == MathToolPanel.INSERT.id or self.panel.id == MathToolPanel.STRUCTURE.id:
            var commands: List[MathCommand] = [MathCommand.FRACTION, MathCommand.ROOT, MathCommand.SUPER, MathCommand.SUB, MathCommand.GROUP, MathCommand.FUNCTION, MathCommand.MATRIX, MathCommand.SUM, MathCommand.INTEGRAL]
            var labels: List[String] = ["Fraction", "Root", "Superscript", "Subscript", "Group ( )", "Function sin( )", "Matrix", "Sum", "Integral"]
            if self.panel.id == MathToolPanel.STRUCTURE.id:
                commands = [MathCommand.COMPLEMENT, MathCommand.ADD_COMPLEMENT, MathCommand.OVER, MathCommand.UNDER, MathCommand.ADD_ROW, MathCommand.ADD_COLUMN, MathCommand.REMOVE_ROW, MathCommand.REMOVE_COLUMN, MathCommand.UNWRAP, MathCommand.EXIT]
                labels = ["Pair", "Add pair", "Over", "Under", "Add row", "Add column", "Remove row", "Remove column", "Unwrap", "Leave slot"]
            var inserting = self.panel.id == MathToolPanel.INSERT.id
            var button_count = len(commands) + Int(inserting)
            panel_height = Float32((button_count + cols - 1) // cols) * 38
            var grid = view.add_grid(3, panel_height - 6, cols, 0, 6)
            for i in range(len(commands)):
                view.add_button_to(grid, MATH_COMMAND_BASE + commands[i].value, labels[i] + " " + self.keymap.hint(commands[i]), 32)
            if inserting:
                view.add_button_to(grid, MATH_SCRIPTS_MENU, "Scripts ▴" if self.scripts_menu_open else "Scripts ▾", 32)
                view.set_expanded(MATH_SCRIPTS_MENU, self.scripts_menu_open)
                if self.scripts_menu_open:
                    var scripts = view.add_row(5, 0, 32, 0, 6)
                    view.add_button_to(scripts, MATH_COMMAND_BASE + MathCommand.LEFT_SUB.value, "Left subscript", 32)
                    view.add_button_to(scripts, MATH_COMMAND_BASE + MathCommand.LEFT_SUPER.value, "Left superscript", 32)
                    panel_height += 38
        elif self.panel.id == MathToolPanel.SYMBOLS.id:
            view.add_label_styled(5, "Find a symbol by name", 22, small)
            view.add_text_input_selection(MATH_SEARCH, self.search.text, 32, default_text_input_style(), self.search.cursor, self.search.anchor)
            view.set_accessibility_label(MATH_SEARCH, "Find a symbol")
            var names: List[String] = ["alpha", "beta", "gamma", "delta", "theta", "pi", "infinity", "times", "le", "ge"]
            var matches = List[Int]()
            for i in range(len(names)):
                if self.search.text == "" or names[i].find(self.search.text) >= 0:
                    matches.append(i)
            panel_height = 66
            if len(matches) > 0:
                var rows = (len(matches) + cols - 1) // cols
                var grid = view.add_grid(9, Float32(rows * 38 - 6), cols, 0, 6)
                panel_height += Float32(rows * 38)
                for i in matches:
                    view.add_button_to(grid, MATH_SYMBOL_BASE + i, symbol_for(names[i]) + "  " + names[i], 32)
            else:
                view.add_label_styled(9, "No matching symbols", 26, small)
                panel_height += 32
        elif self.panel.id == MathToolPanel.DOCUMENT.id or self.panel.id == MathToolPanel.COMPUTE.id:
            var ids = List[Int]()
            var labels = List[String]()
            if self.panel.id == MathToolPanel.COMPUTE.id:
                ids = [MATH_EVALUATE, MATH_EXPAND, MATH_DIFFERENTIATE, MATH_SUBSTITUTE, MATH_APPLY, MATH_CANCEL]
                labels = ["Evaluate", "Expand selection", "Differentiate / x", "x → Scratch", "Apply result", "Cancel worker"]
            else:
                if self.workbench_controls:
                    ids = [MATH_MAIN, MATH_SCRATCH, MATH_RESULT]
                    labels = ["Expression", "Scratch", "Result"]
                ids.extend([MATH_SAVE, MATH_OPEN, MATH_ZOOM_OUT, MATH_ZOOM_IN, MATH_COMMAND_BASE + MathCommand.UNDO.value, MATH_COMMAND_BASE + MathCommand.REDO.value])
                labels.extend(["Save", "Reopen", "Zoom out", "Zoom in", "Undo " + self.keymap.hint(MathCommand.UNDO), "Redo " + self.keymap.hint(MathCommand.REDO)])
            panel_height = Float32((len(ids) + cols - 1) // cols) * 38
            var grid = view.add_grid(4, panel_height - 6, cols, 0, 6)
            for i in range(len(ids)):
                view.add_button_to(grid, ids[i], labels[i], 32)

        var caption = small
        caption.text = Color(0.60, 0.80, 0.98, 1.0)
        view.add_label_styled(10, self.block_label + "   ·   " + ("Text editing" if self.state.text_mode else "2D editing"), 24, caption)
        var source = self.state.source.text if self.state.text_mode else self.state.document.text()
        var show_backend = self.workbench_controls and (self.panel.id == MathToolPanel.COMPUTE.id or self.backend_status != MATH_IDLE_BACKEND)
        var footer: Float32 = 28 if show_backend else 0
        view.add_canvas(MATH_CANVAS, "", max(Float32(60), bounds.height - 272 - panel_height - footer - Float32(38 if compact else 0)))
        view.add_label_styled(11, "Source notation", 20, caption)
        view.add_text_input_selection(MATH_SOURCE, source, 38, default_text_input_style(), self.state.source.cursor, self.state.source.anchor)
        view.set_accessibility_label(MATH_SOURCE, "Source notation")
        view.add_label_styled(7, self.state.status, 24, small)
        if show_backend:
            view.add_label_styled(8, self.backend_status, 22, small)
        view.set_clip_to_bounds()
        return view^
    def update(mut self, event: Event, view: ColumnView) -> Bool:
        try:
            if event.kind==POINTER_DOWN_KIND and (event.target==MATH_SEARCH or event.target==MATH_SOURCE):
                self.scripts_menu_open=False
            if event.target==MATH_SEARCH:
                if event.kind==POINTER_DOWN_KIND:
                    self.withdraw_math_input()
                    self.state.focused=False
                    return True
                if event.kind==TEXT_INPUT_KIND:
                    if event.replacement_start>=0:
                        return self.search.replace_text_range(event.text,event.replacement_start,event.replacement_end)
                    return self.search.insert_text(event.text)
                if event.kind==KEY_DOWN_KIND:
                    return self.search.handle_key(event.key,event.modifiers)
            if event.is_activation():
                if event.target==MATH_SCRIPTS_MENU:
                    self.sync_source_selection()
                    self.scripts_menu_open=not self.scripts_menu_open
                    return True
                self.scripts_menu_open=False
                if MathToolPanel.INSERT.id <= event.target <= MathToolPanel.COMPUTE.id:
                    self.panel = MathToolPanel.CLOSED if self.panel.id == event.target else MathToolPanel(event.target)
                    return True
                if event.target>=MATH_SYMBOL_BASE and event.target<MATH_SYMBOL_BASE+10:
                    var names: List[String]=["alpha","beta","gamma","delta","theta","pi","infinity","times","le","ge"]
                    self.state.focused=True
                    self.panel = MathToolPanel.CLOSED
                    var before = _MathInputTarget(self.state)
                    self.state.insert(symbol_for(names[event.target-MATH_SYMBOL_BASE]))
                    self._reconcile_math_input(before)
                    return True
                if event.target>=MATH_COMMAND_BASE+1 and event.target<=MATH_COMMAND_BASE+MathCommand.LEFT_SUPER.value:
                    self.sync_source_selection()
                    self.state.focused=True
                    self.panel = MathToolPanel.CLOSED
                    var command = MathCommand(event.target-MATH_COMMAND_BASE)
                    self._editor_command(command)
                    return True
                if event.target>=MATH_SAVE and event.target<=MATH_SUBSTITUTE:
                    self.state.focused=True
                    self.panel = MathToolPanel.CLOSED
                    self.pending_action=event.target
                    return True
            if event.target==MATH_SOURCE and event.kind==POINTER_DOWN_KIND:
                if not self.state.text_mode:
                    self._editor_command(MathCommand.TEXT)
                if self.state.document.nodes[self.state.document.root].kind!=MathKind.HOLE:
                    external_call["moxi_math_source_click",NoneType](event.position.x,event.position.y)
                self.state.focused=True
                return True
            if self.state.text_mode and event.target==MATH_SOURCE:
                if event.kind==COMPOSITION_UPDATE_KIND:
                    self.state.source.set_composition(event.text,event.selection_start,event.selection_end)
                    return True
                if event.kind==COMPOSITION_END_KIND:
                    self.state.source.clear_composition()
                    return True
                if event.kind==KEY_DOWN_KIND:
                    if event.modifiers & MOD_COMMAND and event.key==122:
                        self._editor_command(MathCommand.REDO if event.modifiers & MOD_SHIFT else MathCommand.UNDO)
                        return True
                    var before=self.state.source
                    var changed=self.state.source.handle_key(event.key,event.modifiers)
                    if before.text!=self.state.source.text:
                        var after=self.state.source
                        self.state.source=before
                        self.state.begin()
                        self.state.source=after
                        self.state.parse_source()
                        self.state.commit()
                    return changed
            if event.kind==TEXT_INPUT_KIND and self.state.text_mode and event.target==MATH_SOURCE:
                self.state.begin()
                if event.replacement_start>=0:
                    _ = self.state.source.replace_text_range(event.text,event.replacement_start,event.replacement_end)
                else:
                    _ = self.state.source.insert_text(event.text)
                self.state.parse_source()
                self.state.commit()
                return True
        except e:
            self.state.status=String(e)
            return True
        return False
    def local_point(self, point: Point) -> Point:
        return Point((point.x-self.viewport.x-16+self.scroll_x)/self.zoom,(point.y-self.viewport.y-16)/self.zoom)
    def route(mut self, event: Event) raises -> Bool:
        """Call before outer App dispatch; errors preserve the committed document."""
        try:
            var dragging = self.pointer_down and (
                event.kind == POINTER_MOVE_KIND or event.kind == DRAG_BEGIN_KIND
                or event.kind == DRAG_UPDATE_KIND or event.kind == DROP_KIND
                or event.kind == POINTER_UP_KIND
            )
            # Later marks in the same FIFO belong after this key. A window
            # shortcut, by contrast, can overtake a queued replacement.
            var window_key = event.kind == KEY_DOWN_KIND and event.target != MATH_INPUT_CLIENT
            var native_edit = event.target == MATH_INPUT_CLIENT or event.kind == TEXT_INPUT_KIND
            if self.state.focused and not self.state.text_mode and (window_key or dragging or native_edit):
                var before = _MathInputTarget(self.state)
                var handled = self._route(event)
                if window_key or dragging:
                    self._reconcile_math_input(before)
                elif (
                    before.caret.id != self.state.caret.id
                    or before.revision != self.state.document.revision
                    or before.symbol_entry != self.state.symbol_entry
                    or self.state.text_mode or not self.state.focused
                ):
                    # Ranges refer to the published leaf, independent of a FIFO
                    # selection change within it. Implicit typing still belongs
                    # at the caret reached by the preceding FIFO events.
                    external_call["moxi_math_discard_addressed_input", NoneType]()
                return handled
            return self._route(event)
        except e:
            self.state.status=String(e)
            return True
    def _editor_command(mut self, command: MathCommand) raises:
        if self.state.text_mode:
            self.state.command(command)
            return
        var before = _MathInputTarget(self.state)
        self.state.command(command)
        self._reconcile_math_input(before)

    def _reconcile_math_input(mut self, before: _MathInputTarget):
        if not before.matches(self.state):
            self.withdraw_math_input()
            if self.state.focused and not self.state.text_mode:
                _publish_math_input(self.layout.snapshot, self.state)

    def withdraw_math_input(mut self):
        """Retire 2D preedit before a different owner can reuse this snapshot."""
        self.state.composition = ""
        var empty = String("")
        external_call["moxi_math_input_state", NoneType](
            empty.as_c_string_span().ptr(), Int32(0), Int32(0), Int32(0),
            Float32(0), Float32(0), Float32(0), Float32(0),
        )

    def sync_source_selection(mut self):
        if self.state.text_mode and self.state.focused:
            var source=self.state.source.text.as_c_string_span()
            var start=Int(external_call["moxi_math_source_endpoint",Int32](source.ptr(),Int32(0)))
            var end=Int(external_call["moxi_math_source_endpoint",Int32](source.ptr(),Int32(1)))
            if start>=0 and end>=start and (start!=self.state.source.selection_start() or end!=self.state.source.selection_end()):
                self.state.source.anchor=start if start!=end else -1
                self.state.source.cursor=end

    def _route(mut self, event: Event) raises -> Bool:
        if event.kind==POINTER_DOWN_KIND or event.kind==TEXT_INPUT_KIND or event.kind==COMPOSITION_UPDATE_KIND or (event.kind==KEY_DOWN_KIND and event.key!=KEY_BACKSPACE and event.key!=KEY_DELETE):
            self.delete_hold.stop()
        if event.kind==POINTER_DOWN_KIND:
            self.sync_source_selection()
        if self.scripts_menu_open and event.kind==KEY_DOWN_KIND and event.key==KEY_ESCAPE:
            self.scripts_menu_open=False
            return True
        if event.kind==POINTER_DOWN_KIND and self.viewport.contains(event.position):
            self.scripts_menu_open=False
            # The first mark may still be queued when the pointer moves the caret.
            self.withdraw_math_input()
            self.state.focused=True
            if self.state.text_mode:
                self._editor_command(MathCommand.TEXT)
            var point=self.local_point(event.position)
            var owner=-1
            if (event.modifiers & MOD_SHIFT)==0:
                var id=self.layout.snapshot.structure_at(point)
                if id>=0:
                    owner=self.state.document.find_id(id)
            if event.modifiers & MOD_OPTION and self.state.selected>=0:
                self.state.begin_drag()
            elif owner>=0:
                self.state.select(owner)
            else:
                self.state.set_caret(self.layout.snapshot.hit(point),(event.modifiers & MOD_SHIFT)!=0)
            _publish_math_input(self.layout.snapshot, self.state)
            self.pointer_down=True
            self.preferred_x = -1
            return True
        if event.kind==POINTER_DOWN_KIND and self.state.text_mode:
            self.state.focused=False
        if self.pointer_down:
            if event.kind==POINTER_CANCEL_KIND:
                self.pointer_down=False
                self.state.drag_id = -1
                self.state.drag_target = -1
                return True
            if event.kind==DRAG_BEGIN_KIND or event.kind==DRAG_UPDATE_KIND or event.kind==DROP_KIND or event.kind==POINTER_MOVE_KIND:
                var position=self.layout.snapshot.hit(self.local_point(event.position))
                if self.state.drag_id>=0:
                    self.state.drag_target=position.id if self.viewport.contains(event.position) else -1
                else:
                    self.state.set_caret(position,True)
                if event.kind!=DROP_KIND:
                    return True
            if event.kind==POINTER_UP_KIND or event.kind==DROP_KIND:
                self.pointer_down=False
                if self.state.drag_id>=0:
                    _ = self.state.drop()
                return True
        if event.kind==SCROLL_KIND and self.viewport.contains(event.position):
            self.scroll_x=max(Float32(0),min(self.layout.snapshot.width*self.zoom-self.viewport.width+32,self.scroll_x+event.scroll_delta.x+event.scroll_delta.y))
            return True
        if not self.state.focused or self.state.text_mode:
            return False
        if event.kind==COMPOSITION_UPDATE_KIND:
            self.state.composition=event.text
            return True
        if event.kind==COMPOSITION_END_KIND:
            self.state.composition=""
            return True
        if event.kind==TEXT_INPUT_KIND and not self.state.text_mode:
            self.state.composition=""
            var kind = self.state.document.nodes[self.state.index()].kind
            # An explicit range addresses the published leaf. The selection
            # governs implicit insertion; retain it in the Undo snapshot below.
            if event.replacement_start>=0 and not self.state.symbol_entry and (kind==MathKind.TOKEN or kind==MathKind.ERROR):
                self.state._validate_insert(event.text)
                var i=self.state.index()
                var text=TextInputState(self.state.document.nodes[i].text)
                if text.replace_text_range(event.text,event.replacement_start,event.replacement_end):
                    self.state.begin()
                    if text.text == "":
                        self.state._erase_text(i, 0, self.state.document.nodes[i].text.count_codepoints())
                    else:
                        self.state.document.nodes[i].text=text.text
                        self.state.clear_selection()
                        self.state.caret.offset=text.cursor
                    self.state.commit()
            else:
                self.state.insert(event.text)
            self.preferred_x = -1
            return True
        if event.kind!=KEY_DOWN_KIND:
            return False
        if event.key==KEY_ESCAPE:
            self.state.escape()
            return True
        if self.state.composition!="":
            return False
        # Keep the pending abbreviation attached to its original selection.
        # Escape and text input are handled above, deletion edits the buffer.
        if self.state.symbol_entry:
            if event.key==KEY_BACKSPACE or event.key==KEY_DELETE:
                self.delete_hold.delete(self.state,event.key,event.key_repeat)
            return True
        var command=self.keymap.resolve(event.key,event.modifiers)
        if command.value!=0:
            self.state.command(command)
            return True
        if event.modifiers & MOD_COMMAND:
            if event.key==97:
                self.state.select(self.state.document.root)
                return True
            if event.key==99 or event.key==120:
                var text=self.state.copy_text()
                var ptr=text.as_c_string_span()
                var fragment=String(FRAGMENT_PREFIX, self.state.copy_fragment_text())
                var format = String(FRAGMENT_TYPE)
                var fragment_ptr=fragment.as_c_string_span()
                external_call["moxi_math_clipboard", NoneType](ptr.ptr(),format.as_c_string_span().ptr(),fragment_ptr.ptr())
                if event.key==120:
                    if not self.state.has_range_selection():
                        self.state.select(self.state.target())
                    self.state.delete()
                return True
            if event.key==118:
                var format = String(FRAGMENT_TYPE)
                var prefix = String(FRAGMENT_PREFIX)
                var count=Int(external_call["moxi_math_paste_begin",Int32](format.as_c_string_span().ptr(),prefix.as_c_string_span().ptr(),Int32(MAX_PASTE_BYTES)))
                if count<0:
                    raise Error("Clipboard exceeds the 1 MiB math text limit")
                var text=String("")
                for i in range(count):
                    text+=chr(Int(external_call["moxi_math_paste_codepoint",Int32](Int32(i))))
                self.state.paste(text)
                return True
        if event.key==KEY_BACKSPACE or event.key==KEY_DELETE:
            self.delete_hold.delete(self.state,event.key,event.key_repeat)
            return True
        if event.key==KEY_LEFT or event.key==KEY_RIGHT:
            self.state.horizontal(-1 if event.key==KEY_LEFT else 1,(event.modifiers & MOD_SHIFT)!=0)
            self.preferred_x = -1
            return True
        if event.key==KEY_UP or event.key==KEY_DOWN:
            if self.preferred_x<0:
                self.preferred_x=self.layout.snapshot.caret(self.state.caret).x
            var next=self.layout.snapshot.vertical(self.state.caret,-1 if event.key==KEY_UP else 1,self.preferred_x)
            self.state.set_caret(next,(event.modifiers & MOD_SHIFT)!=0)
            return True
        if event.key==KEY_HOME or event.key==KEY_END:
            self.state.set_caret(self.state.edge_position(event.key==KEY_END),(event.modifiers & MOD_SHIFT)!=0)
            self.preferred_x = -1
            return True
        return False
    def prepare(mut self, view: ColumnView) raises:
        self.viewport=view.bounds_for(MATH_CANVAS)
        self.layout.publish(self.state.document,32,self.state.caret.id if self.state.focused and not self.state.text_mode else -1)
        var caret=self.layout.snapshot.caret(self.state.caret)
        var x=caret.x*self.zoom-self.scroll_x
        var moved=self.state.caret.id!=self.last_caret_id or self.state.caret.offset!=self.last_caret_offset or self.state.document.revision!=self.last_revision
        if moved and x<0:
            self.scroll_x=max(Float32(0),caret.x*self.zoom-8)
        elif moved and x>self.viewport.width-40:
            self.scroll_x=caret.x*self.zoom-self.viewport.width+40
        self.last_caret_id=self.state.caret.id
        self.last_caret_offset=self.state.caret.offset
        self.last_revision=self.state.document.revision
        self.scroll_x=max(Float32(0),min(self.scroll_x,max(Float32(0),self.layout.snapshot.width*self.zoom-self.viewport.width+40)))
    def begin_presentation(self):
        """Draw the editor before any read-only notation sharing its native scene."""
        external_call["moxi_math_keymap_begin",NoneType]()
        for key in String("acvx").codepoints():
            external_call["moxi_math_keymap_add", NoneType](Int32(ord(String(key))), Int32(MOD_COMMAND))
        for binding in self.keymap.bindings:
            external_call["moxi_math_keymap_add",NoneType](Int32(binding.key),Int32(binding.modifiers))
        begin_math_scene(
            self.viewport,
            self.zoom,
            self.scroll_x,
            self.layout.snapshot.width,
            self.layout.snapshot.height,
        )
        draw_math_content(self.layout.snapshot, self.state)

    def end_presentation(self):
        end_math_scene(self.layout.snapshot, self.state)

    def present(self):
        self.begin_presentation()
        self.end_presentation()

def _item(kind: Int, glyph: Int, x: Float32, y: Float32, width: Float32, height: Float32, tone: Int = 0):
    external_call["moxi_math_scene_item",NoneType](Int32(kind),Int32(glyph),x,y,width,height,Int32(tone))

def prescript_base(snapshot: MathSnapshot, caret: MathPosition) -> Int:
    """Find the owner of the nearest enclosing left script."""
    var id=caret.id
    while id>=0:
        if id in snapshot.prescript_bases:
            return snapshot.prescript_bases.get(id,-1)
        id=snapshot.parents.get(id,-1)
    return -1

def _highlight_node(snapshot: MathSnapshot, state: MathEditorState, id: Int):
    var bounds=snapshot.bounds(id)
    _item(1,0,bounds.x,bounds.y,bounds.width,bounds.height,1)
    var index=state.document.find_id(id)
    if index>=0 and state.document.nodes[index].kind==MathKind.SCRIPTS:
        if state.document.slot_exists(index,ScriptSlot.LEFT_SUB) or state.document.slot_exists(index,ScriptSlot.LEFT_SUPER):
            _item(2,0,bounds.x,bounds.y,bounds.width,bounds.height,3)

def begin_math_scene(
    viewport: Rect,
    zoom: Float32 = 1,
    scroll_x: Float32 = 0,
    content_width: Float32 = 0,
    content_height: Float32 = 0,
):
    var ox = viewport.x + 16.0 - scroll_x
    var oy = viewport.y + 16.0
    if content_width > 0.0:
        ox = viewport.x + max(Float32(0.0), (viewport.width - content_width * zoom) / 2.0) - scroll_x
    if content_height > 0.0:
        oy = viewport.y + max(
            Float32(0.0), (viewport.height - content_height * zoom) / 2.0,
        )
    external_call["moxi_math_scene_begin", NoneType](
        viewport.x, viewport.y, viewport.width, viewport.height, ox, oy, zoom,
    )

def _publish_math_input(snapshot: MathSnapshot, state: MathEditorState):
    var caret=snapshot.caret(state.caret)
    var node=state.document.nodes[state.index()]
    var token=node.kind==MathKind.TOKEN or node.kind==MathKind.ERROR
    var leaf=node.text if token else String("")
    var leaf_ptr=leaf.as_c_string_span()
    external_call["moxi_math_input_state",NoneType](leaf_ptr.ptr(),Int32(state.selection_start() if token else 0),Int32(state.selection_end() if token else 0),Int32(state.focused and not state.text_mode),caret.x,caret.y,caret.width,caret.height)


def end_math_scene(snapshot: MathSnapshot, state: MathEditorState):
    _publish_math_input(snapshot, state)
    external_call["moxi_math_scene_end",NoneType]()
    external_call["moxi_math_track_source_selection",NoneType](Int32(state.focused and state.text_mode))

def _emit_readonly_math_items(snapshot: MathSnapshot):
    """Glyphs and rules for the active scene region (no extra scene_region push)."""
    for glyph in snapshot.glyphs:
        _item(0, glyph.id, glyph.x, glyph.y, 0, glyph.size, 0)
    for rule in snapshot.rules:
        _item(1, 0, rule.x, rule.y, rule.width, rule.height)


def draw_math_readonly(snapshot: MathSnapshot, viewport: Rect, zoom: Float32, scroll_x: Float32, a11y_label: String, a11y_value: String):
    if viewport.width <= 0 or viewport.height <= 0:
        return
    external_call["moxi_math_scene_region",NoneType](viewport.x,viewport.y,viewport.width,viewport.height,viewport.x+max(Float32(0),(viewport.width-snapshot.width*zoom)/2)-scroll_x,viewport.y+max(Float32(0),(viewport.height-snapshot.height*zoom)/2),zoom,Int32(0))
    _emit_readonly_math_items(snapshot)
    var summary=a11y_value if a11y_value != "" else a11y_label
    var label_copy = a11y_label
    var summary_copy = summary
    var label_ptr=label_copy.as_c_string_span()
    var value_ptr=summary_copy.as_c_string_span()
    var width=max(Float32(1), snapshot.width)
    var height=max(Float32(1), snapshot.height if snapshot.height > 0 else Float32(24))
    external_call["moxi_math_semantic",NoneType](label_ptr.ptr(),value_ptr.ptr(),Float32(0),Float32(0),width,height)

def draw_math_content(snapshot: MathSnapshot, state: MathEditorState):
    if state.focused and not state.text_mode and len(snapshot.prescript_bases)>0:
        var base=prescript_base(snapshot,state.caret)
        if base>=0 and (not state.has_range_selection() or base==prescript_base(snapshot,state.selection_anchor)):
            var bounds=snapshot.bounds(base)
            _item(1,0,bounds.x,bounds.y,bounds.width,bounds.height,4)
    if state.selected>=0:
        _highlight_node(snapshot,state,state.selected)
    elif state.has_range_selection():
        for span in state.range_spans():
            if span.whole:
                _highlight_node(snapshot,state,span.id)
            else:
                var anchor=snapshot.caret(MathPosition(span.id,span.start))
                var end=snapshot.caret(MathPosition(span.id,span.end))
                _item(1,0,min(anchor.x,end.x),end.y,abs(end.x-anchor.x),end.height,1)
    for region in snapshot.regions:
        if region.label=="empty slot" or region.diagnostic:
            _item(2,0,region.bounds.x,region.bounds.y,region.bounds.width,region.bounds.height,2 if region.diagnostic else 3)
        var label=region.label
        var value=region.value
        if region.id==state.caret.id:
            label+=" · focused"
        if region.id==state.selected:
            label+=" · selected"
        var label_ptr=label.as_c_string_span()
        var value_ptr=value.as_c_string_span()
        external_call["moxi_math_semantic",NoneType](label_ptr.ptr(),value_ptr.ptr(),region.bounds.x,region.bounds.y,region.bounds.width,region.bounds.height)
    for glyph in snapshot.glyphs:
        _item(0,glyph.id,glyph.x,glyph.y,0,glyph.size,2 if glyph.id==0 else 0)
    for rule in snapshot.rules:
        _item(1,0,rule.x,rule.y,rule.width,rule.height)
    if state.focused and not state.text_mode and (state.selected < 0 or state.has_range_selection()):
        var caret=snapshot.caret(state.caret)
        _item(1,0,caret.x,caret.y,1.5,caret.height,3)
    if state.drag_target>=0:
        var target=snapshot.bounds(state.drag_target)
        _item(2,0,target.x-2,target.y-2,target.width+4,target.height+4,3)
    var text=state.composition
    var ptr=text.as_c_string_span()
    var caret=snapshot.caret(state.caret)
    external_call["moxi_math_composition",NoneType](ptr.ptr(),caret.x,caret.y)

def draw_math(snapshot: MathSnapshot, state: MathEditorState, viewport: Rect, zoom: Float32 = 1, scroll_x: Float32 = 0):
    begin_math_scene(viewport, zoom, scroll_x)
    draw_math_content(snapshot, state)
    end_math_scene(snapshot, state)


def replay_hosted_math_canvas(
    snapshot: MathSnapshot,
    state: MathEditorState,
    viewport: Rect,
    zoom: Float32,
    scroll_x: Float32,
):
    """Hosted replay: one scene region; plot margins still use draw_math_readonly."""
    begin_math_scene(viewport, zoom, scroll_x, snapshot.width, snapshot.height)
    for region in snapshot.regions:
        if region.label == "empty slot" or region.diagnostic:
            _item(
                2,
                0,
                region.bounds.x,
                region.bounds.y,
                region.bounds.width,
                region.bounds.height,
                2 if region.diagnostic else 3,
            )
        if region.label == "empty slot" or region.diagnostic:
            var label = region.label
            var value = region.value
            if region.id == state.caret.id:
                label += " · focused"
            if region.id == state.selected:
                label += " · selected"
            var label_ptr = label.as_c_string_span()
            var value_ptr = value.as_c_string_span()
            external_call["moxi_math_semantic", NoneType](
                label_ptr.ptr(),
                value_ptr.ptr(),
                region.bounds.x,
                region.bounds.y,
                region.bounds.width,
                region.bounds.height,
            )
    _emit_readonly_math_items(snapshot)
    if state.focused and not state.text_mode and (
        state.selected < 0 or state.has_range_selection()
    ):
        var caret = snapshot.caret(state.caret)
        _item(1, 0, caret.x, caret.y, 1.5, caret.height, 3)
    end_math_scene(snapshot, state)
