"""Independent Inkscape rotate-group oracle vs baked author radial geometry."""
from pathlib import Path
import copy,json,math,shutil,subprocess,tempfile,xml.etree.ElementTree as ET
from functools import reduce
from PIL import Image,ImageChops,ImageFilter
r=Path.cwd()
inkscape=shutil.which('inkscape') or '/Applications/Inkscape.app/Contents/MacOS/inkscape'
ns='{http://www.w3.org/2000/svg}'

def raster(svg,png,size):
    subprocess.run([inkscape,str(svg),'--export-type=png',f'--export-filename={png}',f'--export-width={size}',f'--export-height={size}'],check=True,stdout=subprocess.DEVNULL,stderr=subprocess.PIPE,timeout=30)

def pp(im):
    rr,g,b,a=im.convert('RGBA').split()
    return Image.merge('RGBA',tuple(ImageChops.multiply(c,a) for c in (rr,g,b))+(a,))

def maximum(im):
    return reduce(ImageChops.lighter,im.split())

def stats(a,b):
    a,b=pp(a),pp(b)
    d=maximum(ImageChops.difference(a,b));h=d.histogram()
    ma=a.getchannel('A').point(lambda x:255 if x>8 else 0);mb=b.getchannel('A').point(lambda x:255 if x>8 else 0)
    radius=None
    for n in range(3):
        da=ma if n==0 else ma.filter(ImageFilter.MaxFilter(2*n+1));db=mb if n==0 else mb.filter(ImageFilter.MaxFilter(2*n+1))
        if ImageChops.subtract(ma,db).getbbox() is None and ImageChops.subtract(mb,da).getbbox() is None:radius=n;break
    assert radius is not None,'support differs beyond2devicepixels'
    # Local flatness in every premultiplied channel, in both images, excludes
    # internal translucent crossing edges as well as outside silhouette AA.
    flat=[]
    for im in (a,b):
        variation=maximum(ImageChops.difference(im.filter(ImageFilter.MaxFilter(3)),im.filter(ImageFilter.MinFilter(3))))
        flat.append(variation.point(lambda x:255 if x<=2 else 0))
    both=ImageChops.multiply(*flat)
    bad=ImageChops.multiply(both,d.point(lambda x:255 if x>3 else 0))
    interior_bad=a.width*a.height-bad.histogram()[0]
    assert interior_bad==0,'flat interior or alpha/order mismatch'
    mean=sum(i*n for i,n in enumerate(h))/(a.width*a.height)
    assert mean<.6,'material average raster difference'
    return {'changed_pixels':a.width*a.height-h[0],'max_premult_channel':max(i for i,n in enumerate(h) if n),'mean_max_channel':mean,'support_dilation_device_pixels':radius,'flat3x3_pixels_delta_gt3':interior_bad}

source=ET.fromstring((r/'radial-source.svg').read_text())
# Current ordinary exporter emits two top-level layer groups; test only its
# visible mixed selection layer, preserving ONE shared opacity around all copies.
groups=source.findall(ns+'g');assert len(groups)==2
layer=groups[1]; assert len(layer)==5 and layer.attrib.get('opacity')=='0.63'
results=[]
with tempfile.TemporaryDirectory(prefix='oracle-',dir=r) as d:
    d=Path(d)
    for total in (4,7,16):
        root=copy.deepcopy(source);dest=root.findall(ns+'g')[1];children=list(copy.deepcopy(dest));dest.clear();dest.attrib.update(layer.attrib)
        for child in children:dest.append(copy.deepcopy(child))
        for i in range(1,total):
            theta=2*math.pi*i/total;c,s=math.cos(theta),math.sin(theta)
            if (360*i)%total==0 and (360*i//total)%90==0:c,s=round(c),round(s)
            e,f=128-128*c+128*s,128-128*s-128*c
            matrix=' '.join(format(v,'.17g') for v in (c,s,-s,c,e,f))
            group=ET.SubElement(dest,ns+'g',{'transform':f'matrix({matrix})'})
            for child in children:group.append(copy.deepcopy(child))
        reference=d/f'reference-{total}.svg';ET.ElementTree(root).write(reference,encoding='unicode')
        for size in (512,1024):
            a,b=d/'ref.png',d/'copy.png';raster(reference,a,size);raster(r/f'radial-repeat-{total}.svg',b,size)
            result={'total':total,'size':size,**stats(Image.open(a),Image.open(b))};results.append(result);print(json.dumps(result))
print('PASS independent Inkscape rotation groups, pressure widths/cubics/fills, exact per-mark colors and shared63% layer opacity')
