"""Source-order and anchor controls for the Wave A annotation verifier.

Run with PYTHONPATH=python python -B tests/test_wave_a_annotations.py.
The hand-declared specimen is independent of any candidate renderer capture.
"""
import sys
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path
from PIL import Image, ImageDraw

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from scripts.wave_a.annotations import check_svg
from scripts.wave_a.fixtures import CASES

GROUPED_SVG = '''<svg>
<text font-family="monospace" x="84.5" y="204">A</text>
<text font-family="monospace" x="164.5" y="204">B</text>
<text font-family="monospace" x="244.5" y="204">C</text>
<text font-family="monospace" x="61" y="225">north</text>
<text font-family="monospace" x="141" y="225">south</text>
<text font-family="monospace" x="221" y="225">west</text>
</svg>'''
GANTT_SVG = '''<svg>
<text font-family="monospace" x="1" y="366.33333">Verify</text>
<text font-family="monospace" x="8" y="233">Build</text>
<text font-family="monospace" x="1" y="99.66667">Design</text>
</svg>'''


class AnnotationControls(unittest.TestCase):
    def setUp(self):
        self.grouped = next(c for c in CASES if c['id'] == 'grouped_bar')
        self.area = (48, 28, 240, 160)
        self.size = (320, 240)

    def check(self, svg, canvas=None):
        return check_svg(self.grouped, svg, self.area, self.size, canvas)

    def test_source_and_reversed_order(self):
        self.assertEqual(self.check(GROUPED_SVG), {'categories': 3, 'legend_entries': 3})
        gantt = next(c for c in CASES if c['id'] == 'gantt')
        self.assertEqual(check_svg(gantt, GANTT_SVG, (50,28,558,400), (640,480)),
                         {'categories': 3, 'legend_entries': 0})

    def test_category_and_legend_swaps_are_rejected(self):
        for first,second in ((0,1),(3,4)):
            root = ET.fromstring(GROUPED_SVG)
            root[first].text,root[second].text=root[second].text,root[first].text
            with self.assertRaisesRegex(AssertionError, 'text/order'):
                self.check(ET.tostring(root))

    def test_declared_tolerance_boundary(self):
        for axis in ('x','y'):
            root = ET.fromstring(GROUPED_SVG)
            root[0].set(axis,str(float(root[0].get(axis))+2))
            self.check(ET.tostring(root))
            root[0].set(axis,str(float(root[0].get(axis))+.01))
            with self.assertRaisesRegex(AssertionError, 'anchor'):
                self.check(ET.tostring(root))

    def test_raster_ink_and_exchanged_swatch(self):
        image = Image.new('RGB', self.size, 'white')
        draw = ImageDraw.Draw(image)
        for node in ET.fromstring(GROUPED_SVG):
            x,y=float(node.get('x')),float(node.get('y'))
            draw.point((int(x)+1,int(y)-4), fill='black')
        for i,color in enumerate(((64,191,255),(242,115,76),(102,217,140))):
            draw.rectangle((48+i*80,216,57+i*80,225), fill=color)
            draw.rectangle((60+i*60,40,80+i*60,60), fill=color)
        self.check(GROUPED_SVG,image)
        draw.rectangle((48,216,57,225), fill=(242,115,76))
        with self.assertRaisesRegex(AssertionError, 'swatch'):
            self.check(GROUPED_SVG,image)
        with self.assertRaisesRegex(AssertionError, 'ink'):
            self.check(GROUPED_SVG,Image.new('RGB',self.size,'white'))


if __name__ == '__main__':
    unittest.main()
