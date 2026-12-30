"""Compare exported workflow SVGs with independent Inkscape renderings.

Run vector_workflows.py --evidence DIR first. The reference uses SVG primitives,
translations and page coordinates, independent of the exported path data.
"""
import argparse
from math import cos, pi, sin, sqrt
from pathlib import Path
import shutil
import subprocess
import tempfile

from PIL import Image, ImageChops, ImageFilter

PAGE = '<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="652">'
ART = ('<polygon fill="#1c8875" points="180,300 350,120 520,300 350,390"/>',
       '<rect fill="#eb7740" x="605" y="190" width="65" height="80"/>',
       '<rect fill="#3757aa" x="725" y="300" width="115" height="150"/>')
OUTLINE = ('<path fill="none" stroke="#125e98" stroke-width="12" stroke-linejoin="round" '
           'stroke-linecap="round" d="M140,300C200,120 300,120 360,300L540,200C600,120 750,220 820,300"/>')
LEAF = '<path fill="#1c8875" d="M130 125C150 80 190 80 210 120L162 176Z"/>'


def translate(shape, x, y):
    return f'<g transform="translate({x} {y})">{shape}</g>'


def polygon(cx, radii):
    points = []
    for i, radius in enumerate(radii):
        angle = 2*pi*i/len(radii)
        points.append(f"{cx+radius*sin(angle)},{204-radius*cos(angle)}")
    return '<polygon fill="#e69d23" points="'+' '.join(points)+'"/>'


def spiral(cx, turns, clockwise):
    # Dense polyline from polar coordinates, independent of the cubic fitter.
    points = []
    for i in range(4097):
        t = i/4096
        a = 2*pi*(t-1)*turns
        if clockwise:
            r = 140*t
        else:
            r = 140*.8**((1-t)*turns)
            a = pi/2-a
        points.append(f"{cx+r*cos(a)},{250+r*sin(a)}")
    return ('<polyline fill="none" stroke="#e69d23" stroke-width="3" stroke-linecap="round" '
            'stroke-linejoin="round" points="'+' '.join(points)+'"/>')


