"""Explicit legacy leaf presentation on retained geometry; no legacy layout pass."""
from std.collections import List, Dict
from std.ffi import external_call
from .retained_layout import RetainedLayout, RetainedStyle, RetainedSnapshot, CONTENT
from .view_node import ViewNode, LABEL_KIND, BUTTON_KIND, TEXT_INPUT_VIEW_KIND, CANVAS_KIND
from .paint import PaintCommand
from .accessibility import AccessibilitySnapshot, ROLE_CONTAINER, ROLE_LABEL
from .geometry import Point
from .native_window import NativeRenderer
from .frame import FramePacket, FrameResource, SurfaceMetrics
from .invalidation import INVALIDATE_ALL


def declare_leaf(mut layout: RetainedLayout, node: ViewNode, style: RetainedStyle) raises:
    """Supported modes are label, button, single-line editor and canvas.

    Reject other legacy modes until they have an explicit adapter. Controls own
    their state; the retained tree supplies all geometry. Ordinary labels use the
    identical native paragraph payload for measurement and drawing. Badges use
    their padded control extent and native centered text. Other controls use
    their existing native rendering and text-editing implementation.
    """
    if node.kind == LABEL_KIND and node.badge_label:
        var allocation = style
        var intrinsic = node.intrinsic_size()
        if allocation.width_kind == CONTENT:
            allocation.min_width = max(allocation.min_width,
                min(intrinsic.width, allocation.max_width))
        if allocation.height_kind == CONTENT:
            allocation.min_height = max(allocation.min_height,
                min(max(intrinsic.height, node.preferred_height), allocation.max_height))
        layout.set_box(node.id,allocation,node.text)
    elif node.kind == LABEL_KIND:
        layout.set_paragraph(node.id,node.text,node.style.font_size,style)
    elif node.kind == BUTTON_KIND or node.kind == TEXT_INPUT_VIEW_KIND or node.kind == CANVAS_KIND:
        layout.set_box(node.id,style,node.text)
    else:
        raise Error("Unsupported legacy leaf mode in retained adapter")
    layout.set_semantics(node.id,node.semantics)


