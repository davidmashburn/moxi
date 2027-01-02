"""Canonical layer effect recipes shared by drawing snapshots and edit records.

Bottom entry first. Bit 7 hides an entry. Bit 6 adds one opacity byte
(0–99) after the type. Bit 5 adds a non-normal blend mode byte after
any opacity. Normal at full strength retains the original layout. The two
little-endian u16 fields are either original and intended kelvins or a
biased amount and black level. Colorize uses u16 hue and two bytes for
saturation and lightness biased by 100. A ranged threshold stores u16 lower,
then one byte each for upper and channel. Alternate grayscale modes store
u16 strength and u16 mode. Levels, Curves and Channel Mixer carry
their own settings instead. Only version 5 snapshots use fixed slots and zero padding.
"""
from moxi.compositing import BlendMode
from moxi.pixel_effects import (MAX_EFFECTS, PixelEffects, PixelEffect, LayerEffects,
                                 TEMPERATURE, POSTERIZE, COLORIZE, MAX_EXPOSURE, BLACK_LIMIT, LEVELS, CURVES, MIXER, FULL_OPACITY)
from moxi.pixel_threshold import ThresholdOptions
from moxi.pixel_color import THRESHOLD, GRAYSCALE, GrayMode
from moxi.pixel_colorize import PixelColorize
from moxi.pixel_temperature import PixelTemperature
from .tone_recipe import read_levels, write_levels, read_curves, write_curves, MAX_CURVE_BYTES
from .mixer_recipe import read_mixer, write_mixer
from .wire import append_unsigned as _put, read_unsigned as _read

# Keep the previous Threshold layout for the original luma cutoff.
# A different wire tag prevents an older reader from discarding the range.
comptime GRAY_METHOD = 30
comptime RANGE_THRESHOLD = 31
comptime HIDDEN = UInt8(128)
comptime PARTIAL = UInt8(64)
comptime BLENDED = UInt8(32)
comptime ENTRY_BYTES = 5
comptime RECIPE_BYTES = 1+MAX_EFFECTS*ENTRY_BYTES


comptime MAX_RECIPE_BYTES = 1+MAX_EFFECTS*(3+MAX_CURVE_BYTES)


def write_recipe(mut data: List[UInt8], effects: LayerEffects, padded: Bool = False) raises:
    if padded and effects.needs_variable_recipe():
        raise Error("Effect settings need a variable recipe")
    var stack = effects.recipe()
    data.append(UInt8(len(stack)))
    for i in range(len(stack)):
        var item = stack.get(i)
        var ranged = item.kind == THRESHOLD and item.threshold != ThresholdOptions()
        var alternate = item.gray_mode != GrayMode.LUMA
        var tag = UInt8(GRAY_METHOD if alternate else RANGE_THRESHOLD if ranged else item.kind) | (UInt8(0) if item.enabled else HIDDEN)
        if item.mode != BlendMode.NORMAL:
            tag |= BLENDED
        if item.opacity != FULL_OPACITY:
            tag |= PARTIAL
        data.append(tag)
        if tag & PARTIAL:
            data.append(UInt8(item.opacity))
        if tag & BLENDED:
            data.append(UInt8(item.mode.value))
        if ranged:
            _put(data,UInt64(item.amount),2)
            data.append(UInt8(item.threshold.upper))
            data.append(UInt8(item.threshold.channel))
        elif alternate:
            _put(data,UInt64(item.amount),2)
            _put(data,UInt64(item.gray_mode.value),2)
        elif item.kind == LEVELS:
            write_levels(data,item.levels())
        elif item.kind == CURVES:
            write_curves(data,item.curves())
        elif item.kind == MIXER:
            write_mixer(data,item.mixer())
        elif item.kind == COLORIZE:
            _put(data,UInt64(item.colorize.hue),2)
            data.append(UInt8(item.colorize.saturation))
            data.append(UInt8(item.colorize.lightness+100))
        elif item.kind == TEMPERATURE:
            _put(data,UInt64(item.temperature.original),2)
            _put(data,UInt64(item.temperature.intended),2)
        else:
            _put(data,UInt64(item.amount+MAX_EXPOSURE),2)
            _put(data,UInt64(item.black+BLACK_LIMIT),2)
    if padded:
        for _ in range((MAX_EFFECTS-len(stack))*ENTRY_BYTES):
            data.append(0)