def references():
    def sector(begin,end,color):
        def endpoint(radius,turn):
            return f"{475+radius*cos(2*pi*turn)},{234+radius*sin(2*pi*turn)}"
        return (f'<path fill="{color}" d="M{endpoint(135,begin)} A135 135 0 0 1 {endpoint(135,end)} '
                f'L{endpoint(105,end)} A105 105 0 0 0 {endpoint(105,begin)}Z"/>')

    # Three complete cycles on a 720-unit line. The smooth version has
    # horizontal tangents at each peak, with handles one third of a span long.
    edge_ink = '<path fill="none" stroke="#125e98" stroke-width="8" stroke-linejoin="round" stroke-linecap="round" d="M120 200'
    edge_top = '"/><rect fill="#eb7740" x="400" y="175" width="40" height="50"/>'
    # Rotate about (450,174), independently sampling the unwarped top.
    twist = []
    for i in range(-384,385):
        x = i/4
        a = pi*max(0,1-(x*x+26*26)/96**2)**3
        twist.append(f"{450+x*cos(a)-26*sin(a)},{174+x*sin(a)+26*cos(a)}")
    def rim(y):
        return " ".join(f"{375+i/4},{y+60*max(0,1-((i/4)**2+25**2)/96**2)**3}" for i in range(-384,385))

    # Analytic push on an initially horizontal edge, sampled every quarter point.
    bend = " ".join(f"{450+i/4},{200+100*(1-(i/384)**2)**3}" for i in range(-384,385))
    # y'(t) = -135 + 270t - 15t². The smaller root is on the cubic.
    t = 9-sqrt(72)
    top = 125-135*t+135*t*t-5*t**3
    pitch = 1.2*(176-top)
    # Full negative response, pressure 1, nominal radius 3 and minimum 10%.
    speed = [(220+i*120, 0.3+2.7/(1+v/600)) for i,v in enumerate((120,120,240/1.02,6000,6000))]
    strip = ' '.join(f'{x},{144-r}' for x,r in speed)+' '+' '.join(f'{x},{144+r}' for x,r in reversed(speed))
    cross = ('<rect x="200" y="200" width="450" height="100" fill="#1c8875"/>'
             '<rect x="360" y="110" width="100" height="280" fill="#eb7740"/>')
    broad = (LEAF+'<ellipse cx="350" cy="144" rx="11" ry="2.75" fill="#202332"/>'
             '<rect x="289" y="241.25" width="322" height="5.5" rx="11" ry="2.75" fill="#202332"/>')
    stops = ('<stop offset="0" stop-color="black"/><stop offset=".25" stop-color="red"/>'
             '<stop offset=".75" stop-color="blue"/><stop offset="1" stop-color="white"/>')
    # Both tips on a 512-unit line, smoothstep over each outer quarter.
    widths = []
    for i in range(129):
        t = min(i,128-i,32)/32
        widths.append((200+4*i,1.2+10.8*(3*t**2-2*t**3)))
    envelope = " ".join(f"{x},{200-r}" for x,r in widths)+" "+" ".join(f"{x},{200+r}" for x,r in reversed(widths))
    # Pull the middle grip to 200%, affecting a quarter length on each side.
    pull = []
    for i in range(27):
        t = min(1,abs(i-13)/6.5)
        pull.append((120+30*i,6-3*t*t*(3-2*t)))
    edge = " ".join(f"{x},{224-r}" for x,r in pull)+" "+" ".join(f"{x},{224+r}" for x,r in reversed(pull))
    shaded = ART[0].replace("#1c8875","url(#r)")+ART[1]+ART[2]
    blob = (LEAF+'<circle cx="350" cy="144" r="11" fill="#202332"/>'
                 +''.join(f'<line x1="{a}" y1="304" x2="{b}" y2="304" stroke="#202332" stroke-width="22" stroke-linecap="round"/>'
                          for a,b in ((100,385),(924,639))))
    loop = blob+'<rect x="300" y="244" width="400" height="205" fill="none" stroke="#202332" stroke-width="22" stroke-linejoin="round"/>'
    wing = ('<path fill="url(#g)" fill-rule="evenodd" d="M400 120C450 90 510 110 550 220L400 200Z M420 140H460V170H420Z"/>'
            '<path fill="none" stroke="#175842" stroke-width="8" stroke-linecap="round" stroke-linejoin="round" d="M478 165Q510 175 510 185"/>')
    # 22-unit round Blob, quarter and half length ramps, 70% and 30% tips.
    custom = (LEAF+'<g fill="#202332"><polygon points="200,296.3 300,293 400,293 600,300.7 '
              '600,307.3 400,315 300,315 200,311.7"/>'
              +''.join(f'<circle cx="{x}" cy="304" r="{r}"/>'
                       for x,r in [(200,7.7),(300,11),(400,11),(600,3.3)])+'</g>')
    return {
        "layer-blend": ('<rect x="100" y="100" width="400" height="260" fill="#805030"/>'
                        '<g style="mix-blend-mode:multiply">'
                        '<rect x="200" y="125" width="200" height="200" fill="#c02030"/>'
                        '<rect x="300" y="150" width="400" height="200" fill="#4080f0"/></g>'),
        # Inkscape 1.4.4 omits zero-length square dashes. Draw the expected
        # marks from the nominal 24/16, dot/16, 2/16 pattern and half width.
        "dash-pairs": ''.join(f'<rect fill="#125e98" x="{200+i*74+start-4}" y="196" width="{length+8}" height="8"/>'
                              for i in range(7) for start,length in ((0,24),(40,0),(56,2))),
        "dash-array": ('<g fill="none" stroke="#125e98" stroke-width="8" stroke-dasharray="24px, 16 8" '
                       'stroke-dashoffset="-8"><path d="M200 200H710"/>'
                       # Inkscape adds a quarter miter at the two bottom
                       # corners where a butt dash exactly meets a gap.
                       # Split at those locations, continuing the phase.
                       '<rect x="200" y="280" width="400" height="160" stroke="none" fill="#fbce72"/>'
                       '<g stroke-dasharray="24 16 8 16" stroke-dashoffset="0">'
                       '<path d="M200 280H600V440"/><path d="M600 440H200" stroke-dashoffset="48"/>'
                       '<path d="M200 440V280"/></g></g>'),
        "dash-butt": '<path fill="none" stroke="#125e98" stroke-width="8" stroke-dasharray="24 16" d="M200 200H710"/>',
        "custom-tips": custom,
        "custom-tips-ruled": (custom+'<g fill="#202332"><polygon points="220,401.9 460,401 700,403.1 '
                              '700,404.9 460,407 220,406.1"/>'
                              +''.join(f'<circle cx="{220+120*i}" cy="404" r="{r}"/>'
                                       for i,r in enumerate([2.1,2.55,3,1.95,.9]))+'</g>'),
        "taper-blob": LEAF+'<g fill="#202332"><polygon points="200,302.9 300,293 400,293 600,302.9 '
                      '600,305.1 400,315 300,315 200,305.1"/>'
                      +''.join(f'<circle cx="{x}" cy="304" r="{r}"/>' for x,r in [(200,1.1),(300,11),(400,11),(600,1.1)])+'</g>',
        "dash-square": '<path fill="none" stroke="#125e98" stroke-width="8" stroke-dasharray="24 16" stroke-linecap="square" d="M200 200H710"/>',
        "dash-corners": '<path fill="none" stroke="#125e98" stroke-width="8" stroke-dasharray="24 16" stroke-dashoffset="12" d="M200 200H600V360H200Z"/>',
        "dash-import": ('<g fill="none" stroke="#125e98" stroke-width="8" stroke-dasharray="24 16">'
                        '<path d="M200 200H710"/><path stroke-linecap="square" d="M200 280H710"/></g>'),
        "dots-square": ''.join(f'<rect fill="#125e98" x="{x-4}" y="{y-4}" width="8" height="8"/>'
                               for x,y in ([(x,y) for x in range(200,601,16) for y in (200,360)] +
                                           [(x,y) for x in (200,600) for y in range(216,360,16)])),
        "dashes": '<path fill="none" stroke="#125e98" stroke-width="8" stroke-linecap="round" stroke-dasharray="24 16" d="M200 200H710"/>',
        "dash-frame": ('<path fill="none" stroke="#125e98" stroke-width="8" stroke-linecap="round" '
                       'stroke-linejoin="round" stroke-dasharray="24 16" stroke-dashoffset="12" d="M200 200H600V360H200Z"/>'),
        "dots-frame": ''.join(f'<circle fill="#125e98" r="4" cx="{x}" cy="{y}"/>'
                              for x,y in ([(x,y) for y in (200,360) for x in range(200,601,16)]
                                          +[(x,y) for x in (200,600) for y in range(216,360,16)])),
        "smoothed-pressure": (LEAF+'<g fill="#202332"><polygon points="220,188.025 340,187.0125 580,187.0125 '
                             '700,188.025 700,189.975 580,190.9875 340,190.9875 220,189.975"/>'
                             +''.join(f'<circle cx="{220+120*i}" cy="189" r="{r}"/>'
                                      for i,r in enumerate([.975,1.9875,1.9875,1.9875,.975]))+'</g>'),
        "short-tips": (LEAF+'<g fill="#202332"><polygon points="120,263.7 270,261 570,261 720,263.7 '
                       '720,264.3 570,267 270,267 120,264.3"/>'
                       +''.join(f'<circle cx="{x}" cy="264" r="{r}"/>'
                                for x,r in [(120,.3),(270,3),(570,3),(720,.3)])+'</g>'),
        "local-end": (LEAF+'<g fill="#202332"><polygon points="120,256.5 270,261 720,261 '
                      '720,267 270,267 120,271.5"/>'
                      +''.join(f'<circle cx="{x}" cy="264" r="{r}"/>'
                               for x,r in [(120,7.5),(270,3),(720,3)])+'</g>'),
        "local-between": (LEAF+'<g fill="#202332"><polygon points="120,261 270,261 420,255 570,261 720,261 '
                          '720,267 570,267 420,273 270,267 120,267"/>'
                          +''.join(f'<circle cx="{x}" cy="264" r="{r}"/>'
                                   for x,r in zip([120,270,420,570,720],[3,3,9,3,3]))+'</g>'),
        "detail-width": (LEAF+'<line stroke="#202332" stroke-width="6" stroke-linecap="round" '
                         'x1="120" y1="194" x2="720" y2="194"/><g fill="#202332">'
                         '<polygon points="120,333.7 270,331 720,333.7 720,334.3 270,337 120,334.3"/>'
                         '<circle cx="120" cy="334" r=".3"/><circle cx="270" cy="334" r="3"/>'
                         '<circle cx="720" cy="334" r=".3"/></g>'),
        "grip-width": (LEAF+f'<g fill="#202332"><polygon points="{edge}"/>'
                       +''.join(f'<circle cx="{x}" cy="224" r="{r}"/>' for x,r in pull)+'</g>'),
        "to-ink": (f'<g fill="#125e98"><polygon points="{envelope}"/>'
                   +''.join(f'<circle cx="{x}" cy="200" r="{r}"/>' for x,r in widths)+'</g>'),
        "line-stops": ('<defs><linearGradient id="r" gradientUnits="userSpaceOnUse" x1="240" y1="240" x2="440" y2="240">'
                       +stops+'</linearGradient></defs>'+shaded),
        "disk-stops": ('<defs><radialGradient id="r" gradientUnits="userSpaceOnUse" cx="240" cy="240" r="200">'
                       +stops+'</radialGradient></defs>'+shaded),
        "templates": ('<defs xmlns:xlink="http://www.w3.org/1999/xlink">'
                      '<linearGradient id="swatches">'
                      '<stop style="stop-color:#1048a9;stop-opacity:1" offset="0"/>'
                      '<stop style="stop-color:#ef9b56;stop-opacity:1" offset="1"/>'
                      '</linearGradient>'
                      '<linearGradient id="sky" gradientUnits="userSpaceOnUse" xlink:href="#swatches" x1="20" y1="30" x2="220" y2="30"/>'
                      '<radialGradient id="glow" xlink:href="#swatches" gradientUnits="userSpaceOnUse" cx="115" cy="165" r="48" fx="115" fy="165"/>'
                      '</defs>'
                      '<g style="fill:url(#sky)">'
                      '<rect x="20" y="20" width="200" height="70"/>'
                      '<rect x="40" y="110" width="150" height="110" style="fill:url(#glow)"/>'
                      '<rect x="195" y="110" width="25" height="110" style="fill:#1048a9"/>'
                      '</g>'),
        "fitted": ('<defs>'
                   '<linearGradient id="sky" x1="10%" x2="90%">'
                   '<stop offset="0" stop-color="#154d97"/>'
                   '<stop offset="1" stop-color="#7bd7b8"/>'
                   '</linearGradient>'
                   '<radialGradient id="sun">'
                   '<stop offset="0%" stop-color="#ffd95b"/>'
                   '<stop offset="100%" stop-color="#de5820"/>'
                   '</radialGradient>'
                   '</defs>'
                   '<rect x="100" y="80" width="400" height="110" fill="url(#sky)"/>'
                   '<path d="M200 270C560 270 560 530 200 530Z" fill="url(#sky)"/>'
                   '<rect x="610" y="120" width="260" height="380" fill="url(#sun)"/>'),
        "import-arcs": ('<path fill="#1c8875" d="M200 250 A120 80 35 1 1 380 260 L260 380 Z"/>'
                        '<path fill="none" stroke="#eb7740" stroke-width="9" stroke-linejoin="round" '
                        'stroke-linecap="round" d="M500 340 a20 10 -17 0 1 180 0 95 65 22 0 0 160 0"/>'),
        "erase-tips": ('<path fill="#1c8875" fill-rule="evenodd" d="M200 150H600V450H200Z '
                       'M408.485281374 308.485281374a12 3 45 1 0 -16.970562748 -16.970562748'
                       'a12 3 45 1 0 16.970562748 16.970562748Z '
                       'M512 300a12 3 0 1 0 -24 0a12 3 0 1 0 24 0Z"/>'),
        "erase-pair": ('<path fill="#1c8875" fill-rule="evenodd" d="M200 150H600V450H200Z '
                       'M412 300a12 12 0 1 0 -24 0a12 12 0 1 0 24 0Z '
                       'M512 300a12 12 0 1 0 -24 0a12 12 0 1 0 24 0Z"/>'),
        "erase-hole": ('<path fill="#1c8875" fill-rule="evenodd" d="M200 150H600V450H200Z '
                       'M412 300a12 12 0 1 0 -24 0a12 12 0 1 0 24 0Z"/>'),
        "erase-channel": '<path fill="#1c8875" d="M200 150H600V288H200ZM200 312H600V450H200Z"/>',
        "knife": ('<polygon fill="#1c8875" points="217.777777777778,260 350,120 482.222222222222,260"/>'
                  '<polygon fill="#1c8875" points="482.222222222222,260 520,300 350,390 180,300 217.777777777778,260"/>'
                  + ART[1]+ART[2]),
        "knife-freehand": ('<polygon fill="#1c8875" points="217.777777777778,260 350,120 482.222222222222,260 390,260 350,290 310,260"/>'
                           '<polygon fill="#1c8875" points="482.222222222222,260 520,300 350,390 180,300 217.777777777778,260 310,260 350,290 390,260"/>'
                           + ART[1]+ART[2]),
        "bucket-full": ('<rect fill="#3463d8" x="200" y="100" width="608" height="384"/>'
                        '<rect fill="#e69d23" x="732" y="436" width="76" height="48"/>'
                        '<g fill="none" stroke="#202332" stroke-width="8" stroke-linecap="round">' +
                        ''.join(f'<path d="M200 {y}h608"/>' for y in range(100,485,48)) +
                        ''.join(f'<path d="M{x} 100v384"/>' for x in range(200,809,76)) + '</g>'),
        "bucket-same": ('<rect fill="#8649a2" x="200" y="120" width="620" height="370"/>' +
                        ''.join(f'<path fill="none" stroke="#202332" stroke-width="8" stroke-linecap="round" '
                                f'stroke-linejoin="round" d="{d}"/>' for d in
                                ["M150 120H870","M150 490H870","M200 80V540","M820 80V540","M510 120V490","M285 220H425V360H285Z"])),
        "bucket-sweep": ('<rect fill="#d24e39" x="200" y="120" width="620" height="370"/>'
                         '<rect fill="#3463d8" x="285" y="220" width="140" height="140"/>' +
                         ''.join(f'<path fill="none" stroke="#202332" stroke-width="8" stroke-linecap="round" '
                                 f'stroke-linejoin="round" d="{d}"/>' for d in
                                 ["M150 120H870","M150 490H870","M200 80V540","M820 80V540","M510 120V490","M285 220H425V360H285Z"])),
        "bucket-gap": ('<rect fill="#e69d23" x="400" y="240" width="250" height="175"/>'
                       '<path fill="none" stroke="#202332" stroke-width="8" stroke-linecap="round" '
                       'stroke-linejoin="round" d="M400 240H650V415H400V245"/>'),
        "bucket": ('<path fill="#d24e39" fill-rule="evenodd" d="M200 120H510V490H200Z M285 220H425V360H285Z"/>'
                   '<path fill="#3463d8" d="M510 120H820V490H510Z"/>' +
                   ''.join(f'<path fill="none" stroke="#202332" stroke-width="8" stroke-linecap="round" '
                           f'stroke-linejoin="round" d="{d}"/>' for d in
                           ["M150 120H870","M150 490H870","M200 80V540","M820 80V540","M510 120V490","M285 220H425V360H285Z"])),
        "inverted": ('<path fill="#125e98" fill-rule="evenodd" d="'
                     'M200 116A16 16 0 0 0 216 100H584A16 16 0 0 0 600 116V384A16 16 0 0 0 584 400H216A16 16 0 0 0 200 384Z '
                     'M300 191A16 16 0 0 0 316 175H484A16 16 0 0 0 500 191V309A16 16 0 0 0 484 325H316A16 16 0 0 0 300 309Z"/>'),
        "pattern-fill": ('<defs><pattern id="fabric" x="200" y="100" width="120" height="200" patternUnits="userSpaceOnUse">'
                         '<rect width="120" height="200" fill="#125e98"/>'
                         '<path d="M0 0H40V100H0Z M60 100H100V200H60Z" fill="#eb7740"/></pattern></defs>'
                         '<path fill="url(#fabric)" fill-rule="evenodd" d="M200 100H680V400H200Z M400 210H480V290H400Z"/>'),
        "pattern-ring": ''.join(sector(i/5,(i+2/3)/5,"#125e98")+sector((i+2/3)/5,(i+1)/5,"#eb7740")
                                for i in range(5)),
        "pattern": ''.join(f'<rect fill="#125e98" x="{x}" y="229" width="100" height="50"/>'
                           f'<rect fill="#eb7740" x="{x+100}" y="229" width="50" height="50"/>'
                           for x in (180,405,630)),
        "art-replace": ('<g opacity="0.5"><rect fill="#125e98" x="250" y="229" width="330" height="50"/>'
                        '<rect fill="#eb7740" x="580" y="229" width="200" height="50"/>'
                        '<rect fill="#fcaa11" x="390" y="200" width="120" height="100"/></g>'),
        "art-path": ('<path fill="none" stroke="#223344" stroke-width="4" stroke-linecap="round" '
                     'stroke-linejoin="round" d="M180 254H780"/>'
                     '<rect fill="#125e98" x="180" y="229" width="400" height="50"/>'
                     '<rect fill="#eb7740" x="580" y="229" width="200" height="50"/>'),
        "art-ends": ('<polygon fill="#125e98" points="100,110 110,110 110,118 170,118 170,100 200,125 170,150 170,132 110,132 110,140 100,140"/>'
                     '<polygon fill="#125e98" points="180,239 190,239 190,247 750,247 750,229 780,254 750,279 750,261 190,261 190,269 180,269"/>'),
        "art-pressure": ('<rect fill="#125e98" x="100" y="100" width="100" height="50"/>'
                         '<rect fill="#eb7740" x="200" y="100" width="50" height="50"/>'
                         '<polygon fill="#125e98" points="180,243.0625 580,236.8125 580,271.1875 180,264.9375"/>'
                         '<polygon fill="#eb7740" points="580,236.8125 780,233.6875 780,274.3125 580,271.1875"/>'),
        "spray-pressure": ''.join(f'<g transform="translate({x} {y}) scale({s}) translate(-75 -25)">'
                                  '<rect fill="#125e98" width="100" height="50"/>'
                                  '<rect fill="#eb7740" x="100" width="50" height="50"/></g>'
                                  for x,y,s in [(175,125,1)]+[(180+150*i,254,.4375+.09375*i) for i in range(5)]),
        "spray": ''.join(f'<g transform="translate({x} {y})">'
                         '<rect fill="#125e98" width="100" height="50"/>'
                         '<rect fill="#eb7740" x="100" width="50" height="50"/></g>'
                         for x,y in [(100,100)]+[(60+150*i,229) for i in range(6)]),
        "stamp": (LEAF+'<g transform="translate(550 250) rotate(90) translate(-175 -125)">'
                  '<rect fill="#125e98" x="100" y="100" width="100" height="50"/>'
                  '<rect fill="#eb7740" x="200" y="100" width="50" height="50"/></g>'),
        "along": ('<path fill="none" stroke="#125e98" stroke-width="3" stroke-linejoin="round" '
                  'stroke-linecap="round" d="M200 100H600V400"/>' +
                  ''.join(f'<g transform="translate({x} {y}) rotate({angle})">'
                          '<polygon fill="#eb7740" points="-30,0 0,-25 30,0 0,25"/>'
                          '<rect fill="#1c8875" x="-15" y="3" width="30" height="12"/></g>'
                          for x,y,angle in [(105,375,0),(200,100,0),(300,100,0),(400,100,0),(500,100,0),
                                            (600,100,45),(600,200,90),(600,300,90),(600,400,90)])),
        "import-clip": ('<g opacity=".5"><path fill="blue" fill-rule="evenodd" '
                        'd="M150 100H550V400H150Z M280 175H400V310H280Z"/></g>'),
        "import-layers": ('<rect fill="#1c8875" x="100" y="100" width="500" height="300"/>'
                          '<g opacity=".5"><rect fill="red" x="180" y="125" width="200" height="200"/>'
                          '<rect fill="blue" x="265" y="180" width="220" height="140"/></g>'),
        "inside": ('<path fill="#eb7740" fill-rule="evenodd" d="M150 180H560V390H150Z M280 240H390V330H280Z"/>'
                   '<path fill="#202332" d="M150 281H280V287H150Z M390 281H560V287H390Z"/>'),
        "parity": ('<defs><linearGradient id="cool"><stop offset="0" stop-color="#143388"/>'
                   '<stop offset="1" stop-color="#284499"/></linearGradient></defs>'
                   '<path fill="url(#cool)" d="M100 80H400V380H100Z M160 140V320H340V140Z"/>'
                   '<path fill-rule="evenodd" fill="#eb7740" d="M550 80L640 380L400 185H700L460 380Z"/>'),
        "divided": ('<rect fill="#1c8875" x="100" y="100" width="400" height="300"/>'
                    '<rect fill="#eb7740" x="230" y="50" width="80" height="400"/>'),
        "exclude": ('<path fill="#eb7740" fill-rule="evenodd" '
                    'd="M100 100H380V310H100Z M250 120H550V350H250Z"/>'),
        "cut-arches": ('<path fill="#1c8875" '
                       'd="M100 100H250V180C200 180 150 200 150 240V350H250V430H100Z '
                       'M500 100H650V430H500V350H600V240C600 200 550 180 500 180Z"/>'),
        # Independent half-cubics. Separately painted pieces antialias their
        # shared edges, unlike a single orange rectangle covering the panel.
        "divide-arches": ('<path fill="#1c8875" d="M100 100H250V180C200 180 150 200 150 240V350H250V430H100Z '
                          'M500 100H650V430H500V350H600V240C600 200 550 180 500 180Z"/>'
                          '<g fill="#eb7740"><path d="M250 100H500V180C450 180 400 200 400 240V350H500V430H250'
                          'V350H350V240C350 200 300 180 250 180Z"/>'
                          '<rect x="250" y="50" width="250" height="50"/>'
                          '<rect x="250" y="430" width="250" height="20"/>'
                          '<path d="M250 180C300 180 350 200 350 240V350H250Z"/>'
                          '<path d="M400 240C400 200 450 180 500 180V350H400Z"/></g>'),
        "two-windows": ('<path fill="#1c8875" fill-rule="evenodd" '
                        'd="M100 100H500V400H100Z M150 160H220V280H150Z M350 160H430V280H350Z"/>'),
        "divide-windows": ('<path fill="#1c8875" fill-rule="evenodd" '
                           'd="M100 100H500V400H100Z M150 160H220V280H150Z M350 160H430V280H350Z"/>'
                           '<rect fill="#eb7740" x="310" y="50" width="80" height="400"/>'),
        "window-frame": ('<path fill="#1c8875" fill-rule="evenodd" '
                         'd="M100 100H500V400H100Z M150 160H220V280H150Z M350 160H430V280H350Z '
                         'M120 115H480V385H120Z M140 130H450V370H140Z"/>'),
        "punched": ('<path fill="#1c8875" fill-rule="evenodd" '
                    'd="M100 100H380V310H100Z M250 120H270V150H250Z"/>'),
        "sliced": ('<rect fill="#1c8875" x="100" y="100" width="130" height="300"/>'
                   '<rect fill="#1c8875" x="310" y="100" width="190" height="300"/>'),
        "builder-rim": ('<path fill="#eb7740" fill-rule="evenodd" d="M180 100H680V420H180Z '
                        'M320 260C320 140 520 140 520 260C520 380 320 380 320 260Z"/>'),
        "arm-pair": ('<rect fill="#1c8875" x="200" y="200" width="450" height="100"/>'
                     '<rect fill="#eb7740" x="360" y="110" width="100" height="280"/>'
                     '<rect fill="#eb7740" x="200" y="200" width="160" height="100"/>'
                     '<rect fill="#eb7740" x="460" y="200" width="190" height="100"/>'),
        "compound-hole": ('<path fill="#1c8875" fill-rule="evenodd" '
                          'd="M100 100H380V310H100Z M250 120H270V150H250Z"/>'),
        "compound": ('<rect x="50" y="50" width="750" height="410" fill="#3757aa"/>'
                     '<g fill="#1c8875" stroke="#eb7740" stroke-width="8" stroke-linejoin="round">'
                     '<path fill-rule="evenodd" d="M100 100h330v320h-330Z M180 180h180v160h-180Z"/>'
                     '<rect x="550" y="100" width="170" height="185"/></g>'),
        "spirals": LEAF+spiral(350,3,True)+spiral(746,3.25,False),
        "sectors": (LEAF+'<path fill="none" stroke="#e69d23" stroke-width="3" stroke-linecap="round" '
                    'd="M350 100 A100 100 0 0 1 450 200"/>'
                    '<path fill="#e69d23" d="M600 100 A100 100 0 0 1 700 200 L600 200Z"/>'
                    '<path fill="#e69d23" d="M850 100 A100 100 0 0 0 750 200Z"/>'),
        "paired-petals": LEAF+''.join(
            f'<line x1="{a}" y1="{b}" x2="{c}" y2="{d}" stroke="#202332" stroke-linecap="round" stroke-width="6"/>'
            for a,b,c,d in ((440,124,475,124),(520,284,520,319),(360,364,325,364),(280,204,280,169),
                            (360,124,325,124),(520,204,520,169),(440,364,475,364),(280,284,280,319))),
        "tilted-mirror": LEAF+''.join(
            f'<line x1="{a}" y1="{b}" x2="{c}" y2="{d}" stroke="#202332" stroke-linecap="round" stroke-width="6"/>'
            for a,b,c,d in ((521,295,601,295),(481,255,481,175),(451,365,451,445),(411,325,331,325))),
        "petals": LEAF+''.join(
            f'<line x1="521" y1="295" x2="601" y2="295" stroke="#202332" stroke-linecap="round" stroke-width="6" transform="rotate({angle} 466 310)"/>'
            for angle in (0,90,180,270)),
        "speed": LEAF+f'<polygon points="{strip}" fill="#202332"/>'+''.join(
            f'<circle cx="{x}" cy="144" r="{r}" fill="#202332"/>' for x,r in speed),
        "built": '<rect x="200" y="200" width="260" height="100" fill="#eb7740"/>',
        "arm": cross+'<rect x="460" y="200" width="190" height="100" fill="#eb7740"/>',
        "behind": ('<line x1="210" y1="240" x2="810" y2="240" stroke="#202332" stroke-width="6" stroke-linecap="round"/>'
                   '<rect x="100" y="100" width="280" height="210" fill="#1c8875"/>'
                   '<rect x="250" y="120" width="300" height="230" fill="#eb7740"/>'),
        "cut-ink": LEAF+''.join(f'<line x1="{x}" y1="{y}" x2="{a}" y2="{y}" stroke="#202332" stroke-linecap="round" stroke-width="6"/>'
                                  for y in (224,304) for x,a in ((120,311),(329,591),(609,880))),
        "guides": LEAF+'<polyline points="377,261 530,261 388,405" stroke="#202332" fill="none" stroke-width="3" stroke-linejoin="round" stroke-linecap="round"/>',
        "trimmed": LEAF+''.join(f'<line x1="{x}" y1="{y}" x2="{a}" y2="{b}" stroke="#202332" stroke-linecap="round" stroke-width="6"/>'
                                 for x,y,a,b in ((120,224,320,224),(600,224,880,224),(725,124,725,399))),
        "grid-pen": LEAF+'<polyline points="320,192 512,320 657,333" stroke="#202332" fill="none" stroke-width="3" stroke-linejoin="round" stroke-linecap="round"/>',
        "broad": broad,
        "nib-angle": broad+'<ellipse cx="655" cy="164" rx="11" ry="2.75" transform="rotate(45 655 164)" fill="#202332"/>',
        "blob-door": ('<path fill="#202332" d="M200 150H300V350H500V150H600V450H200Z"/>'
                      '<rect x="250" y="213" width="300" height="22" fill="#202332"/>'),
        "blob-panes": ('<path fill="#202332" d="M200 150H300V350H500V150H600V450H200Z"/>'
                       '<rect x="250" y="213" width="300" height="22" fill="#202332"/>'
                       '<rect x="250" y="283" width="300" height="22" fill="#202332"/>'),
        "blob-sealed": '<rect x="200" y="150" width="400" height="300" fill="#202332"/>',
        "blob-union": (LEAF+'<path fill="none" stroke="#202332" stroke-width="22" '
                       'stroke-linecap="round" d="M200 300H600M400 180V420"/>'),
        "blob": blob,
        "blob-loop": loop,
        "blob-bridge": loop+'<path fill="none" stroke="#202332" stroke-width="22" stroke-linecap="round" d="M500 194V504"/>',
        "points": '<path fill="#125e98" d="M240 240C300 170 390 150 440 240L540 180L540 420H180Z"/>',
        "insert-top": '<path fill="#125e98" d="M160 260C160 100 480 100 480 260V440H160Z"/>',
        "insert-pull": '<path fill="#125e98" d="M160 260C160 180 240 80 320 80C400 80 480 180 480 260V440H160Z"/>',
        "insert-rings": '<path fill="#125e98" fill-rule="evenodd" d="M100 100H640V460H100Z M200 180H460V360H200Z"/>',
        "sculpt": '<path fill="none" stroke="#125e98" stroke-width="12" stroke-linejoin="round" stroke-linecap="round" d="M100 220L200 180L300 140L400 180L500 220"/>',
        "sculpt-pen": '<path fill="none" stroke="#125e98" stroke-width="12" stroke-linejoin="round" stroke-linecap="round" d="M100 220L200 170L300 140L400 170L500 220"/>',
        "points-symmetric": '<path fill="#125e98" d="M180 180C264 117 456 117 540 180C624 243 540 450 540 450H180C180 450 96 243 180 180Z"/>',
        "points-straight": '<path fill="#125e98" d="M180 180H540C624 243 540 450 540 450H180C180 450 96 243 180 180Z"/>',
        "grip-both": '<path fill="#125e98" d="M180 240C240 180 300 300 360 240C420 180 480 300 540 240V420H180Z"/>',
        "points-turn": '<path fill="#125e98" d="M290 90C360 150 360 240 270 290L540 180V420H180Z"/>',
        "points-handles": '<path fill="#125e98" d="M240 230C310 290 330 110 380 200L540 180V420H180Z"/>',
        "points-flip": '<path fill="#125e98" fill-rule="evenodd" d="M100 100H640V460H100Z M460 180H200L280 360H460Z"/>',
        "points-align": '<path fill="#125e98" d="M180 180C240 110 310 90 360 180H540V420H180Z"/>',
        "select-corners": '<path fill="#125e98" d="M180 220L220 180H500L540 220V420H180Z"/>',
        "select-contour": '<path fill="#125e98" fill-rule="evenodd" d="M100 100H640V460H100Z M200 180H460L500 375L200 360Z"/>',
        "points-compound": '<path fill="#125e98" fill-rule="evenodd" d="M100 100H640V460H100Z M260 195H520V375H260Z"/>',
        "swatches": ('<defs><linearGradient id="g" gradientUnits="userSpaceOnUse" x1="100" y1="70" x2="300" y2="70">'
                     '<stop offset="0" stop-color="red"/>'
                     '<stop offset=".5" stop-color="#125e98" stop-opacity=".4"/>'
                     '<stop offset="1" stop-color="blue"/></linearGradient></defs>'
                     '<rect x="100" y="70" width="200" height="200" fill="url(#g)" stroke="#b64d1c" '
                     'stroke-opacity=".6" stroke-width="12" stroke-linejoin="round"/>'),
        "saved-style": ('<defs><radialGradient id="r"><stop offset="0" stop-color="#ff0000"/>'
                        '<stop offset=".5" stop-color="#009977" stop-opacity=".4"/>'
                        '<stop offset="1" stop-color="#0000ff"/></radialGradient></defs>'
                        '<rect x="400" y="130" width="420" height="110" fill="url(#r)" '
                        'stroke="#402280" stroke-opacity=".6" stroke-width="12.25" stroke-linejoin="round"/>'),
        "sample-style": ('<defs><radialGradient id="r"><stop offset="0" stop-color="#ff0000"/>'
                         '<stop offset=".5" stop-color="#009977" stop-opacity=".4"/>'
                         '<stop offset="1" stop-color="#0000ff"/></radialGradient></defs>'
                         '<g fill="url(#r)" stroke="#402280" stroke-opacity=".6" stroke-width="12" stroke-linejoin="round">'
                         '<rect x="100" y="70" width="200" height="200"/>'
                         '<rect x="400" y="130" width="420" height="110"/></g>'
                         '<path d="M120 350H660" fill="none" stroke="#663399" stroke-width="14" stroke-linecap="round"/>'),
        "harmony": ('<rect x="100" y="100" width="220" height="200" fill="cyan"/>'
                    '<rect x="260" y="200" width="180" height="160" fill="red"/>'
                    '<rect x="500" y="100" width="180" height="120" fill="yellow"/>'
                    '<line x1="510" y1="330" x2="680" y2="330" stroke="cyan" opacity="0.5019607843137255" stroke-width="16" stroke-linecap="round"/>'
                    '<rect x="800" y="100" width="120" height="100" fill="#444444"/>'),
        "limit": ('<rect x="100" y="100" width="130" height="200" fill="#ff0000"/>'
                  '<rect x="240" y="100" width="130" height="200" fill="#0000ff"/>'
                  '<rect x="380" y="100" width="130" height="200" fill="#ff0000"/>'
                  '<rect x="520" y="100" width="130" height="200" fill="#0000ff" opacity=".5019607843137255"/>'
                  '<rect x="800" y="100" width="100" height="200" fill="#e01310"/>'),
        "match-library": ('<defs><linearGradient id="g" gradientUnits="userSpaceOnUse" x1="120" y1="100" x2="400" y2="100">'
                          '<stop offset="0" stop-color="#e64422"/><stop offset=".5" stop-color="#44aa00" stop-opacity=".4"/>'
                          '<stop offset="1" stop-color="#125e98"/></linearGradient></defs>'
                          '<rect x="100" y="100" width="320" height="220" fill="url(#g)" stroke="#125e98" '
                          'stroke-width="16" stroke-linejoin="round"/><rect x="750" y="100" width="140" height="140" fill="#ff0000"/>'),
        "all-paints": ('<defs><linearGradient id="g" gradientUnits="userSpaceOnUse" x1="120" y1="100" x2="400" y2="100">'
                       '<stop offset="0" stop-color="#660066"/><stop offset=".5" stop-color="#0000ff" stop-opacity="0"/>'
                       '<stop offset="1" stop-color="#ff0000"/></linearGradient></defs>'
                       '<rect x="100" y="100" width="320" height="220" fill="url(#g)" stroke="#00ff00" '
                       'stroke-width="16" stroke-linejoin="round"/><rect x="750" y="100" width="140" height="140" fill="#660066"/>'),
        "decimal-alpha": ('<rect x="100" y="100" width="120" height="120" fill="blue" fill-opacity=".5"/>'
                          '<rect x="300" y="100" width="120" height="120" fill="green" opacity=".5"/>'
                          '<path d="M100 300H420" fill="none" stroke="black" stroke-width="24" '
                          'stroke-opacity=".125" stroke-linecap="round"/>'),
        "same-stroke": ('<g stroke="#773344" stroke-width="8" fill="#125e98" stroke-linejoin="round">'
                        '<rect x="110" y="110" width="110" height="110"/>'
                        '<rect x="310" y="110" width="110" height="110"/></g>'
                        '<rect x="500" y="100" width="110" height="110" fill="#125e98" fill-opacity="0.5019607843137255"/>'
                        '<line x1="110" y1="360" x2="310" y2="360" stroke="#773344" stroke-width="12" stroke-linecap="round"/>'
                        '<rect x="690" y="100" width="110" height="110" fill="#773344"/>'
                        '<line x1="450" y1="350" x2="650" y2="350" stroke="#125e98" stroke-width="8" stroke-linecap="round"/>'),
        "palette": ('<rect x="100" y="100" width="220" height="200" fill="#5b29bf"/>'
                    '<rect x="260" y="200" width="180" height="160" fill="#3757aa"/>'
                    '<rect x="500" y="100" width="180" height="120" fill="#eb7740"/>'
                    '<line x1="510" y1="330" x2="680" y2="330" stroke="#5b29bf" opacity="0.5019607843137255" stroke-width="16" stroke-linecap="round"/>'
                    '<rect x="800" y="100" width="120" height="100" fill="#1c8875"/>'),
        "converted-fill": LEAF+'<rect fill="#e69d23" x="300" y="154" width="220" height="150"/>',
        # The rectangle removes exactly the right half of the cubic and a strip below it.
        "curve-divide": ('<path fill="#1c8875" d="M200 250 C200 200 250 175 300 175 V310 H400 V350 H200 Z"/>'
                         '<path fill="#eb7740" d="M300 175 C350 175 400 200 400 250 V310 H300 Z"/>'
                         '<path fill="#eb7740" d="M300 120 H460 V310 H400 V250 C400 200 350 175 300 175 Z"/>'),
        "builder-curve": '<path fill="#eb7740" d="M300 175 C350 175 400 200 400 250 V310 H300 Z"/>',
        "curve-cut": '<path fill="#1c8875" d="M200 250 C200 200 250 175 300 175 V310 H400 V350 H200 Z"/>',
        "clipped": '<path fill="#1c8875" d="M200 250 C200 200 250 175 300 175 L300 310 400 310 400 350 200 350 Z"/>',
        "local-ink": LEAF+'<line x1="120" y1="224" x2="880" y2="224" stroke="#202332" stroke-linecap="round" stroke-width="6"/>',
        "reduce-ink": LEAF+'<line x1="120" y1="224" x2="880" y2="224" stroke="#202332" stroke-linecap="round" stroke-width="6"/>',
        "distort-perspective": '<path fill="#125e98" d="M100 100H400L350 400Z"/>',
        "distort-envelope": '<path fill="#125e98" d="M100 100H400L350 400Q275 250 100 100Z"/>',
        "edge-zigzag": edge_ink+'L180 188 300 212 420 188 540 212 660 188 780 212 840 200'+edge_top,
        "edge-wave": (edge_ink+'C140 200 160 188 180 188 C220 188 260 212 300 212 '
                      'C340 212 380 188 420 188 S500 212 540 212 S620 188 660 188 '
                      'S740 212 780 212 C800 212 820 200 840 200'+edge_top),
        "warp-ink": LEAF+'<polyline fill="none" stroke="#202332" stroke-linecap="round" stroke-linejoin="round" '
                    'stroke-width="6" points="120,224 '+' '.join(
                        f"{424+i/4},{224+75*(1-(i/384)**2)**3}" for i in range(-384,385))+' 880,224"/>',
        "warp-compound": (f'<path fill="#125e98" fill-rule="evenodd" d="M100 100L{rim(100)}L650 100V450H100Z '
                          f'M240 150L{rim(150)}L510 150V400H240Z M740 130H810V200H740Z"/>'),
        "twirl": '<polygon fill="#125e98" points="150,200 '+' '.join(twist)+' 750,200 750,450 150,450"/>',
        "warp": f'<polygon fill="#125e98" points="150,200 {bend} 750,200 750,450 150,450"/>',
        "redrawn": ART[0]+'<polygon fill="#eb7740" points="638,190 670,190 670,270 605,270 605,238"/>'+ART[2],
        "expanded": LEAF+'<line x1="120" y1="224" x2="880" y2="224" stroke="#202332" stroke-linecap="round" stroke-width="6"/>',
        "extend-both": OUTLINE.replace("M140","M55,380L140").replace('820,300"', '820,300L940,400"'),
        "sketch-box": LEAF+'<rect x="300" y="200" width="300" height="200" fill="#202332"/>',
        "sketch-oval": LEAF+'<ellipse cx="500" cy="300" rx="120" ry="70" fill="none" stroke="#202332" stroke-width="3"/>',
        "sketch-twins": ('<path fill="#202332" d="M310 210L410 370H210Z M714 210L614 370H814Z"/>'+LEAF),
        "pencil-filled": LEAF+'<rect x="300" y="180" width="300" height="220" fill="#202332"/>',
        "pencil-loop": LEAF+'<rect x="300" y="180" width="300" height="220" fill="none" stroke="#202332" stroke-width="3" stroke-linejoin="round"/>',
        "arrow-bar": '<path fill="#125e98" opacity=".6" d="M200 165H220V190H600V147.5L720 200 600 252.5V210H220V235H200Z"/>',
        "arrow-swept": '<path fill="#125e98" opacity=".6" d="M200 200L235 170 260 190H720L700 165 780 200 700 235 720 210H260L235 230Z"/>',
        "stroke-inside": '<path fill="#125e98" fill-rule="evenodd" d="M200 200H500V400H200Z M240 240H460V360H240Z"/>',
        "stroke-outside": '<path fill="#125e98" fill-rule="evenodd" d="M160 160H540V440H160Z M200 200H500V400H200Z"/>',
        "stroke-square": '<path fill="none" stroke="#125e98" stroke-width="40" stroke-linecap="square" d="M200 200H500V400"/>',
        "stroke-flat": '<path fill="none" stroke="#125e98" stroke-width="40" stroke-linejoin="bevel" d="M200 200H500V400"/>',
        "stroke-frame": '<rect fill="none" stroke="#125e98" stroke-width="40" stroke-linejoin="round" x="200" y="200" width="300" height="200"/>',
        "stroke-import": ('<g stroke="#125e98" stroke-width="24" fill="none"><path d="M120 100H390V270"/>'
                          '<path stroke-miterlimit="1.1" stroke-linecap="square" d="M550 100H830V270"/>'
                          '<rect x="150" y="320" width="450" height="180" fill="#eb7740" stroke-opacity=".6"/></g>'
                          '<circle cx="590" cy="340" r="40" fill="#1c8875"/>'),
        "expanded-curve": OUTLINE,
        "mirror": ''.join(f'<line x1="{a}" y1="{y}" x2="{b}" y2="{y}" stroke="#202332" stroke-linecap="round" stroke-width="6"/>'
                          for a,b in ((120,300),(904,724)) for y in (124,528)),
        "mirror-pencil": ''.join(f'<line x1="{a}" y1="224" x2="{b}" y2="224" stroke="#202332" stroke-linecap="round" stroke-width="3"/>'
                                 for a,b in ((120,300),(904,724))),
        "stretched": ('<path fill="none" stroke="#125e98" stroke-width="6" stroke-linejoin="round" '
                      'stroke-linecap="round" d="M415,300C400,120 375,120 360,300L315,200C300,120 262.5,220 245,300"/>'),
        "inset": ART[0]+'<rect fill="#eb7740" x="613" y="198" width="49" height="64"/>'+ART[2],
        "offset-hole": ('<path fill="#1c8875" fill-rule="evenodd" d="M180 142 H480 A8 8 0 0 1 488 150 V450 '
                        'A8 8 0 0 1 480 458 H180 A8 8 0 0 1 172 450 V150 A8 8 0 0 1 180 142 Z M258 228H402V372H258Z"/>'),
        "offset-disk": '<circle fill="#1c8875" cx="320" cy="250" r="92"/>',
        "offset-round": ''.join(ART)+'<rect fill="#eb7740" x="597" y="182" width="81" height="96" rx="8"/>',
        "offset-bevel": ART[0]+'<polygon fill="#eb7740" points="597,190 605,182 670,182 678,190 678,270 670,278 605,278 597,270"/>'+ART[2],
        "outset": ART[0]+'<rect fill="#eb7740" x="604" y="189" width="67" height="82"/>'+ART[2],
        "blend": ('<rect fill="#204060" x="100" y="100" width="100" height="100"/>'
                  '<rect fill="#e08040" x="700" y="300" width="100" height="100"/>'
                  '<rect fill="#806050" x="400" y="200" width="100" height="100"/>'),
        "dropper": ('<rect fill="#eb7740" x="100" y="100" width="280" height="210"/>'
                    '<rect fill="#eb7740" opacity="0.5019607843137255" x="250" y="120" width="300" height="230"/>'),
        "pencil": LEAF+'<line x1="120" y1="224" x2="880" y2="224" stroke="#202332" stroke-linecap="round" stroke-width="3"/>',
        "union": ('<rect x="100" y="100" width="280" height="210" fill="#eb7740"/>'
                  '<rect x="250" y="120" width="300" height="230" fill="#eb7740"/>'),
        "intersect": '<rect x="250" y="120" width="130" height="190" fill="#eb7740"/>',
        "minus-front": ('<rect x="100" y="100" width="280" height="20" fill="#1c8875"/>'
                        '<rect x="100" y="120" width="150" height="190" fill="#1c8875"/>'),
        "minus-back": ('<rect x="380" y="120" width="170" height="230" fill="#eb7740"/>'
                       '<rect x="250" y="310" width="130" height="40" fill="#eb7740"/>'),
        "imported": ('<g transform="translate(120 40)" stroke="#fa4214" stroke-width="8" '
                     'stroke-linejoin="round" stroke-linecap="round" style="fill:#1c8875">'
                     '<g transform="scale(2)"><rect x="20" y="20" width="120" height="80" rx="10"/>'
                     '<circle cx="230" cy="120" r="35"/></g></g>'),
        "disk": ('<defs><radialGradient id="r" cx="320" cy="480" r="100" '
                 'gradientTransform="scale(1 .5)" gradientUnits="userSpaceOnUse">'
                 '<stop offset="0" stop-color="black"/><stop offset="1" stop-color="white"/>'
                 '</radialGradient></defs><polygon fill="url(#r)" points="180,300 350,120 520,300 350,390"/>'
                 +ART[1]+ART[2]),
        "fade-linear": ('<defs><linearGradient id="r" x1="300" y1="250" x2="500" y2="250" '
                        'gradientUnits="userSpaceOnUse"><stop offset="0" stop-color="black" stop-opacity="0"/>'
                        '<stop offset=".5" stop-color="#00ff00" stop-opacity="0.25098039215686274"/>'
                        '<stop offset="1" stop-color="blue"/></linearGradient></defs>'
                        '<rect width="500" height="300" x="200" y="100" fill="url(#r)" fill-opacity="0.5019607843137255"/>'),
        "fade-radial": ('<defs><radialGradient id="r" cx="300" cy="250" r="200" '
                        'gradientUnits="userSpaceOnUse"><stop offset="0" stop-color="black" stop-opacity="0"/>'
                        '<stop offset=".5" stop-color="#00ff00" stop-opacity="0.25098039215686274"/>'
                        '<stop offset="1" stop-color="blue"/></radialGradient></defs>'
                        '<rect width="500" height="300" x="200" y="100" fill="url(#r)" fill-opacity="0.5019607843137255"/>'),
        "gradient": ('<defs><linearGradient id="r" x1="300" y1="240" x2="400" y2="240" '
                     'gradientUnits="userSpaceOnUse"><stop offset="0" stop-color="black"/>'
                     '<stop offset="1" stop-color="white"/></linearGradient></defs>'
                     '<polygon fill="url(#r)" fill-opacity="0.5019607843137255" stroke="#fa4214" '
                     'stroke-width="8" stroke-linejoin="round" points="180,300 350,120 520,300 350,390"/>'
                     +ART[1]+ART[2]),
        "border": ('<polygon fill="#1c8875" fill-opacity="0.5019607843137255" stroke="#fa4214" '
                   'stroke-opacity="0.2549019607843137" stroke-width="32" stroke-linejoin="round" '
                   'points="180,300 350,120 520,300 350,390"/>'+ART[1]+ART[2]),
        "paint": ('<polygon fill="none" stroke="#5b29bf" stroke-width="32" stroke-linejoin="round" '
                  'opacity="0.5019607843137255" points="180,300 350,120 520,300 350,390"/>'+ART[1]+ART[2]),
        "bent": '<path fill="#1c8875" d="M180 300C196.6666666667 192 253.3333333333 132 350 120L520 300 350 390Z"/>'+ART[1]+ART[2],
        "rounded": ART[0]+'<rect fill="#eb7740" x="605" y="190" width="65" height="80" rx="16"/>'+ART[2],
        "stacked": ('<rect fill="#eb7740" x="250" y="120" width="300" height="230"/>'
                    '<rect fill="#3757aa" x="300" y="160" width="310" height="240"/>'
                    '<rect fill="#1c8875" x="100" y="100" width="280" height="210"/>'),
        "local-fit": '<path fill="#1c8875" d="M100 100H200L225 102L250 100H300V280H100Z"/>',
        "simplified": '<rect x="100" y="100" width="200" height="180" fill="#1c8875"/>',
        "refit": OUTLINE,
        "rotated": ('<path fill="none" stroke="#125e98" stroke-width="12" stroke-linejoin="round" '
                    'stroke-linecap="round" d="M360 190C450 220 450 270 360 300L410 390C450 420 400 495 360 530"/>'),
        "reverse": OUTLINE,
        "joined": OUTLINE,
        "inserted": "".join(ART),
        "opacity": '<g opacity=".49">'+"".join(ART)+"</g>",
        "key": translate(ART[0],68,-120)+ART[1]+translate(ART[2],-38,-180),
        "arranged": translate(ART[0],0,60)+translate(ART[1],-15,180)+ART[2],
        "mirror-wing": ('<defs><linearGradient id="g" gradientUnits="userSpaceOnUse" x1="400" y1="150" x2="550" y2="150">'
                        '<stop offset="0" stop-color="#ED6240"/><stop offset="1" stop-color="#4C32BA"/></linearGradient></defs>'
                        +wing+'<g transform="matrix(0 1 1 0 50 -50)">'+wing+'</g>'),
        "fan-cw": '<path fill="#1c8875" d="M400 280H440L400 320Z M320 400V440L280 400Z M200 320H160L200 280Z"/>',
        "fan-ccw": '<path fill="#1c8875" d="M400 280H440L400 320Z M280 200V160L320 200Z M200 320H160L200 280Z"/>',
        "fan-upright": ''.join(translate('<path fill="#1c8875" d="M280 280H320L280 320Z"/>',x,y)
                               for x,y in [(120,0),(60*sqrt(2),)*2,(0,120)]),
        "brick-flip": ('<g fill="#1c8875"><path d="M100 100H180L100 160Z"/>'
                       '<path d="M196 160H276L196 100Z"/><path d="M292 100H372L292 160Z"/>'
                       '<path d="M228 172H148L228 232Z"/><path d="M324 232H244L324 172Z"/>'
                       '<path d="M420 172H340L420 232Z"/></g>'),
        "grid": "".join(translate(LEAF,96*col,pitch*row)
                        for row in range(3) for col in range(4)),
        "shapes": (polygon(240,[120]*7)+polygon(525,[120,60]*6)
                   +'<rect x="690" y="84" width="240" height="240" rx="60" fill="#e69d23"/>')
    }


