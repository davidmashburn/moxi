"""Serve immutable local views. Each URL is a replayable synthetic snapshot."""
import argparse
from dataclasses import replace
from html import escape
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from itertools import combinations
from math import dist
from pathlib import Path
from urllib.parse import parse_qs, urlencode, urlsplit
from xml.etree import ElementTree as ET

from moxi import Figure, PlotSpec
from model import COLLECTIONS, Domain, View, Visibility

SVG = "{http://www.w3.org/2000/svg}"
ET.register_namespace("", SVG[1:-1])
STYLE = Path(__file__).with_name("style.css").read_text()


def url(view, **changes):
    state = replace(view, **changes)
    params = dict(domain=state.domain.value, selected=state.selected, deleted=state.deleted,
                  filtered=int(state.filtered), grouped=int(state.grouped))
    if state.trial:
        params["trial"] = state.trial
    return "?" + urlencode(params, doseq=True)


def add_label(link, name, x, y, width, occupied):
    """Prefer the inward side, then the other side, then just the named dot."""
    # Reserve a conservative box for the short fixture names at 16px.
    extent = 12 * len(name)
    top, bottom = y - 11, y + 11
    inward = 1 if x < width / 2 else -1
    for direction in (inward, -inward):
        anchor = x + direction * 15
        left, right = sorted((anchor, anchor + direction * extent))
        if left < 0 or right > width:
            continue
        if any(left < x1 and right > x0 and top < y1 and bottom > y0
               for x0, y0, x1, y1 in occupied):
            continue
        occupied.append((left, top, right, bottom))
        ET.SubElement(link, SVG + "text", x=str(anchor), y=str(y),
                      attrib={"dominant-baseline": "central",
                              "text-anchor": "start" if direction > 0 else "end"}).text = name
        return


def plot(view, marks=None):
    if marks is None:
        marks = view.marks()
    if not marks:
        return "<p>No visible marks.</p>"
    spec = PlotSpec()
    spec.add_scatter("Visible sources", color=(0.03, 0.42, 0.43, 1))
    width, radius = 360, 9
    figure = Figure([dict(x=m.x, y=m.y) for m in marks], spec, width=width, height=220)
    tree = ET.fromstring(figure.to_svg())
    # An edited fixture can put two IDs under one pointer. Check the actual
    # SVG centers, including any rounding performed by the renderer.
    centers = [(float(c.get("cx")), float(c.get("cy"))) for c in tree.iter(SVG + "circle")]
    if any(dist(a, b) < 2 * radius for a, b in combinations(centers, 2)):
        return "<p>Plot marks overlap. Select an ID in the source table or change the readings.</p>"

    # Reserve every circle before placing the short fixture labels.
    occupied = [(x - 11, y - 11, x + 11, y + 11) for x, y in centers]
    groups = {row.key: row.group for row in view.collection.sources}
    for group in tree.iter(SVG + "g"):
        for circle in group.findall(SVG + "circle"):
            x, y = float(circle.get("cx")), float(circle.get("cy"))
            hit = figure.hit_test(x, y)
            mark = marks[hit["row_index"]]
            key = mark.members[0]
            name = groups[key] if view.grouped else key
            label = f"Select {name}"
            if view.grouped:
                label += " (" + ", ".join(mark.members) + ")"
            link = ET.SubElement(group, SVG + "a", href=url(view, selected=mark.members),
                                 attrib={"aria-label": label})
            ET.SubElement(link, SVG + "title").text = label
            group.remove(circle)
            link.append(circle)
            circle.set("r", str(radius))
            add_label(link, name, x, y, width, occupied)
            if set(view.selected).intersection(mark.members):
                circle.set("class", "picked")
    return ET.tostring(tree, encoding="unicode")


def filter_note(view, marks):
    """Compare with the same collection and deletions, with just the filter lifted."""
    if not (view.grouped and view.filtered):
        return ""
    visible = {key for mark in marks for key in mark.members}
    groups = {row.key: row.group for row in view.collection.sources}
    notes = []
    for mark in replace(view, filtered=False).marks():
        hidden = [key for key in mark.members if key not in visible]
        if hidden:
            group = groups[mark.members[0]]
            measure = view.collection.measure.lower()
            text = f"{group} · Mean {measure} {mark.y} before hiding {', '.join(hidden)}."
            if len(hidden) == len(mark.members):
                text += " No contributors remain."
            notes.append(f'<p class="comparison">{escape(text)}</p>')
    return "".join(notes)


def mean_links(view, marks):
    """Use the plot's exact source sets, even when a filter removes a member."""
    if not view.grouped or not marks:
        return ""
    data = view.collection
    sources = {row.key: row for row in data.sources}
    x_axis = data.axes.split(" × ")[0]
    links = []
    for mark in marks:
        rows = [sources[key] for key in mark.members]
        count = len(rows)
        selected = sum(key in view.selected for key in mark.members)
        selection = f" · {selected} of {count} selected" if selected else ""
        calculation = ""
        if count > 1:
            terms = " + ".join(str(row.y) for row in rows)
            calculation = f"({terms}) ÷ {count} = "
        href = url(view, selected=mark.members)
        style = ' class="picked"' if selected else ""
        links.append(
            f'<li><a href="{escape(href)}"{style}>'
            f'<span><strong>{escape(rows[0].group)}</strong> {escape(", ".join(mark.members))}</span> '
            f'<span>{escape(x_axis)} {mark.x}{selection}</span> '
            f'<span>{escape(data.measure)} {calculation}<b>{mark.y}</b></span></a></li>'
        )
    return '<ul class="means" aria-label="Select contributing sources">' + "".join(links) + "</ul>"


