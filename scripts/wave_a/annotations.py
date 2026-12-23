"""Check Wave A annotations against source semantics and declared anchor contracts.

No screenshot or candidate capture becomes a reference. Native fixed-cell labels
use a two-pixel anchor tolerance; fonts and title/tick typography are not scored.
"""
import json
from io import BytesIO
import xml.etree.ElementTree as ET
from pathlib import Path
from PIL import Image
from moxi.specialized import layout
if __package__:
    from .fixtures import figure
else:
    from fixtures import figure

SIZES = ((640, 480), (320, 240))
ANCHOR_TOLERANCE = 2.0
COLOR_TOLERANCE = 1 / 255
# Explicit E01 reference colors; independent of the renderer's palette table.
REFERENCE_PALETTE = ((.25, .75, 1., 1.), (.95, .45, .30, 1.), (.4, .85, .55, 1.))
REVERSED_CATEGORIES = frozenset(('gantt', 'population_pyramid'))


def expected_text(case):
    categories = list(case['columns']['category'])
    if case['id'] in REVERSED_CATEGORIES:
        categories.reverse()
    legend = ['Left', 'Right'] if case['id'] == 'population_pyramid' else case['layout'].get('series_fields', [])
    return categories, list(legend)


def check_svg(case, svg, area, size, canvas=None):
    """Return checked counts; raise independently for text, anchor or color loss."""
    root = ET.fromstring(svg)
    labels = root.findall('.//{*}text[@font-family="monospace"]')
    categories, legend = expected_text(case)
    name = case['id']
    assert [node.text for node in labels] == categories + legend, (name, 'text/order')
    left, top, width, height = area
    on_y = name in REVERSED_CATEGORIES
    boxes = []
    for index, node in enumerate(labels):
        text = node.text
        x, y = float(node.get('x')), float(node.get('y'))
        if index < len(categories):
            fraction = (index + .5) / len(categories)
            ex, ey = ((left - 7 - 7 * len(text), top + (1 - fraction) * height + 5)
                      if on_y else (left + fraction * width - 3.5 * len(text), top + height + 16))
        else:
            rank = index - len(categories)
            legend_left, legend_width = left, width
            if name == 'population_pyramid' and width < 240:
                legend_left, legend_width = 12, size[0] - 24
            ex, ey = legend_left + rank * legend_width / len(legend) + 13, size[1] - 15
        assert abs(x - ex) <= ANCHOR_TOLERANCE and abs(y - ey) <= ANCHOR_TOLERANCE, (name, text, 'anchor', (x,y), (ex,ey))
        box = (int(x), int(y - 9), int(x + 7 * len(text)), int(y))
        a,b,c,d = box
        assert 0 <= a < c <= size[0] and 0 <= b < d <= size[1], (name, text, 'bounds')
        assert all(c <= e or a >= g or d <= f or b >= h for e,f,g,h in boxes), (name, text, 'overlap')
        boxes.append(box)
        if canvas is not None:
            assert len(canvas.crop(box).getcolors()) > 1, (name, text, 'ink')
            if index >= len(categories):
                rank = index - len(categories)
                pixel = canvas.getpixel((int(x - 9), int(y - 5)))[:3]
                expected = REFERENCE_PALETTE[rank][:3]
                assert all(abs(c / 255 - v) <= COLOR_TOLERANCE + 1e-8 for c,v in zip(pixel,expected)), (name, text, 'swatch', pixel)
                assert any(all(abs(c / 255 - v) <= COLOR_TOLERANCE + 1e-8 for c,v in zip(color[:3],expected))
                           for _,color in canvas.crop((int(left),int(top),int(left+width),int(top+height))).getcolors(size[0]*size[1])), (name, text, 'mark color absent')
    return {'categories': len(categories), 'legend_entries': len(legend)}


def check_annotations(output, stdout, cases):
    areas, colors = {}, {}
    for line in stdout.splitlines():
        p = [item.strip() for item in line.split('|')]
        if p[0] == 'annotation-area':
            areas[(p[1],p[2])] = tuple(map(float,p[3:]))
        elif p[0] == 'annotation-color':
            colors.setdefault((p[1],p[2]), []).append(tuple(map(float,p[4:])))
    results = []
    for case in cases:
        name = case['id']
        expected = layout(figure(case).spec.layers[0], figure(case).data).glyphs
        for size in SIZES:
            size_name = f'{size[0]}x{size[1]}'
            key = name, size_name
            prefix = output / f'{name}-{size_name}'
            actual = colors[key]
            assert len(actual) == len(expected), (key, 'mark color count')
            for index,(color,glyph) in enumerate(zip(actual,expected)):
                assert max(abs(a-b) for a,b in zip(color,glyph.color)) < .00001, (key, 'mark color', index)
            svg = Path(str(prefix)+'-annotations.svg').read_text()
            with Image.open(Path(str(prefix)+'-annotations.png')).convert('RGB') as canvas:
                counts = check_svg(case, svg, areas[key], size, canvas)
            python_figure = figure(case, width=size[0], height=size[1])
            python_svg = python_figure.to_svg()
            python_area = python_figure._layout()[:4]
            with Image.open(BytesIO(python_figure.to_png())).convert('RGB') as canvas:
                python_counts = check_svg(case, python_svg, python_area, size, canvas)
            assert python_counts == counts, (key, 'Python/native annotations')
            # The negative controls run against each actual exported SVG.
            root = ET.fromstring(svg)
            labels = root.findall('.//{*}text[@font-family="monospace"]')
            labels[0].text, labels[1].text = labels[1].text, labels[0].text
            _must_fail(case, ET.tostring(root), areas[key], size, 'swapped category')
            root = ET.fromstring(svg)
            node = root.findall('.//{*}text[@font-family="monospace"]')[0]
            node.set('x', str(float(node.get('x')) + ANCHOR_TOLERANCE + 4))
            _must_fail(case, ET.tostring(root), areas[key], size, 'displaced annotation')
            results.append({'case': name, 'size': size_name, **counts, 'mark_colors':len(actual), 'negative_controls':2, 'python_agrees':True})
    report = {'reference':'source fixture categories and series order; E01 palette; declared band-center anchors',
              'anchor_tolerance_px':ANCHOR_TOLERANCE, 'color_tolerance_8bit':1, 'checks':results,
              'not_scored':['title and numeric tick typography', 'external dataviz reference screenshots', 'physical font rendering']}
    (output/'annotations.json').write_text(json.dumps(report,indent=2)+'\n')
    return report


def _must_fail(case, svg, area, size, control):
    try:
        check_svg(case, svg, area, size)
    except AssertionError:
        return
    raise AssertionError((case['id'], control, 'was not detected'))