def render(inkscape, svg, png):
    subprocess.run([inkscape,str(svg),"--export-width=2048","--export-type=png",
                    f"--export-filename={png}"],check=True,capture_output=True,timeout=45)
    with Image.open(png) as raw:
        assert raw.size==(2048,1304)
        return raw.convert("RGBA").convert("RGBa")


def compare(name, expected, actual):
    # Inspect each premultiplied channel, including alpha. Permit a subpixel
    # difference at a curved boundary, never an interior change or displacement.
    diff = ImageChops.difference(expected,actual)
    channels = diff.split()
    peak = channels[0]
    for channel in channels[1:]:
        peak = ImageChops.lighter(peak,channel)
    alpha = expected.getchannel(3)
    edge = ImageChops.difference(alpha.filter(ImageFilter.MaxFilter(3)),
                                 alpha.filter(ImageFilter.MinFilter(3)))
    if name in ("imported","arch","slide","stroke-import"):
        # The inner edge of an opaque stroke over a solid fill has constant
        # alpha. Use the reference red channel to locate that edge too.
        # Dark letters cross a blue guide in both path lettering comparisons.
        channel = expected.getchannel(2 if name in ("arch","slide") else 0)
        edge = ImageChops.lighter(edge,ImageChops.difference(
            channel.filter(ImageFilter.MaxFilter(3)),channel.filter(ImageFilter.MinFilter(3))))
        assert peak.getextrema()[1] <= 32
    delta = ImageChops.subtract(peak,edge)
    histogram = peak.histogram()
    changed = expected.width*expected.height-histogram[0]
    print(name,"different pixels",changed,"peak",peak.getextrema()[1],
          "outside edge tolerance",delta.getextrema()[1])
    if name == "stroke-import":
        # Inkscape rounds stroke-opacity and an equivalent path opacity
        # differently by one premultiplied channel level. Only antialiased
        # edges of the foreground disk may differ by more than that.
        assert delta.getextrema()[1] <= 1 and sum(histogram[2:]) <= 600
        return
    if name == "spirals":
        # Both sides of about 3350 points of curved stroke at 2x.
        assert delta.getextrema()[1] <= 2 and peak.getextrema()[1] <= 64 and changed < 18000
        return
    if name == "arch":
        # Compare the flattened baseline to an independently integrated cubic.
        assert delta.getextrema()[1] <= 2 and peak.getextrema()[1] <= 24 and changed <= 5500
        return
    if name == "pattern-ring":
        # Ten independently fitted sectors have over 3,600 px of boundary
        # at 2x. Allow up to 20% coverage error only at antialiased edges.
        assert delta.getextrema()[1] == 0 and peak.getextrema()[1] <= 51 and changed <= 4000
        return
    if name == "import-arcs":
        # Three independently tessellated arcs, including both edges of a stroke.
        assert delta.getextrema()[1] == 0 and peak.getextrema()[1] <= 32 and changed <= 3000
        return
    if name in ("fitted","templates","parity","disk-stops"):
        # Reparameterizing the unit-square or unit-disk gradients can round any ramp pixel.
        assert peak.getextrema()[1] <= 1
        assert channels[3].getextrema()[1] == 0
        return
    if name == "fade-radial":
        # A transformed unit disk rounds varying alpha as well as color.
        assert peak.getextrema()[1] <= 1
        return
    if name == "disk":
        # The reference uses a radius of 100 and the export uses a unit disk.
        # Equivalent transforms round differently across the continuous ramp.
        assert peak.getextrema()[1] <= 1 and changed < 0.1 * (3.142 * 200 * 100)
        return
    assert delta.getextrema()[1] <= 2 and changed <= 2500, name


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("evidence",type=Path)
    args = parser.parse_args()
    ink = shutil.which("inkscape") or "/Applications/Inkscape.app/Contents/MacOS/inkscape"
    with tempfile.TemporaryDirectory() as directory:
        tmp = Path(directory)
        for name, body in references().items():
            reference = tmp/"reference.svg"
            reference.write_text(PAGE+body+"</svg>")
            compare(name,render(ink,reference,tmp/"reference.png"),
                    render(ink,args.evidence/f"{name}.svg",tmp/"actual.png"))