def experiment(view):
    data = COLLECTIONS[view.domain]
    if not data.sources:
        return ""
    first = data.sources[0]
    if first.key in view.deleted or not (view.grouped or view.trial):
        return ""
    prompt = f"Try {escape(first.key)} {escape(data.measure.lower())}"
    if view.filtered:
        row = view.collection.sources[0]
        state = "included" if view.visibility(row) is Visibility.VISIBLE else "excluded"
        prompt += f'<span>Filter ≥ {data.threshold} · Current value {row.y} {state}</span>'
    controls = []
    for trial in ("", *data.trial_values()):
        label = trial or f"Original {first.y}"
        if trial == view.trial:
            controls.append(f'<strong aria-current="true">{label}</strong>')
        else:
            href = escape(url(view, trial=trial))
            controls.append(f'<a href="{href}#chart" aria-describedby="trial-prompt">{label}</a>')
    return (f'<div class="trial"><b id="trial-prompt">{prompt}</b>'
            f'<div>{" ".join(controls)}</div></div>')


def render(view, message=""):
    data = view.collection
    marks = view.marks()

    def action(label, href, active=False, style=""):
        return (f'<a class="button {"picked" if active else ""}" style="{style}" '
                f'href="{escape(href, quote=True)}">{escape(label)}</a>')
    rows, cards = [], []
    for row in view.visible():
        def pick(style=""):
            return action(row.key, url(view, selected=(row.key,)), row.key in view.selected, style)
        rows.append(f"<tr><td>{pick()}</td><td>{escape(row.group)}</td><td>{row.x}</td><td>{row.y}</td></tr>")
        cards.append(pick(f"left:{row.left}%;top:{row.top}%"))
    if view.selected:
        refs = " · ".join(f"{escape(r.key)} ({view.visibility(r).value})" for r in data.sources
                          if r.key in view.selected)
        status = f"<b>Selected sources</b> {refs}"
        if rows and len(view.selected) > 1:
            status += " <span>To delete, select one visible ID in the table.</span>"
    elif rows:
        status = "<b>No source selected</b> Select an ID or plot mark to trace a source."
    else:
        status = "<b>No visible sources</b>"
    if not rows:
        if view.filtered and len(view.deleted) < len(data.sources):
            status += " <span>Choose Show all values to see the filtered sources.</span>"
        else:
            status += " <span>Reset the collection to see all sources.</span>"
    other = next(d for d in Domain if d != view.domain)
    mode = "Group means" if view.grouped else "Individual readings"
    controls = [
        action("Show all values" if view.filtered else f"{data.measure} ≥ {data.threshold}",
               url(view, filtered=not view.filtered), view.filtered),
        action("Individual marks" if view.grouped else "Group means",
               url(view, grouped=not view.grouped) + ("#chart" if not view.grouped else "")),
        (action("Delete selection", url(view) + "&delete=1") if view.can_delete()
         else '<button class="button" disabled>Delete selection</button>'),
        action("Reset collection", url(View(view.domain))),
    ]
    return f"""<!doctype html><html lang="en"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>{data.title} · Source Atlas</title><style>{STYLE}</style>
<main><header><div>Source Atlas</div>{action(COLLECTIONS[other].title, url(View(other)))}</header>
<h1>{data.title}</h1><nav aria-label="View controls">{' '.join(controls)}</nav>
<p class="status">{status}</p>
{f'<p role="alert">{escape(message)}</p>' if message else ''}
<div class="panels"><section><h2>Source table</h2><table><thead><tr>
<th>ID</th><th>Group</th><th>{data.axes.split(' × ')[0]}</th><th>{data.measure}</th></tr></thead>
<tbody>{''.join(rows)}</tbody></table></section>
<section id="chart"><h2>{mode}</h2><div id="plot">{plot(view, marks)}</div><p>{data.axes} · Axes rescale to visible marks.</p>
{filter_note(view, marks)}{mean_links(view, marks)}{experiment(view)}</section>
<section><h2>{data.canvas}</h2><div class="canvas">{''.join(cards)}</div></section></div>
<footer>Synthetic collection · Group marks select all contributing sources.</footer></main></html>"""


def snapshot(query):
    params = parse_qs(query, keep_blank_values=True)
    for field in ("filtered", "grouped", "delete"):
        if field in params and params[field] not in (["0"], ["1"]):
            raise ValueError(f"Invalid {field} flag.")
    if len(params.get("domain", [])) > 1:
        raise ValueError("Choose one collection.")
    if "trial" in params and (len(params["trial"]) != 1 or not params["trial"][0]):
        raise ValueError("Choose one trial.")
    view = View(Domain(params.get("domain", [Domain.SPECIMEN.value])[0]),
                tuple(params.get("selected", [])), tuple(params.get("deleted", [])),
                params.get("filtered") == ["1"], params.get("grouped") == ["1"],
                params.get("trial", [""])[0])
    if params.get("delete") == ["1"]:
        try:
            return 303, url(view.delete())
        except ValueError as error:
            return 200, render(view, str(error))
    return 200, render(view)


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        parts = urlsplit(self.path)
        if parts.path != "/":
            self.send_error(404)
            return
        try:
            status, body = snapshot(parts.query)
        except ValueError:
            self.send_error(400, "Invalid collection snapshot")
            return
        self.send_response(status)
        if status == 303:
            self.send_header("Location", body)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.end_headers()
        if status == 200:
            self.wfile.write(body.encode())


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, default=8118)
    with ThreadingHTTPServer(("127.0.0.1", parser.parse_args().port), Handler) as server:
        print(f"http://127.0.0.1:{server.server_port}/", flush=True)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass
