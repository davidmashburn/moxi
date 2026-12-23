"""Two editable local formula replicas, using the regular AppKit window host."""

from std.ffi import external_call
from std.memory import Pointer
from std.time import perf_counter_ns
from moxi.column_view import ColumnView
from moxi.controls_text import TextInputControl, TextInputState
from moxi.text_boundary import previous_text_boundary, next_text_boundary
from moxi.event import (
    Event, NONE_KIND, POINTER_DOWN_KIND, POINTER_UP_KIND, CLICK_KIND,
    KEY_DOWN_KIND, TEXT_INPUT_KIND, ACTION_KIND, WINDOW_RESIZED_KIND,
    POINTER_CANCEL_KIND, DRAG_BEGIN_KIND, DRAG_UPDATE_KIND, DROP_KIND, FOCUS_KIND,
    KEY_TAB, KEY_ENTER, KEY_SPACE, KEY_Z, KEY_Y, KEY_BACKSPACE, KEY_DELETE,
    MOD_COMMAND, MOD_SHIFT,
)
from moxi.geometry import Rect
from moxi.native_instance import MacOSWindowInstance
from moxi.tasks import RequestScheduler
from moxi.view_node import TEXT_INPUT_VIEW_KIND
from moxi.window import WindowConfig
from ymo.doc import Doc, can_undo, can_redo, stop_capturing
from formula import (
    Data, Job, View, exchange, EDITOR, OUTPUT, LEFT, RIGHT,
    SUM, MEAN, SUM_SQUARES, MEAN_SQUARES, PENDING,
)

comptime VALUE = 10
comptime CONNECTION = 20
comptime UNDO = 21
comptime REDO = 22
comptime PEER = 23
comptime FORMULA_CHANGED = 30
comptime VALUE_CHANGED = 31
comptime NO_ACTION = -1
comptime WIDTH = 480
comptime HEIGHT = 600
comptime EVALUATION_DELAY = 250_000_000
comptime MAX_IDLE_WAIT = 1_000_000_000
comptime INVALID = "Invalid formula; result hidden"
comptime INVALID_VALUE = "Invalid third input; result hidden"
comptime SELECTION_UNAVAILABLE = 0
comptime SELECTION_COMMITTED = 1
comptime SELECTION_MARKED = 2
comptime SELECTION_OUT_OF_SYNC = 3


def supported(text: String) -> Bool:
    return text == SUM or text == MEAN or text == SUM_SQUARES or text == MEAN_SQUARES


def numeric_digit(text: String, index: Int) -> Bool:
    var code = ord(String(text[codepoint=index:index+1]))
    return code >= ord("0") and code <= ord("9")


@no_inline
def numeric_syntax(text: String) -> Bool:
    """Bounded decimal drafts; avoid parsing errors while the user is typing."""
    var length = text.count_codepoints()
    if length == 0 or length > 96:
        return False
    var index = 0
    if text[codepoint=0:1] == "+" or text[codepoint=0:1] == "-":
        index += 1
    var digits = 0
    while index < length and numeric_digit(text, index):
        digits += 1
        index += 1
    if index < length and text[codepoint=index:index+1] == ".":
        index += 1
        while index < length and numeric_digit(text, index):
            digits += 1
            index += 1
    if digits == 0:
        return False
    if index < length and (text[codepoint=index:index+1] == "e" or text[codepoint=index:index+1] == "E"):
        index += 1
        if index < length and (text[codepoint=index:index+1] == "+" or text[codepoint=index:index+1] == "-"):
            index += 1
        var exponent_start = index
        while index < length and numeric_digit(text, index):
            index += 1
        if index == exponent_start or index-exponent_start > 2:
            return False
    return index == length


def drain_cancelled(mut requests: RequestScheduler):
    while requests.ready_count() > 0:
        _ = requests.pop_ready()


def replace_field(mut field: TextInputState, event: Event) -> Bool:
    if event.replacement_start >= 0:
        return field.replace_text_range(event.text, event.replacement_start, event.replacement_end)
    return field.replace_text_range(event.text, field.selection_start(), field.selection_end())


@no_inline
def edit_formula(mut view: View, event: Event, precise: Bool = False) raises -> Bool:
    """Use a validated coordinate, or reduce an ordinary full-value event."""
    if not view.can_write:
        return False
    var start = event.replacement_start
    var end = event.replacement_end
    var inserted = event.text
    if precise:
        if start < 0 or end < start or end > view.field.text.count_codepoints():
            return False
        if view.field.text[codepoint=start:end] == inserted:
            return False
    else:
        var previous = view.field.text
        var replacement = TextInputState(previous)
        replacement.cursor = view.field.cursor
        replacement.anchor = view.field.anchor
        _ = replace_field(replacement, event)
        var updated = replacement.text
        if previous == updated:
            return False
        var prefix = 0
        var old_count = previous.count_codepoints()
        var new_count = updated.count_codepoints()
        while prefix < min(old_count, new_count):
            if previous[codepoint=prefix:prefix+1] != updated[codepoint=prefix:prefix+1]:
                break
            prefix += 1
        var suffix = 0
        while suffix < min(old_count-prefix, new_count-prefix):
            if previous[codepoint=old_count-suffix-1:old_count-suffix] != updated[codepoint=new_count-suffix-1:new_count-suffix]:
                break
            suffix += 1
        start = prefix
        end = old_count-suffix
        inserted = String(updated[codepoint=prefix:new_count-suffix])
    view.field.anchor = start
    view.field.cursor = end
    var focus = view.runtime.focus_id()
    _ = view.runtime.set_focus(EDITOR)
    var changed = view.type_text(inserted)
    _ = view.runtime.set_focus(focus)
    return changed


struct Waiting:
    var job: Job
    var due: Int

    def __init__(out self, var job: Job, due: Int):
        self.job = job^
        self.due = due


struct LivePane:
    var owner: Int
    var window: MacOSWindowInstance
    var view: View
    var value: TextInputState
    var pending: Int
    var mounted: Bool
    var jobs: List[Waiting]
    var dirty: Bool
    var frames: Int

    def __init__(out self, owner: Int, var doc: Doc, mut requests: RequestScheduler) raises:
        self.owner = owner
        self.window = MacOSWindowInstance()
        self.view = View(doc^, requests.mount_scope(owner))
        self.value = TextInputState("3")
        self.pending = 0
        self.mounted = True
        self.jobs = List[Waiting]()
        self.dirty = True
        self.frames = 0
        self.open()

    def open(mut self) raises:
        var config = WindowConfig(String("Moxi formula — ", "Left" if self.owner == LEFT else "Right"), WIDTH, HEIGHT)
        config.set_min_size(WIDTH, HEIGHT)
        self.window.open(config, Float32(60 if self.owner == LEFT else 560), 850)
        self.dirty = True
        self.window.activate()
        external_call["moxi_window_text_editor_exact_key", NoneType](Int32(EDITOR))
        external_call["moxi_window_bind_key", NoneType](Int32(KEY_Z), Int32(MOD_COMMAND))
        external_call["moxi_window_bind_key", NoneType](Int32(KEY_Z), Int32(MOD_COMMAND | MOD_SHIFT))
        external_call["moxi_window_bind_key", NoneType](Int32(KEY_Y), Int32(MOD_COMMAND))

    def close(mut self, mut requests: RequestScheduler) raises:
        if not self.mounted:
            return
        _ = requests.unmount_scope(self.owner)
        self.mounted = False
        self.window.close()
        self.view.output = PENDING
        drain_cancelled(requests)

    def reopen(mut self, mut requests: RequestScheduler) raises:
        if self.mounted:
            return
        self.view.scope = requests.mount_scope(self.owner)
        self.mounted = True
        self.view.output = PENDING
        self.open()

    @no_inline
    def schedule(mut self, mut requests: RequestScheduler, data: Data, now: Int, valid_data: Bool):
        self.dirty = True
        self.view.output = PENDING
        if not valid_data:
            self.view.output = INVALID_VALUE
        elif not supported(self.view.field.text):
            self.view.output = INVALID
        elif self.mounted:
            var job = self.view.submit(requests, data)
            self.jobs.append(Waiting(job^, now+EVALUATION_DELAY))
        drain_cancelled(requests)

    @no_inline
    def complete(mut self, mut requests: RequestScheduler, data: Data, now: Int, valid_data: Bool) raises:
        var previous = self.view.output
        var i = 0
        while i < len(self.jobs):
            if self.jobs[i].due > now:
                i += 1
                continue
            var waiting = self.jobs.pop(i)
            if requests.complete(waiting.job.handle, payload=String(waiting.job.evaluate())):
                var result = requests.pop_ready()
                if self.mounted and valid_data:
                    _ = self.view.deliver(requests, data, waiting.job, result)
        if not valid_data:
            self.view.output = INVALID_VALUE
        elif not supported(self.view.field.text):
            self.view.output = INVALID
        if self.view.output != previous:
            self.dirty = True

    @no_inline
    def capture_selection(mut self) raises -> Int:
        if not self.mounted:
            return SELECTION_UNAVAILABLE
        self.window.activate()
        var start = Int32(-1)
        var end = Int32(-1)
        var text = self.view.field.text
        var status = external_call["moxi_window_text_editor_selection", Int32](
            Int32(EDITOR), text.as_c_string_span().ptr(), Pointer(to=start), Pointer(to=end))
        if status == SELECTION_COMMITTED:
            self.view.field.cursor = Int(end)
            self.view.field.anchor = Int(start) if start != end else -1
        return Int(status)

    def value_is_marked(mut self) raises -> Bool:
        if not self.mounted:
            return False
        self.window.activate()
        var start = Int32(-1)
        var end = Int32(-1)
        var text = self.value.text
        return external_call["moxi_window_text_editor_selection", Int32](
            Int32(VALUE), text.as_c_string_span().ptr(), Pointer(to=start), Pointer(to=end)) == SELECTION_MARKED

    def hide_unavailable_result(mut self, valid_data: Bool, waiting_value: Bool):
        var output = self.view.output
        if waiting_value:
            output = PENDING
        elif not valid_data:
            output = INVALID_VALUE
        elif not supported(self.view.field.text):
            output = INVALID
        if output != self.view.output:
            self.view.output = output
            self.dirty = True

    @no_inline
    def render(mut self, connected: Bool, peer_open: Bool, data: Data) raises:
        if not self.mounted or not self.dirty:
            return
        var size = self.window.size()
        var tree = ColumnView(Rect(0, 0, size.width, size.height), 16, 8)
        tree.add_label(100, String("Author: ", "Left" if self.owner == LEFT else "Right"), 26)
        var instruction = String("Formula · sum / mean, optionally of square")
        if not connected:
            instruction = "Left: replace sum with mean." if self.owner == LEFT else "Right: append ' of square'."
            if (self.owner == LEFT and self.view.field.text == MEAN) or (self.owner == RIGHT and self.view.field.text == SUM_SQUARES):
                instruction = "Ready. Reconnect when both edits are in."
        tree.add_label(101, instruction, 24)
        tree.add(TextInputControl(EDITOR, self.view.field.text, self.view.field.cursor, self.view.field.anchor, 38).node())
        tree.add_label(102, "Shared inputs · 1, 2, [edit below], 4, 5", 24)
        tree.add(TextInputControl(VALUE, self.value.text, self.value.cursor, self.value.anchor, 34).node())
        tree.add_label(OUTPUT, String("Result: ", self.view.output), 30)
        tree.add_label(103, String("Input version ", data.version, " · ", "current" if self.view.output != PENDING and supported(self.view.field.text) and self.view.output != INVALID_VALUE else "result unavailable"), 24)
        tree.add_label(104, String("Connection: ", "connected" if connected else "disconnected", " · local pending edits: ", self.pending), 26)
        tree.add_button(CONNECTION, "Disconnect replicas" if connected else "Reconnect replicas", 34)
        tree.add_button_enabled(UNDO, String("Undo ", "Left" if self.owner == LEFT else "Right", " author's edit"), 34, can_undo(self.view.doc))
        tree.add_button_enabled(REDO, String("Redo ", "Left" if self.owner == LEFT else "Right", " author's edit"), 34, can_redo(self.view.doc))
        tree.add_button(PEER, "Close peer view" if peer_open else "Reopen peer view", 34)
        tree.add_label(105, "Cmd-Z / Shift-Cmd-Z affect only this author.", 24)
        tree.add_label(106, "Tab moves focus. Space or Return activates buttons.", 24)
        tree.add_label(107, "Reopen keeps your work. Restart begins a new session.", 24)
        tree.layout()
        self.view.runtime.reconcile(tree)
        self.window.activate()
        var paint = self.view.runtime.paint()
        self.window.renderer.paint.begin_frame()
        for command in paint.commands:
            if command.kind == TEXT_INPUT_VIEW_KIND and command.focused:
                external_call["moxi_window_text_editor_key", NoneType](Int32(command.id))
            self.window.renderer.paint.draw(command)
        self.window.transport.publish_accessibility(self.view.runtime.accessibility())
        self.window.set_history(can_undo(self.view.doc), can_redo(self.view.doc))
        self.window.transport.present()
        self.dirty = False
        self.frames += 1

    def prepare_formula_event(mut self) raises -> Bool:
        self.window.activate()
        var current = self.view.field.text
        return external_call["moxi_window_prepare_text_edit", Int32](
            Int32(EDITOR), current.as_c_string_span().ptr()) != 0

    @no_inline
    def event(mut self, event: Event, precise: Bool = False) raises -> Int:
        if event.kind == TEXT_INPUT_KIND:
            # Target identity was captured by AppKit when queuing the event;
            # current focus is used only for untargeted canvas input.
            var target = event.target if event.target >= 0 else self.view.runtime.focus_id()
            if target == EDITOR:
                if edit_formula(self.view, event, precise):
                    self.pending += 1
                    return FORMULA_CHANGED
            elif target == VALUE:
                if replace_field(self.value, event):
                    return VALUE_CHANGED
        elif event.kind == POINTER_DOWN_KIND:
            var target = self.view.runtime.hit_test(event.position)
            if self.view.runtime.focus_id() == EDITOR and target != EDITOR:
                _ = self.capture_selection()
                stop_capturing(self.view.doc)
            _ = self.view.runtime.set_focus(target)
            _ = self.view.runtime.press(target)
        elif event.kind == POINTER_UP_KIND:
            var target = self.view.runtime.hit_test(event.position)
            if self.view.runtime.release(target):
                return target
        elif event.kind == POINTER_CANCEL_KIND or event.kind == DRAG_BEGIN_KIND or event.kind == DRAG_UPDATE_KIND or event.kind == DROP_KIND or (event.kind == FOCUS_KIND and not event.focused):
            _ = self.view.runtime.cancel_press()
        elif event.kind == CLICK_KIND:
            var target = self.view.runtime.hit_test(event.position)
            _ = self.view.runtime.set_focus(target)
            return target
        elif event.kind == ACTION_KIND:
            return event.target
        elif event.kind == KEY_DOWN_KIND:
            if event.key == KEY_TAB:
                if self.view.runtime.focus_id() == EDITOR:
                    _ = self.capture_selection()
                    stop_capturing(self.view.doc)
                _ = self.view.runtime.move_focus((event.modifiers & MOD_SHIFT) != 0)
            elif (event.modifiers & MOD_COMMAND) != 0 and (event.key == KEY_Z or event.key == KEY_Y):
                return REDO if event.key == KEY_Y or (event.modifiers & MOD_SHIFT) != 0 else UNDO
            elif self.view.runtime.focus_id() == EDITOR:
                if event.key == KEY_BACKSPACE or event.key == KEY_DELETE:
                    var field = self.view.field
                    var start = field.selection_start()
                    var end = field.selection_end()
                    if start == end:
                        if event.key == KEY_BACKSPACE:
                            start = previous_text_boundary(field.text,start)
                        else:
                            end = next_text_boundary(field.text,end)
                    if field.handle_key(event.key, event.modifiers):
                        var replacement = Event()
                        replacement.kind = TEXT_INPUT_KIND
                        replacement.text = ""
                        replacement.replacement_start = start
                        replacement.replacement_end = end
                        if edit_formula(self.view, replacement, True):
                            self.pending += 1
                            return FORMULA_CHANGED
                else:
                    _ = self.view.field.handle_key(event.key, event.modifiers)
                    self.window.activate()
                    external_call["moxi_window_focus_canvas", NoneType]()
            elif self.view.runtime.focus_id() == VALUE:
                if self.value.handle_key(event.key, event.modifiers):
                    if event.key == KEY_BACKSPACE or event.key == KEY_DELETE:
                        return VALUE_CHANGED
            elif event.key == KEY_SPACE or event.key == KEY_ENTER:
                return self.view.runtime.focus_id()
        return NO_ACTION


