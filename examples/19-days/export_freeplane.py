"""Create a Freeplane comparison fixture from the editable Moxi example."""
import json
import sys
from pathlib import Path
from xml.etree import ElementTree as ET


def document(nodes):
    tree = ET.Element("map", version="freeplane 1.9.8")
    elements = {}
    for node in nodes:
        parent = tree if node["parent"] is None else elements[node["parent"]]
        item = ET.SubElement(parent, "node", TEXT=node["text"], ID=node["id"])
        elements[node["id"]] = item
        if node["parent"] is None:
            item.set("STYLE", "oval")
            item.set("BACKGROUND_COLOR", node["color"])
        else:
            item.set("POSITION", node["side"])
            ET.SubElement(item, "edge", COLOR=node["color"])
    return ET.ElementTree(tree)


if __name__ == "__main__":
    nodes = json.loads(Path(__file__).with_name("map.json").read_text())
    document(nodes).write(sys.stdout.buffer, encoding="utf-8", xml_declaration=True)
