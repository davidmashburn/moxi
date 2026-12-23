"""Scalar color and numeric labels shared by the contour layout families."""


def scalar_color(value, low, high):
    """Sequential blue-to-yellow RGB ramp with increasing luminance."""
    fraction = max(0., min(1., (value-low)/(high-low))) if high > low else .5
    return (.18+.80*fraction, .32+.56*fraction, .62-.30*fraction, 1.)


def scalar_number_labels(values):
    """Keep compact labels, using round-trip numbers only for collisions."""
    labels = [f'{value:g}' for value in values]
    groups = {}
    for value, label in zip(values, labels):
        groups.setdefault(label, set()).add(value)
    for index, (value, label) in enumerate(zip(values, labels)):
        if len(groups[label]) > 1:
            # Integral floats need exact integers too: their shortest repr can
            # describe a nearby integer that is also present in a mixed group.
            labels[index] = str(int(value)) if value == int(value) else repr(value)
    return labels


def scalar_level_labels(field, values):
    return [f'{field} = {label}' for label in scalar_number_labels(values)]


def scalar_band_labels(field, values):
    labels = scalar_number_labels(values)
    return [f'{field} in [{low}, {high}'+(']' if values[index+1] == values[-1] else ')')
            for index, (low, high) in enumerate(zip(labels, labels[1:]))]
