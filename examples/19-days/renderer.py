"""Render editable topics as Moxi drawing commands and host their interactive SVG view."""
import argparse
import json
import math
import sys
from html import escape
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[1] / "python"))
from moxi.component import Point, Rect
from moxi.drawing import Color, CommandKind, Scene


def rgb(value):
    return Color(*(int(value[i:i+2], 16) / 255 for i in (1, 3, 5)))


def css(color):
    return "#" + "".join(f"{round(v * 255):02x}" for v in color[:3])


def curve(scene, a, b, color, width):
    # Sample a horizontal-tangent cubic into the public Scene's line primitive.
    middle = (a.x + b.x) / 2
    last = a
    for i in range(1, 25):
        t = i / 24
        u = 1 - t
        point = Point(u**3*a.x + 3*u*t*middle + t**3*b.x,
                      (u**3 + 3*u*u*t)*a.y + (3*u*t*t + t**3)*b.y)
        scene.line(last, point, color, width)
        last = point


def svg_scene(scene):
    parts = []
    points = []
    def flush():
        if points:
            parts.append(f'<path fill="none" stroke="{stroke}" stroke-width="{width}" d="M' +
                         ' L'.join(f'{x:.2f},{y:.2f}' for x,y in points) + '"/>')
            points.clear()
    stroke, width = "", 0
    for cmd in scene.commands:
        if cmd.kind == CommandKind.LINE:
            color = css(cmd.stroke)
            if points and (points[-1] != cmd.start or color != stroke or width != cmd.stroke_width):
                flush()
            if not points:
                points.append(cmd.start)
                stroke, width = color, cmd.stroke_width
            points.append(cmd.end)
        elif cmd.kind == CommandKind.TEXT:
            flush()
            parts.append(f'<text x="{cmd.bounds.x}" y="{cmd.bounds.y}" font-size="{cmd.font_size}" fill="{css(cmd.fill)}">{escape(cmd.text)}</text>')
        elif cmd.kind == CommandKind.ROUNDED_RECT:
            flush()
            r = cmd.bounds
            parts.append(f'<ellipse cx="{r.x+r.width/2}" cy="{r.y+r.height/2}" rx="{r.width/2}" ry="{r.height/2}" fill="{css(cmd.fill)}" stroke="{css(cmd.stroke)}" stroke-width="{cmd.stroke_width}"/>')
    flush()
    return ''.join(parts)


def render():
    nodes = json.loads((HERE/'map.json').read_text())
    style = json.loads((HERE/'renderer-style.json').read_text())
    by_id = {n['id']: n for n in nodes}
    root = next(n for n in nodes if n['parent'] is None)
    cx, cy, rx, ry = style['rootEllipse']
    edges, groups = [], []
    for n in nodes:
        key = escape(str(n['id']), quote=True)
        attr = f'data-id="{key}"'
        scene = Scene()
        if n is root:
            scene.rounded_rect(Rect(cx-rx,cy-ry,2*rx,2*ry), rgb(style['rootFill']), ry,
                               stroke=rgb(style['rootStroke']), stroke_width=style['strokeWidth'])
        else:
            p = by_id[n['parent']]
            left = n['side'] == 'left'
            inner = n.get('inner', n['x'] + len(n['text'])*4.8 if left else n['x']-2)
            b = Point(inner, n.get('lineY', n['y']+style['underlineGap'])+0.5)
            if p is root:
                offset = max(-.55,min(.55,(b.y-cy)/150))
                a = Point(cx + (-1 if left else 1)*rx*math.sqrt(1-offset**2), cy+ry*offset)
            else:
                a = Point(p['end'], p.get('lineY', p['y']+style['underlineGap'])+0.5)
            color = rgb(n['color'])
            curve(scene,a,b,color,style['strokeWidth'])
            scene.line(b,Point(n['end'],b.y),color,style['strokeWidth'])
            edges.append(f'<g {attr}>{svg_scene(scene)}</g>')
            scene = Scene()
        scene.text(n['text'],Rect(n['x'],n['y'],0,0), rgb(style['textColor']),
                   font_size=style['rootSize'] if n is root else style['topicSize'])
        parent = '' if n is root else escape(str(n['parent']), quote=True)
        has_children = any(c['parent']==n['id'] for c in nodes)
        expanded = ' aria-expanded="true"' if has_children else ''
        groups.append(f'<g {attr} data-parent="{parent}" role="treeitem" aria-level="{level(n,by_id)}" tabindex="{0 if n is root else -1}" aria-selected="false"{expanded} aria-label="{escape(n["text"],quote=True)}">{svg_scene(scene)}</g>')
    return (HERE/'renderer.html').read_text().replace('<!--SCENE-->', ''.join(edges+groups)).replace('FONT_FAMILY',escape(style['fontFamily'],quote=True))


def level(n, by_id):
    depth = 1
    while n['parent'] is not None:
        n = by_id[n['parent']]
        depth += 1
    return depth


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path.split('?')[0] not in ('/', '/index.html'):
            self.send_error(404)
            return
        data = render().encode()
        self.send_response(200)
        self.send_header('Content-Type','text/html; charset=utf-8')
        self.send_header('Content-Length',str(len(data)))
        self.end_headers()
        self.wfile.write(data)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--html', type=Path, help='write a standalone interactive HTML file')
    parser.add_argument('--port', type=int, default=8019)
    args = parser.parse_args()
    if args.html:
        args.html.write_text(render(), encoding='utf-8')
        sys.exit(0)
    with ThreadingHTTPServer(('127.0.0.1',args.port),Handler) as server:
        print(f'Open http://127.0.0.1:{server.server_port}',flush=True)
        server.serve_forever()
