"""Export the map.json topic tree to Moxi's native mind map format on stdout."""
import json
from pathlib import Path


def escape(text):
    return text.replace("\\", "\\\\").replace("\t", "\\t").replace("\n", "\\n").replace("\r", "\\r")


def encode(nodes):
    ids = {node["id"]: i for i, node in enumerate(nodes, start=1)}
    root, = (node for node in nodes if node["parent"] is None)
    yield f"MOXI-MINDMAP\t1\t{ids[root['id']]}\t{len(nodes) + 1}\t0"
    for node in nodes:
        parent = -1 if node["parent"] is None else ids[node["parent"]]
        side = -1 if node["side"] == "left" else 1
        yield "\t".join(map(str, ["T", ids[node["id"]], parent, side, 0, 0, 0,
                                 escape(node["text"]), "", "", "", ""]))


if __name__ == "__main__":
    nodes = json.loads(Path(__file__).with_name("map.json").read_text())
    print("\n".join(encode(nodes)))
