"""SVG annotation checks independent of radial marks and silhouette masks.

The E01 cell contract uses seven pixels per codepoint. Compare cell-left x
and alphabetic baseline y so equivalent SVG start/middle/end encodings agree.
This deliberately does not claim to measure rendered font ink.
"""
from enum import Enum
from xml.etree import ElementTree as ET
from PIL import ImageColor
import re


class Anchor(str, Enum):
    START = 'start'
    MIDDLE = 'middle'
    END = 'end'


CELL_ADVANCE = 7
ANCHOR_TOLERANCE = 1.0
COLOR_TOLERANCE = 1
TYPOGRAPHY_DIFFERENCES = [
    'Compare seven-pixel text cells, not raster glyph ink or antialiasing.',
    'Native SVG serializes fitted labels as start anchors; Python retains semantic anchors.',
    'Native bitmap fallback and SVG/browser monospace metrics may differ.',
    'Long-name fitting and collision omissions are reported, never hidden by silhouette masks.',
    'Historical pinned upstream fixtures disable legends and use different margins; no legend parity claim.',
]


def _color(value):
    if value is None:
        return None
    if value.startswith(('rgb(', 'rgba(')):
        return tuple(round(float(v)) for v in re.findall(r'[\d.]+', value)[:3])
    return ImageColor.getrgb(value)[:3]


def annotations(svg, height):
    root = ET.fromstring(svg)
    labels, swatches = [], []
    for node in root.iter():
        tag = node.tag.rsplit('}', 1)[-1]
        if tag == 'rect' and node.get('width') in ('9', '9.0') and node.get('height') in ('9', '9.0'):
            if float(node.get('y', 0)) >= height - 30:
                swatches.append((float(node.get('x', 0)), float(node.get('y', 0)), _color(node.get('fill'))))
        if tag != 'text':
            continue
        text = ''.join(node.itertext())
        x, y = float(node.get('x', 0)), float(node.get('y', 0))
        if y < 28:  # Header is intentionally outside this radial annotation contract.
            continue
        anchor = Anchor(node.get('text-anchor', Anchor.START.value))
        left = x - len(text)*CELL_ADVANCE*{Anchor.START: 0, Anchor.MIDDLE: .5, Anchor.END: 1}[anchor]
        labels.append(dict(text=text, x=left, y=y, legend=y >= height-30))
    legend = sorted((r for r in labels if r['legend']), key=lambda r:r['x'])
    for row in legend:
        matches = [s for s in swatches if abs(s[0]+13-row['x']) <= ANCHOR_TOLERANCE and abs(s[1]+9-row['y']) <= ANCHOR_TOLERANCE]
        row['color'] = matches[0][2] if len(matches) == 1 else None
    return legend, [r for r in labels if not r['legend']]


def score_annotations(expected_svg, actual_svg, height, tolerance=ANCHOR_TOLERANCE):
    expected_legend, expected_text = annotations(expected_svg, height)
    actual_legend, actual_text = annotations(actual_svg, height)
    order_ok = [r['text'] for r in expected_legend] == [r['text'] for r in actual_legend]
    # Pair swatches by semantic text, rather than color or their current order.
    # Duplicate names remain ordered to avoid collapsing distinct entries.
    expected_colors = [(r['text'], r['color']) for r in expected_legend]
    actual_colors = [(r['text'], r['color']) for r in actual_legend]
    swatch_ok = len(expected_colors) == len(actual_colors)
    for (name, color), (actual_name, actual_color) in zip(sorted(expected_colors, key=lambda pair: pair[0]), sorted(actual_colors, key=lambda pair: pair[0])):
        swatch_ok &= name == actual_name and color is not None and actual_color is not None and max(abs(a-b) for a,b in zip(color, actual_color)) <= COLOR_TOLERANCE
    def anchors(rows):
        return sorted((r['text'], r['x'], r['y']) for r in rows)
    expected, actual = anchors(expected_text + expected_legend), anchors(actual_text + actual_legend)
    anchor_errors = []
    if len(expected) != len(actual):
        anchor_errors.append(dict(expected_count=len(expected), actual_count=len(actual)))
    for a, b in zip(expected, actual):
        if a[0] != b[0] or max(abs(a[1]-b[1]), abs(a[2]-b[2])) > tolerance:
            anchor_errors.append(dict(expected=a, actual=b))
    return dict(
        legend_order=dict(pass_=order_ok, expected=[r['text'] for r in expected_legend], actual=[r['text'] for r in actual_legend]),
        swatches=dict(pass_=bool(swatch_ok), expected=expected_colors, actual=actual_colors),
        text_anchors=dict(pass_=not anchor_errors, tolerance_pixels=tolerance, differences=anchor_errors),
    )
