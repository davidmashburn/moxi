"""SVG image placement in user units, then document pixels."""
from moxi_vector.svg_image import ImagePlacement, image_placement
from moxi_vector.svg_import import SvgImportTransform
from moxi_vector.svg_markup import Attributes


def fit(w: String, h: String, aspect: String = "default",
        matrix: String = "translate(0)", parent: SvgImportTransform = SvgImportTransform.identity()) raises -> ImagePlacement:
    var a = Attributes()
    a.keys = ["x","y","width","height","transform"]
    a.values = ["-3","5",w,h,matrix]
    if aspect != "default":
        a.keys.append("preserveAspectRatio")
        a.values.append(aspect)
    return image_placement(a,parent,4,2)


def reject(w: String, h: String, aspect: String, matrix: String = "scale(1)") raises:
    var failed = False
    try:
        _ = fit(w,h,aspect,matrix)
    except:
        failed = True
    assert failed


def main() raises:
    assert fit("8","8") == ImagePlacement(-3,7,8,4)
    assert fit("8","8","none") == ImagePlacement(-3,5,8,8)
    var horizontal: List[String] = ["xMin","xMid","xMax"]
    var vertical: List[String] = ["YMin","YMid","YMax"]
    for i in range(3):
        for j in range(3):
            var align = horizontal[i]+vertical[j]
            assert fit("12","4",align) == ImagePlacement(-3+2*i,5,8,4)
            assert fit("8","8",String(" ",align,"\t meet ")) == ImagePlacement(-3,5+2*j,8,4)
    var parent = SvgImportTransform(2,0,0,3,5,7)
    assert fit("8","8","xMidYMid","translate(1 -1)",parent) == ImagePlacement(1,25,16,12)
    assert fit("9","4","default","scale(2)") == ImagePlacement(-5,10,16,8)
    assert fit("0.5in","18pt") == ImagePlacement(-3,5,48,24)
    assert fit("15","10","none","scale(.2) translate(3 -5)") == ImagePlacement(0,0,3,2)
    for aspect in [String(""),String("xMaxYMin slice"),String("xMinxMid"),String("xMidYMin meet extra")]:
        reject("8","8",aspect)
    for matrix in [String("scale(-1)"),String("rotate(90)"),String("scale(0)"),
                   String("skewX(20)"),String("translate(0 .25)"),String("translate(1e10)")]:
        reject("4","2","none",matrix)
    reject("9","4","default")
    assert fit("4.0000000005","2","none") == ImagePlacement(-3,5,4,2)
    reject("4.000000002","2","none")
    reject("8.25","2","none")
    reject("1048577","2","none")
    reject("1e-12","1","none")
    reject("0","1","none")
    reject("1","-4","none")
    print("Passed SVG image alignment, composed transforms and whole pixel limits")
