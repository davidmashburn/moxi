"""Canonical layer effect recipes shared by drawing snapshots and edit records.

Bottom entry first. The high bit of the type hides an entry. The two
little-endian u16 fields are either original and intended kelvins or a
biased amount and black level. Only snapshot slots use zero padding.
"""
from moxi.pixel_effects import (MAX_EFFECTS, PixelEffects, PixelEffect, LayerEffects,
                                 TEMPERATURE, MAX_EXPOSURE, BLACK_LIMIT)
from moxi.pixel_temperature import PixelTemperature
from .wire import append_unsigned as _put, read_unsigned as _read

comptime HIDDEN = UInt8(128)
comptime ENTRY_BYTES = 5
comptime RECIPE_BYTES = 1+MAX_EFFECTS*ENTRY_BYTES


def write_recipe(mut data: List[UInt8], effects: LayerEffects, padded: Bool = False) raises:
    var stack = effects.recipe()
    data.append(UInt8(len(stack)))
    for i in range(len(stack)):
        var item = stack.get(i)
        data.append(UInt8(item.kind) | (UInt8(0) if item.enabled else HIDDEN))
        if item.kind == TEMPERATURE:
            _put(data,UInt64(item.temperature.original),2)
            _put(data,UInt64(item.temperature.intended),2)
        else:
            _put(data,UInt64(item.amount+MAX_EXPOSURE),2)
            _put(data,UInt64(item.black+BLACK_LIMIT),2)
    if padded:
        for _ in range((MAX_EFFECTS-len(stack))*ENTRY_BYTES):
            data.append(0)


def read_recipe(data: List[UInt8], offset: Int, padded: Bool = False) raises -> LayerEffects:
    """A compact recipe must consume the rest of its record."""
    if not 0 <= offset < len(data):
        raise Error("Missing layer effects")
    var count = Int(data[offset])
    var end = offset+1+count*ENTRY_BYTES
    if count > MAX_EFFECTS or (offset+RECIPE_BYTES > len(data) if padded else end != len(data)):
        raise Error("Invalid layer effect count")
    if padded:
        for i in range(end,offset+RECIPE_BYTES):
            if data[i]:
                raise Error("Nonempty unused layer effect")
    var stack = PixelEffects()
    for at in range(offset+1,end,ENTRY_BYTES):
        var kind = Int(data[at] & ~HIDDEN)
        var enabled = (data[at] & HIDDEN) == 0
        var a = Int(_read(data,at+1,2))
        var b = Int(_read(data,at+3,2))
        if kind == TEMPERATURE:
            stack.append(PixelEffect(kind,0,temperature=PixelTemperature(a,b),enabled=enabled))
        else:
            stack.append(PixelEffect(kind,a-MAX_EXPOSURE,b-BLACK_LIMIT,enabled=enabled))
    return LayerEffects(stack)
