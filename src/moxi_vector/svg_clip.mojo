"""Local user-space clip definitions for ordinary SVG import."""
from .bezier import BezierPath
from .studio import MAX_LAYERS, MAX_CLIP_KNOTS, validate_clip
from .svg_import import SvgImportTransform, import_svg_path
from .svg_geometry import _compose


@fieldwise_init
struct _Silhouette(Movable):
    var data: String
    var matrix: SvgImportTransform
    var even_odd: Bool
    var used: Bool

    def outline(self, target: SvgImportTransform) raises -> BezierPath:
        # Approximate arcs in final coordinates on each use. Transforming
        # pre-flattened controls could amplify their error under large scales.
        var path = import_svg_path(self.data,_compose(target,self.matrix),True,MAX_CLIP_KNOTS)
        path.even_odd = self.even_odd
        validate_clip(path)
        return path^


struct ClipDefinitions(Movable):
    var keys: List[String]
    var entries: List[_Silhouette]

    def __init__(out self):
        self.keys = List[String]()
        self.entries = List[_Silhouette]()

    def begin(mut self, key: String, units: String) raises:
        # The shared id table already rejects duplicates across element types.
        if (not 1 <= key.byte_length() <= 128 or units != "userSpaceOnUse"
                or len(self.keys) >= MAX_LAYERS):
            raise Error("Unsupported SVG clip definition")
        for byte in key.as_bytes():
            var b = Int(byte)
            if not (48 <= b <= 57 or 65 <= b <= 90 or 97 <= b <= 122 or b == 45 or b == 46 or b == 95):
                raise Error("Expected a simple local SVG clip id")
        self.keys.append(key)

    def shape(mut self, var data: String, matrix: SvgImportTransform, even_odd: Bool) raises:
        if len(self.entries) == len(self.keys) or data.byte_length() > 65536:
            raise Error("Expected one bounded SVG clip silhouette")
        self.entries.append(_Silhouette(data^,matrix,even_odd,False))

    def check_unused(self) raises:
        # Only validate in definition space if no target supplied a mapping.
        # Large arcs can fit the precision budget after the viewport transform.
        for i in range(len(self.entries)):
            ref entry = self.entries[i]
            if not entry.used:
                _ = entry.outline(SvgImportTransform.identity())

    def finish(self) raises:
        if len(self.keys) != len(self.entries):
            raise Error("Empty SVG clip definition")

    def lookup(self, value: String) raises -> Int:
        if value.startswith("url(#") and value.endswith(")") and 7 <= value.byte_length() <= 134:
            var key = String(from_utf8=value.as_bytes()[5:value.byte_length()-1])
            for i in range(len(self.entries)):
                if key == self.keys[i]:
                    return i
        raise Error("Missing or unsupported SVG clip reference")

    def resolve(mut self, value: String, target: SvgImportTransform) raises -> BezierPath:
        var i = self.lookup(value)
        self.entries[i].used = True
        return self.entries[i].outline(target)