struct FormulaApp:
    var data: Data
    var requests: RequestScheduler
    var left: LivePane
    var right: LivePane
    var connected: Bool
    var valid_data: Bool
    var now: Int
    var left_changed: Bool
    var right_changed: Bool
    var reconcile_pending: Bool
    var value_owner: Int
    var toggle_left: Bool
    var toggle_right: Bool

    def __init__(out self) raises:
        self.data = Data()
        self.requests = RequestScheduler()
        var seed = Doc(LEFT, "formula")
        seed.insert(0, SUM)
        var peer = Doc(RIGHT, "formula")
        peer.apply_update(seed.encode_update())
        self.left = LivePane(LEFT, seed^, self.requests)
        self.right = LivePane(RIGHT, peer^, self.requests)
        self.connected = True
        self.valid_data = True
        self.now = 0
        self.left_changed = False
        self.right_changed = False
        self.reconcile_pending = False
        self.value_owner = NO_ACTION
        self.toggle_left = False
        self.toggle_right = False
        self.schedule()
        self.render()

    @no_inline
    def schedule(mut self):
        self.left.schedule(self.requests, self.data, self.now, self.valid_data)
        self.right.schedule(self.requests, self.data, self.now, self.valid_data)

    @no_inline
    def render(mut self) raises:
        self.left.render(self.connected, self.right.mounted, self.data)
        self.right.render(self.connected, self.left.mounted, self.data)

    def sync(mut self) raises -> Bool:
        if self.connected:
            var left_selection = self.left.capture_selection()
            var right_selection = self.right.capture_selection()
            # A composition still uses the old committed native value as its
            # replacement base. Exchange after commit/cancel so it stays valid.
            if left_selection == SELECTION_MARKED or right_selection == SELECTION_MARKED:
                return False
            exchange(self.left.view, self.right.view, self.data)
            self.left.pending = 0
            self.right.pending = 0
            return True
        return False

    def changed(mut self, owner: Int):
        if owner == LEFT:
            self.left_changed = True
        else:
            self.right_changed = True

    @no_inline
    def apply_value(mut self) raises -> Bool:
        if self.value_owner == NO_ACTION:
            return False
        if self.left.value_is_marked() or self.right.value_is_marked():
            return False
        # The retained owner can be closed; its last committed draft remains
        # valid. A later native commit replaces the winner before this drain.
        var text = self.left.value.text if self.value_owner == LEFT else self.right.value.text
        self.left.value.set_text(text)
        self.right.value.set_text(text)
        if not numeric_syntax(text):
            self.valid_data = False
        else:
            try:
                var number = Float64(text)
                self.valid_data = number == number and abs(number) < 1.0e100
                if self.valid_data:
                    self.data.replace(2, number)
            except:
                self.valid_data = False
        self.value_owner = NO_ACTION
        self.schedule()
        return True

    def hide_unavailable_results(mut self):
        var waiting_value = self.value_owner != NO_ACTION
        self.left.hide_unavailable_result(self.valid_data, waiting_value)
        self.right.hide_unavailable_result(self.valid_data, waiting_value)

    @no_inline
    def flush_changes(mut self) raises:
        if not (self.left_changed or self.right_changed or self.reconcile_pending or self.value_owner != NO_ACTION or self.toggle_left or self.toggle_right):
            return
        var left_before = self.left.view.field.text
        var right_before = self.right.view.field.text
        # Apply native full-value edits against each author's local base first.
        # The final connection state determines this batch's exchange.
        var exchanged = self.sync()
        if not self.apply_value():
            if self.left_changed or self.left.view.field.text != left_before:
                self.left.schedule(self.requests, self.data, self.now, self.valid_data)
            if self.right_changed or self.right.view.field.text != right_before:
                self.right.schedule(self.requests, self.data, self.now, self.valid_data)
        self.hide_unavailable_results()
        self.left_changed = False
        self.right_changed = False
        self.reconcile_pending = self.connected and not exchanged
        # Closing a peer must not discard callbacks already in its queue.
        if self.toggle_left:
            if self.left.mounted:
                self.left.close(self.requests)
            else:
                self.left.reopen(self.requests)
                self.left.schedule(self.requests, self.data, self.now, self.valid_data)
        if self.toggle_right:
            if self.right.mounted:
                self.right.close(self.requests)
            else:
                self.right.reopen(self.requests)
                self.right.schedule(self.requests, self.data, self.now, self.valid_data)
        self.toggle_left = False
        self.toggle_right = False
        # Closing the composing peer can release a retained numeric update.
        _ = self.apply_value()
        self.hide_unavailable_results()

    @no_inline
    def action(mut self, owner: Int, action: Int) raises:
        if action == CONNECTION:
            self.connected = not self.connected
            self.reconcile_pending = True
            self.left.dirty = True
            self.right.dirty = True
        elif action == FORMULA_CHANGED:
            self.changed(owner)
        elif action == VALUE_CHANGED:
            self.value_owner = owner
            self.left.dirty = True
            self.right.dirty = True
        elif action == UNDO or action == REDO:
            var changed = False
            if owner == LEFT:
                _ = self.left.capture_selection()
                changed = self.left.view.history(self.data, forward=action == REDO)
                if changed:
                    self.left.pending += 1
            else:
                _ = self.right.capture_selection()
                changed = self.right.view.history(self.data, forward=action == REDO)
                if changed:
                    self.right.pending += 1
            if changed:
                self.changed(owner)
        elif action == PEER:
            if owner == LEFT:
                self.toggle_right = not self.toggle_right
            else:
                self.toggle_left = not self.toggle_left
            self.left.dirty = True
            self.right.dirty = True

    @no_inline
    def dispatch(mut self, owner: Int, event: Event, precise: Bool = False) raises:
        var action: Int
        if owner == LEFT:
            self.left.dirty = True
            action = self.left.event(event, precise)
        else:
            self.right.dirty = True
            action = self.right.event(event, precise)
        self.action(owner, action)

    @no_inline
    def drain(mut self) raises:
        if self.left.mounted:
            var precise = self.left.prepare_formula_event()
            var event = self.left.window.poll_event()
            while event.kind != NONE_KIND:
                self.dispatch(LEFT, event, precise)
                if not self.left.mounted:
                    break
                precise = self.left.prepare_formula_event()
                event = self.left.window.poll_event()
        if self.right.mounted:
            var precise = self.right.prepare_formula_event()
            var event = self.right.window.poll_event()
            while event.kind != NONE_KIND:
                self.dispatch(RIGHT, event, precise)
                if not self.right.mounted:
                    break
                precise = self.right.prepare_formula_event()
                event = self.right.window.poll_event()
        # Capture selection-only changes even when there is no edit to flush.
        _ = self.left.capture_selection()
        _ = self.right.capture_selection()
        self.flush_changes()

    @no_inline
    def advance(mut self, elapsed: Int) raises:
        self.now += elapsed
        self.left.complete(self.requests, self.data, self.now, self.valid_data)
        self.right.complete(self.requests, self.data, self.now, self.valid_data)
        self.hide_unavailable_results()

    def wait_seconds(self) -> Float32:
        var delay = MAX_IDLE_WAIT
        for i in range(len(self.left.jobs)):
            delay = min(delay, max(0, self.left.jobs[i].due-self.now))
        for i in range(len(self.right.jobs)):
            delay = min(delay, max(0, self.right.jobs[i].due-self.now))
        return Float32(delay) / 1_000_000_000.0

    def check_closed(mut self) raises:
        var closed = False
        if self.left.mounted and not self.left.window.is_open():
            self.left.close(self.requests)
            self.right.dirty = True
            closed = True
        if self.right.mounted and not self.right.window.is_open():
            self.right.close(self.requests)
            self.left.dirty = True
            closed = True
        if closed:
            self.flush_changes()



def main() raises:
    var app = FormulaApp()
    var previous = perf_counter_ns()
    while app.left.mounted or app.right.mounted:
        var timeout = app.wait_seconds()
        if app.left.mounted:
            app.left.window.wait(timeout)
            app.left.window.pump()
        else:
            app.right.window.wait(timeout)
            app.right.window.pump()
        # Sample elapsed time before callbacks schedule new delayed work.
        var now = perf_counter_ns()
        app.advance(Int(now-previous))
        previous = now
        app.drain()
        app.check_closed()
        app.render()
