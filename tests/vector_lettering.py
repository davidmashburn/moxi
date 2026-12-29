"""Compare outline exports to individual glyphs from the pinned source font.

Run vector_workflows.py --evidence DIR, then
uv run --no-project --with pillow --with fonttools==4.69.1 python tests/vector_lettering.py DIR
"""
from bisect import bisect_left
import math
import argparse
from pathlib import Path
import shutil
import tempfile

from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.ttLib import TTFont

from vector_render_workflows import PAGE, LEAF, compare, render


def reference(font):
    cmap = font.getBestCmap()
    glyphs = font.getGlyphSet()
    scale = 96/font["head"].unitsPerEm
    origin = 230
    body = [LEAF]
    for ch in "Oxi Café":
        key = cmap[ord(ch)]
        pen = SVGPathPen(glyphs)
        glyphs[key].draw(pen)
        if pen.getCommands():
            body.append(f'<path fill="#e69d23" transform="translate({origin} 274) scale({scale} {-scale})" '
                        f'd="{pen.getCommands()}"/>')
        origin += font["hmtx"][key][0]*scale
    return "".join(body)


def arch(font):
    # Independent reference uses equal parameter steps and analytic tangents.
    def xy(t):
        return 170+684*t*t*(3-2*t), 420-1110*t*(1-t)

    n = 20000
    lengths = [0.0]
    for i in range(n):
        lengths.append(lengths[-1]+math.dist(xy(i/n),xy((i+1)/n)))
    keys = [font.getBestCmap()[ord(c)] for c in "Moxi Studio"]
    glyphs = font.getGlyphSet()
    widths = [font["hmtx"][key][0] for key in keys]
    scale = 96/font["head"].unitsPerEm
    origin = (lengths[-1]-sum(widths)*scale)/2
    body = ['<path fill="none" stroke="#135684" stroke-width="3" stroke-linecap="round" '
            'd="M170 420C170 50 854 50 854 420"/>']
    for key, width in zip(keys,widths):
        distance = origin+width*scale/2
        i = bisect_left(lengths,distance)
        t = (i-1+(distance-lengths[i-1])/(lengths[i]-lengths[i-1]))/n
        x,y = xy(t)
        angle = math.degrees(math.atan2(1110*(2*t-1),4104*t*(1-t)))
        pen = SVGPathPen(glyphs)
        glyphs[key].draw(pen)
        if pen.getCommands():
            body.append(f'<path fill="#202332" transform="translate({x} {y}) rotate({angle}) '
                        f'scale({scale} {-scale}) translate({-width/2} 0)" d="{pen.getCommands()}"/>')
        origin += width*scale
    return "".join(body)


def slide(font):
    # The midpoint travels a quarter of the free space along a vertical trail.
    key = font.getBestCmap()[ord("O")]
    scale = 96/font["head"].unitsPerEm
    advance = font["hmtx"][key][0]*scale
    x = 400-advance/2
    y = 120+(400-advance)/4+advance/2
    glyphs = font.getGlyphSet()
    pen = SVGPathPen(glyphs)
    glyphs[key].draw(pen)
    return ('<path fill="none" stroke="#135684" stroke-width="3" stroke-linecap="round" d="M400 120V520"/>'
            f'<path fill="#202332" transform="translate({x} {y}) scale({scale} {-scale})" d="{pen.getCommands()}"/>')


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("evidence",type=Path)
    args = parser.parse_args()
    ink = shutil.which("inkscape") or "/Applications/Inkscape.app/Contents/MacOS/inkscape"
    with tempfile.TemporaryDirectory() as directory:
        tmp = Path(directory)
        with TTFont(Path(__file__).resolve().parents[1]/"assets/math/STIXTwoMath-Regular.otf") as font:
            source = tmp/"font.svg"
            for name, generate in (("lettering",reference),("arch",arch),("slide",slide)):
                source.write_text(PAGE+generate(font)+"</svg>")
                compare(name,render(ink,source,tmp/"font.png"),
                        render(ink,args.evidence/f"{name}.svg",tmp/"actual.png"))
