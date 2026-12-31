"""Authorization for Ink's synchronous two-wing color commands."""

from moxi import (
    CALLER_AGENT,
    CALLER_UI,
    CAPABILITY_OK,
    SIDE_EFFECT_LOCAL,
    CapabilityBus,
    CapabilityDescriptor,
    CapabilityInvocation,
)


comptime PAINT = "ink.paint"
comptime PROPOSE = "ink.propose"
comptime ACCEPT = "ink.accept"
comptime UNDO = "ink.undo"
comptime RELEASE = "ink.palette.release"
comptime _RELEASE_SCHEMA = (
    '{"type":"object","required":["wings"],"properties":{"wings":'
    '{"type":"array","items":{"type":"integer","enum":[0,1]},'
    '"minItems":1,"maxItems":2,"uniqueItems":true}},"additionalProperties":false}'
)
comptime _COLOR_SCHEMA = (
    '{"type":"object","required":["target","rgb"],"properties":{'
    '"target":{"type":"integer","enum":[0,1]},'
    '"rgb":{"type":"integer","minimum":0,"maximum":16777215}},'
    '"additionalProperties":false}'
)


struct Policy(ImplicitlyCopyable):
    """The trusted adapter supplies caller identity and confirmation.

    The document owns proposal matching, version checks, execution and undo
    history. Each call here authorizes one fresh attempt on this bus.
    """

    var _bus: CapabilityBus
    var _sequence: Int

    def __init__(out self) raises:
        self._bus = CapabilityBus()
        self._sequence = 0
        self._register(PAINT, "Paint a wing", True, _COLOR_SCHEMA)
        self._register(RELEASE, "Give the local helper the selected colors", True, _RELEASE_SCHEMA)
        self._register(PROPOSE, "Suggest a wing color", False, _COLOR_SCHEMA)
        self._register(ACCEPT, "Apply a confirmed suggestion", True, _COLOR_SCHEMA)
        self._register(UNDO, "Undo the last color change", True, "{}")

    def _register(
        mut self, name: String, description: String, approval: Bool, schema: String
    ) raises:
        if not self._bus.register(
            CapabilityDescriptor(
                name,
                description,
                SIDE_EFFECT_LOCAL,
                requires_approval=approval,
                parameters_schema=schema,
            )
        ):
            raise Error(String("Cannot register ", name))

    @no_inline
    def _authorize(
        mut self, name: String, caller: Int, arguments: String, confirmed: Bool
    ) -> Bool:
        self._sequence += 1
        var request = CapabilityInvocation(
            String("ink-", self._sequence), name, caller, arguments
        )
        if confirmed:
            request.set_approval(self._bus.issue_approval(request, "ink-ui"))
        var result = self._bus.authorize(request)
        # A disabled capability can reject a request before consuming approval.
        self._bus.clear_approval()
        return result.status == CAPABILITY_OK

    def _color(
        mut self, name: String, target: Int, rgb: Int, caller: Int, confirmed: Bool
    ) -> Bool:
        # Moxi checks JSON syntax. Enforce the schema's value ranges here.
        if (target != 0 and target != 1) or rgb < 0 or rgb > 0xFFFFFF:
            return False
        var args = String('{"target":', target, ',"rgb":', rgb, "}")
        return self._authorize(name, caller, args, confirmed)

    def allow_paint(mut self, target: Int, rgb: Int, agent: Bool) raises -> Bool:
        if agent:
            return self._color(PAINT, target, rgb, CALLER_AGENT, False)
        return self._color(PAINT, target, rgb, CALLER_UI, True)

    def allow_release(mut self, target: Int, paired: Bool, approved: Bool) -> Bool:
        """Authorize one local read, target first. The bus sees no color values."""
        if target != 0 and target != 1:
            return False
        var wings = String(target)
        if paired:
            wings += String(",", 1 - target)
        var args = String('{"wings":[', wings, "]}")
        return self._authorize(RELEASE, CALLER_AGENT, args, approved)

    def allow_proposal(mut self, target: Int, rgb: Int) raises -> Bool:
        return self._color(PROPOSE, target, rgb, CALLER_AGENT, False)

    def allow_accept(mut self, target: Int, rgb: Int, approved: Bool) raises -> Bool:
        return self._color(ACCEPT, target, rgb, CALLER_AGENT, approved)

    def allow_undo(mut self) raises -> Bool:
        return self._authorize(UNDO, CALLER_UI, "{}", True)
