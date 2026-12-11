"""Export reference geometry and typography for the native Moxi demo."""
import json
from collections import Counter
from pathlib import Path
from export_native import escape

HERE = Path(__file__).resolve().parent


def encode(nodes, style):
    ids = {node["id"]: i for i, node in enumerate(nodes, start=1)}
    slots = Counter()
    cx, cy, rx, ry = style["rootEllipse"]
    yield "\t".join(map(str, ("MOXI-BRANCH-THEME", 1, style["fontFamily"].split(",")[0],
                             round(style.get("appKitTopicSize", style["topicSize"])*1000), round(style["rootSize"]*1000),
                             round(style["strokeWidth"]*1000), int(style["rootFill"][1:], 16),
                             int(style["rootStroke"][1:], 16), int(style["textColor"][1:], 16))))
    for node in nodes:
        parent = node["parent"]
        if parent is None:
            x, y, w, h = cx-rx, cy-ry, rx*2, ry*2
        else:
            x = min(node["inner"], node["end"])
            w = abs(node["inner"]-node["end"])
            h = style["topicSize"]+4
            y = node["lineY"]+0.5-h
        row = (ids[node["id"]], ids.get(parent, -1), slots[parent],
               -1 if node["side"] == "left" else 1, int(node["color"][1:], 16),
               *(round(z*1000) for z in (x, y, w, h, node["x"]-x, node["y"]-y)),
               escape(node["text"]))
        yield "\t".join(map(str, row))
        slots[parent] += 1


if __name__ == "__main__":
    print("\n".join(encode(json.loads((HERE/"map.json").read_text()),
                            json.loads((HERE/"renderer-style.json").read_text()))))