struct RetainedPresentation:
    var snapshot: RetainedSnapshot
    var commands: List[PaintCommand]
    var focused: Int
    var accessibility_root: Int
    def __init__(out self, snapshot: RetainedSnapshot, leaves: List[ViewNode], focused: Int = -1, accessibility_root: Int = -1) raises:
        self.snapshot = snapshot
        self.focused = focused
        self.accessibility_root = accessibility_root
        if accessibility_root >= 0:
            _ = snapshot.output(accessibility_root)
        self.commands = List[PaintCommand]()
        var nodes = Dict[Int,ViewNode]()
        if len(snapshot._outputs[])>1024:
            raise Error("Retained native host capacity exceeded (1024 nodes)")
        for leaf in leaves:
            if leaf.id in nodes:
                raise Error("Duplicate presentation leaf")
            if leaf.kind!=LABEL_KIND and leaf.kind!=BUTTON_KIND and leaf.kind!=TEXT_INPUT_VIEW_KIND and leaf.kind!=CANVAS_KIND:
                raise Error("Unsupported retained native presentation mode")
            _ = snapshot.output(leaf.id)
            nodes[leaf.id] = leaf
        for output in snapshot._outputs[]:
            if output.key > 2147483647:
                raise Error("Retained native semantic key exceeds the signed 32-bit host ABI")
            if output.hidden or output.semantics.role == ROLE_CONTAINER:
                continue
            var command = PaintCommand(output.semantics.label,output.rect)
            command.kind = LABEL_KIND if output.has_paragraph else CANVAS_KIND
            command.id = output.key
            command.style.font_size = output.font
            command.wrap_text = output.has_paragraph
            if output.key in nodes:
                var node = nodes[output.key]
                command.kind = node.kind
                command.text = node.text
                command.style = node.style
                command.badge_label = node.badge_label
                if node.badge_label:
                    command.wrap_text = node.wrap_text
                command._text_frame = node._text_frame
                command.cursor = node.cursor
                command.set_selection(node.selection_anchor,node.cursor)
                command.set_composition(node.composition,node.composition_selection_start,node.composition_selection_end)
                command.enabled = node.enabled
                command.action_id = node.action_id
            command.slot = len(self.commands)
            command.focused = output.key == focused
            command.semantics = output.semantics
            command.semantics.focused = command.focused
            command.set_clip(output.clip)
            self.commands.append(command)

    def hit_test(self, point: Point) -> Int:
        for i in range(len(self.commands)-1,-1,-1):
            if self.commands[i].bounds.contains(point) and self.commands[i].clip_bounds.contains(point) and self.commands[i].enabled:
                return self.commands[i].id
        return -1

    def packet(self, metrics: SurfaceMetrics) raises -> FramePacket:
        """Project this publication into an IR that contains no native payloads."""
        var packet = FramePacket(metrics, self.snapshot.generation)
        packet.commands = self.commands.copy()
        packet.semantics = self.accessibility()
        packet.invalidation.invalidate(INVALIDATE_ALL, metrics.bounds())
        for index in range(len(self.commands)):
            var output = self.snapshot.output(self.commands[index].id)
            if output.has_paragraph and self.commands[index].kind == LABEL_KIND and not self.commands[index].badge_label:
                packet.commands[index].resource_id = output.key
                packet.resources.append(FrameResource(output.key, output.mount, index))
        return packet^

    def draw_commands[backend_kind: Int](self, mut renderer: NativeRenderer[backend_kind], custom_layer: Int = -1) raises:
        external_call["moxi_window_ordered_paint_begin", NoneType]()
        for command in self.commands:
            if command.kind == TEXT_INPUT_VIEW_KIND and command.focused:
                external_call["moxi_window_text_editor_key", NoneType](Int32(command.id))
            if command.kind == CANVAS_KIND:
                renderer.draw_panel(command)
            else:
                renderer.draw(command)
            external_call["moxi_window_ordered_paint", NoneType](Int32(3 if command.kind == CANVAS_KIND else command.kind),Int32(command.slot))
            if command.id==custom_layer:
                external_call["moxi_window_ordered_paint", NoneType](Int32(100),Int32(command.slot))
            var output = self.snapshot.output(command.id)
            if output.has_paragraph and command.kind == LABEL_KIND and not command.badge_label:
                external_call["moxi_window_set_paragraph_at", NoneType](Int32(command.slot),output.paragraph._storage[].handle)

    def accessibility(self) raises -> AccessibilitySnapshot:
        """Publish only the active modal subtree while preserving all paint geometry."""
        var accessibility = self.snapshot.accessibility()
        if self.accessibility_root >= 0:
            var parents = Dict[Int,Int]()
            for node in accessibility.nodes:
                parents[node.id] = node.parent_id
            var scoped = AccessibilitySnapshot()
            for node in accessibility.nodes:
                var ancestor = node.id
                for _ in range(len(accessibility.nodes)):
                    if ancestor == self.accessibility_root:
                        var member = node
                        if member.id == self.accessibility_root:
                            member.parent_id = -1
                        scoped.append(member)
                        break
                    if ancestor not in parents:
                        break
                    ancestor = parents[ancestor]
            accessibility = scoped^
        for i in range(len(accessibility.nodes)):
            accessibility.nodes[i].focused = accessibility.nodes[i].id == self.focused
            if accessibility.nodes[i].role == ROLE_LABEL and accessibility.nodes[i].value == "":
                accessibility.nodes[i].value = accessibility.nodes[i].label
        return accessibility^

    def draw_accessibility[backend_kind: Int](self, mut renderer: NativeRenderer[backend_kind]) raises:
        renderer.update_accessibility(self.accessibility())

    def draw[backend_kind: Int](self, mut renderer: NativeRenderer[backend_kind], custom_layer: Int = -1) raises:
        self.draw_commands(renderer,custom_layer)
        self.draw_accessibility(renderer)
        renderer.end_frame()
