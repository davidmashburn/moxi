"""Declared Wave B silhouette viewports in canvas pixels (right/bottom exclusive)."""

# Radar/polar use vertex assertions, rather than the silhouette acceptance gate.
SILHOUETTE_RADIAL = frozenset(('pie', 'donut', 'gauge', 'polar_bar', 'radialbar', 'nightingale'))

def plot_box(width, height, *, historical=False):
    bottom_margin = 52 if historical else 36
    box = (48, 28, width - 32, height - bottom_margin)
    if box[2] <= box[0] or box[3] <= box[1]:
        raise ValueError('empty declared plot viewport')
    return box

def framed_mask(mask, box):
    """Keep the declared plot only; retain canvas coordinates and reject bad bounds."""
    left, top, right, bottom = box
    height, width = mask.shape
    if not (0 <= left < right <= width and 0 <= top < bottom <= height):
        raise ValueError('plot viewport lies outside image')
    result = mask.copy()
    result[:] = False
    result[top:bottom, left:right] = mask[top:bottom, left:right]
    return result
