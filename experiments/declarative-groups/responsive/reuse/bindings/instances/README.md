# Routing an edit between two open notebooks

## Trial plan

Give two notebooks an Atlas page and a Beacon page in one Moxi host. The editor choice needs to survive switching the active notebook while both are visible. Closing a notebook retires that opening, even when a replacement uses the same display slot and page names.

Compare three ways to identify a notebook alongside its page key: a reusable slot, a slot plus its opening generation (`MountKey`), and an integer allocated once per opening. Use the same notebook pane and actions with each. Exercise both a queued control event and an application-held page reference, since a reference can outlive the control that created it.

Check a switch that reorders the two notebooks, close then reopen with an intervening render, and replacement within one render. Inspect all four page values and whether delivery succeeded. Exercise the preferred working declaration in AppKit. Record what must be allocated, what authors must pass, and which mistakes reach the replacement. Human participation stays pending.
