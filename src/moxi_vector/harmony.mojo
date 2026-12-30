"""Relative HSL edits on a snapshot of Palette's RGB assignments."""
from .palette import Palette
from moxi.hsl import adjust_rgb as adjust_rgb


struct Harmony(Movable):
    var baseline: List[UInt32]
    var hue: Int
    var saturation: Int
    var lightness: Int

    def __init__(out self, mapping: Palette):
        self.baseline = List[UInt32](capacity=len(mapping.rows))
        for row in mapping.rows:
            self.baseline.append(row.target)
        self.hue = 0
        self.saturation = 0
        self.lightness = 0

    def update(self, mut mapping: Palette, only: Int = -1):
        # Assign from the snapshot even for rows leaving the active scope.
        # This also keeps two identical replacements independently editable.
        assert len(self.baseline) == len(mapping.rows)
        for i in range(len(mapping.rows)):
            var color = self.baseline[i]
            if not mapping.rows[i].pinned and (only < 0 or i == only):
                color = adjust_rgb(color,self.hue,self.saturation,self.lightness)
            mapping.rows[i].target = color
