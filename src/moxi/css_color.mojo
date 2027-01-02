"""Opaque named sRGB colors from https://www.w3.org/TR/css-color-4/#named-colors."""


def named_rgba(name: String) raises -> UInt32:
    """Resolve a lowercase CSS identifier to RRGGBBAA.

    Keep the names and values together. Branch on the first byte so
    repeated lookups need neither a heap table nor a full palette scan.
    The caller handles special keywords such as currentColor and none.
    """
    if not 3 <= name.byte_length() <= 20:
        raise Error("Unknown CSS color name")
    var first = Int(name.as_bytes()[0])
    if first == ord("a"):
        if name == "aliceblue":
            return 0xf0f8ffff
        if name == "antiquewhite":
            return 0xfaebd7ff
        if name == "aqua":
            return 0x00ffffff
        if name == "aquamarine":
            return 0x7fffd4ff
        if name == "azure":
            return 0xf0ffffff
    elif first == ord("b"):
        if name == "beige":
            return 0xf5f5dcff
        if name == "bisque":
            return 0xffe4c4ff
        if name == "black":
            return 0x000000ff
        if name == "blanchedalmond":
            return 0xffebcdff
        if name == "blue":
            return 0x0000ffff
        if name == "blueviolet":
            return 0x8a2be2ff
        if name == "brown":
            return 0xa52a2aff
        if name == "burlywood":
            return 0xdeb887ff
    elif first == ord("c"):
        if name == "cadetblue":
            return 0x5f9ea0ff
        if name == "chartreuse":
            return 0x7fff00ff
        if name == "chocolate":
            return 0xd2691eff
        if name == "coral":
            return 0xff7f50ff
        if name == "cornflowerblue":
            return 0x6495edff
        if name == "cornsilk":
            return 0xfff8dcff
        if name == "crimson":
            return 0xdc143cff
        if name == "cyan":
            return 0x00ffffff
    elif first == ord("d"):
        if name == "darkblue":
            return 0x00008bff
        if name == "darkcyan":
            return 0x008b8bff
        if name == "darkgoldenrod":
            return 0xb8860bff
        if name == "darkgray" or name == "darkgrey":
            return 0xa9a9a9ff
        if name == "darkgreen":
            return 0x006400ff
        if name == "darkkhaki":
            return 0xbdb76bff
        if name == "darkmagenta":
            return 0x8b008bff
        if name == "darkolivegreen":
            return 0x556b2fff
        if name == "darkorange":
            return 0xff8c00ff
        if name == "darkorchid":
            return 0x9932ccff
        if name == "darkred":
            return 0x8b0000ff
        if name == "darksalmon":
            return 0xe9967aff
        if name == "darkseagreen":
            return 0x8fbc8fff
        if name == "darkslateblue":
            return 0x483d8bff
        if name == "darkslategray" or name == "darkslategrey":
            return 0x2f4f4fff
        if name == "darkturquoise":
            return 0x00ced1ff
        if name == "darkviolet":
            return 0x9400d3ff
        if name == "deeppink":
            return 0xff1493ff
        if name == "deepskyblue":
            return 0x00bfffff
        if name == "dimgray" or name == "dimgrey":
            return 0x696969ff
        if name == "dodgerblue":
            return 0x1e90ffff
    elif first == ord("f"):
        if name == "firebrick":
            return 0xb22222ff
        if name == "floralwhite":
            return 0xfffaf0ff
        if name == "forestgreen":
            return 0x228b22ff
        if name == "fuchsia":
            return 0xff00ffff
    elif first == ord("g"):
        if name == "gainsboro":
            return 0xdcdcdcff
        if name == "ghostwhite":
            return 0xf8f8ffff
        if name == "gold":
            return 0xffd700ff
        if name == "goldenrod":
            return 0xdaa520ff
        if name == "gray" or name == "grey":
            return 0x808080ff
        if name == "green":
            return 0x008000ff
        if name == "greenyellow":
            return 0xadff2fff
    elif first == ord("h"):
        if name == "honeydew":
            return 0xf0fff0ff
        if name == "hotpink":
            return 0xff69b4ff
    elif first == ord("i"):
        if name == "indianred":
            return 0xcd5c5cff
        if name == "indigo":
            return 0x4b0082ff
        if name == "ivory":
            return 0xfffff0ff
    elif first == ord("k"):
        if name == "khaki":
            return 0xf0e68cff
    elif first == ord("l"):
        if name == "lavender":
            return 0xe6e6faff
        if name == "lavenderblush":
            return 0xfff0f5ff
        if name == "lawngreen":
            return 0x7cfc00ff
        if name == "lemonchiffon":
            return 0xfffacdff
        if name == "lightblue":
            return 0xadd8e6ff
        if name == "lightcoral":
            return 0xf08080ff
        if name == "lightcyan":
            return 0xe0ffffff
        if name == "lightgoldenrodyellow":
            return 0xfafad2ff
        if name == "lightgray" or name == "lightgrey":
            return 0xd3d3d3ff
        if name == "lightgreen":
            return 0x90ee90ff
        if name == "lightpink":
            return 0xffb6c1ff
        if name == "lightsalmon":
            return 0xffa07aff
        if name == "lightseagreen":
            return 0x20b2aaff
        if name == "lightskyblue":
            return 0x87cefaff
        if name == "lightslategray" or name == "lightslategrey":
            return 0x778899ff
        if name == "lightsteelblue":
            return 0xb0c4deff
        if name == "lightyellow":
            return 0xffffe0ff
        if name == "lime":
            return 0x00ff00ff
        if name == "limegreen":
            return 0x32cd32ff
        if name == "linen":
            return 0xfaf0e6ff
    elif first == ord("m"):
        if name == "magenta":
            return 0xff00ffff
        if name == "maroon":
            return 0x800000ff
        if name == "mediumaquamarine":
            return 0x66cdaaff
        if name == "mediumblue":
            return 0x0000cdff
        if name == "mediumorchid":
            return 0xba55d3ff
        if name == "mediumpurple":
            return 0x9370dbff
        if name == "mediumseagreen":
            return 0x3cb371ff
        if name == "mediumslateblue":
            return 0x7b68eeff
        if name == "mediumspringgreen":
            return 0x00fa9aff
        if name == "mediumturquoise":
            return 0x48d1ccff
        if name == "mediumvioletred":
            return 0xc71585ff
        if name == "midnightblue":
            return 0x191970ff
        if name == "mintcream":
            return 0xf5fffaff
        if name == "mistyrose":
            return 0xffe4e1ff
        if name == "moccasin":
            return 0xffe4b5ff
    elif first == ord("n"):
        if name == "navajowhite":
            return 0xffdeadff
        if name == "navy":
            return 0x000080ff
    elif first == ord("o"):
        if name == "oldlace":
            return 0xfdf5e6ff
        if name == "olive":
            return 0x808000ff
        if name == "olivedrab":
            return 0x6b8e23ff
        if name == "orange":
            return 0xffa500ff
        if name == "orangered":
            return 0xff4500ff
        if name == "orchid":
            return 0xda70d6ff
    elif first == ord("p"):
        if name == "palegoldenrod":
            return 0xeee8aaff
        if name == "palegreen":
            return 0x98fb98ff
        if name == "paleturquoise":
            return 0xafeeeeff
        if name == "palevioletred":
            return 0xdb7093ff
        if name == "papayawhip":
            return 0xffefd5ff
        if name == "peachpuff":
            return 0xffdab9ff
        if name == "peru":
            return 0xcd853fff
        if name == "pink":
            return 0xffc0cbff
        if name == "plum":
            return 0xdda0ddff
        if name == "powderblue":
            return 0xb0e0e6ff
        if name == "purple":
            return 0x800080ff
    elif first == ord("r"):
        if name == "rebeccapurple":
            return 0x663399ff
        if name == "red":
            return 0xff0000ff
        if name == "rosybrown":
            return 0xbc8f8fff
        if name == "royalblue":
            return 0x4169e1ff
    elif first == ord("s"):
        if name == "saddlebrown":
            return 0x8b4513ff
        if name == "salmon":
            return 0xfa8072ff
        if name == "sandybrown":
            return 0xf4a460ff
        if name == "seagreen":
            return 0x2e8b57ff
        if name == "seashell":
            return 0xfff5eeff
        if name == "sienna":
            return 0xa0522dff
        if name == "silver":
            return 0xc0c0c0ff
        if name == "skyblue":
            return 0x87ceebff
        if name == "slateblue":
            return 0x6a5acdff
        if name == "slategray" or name == "slategrey":
            return 0x708090ff
        if name == "snow":
            return 0xfffafaff
        if name == "springgreen":
            return 0x00ff7fff
        if name == "steelblue":
            return 0x4682b4ff
    elif first == ord("t"):
        if name == "tan":
            return 0xd2b48cff
        if name == "teal":
            return 0x008080ff
        if name == "thistle":
            return 0xd8bfd8ff
        if name == "tomato":
            return 0xff6347ff
        if name == "turquoise":
            return 0x40e0d0ff
    elif first == ord("v"):
        if name == "violet":
            return 0xee82eeff
    elif first == ord("w"):
        if name == "wheat":
            return 0xf5deb3ff
        if name == "white":
            return 0xffffffff
        if name == "whitesmoke":
            return 0xf5f5f5ff
    elif first == ord("y"):
        if name == "yellow":
            return 0xffff00ff
        if name == "yellowgreen":
            return 0x9acd32ff
    raise Error("Unknown CSS color name")
