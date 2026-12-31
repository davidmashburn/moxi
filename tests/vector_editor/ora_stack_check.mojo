"""OpenRaster stack admission and exact layer properties."""
from std.sys import argv
from moxi.compositing import BlendMode
from moxi_vector.ora_stack import read_stack, MAX_STACK_BYTES, MAX_STACK_LAYERS
from moxi_vector.studio import LayerStyle, PixelOrigin


def xml(s: String) -> List[UInt8]:
    var data = List[UInt8]()
    for b in s.as_bytes():
        data.append(b)
    return data^


def wrap(body: String) -> String:
    return String("<image w='97' h='81'><stack>",body,"</stack></image>")


def reject(var data: List[UInt8]) raises:
    try:
        _ = read_stack(data^)
    except:
        return
    raise Error("Unexpected OpenRaster admission")


def verify(var data: List[UInt8]) raises:
    var doc = read_stack(data^)
    assert doc.width == 97 and doc.height == 81 and doc.selected == 1
    assert len(doc.layers) == 3
    ref top = doc.layers[0]
    assert top.name == "風" and top.source == "data/000.png"
    assert top.origin == PixelOrigin(66,51)
    assert top.style == LayerStyle(False,True,75,BlendMode.SCREEN)
    ref middle = doc.layers[1]
    assert middle.name == "Shade & ink" and middle.source == "data/001.png"
    assert middle.origin == PixelOrigin(-4,18)
    assert middle.style == LayerStyle(True,False,60,BlendMode.MULTIPLY)
    ref bottom = doc.layers[2]
    assert bottom.name == "Paper" and bottom.source == "data/002.png"
    assert bottom.origin == PixelOrigin(0,0)
    assert bottom.style == LayerStyle(True,False,100)


def main() raises:
    if len(argv()) > 1:
        with open(argv()[1],"r") as f:
            verify(f.read_bytes())
    var layer = String("<layer src='data/002.png' name='Paper'/>")
    var pair = String(
        "<layer name='&#x98a8;' x='+66' y='51' src='data/000.png' opacity='.7500' ",
        "composite-op='svg:screen' visibility='hidden' edit-locked='true' />",
        "<!-- second -->",
        "<layer src='data/001.png' name='Shade &amp; ink' selected='true' ",
        "x='-4' y='18' opacity='0.6' composite-op='svg:multiply'></layer>")
    verify(xml(String("<?xml version='1.0' encoding='UTF-8'?>",wrap(pair+layer),"<!--end-->")))
    verify(xml(String("<image w='97' h='81' version='0.0.6'><stack>",pair,layer,"</stack></image>")))
    var all = String()
    for i in range(MAX_STACK_LAYERS):
        all += String("<layer src='data/f",i,".png'/>")
    var full = read_stack(xml(wrap(all)))
    assert len(full.layers) == MAX_STACK_LAYERS and full.selected == -1
    reject(xml(wrap(all+layer)))
    for i in range(1,BlendMode.COUNT):
        var doc = read_stack(xml(wrap(String("<layer src='data/f.png' composite-op='svg:",
                                                BlendMode(i).css(),"'/>"))))
        assert doc.layers[0].style.mode == BlendMode(i)
    for body in ["", "<stack/>", "<layer/>", "<layer src='data/a.png'>",
                 "<layer src='data/../a.png'/>","<layer src='data/a.svg'/>",
                 "<layer src='mergedimage.png'/>","<layer src='data//b.png'/>",
                 "<layer src='data/x.png'><filter/></layer>"]:
        reject(xml(wrap(body)))
    for attr in ["x=''", "y='-'", "x='0.0'", "y='1048577'", "x='99999999999999999999'",
                 "x='2' x='3'", "selected='yes'", "edit-locked='1'", "visibility='foo'",
                 "opacity='0'", "opacity='1.001'", "opacity='0.00001'", "opacity='-0.5'",
                 "opacity='NaN'", "opacity='0.1.0'", "opacity='.'", "opacity='2'",
                 "composite-op='svg:plus'", "composite-op='normal'", "mask='1'",
                 "name='&bad;'", "name='&#xD800;'", "name='&#1114112;'", "name='&#0;'",
                 "name='&#x;'", "name='&amp'", "name='<x>'"]:
        reject(xml(wrap(String("<layer src='data/f.png' ",attr,"/>"))))
    for bad in [chr(0xFFFE),chr(0xFFFF),String("&#65534;"),String("&#xFFFF;")]:
        reject(xml(wrap(String("<layer src='data/f.png' name='a",bad,"b'/>"))))
    reject(xml(wrap(String(layer,layer))))
    reject(xml(wrap(pair+"<layer src='data/new.png' selected='true'/>")))
    for root in ["w='0' h='1'", "w='1'", "w='1' h='1' version='0.0.7'", "w='1' h='1' mode='x'"]:
        reject(xml(String("<image ",root,"><stack>",layer,"</stack></image>")))
    var valid = wrap(layer)
    reject(xml(String(valid,valid)))
    reject(xml(valid+"text"))
    reject(xml("<!DOCTYPE image>"+valid))
    reject(xml("<!--x--><?xml version='1.0'?>"+valid))
    for i in range(valid.byte_length()):
        reject(xml(String(from_utf8=valid.as_bytes()[:i])))
    reject(List[UInt8](length=MAX_STACK_BYTES+1,fill=32))
    print("Passed OpenRaster stack order, names, origin, modes, flags, limits and malformed input")
