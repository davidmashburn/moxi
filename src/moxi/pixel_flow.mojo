"""Rate-independent coverage for a single airbrush impression."""


comptime NO_BUILDUP = 0
comptime MAX_FLOW = 255


def deposit(previous: UInt8, tip: UInt8, flow: Int, limit: UInt8) -> UInt8:
    """Spray a fraction of the remaining coverage, in byte precision.

    Selection and opacity set the ceiling. Repeated dabs must never burn
    through a soft selection. Ignore sub-byte spray, then keep advancing
    by at least one level so low flow can reach the ceiling on a long hold.
    """
    var amount = (Int(tip)*flow+127)//255
    if amount == 0 or previous >= limit:
        return previous
    var gap = Int(limit)-Int(previous)
    return previous+UInt8(max(1,(gap*amount+127)//255))