def take_recipe(data: List[UInt8], mut cursor: Int, padded: Bool = False) raises -> LayerEffects:
    if not 0 <= cursor < len(data):
        raise Error("Missing layer effects")
    var count = Int(data[cursor])
    var end = cursor+RECIPE_BYTES
    if count > MAX_EFFECTS or (padded and end > len(data)):
        raise Error("Invalid layer effect count")
    var stack = PixelEffects()
    var at = cursor+1
    for _ in range(count):
        if at >= len(data):
            raise Error("Missing layer effect")
        var tag = data[at]
        var kind = Int(tag & ~(HIDDEN | PARTIAL | BLENDED))
        if padded and (kind == POSTERIZE or kind == COLORIZE or kind == RANGE_THRESHOLD or kind == GRAY_METHOD):
            raise Error("Unexpected effect in fixed recipe")
        var enabled = (tag & HIDDEN) == 0
        at += 1
        var opacity = FULL_OPACITY
        if tag & PARTIAL:
            if padded or at >= len(data) or Int(data[at]) >= FULL_OPACITY:
                raise Error("Invalid effect opacity")
            opacity = Int(data[at])
            at += 1
        var mode = BlendMode.NORMAL
        if tag & BLENDED:
            if padded or at >= len(data):
                raise Error("Unexpected effect blend mode")
            mode = BlendMode(Int(data[at]))
            if not mode.valid() or mode == BlendMode.NORMAL:
                raise Error("Invalid effect blend mode")
            at += 1
        if kind == LEVELS or kind == CURVES or kind == MIXER:
            if padded:
                raise Error("Unexpected tone controls")
            if kind == LEVELS:
                stack.append(PixelEffect(read_levels(data,at),enabled=enabled,opacity=opacity,mode=mode))
            elif kind == MIXER:
                stack.append(PixelEffect(read_mixer(data,at),enabled=enabled,opacity=opacity,mode=mode))
            else:
                stack.append(PixelEffect(read_curves(data,at),enabled=enabled,opacity=opacity,mode=mode))
            continue
        if len(data)-at < ENTRY_BYTES-1:
            raise Error("Incomplete layer effect")
        var a = Int(_read(data,at,2))
        var b = Int(_read(data,at+2,2))
        at += ENTRY_BYTES-1
        if kind == RANGE_THRESHOLD:
            var options = ThresholdOptions(b & 255,b >> 8)
            if options == ThresholdOptions():
                raise Error("Redundant threshold range")
            stack.append(PixelEffect(THRESHOLD,a,threshold=options,enabled=enabled,opacity=opacity,mode=mode))
        elif kind == GRAY_METHOD:
            if GrayMode(b) == GrayMode.LUMA:
                raise Error("Redundant grayscale mode")
            stack.append(PixelEffect(GRAYSCALE,a,gray_mode=GrayMode(b),enabled=enabled,opacity=opacity,mode=mode))
        elif kind == COLORIZE:
            var tint = PixelColorize(a,b & 255,(b >> 8)-100)
            stack.append(PixelEffect(kind,0,colorize=tint,enabled=enabled,opacity=opacity,mode=mode))
        elif kind == TEMPERATURE:
            stack.append(PixelEffect(kind,0,temperature=PixelTemperature(a,b),enabled=enabled,opacity=opacity,mode=mode))
        else:
            stack.append(PixelEffect(kind,a-MAX_EXPOSURE,b-BLACK_LIMIT,enabled=enabled,opacity=opacity,mode=mode))
    if padded:
        for i in range(at,end):
            if data[i]:
                raise Error("Nonempty unused layer effect")
        at = end
    var result = LayerEffects(stack)
    cursor = at
    return result


def read_recipe(data: List[UInt8], offset: Int, padded: Bool = False) raises -> LayerEffects:
    """A compact recipe must consume the rest of its record."""
    var at = offset
    var result = take_recipe(data,at,padded)
    if not padded and at != len(data):
        raise Error("Trailing layer effects")
    return result
