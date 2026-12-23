#!/usr/bin/env python3
"""Narrow geometric silhouette checks; palette/text/grid differences are excluded."""
import json, argparse, re
from xml.etree import ElementTree as ET
from pathlib import Path
import numpy as np
from PIL import Image
from fixtures import load_cases, figure
from moxi.specialized import layout, GlyphKind
from framing import SILHOUETTE_RADIAL, plot_box, framed_mask

def mask(path):
    rgb=np.asarray(Image.open(path).convert('RGB')).astype(float)/255
    return ((rgb.max(axis=2)-rgb.min(axis=2))>.25)&(rgb.max(axis=2)>.45)

def main():
    p=argparse.ArgumentParser();p.add_argument('reference',type=Path);p.add_argument('actual',type=Path);a=p.parse_args();result={}
    provenance_path=a.reference/'provenance.json'
    provenance=json.loads(provenance_path.read_text()) if provenance_path.exists() else {}
    reference_boxes=provenance.get('plot_viewports',{})
    for c in load_cases():
        name=c['id'];own=mask(a.actual/(name+'-canvas.png'))
        radial=name in SILHOUETTE_RADIAL
        own_box=plot_box(own.shape[1],own.shape[0]) if radial else (48,28,608,428)
        own=framed_mask(own,own_box);assert own.sum()>20,(name,'missing actual geometry')
        row=dict(moxi_colored_pixels=int(own.sum()))
        if c['reference_available']:
            ref=mask(a.reference/(name+'.png'))
            ref_box=tuple(reference_boxes.get(name,plot_box(ref.shape[1],ref.shape[0],historical=True))) if radial else (48,28,608,428)
            ref=framed_mask(ref,ref_box)
            assert own.shape==ref.shape,(name,'image sizes differ',own.shape,ref.shape)
            if radial:
                row['framing']=dict(actual_plot_box=own_box,reference_plot_box=ref_box,same_frame=own_box==ref_box,reference_frame_source='provenance' if name in reference_boxes else 'historical upstream margins',note='IoU remains in canvas coordinates; differing frames are not normalized or excused')
            row.update(reference_colored_pixels=int(ref.sum()),silhouette_iou=float((own&ref).sum()/max(1,(own|ref).sum())))
            if name not in ('radar','polar','beeswarm','ridgeline'):
                threshold=.96 if name=='gauge' else .98
                assert row['silhouette_iou']>threshold,(name,row)
                row['assertion']='Colored silhouette IoU > '+str(threshold)+'; excludes text/grid/palette identity'
            else:
                f=figure(c);g=layout(f.spec.layers[0],f.data,560,400)
                def project(x,y):return (48+(x-g.x_domain[0])/(g.x_domain[1]-g.x_domain[0])*560,28+(g.y_domain[1]-y)/(g.y_domain[1]-g.y_domain[0])*400)
                svg=ET.parse(a.reference/(name+'.svg')).getroot()
                paths=[e for e in svg.iter() if e.tag.endswith('}path')]
                if name=='radar':
                    actual=[p for glyph in g.glyphs if glyph.kind is GlyphKind.POLYGON for p in map(lambda p:project(*p),glyph.vertices)]
                    expected=[tuple(map(float,xy)) for e in paths if e.get('fill')!='none' for xy in re.findall(r'[ML]([\d.-]+),([\d.-]+)',e.get('d'))]
                    tolerance=.001
                elif name=='polar':
                    actual=[project(*glyph.bounds[:2]) for glyph in g.glyphs if glyph.kind is GlyphKind.POINT]
                    expected=[tuple(map(float,xy)) for xy in re.findall(r'[ML]([\d.-]+),([\d.-]+)',paths[0].get('d'))]
                    tolerance=.001
                elif name=='ridgeline':
                    # The upstream category frame clips the top density peak.
                    # Compare its complete SVG paths before clipping, preserving
                    # that frame for this geometry check. Moxi now frames every
                    # density sample, so raster IoU is descriptive only.
                    count=len(g.glyphs)
                    actual=[(48+(x-g.x_domain[0])/(g.x_domain[1]-g.x_domain[0])*560,
                             28+(count-y)/count*400)
                            for glyph in g.glyphs for x,y in glyph.vertices]
                    expected=[tuple(map(float,xy)) for e in paths if e.get('fill')!='none'
                              for xy in re.findall(r'[ML]([\d.-]+),([\d.-]+)',e.get('d'))]
                    assert all(g.y_domain[0]<=y<=g.y_domain[1]
                               for glyph in g.glyphs for x,y in glyph.vertices)
                    tolerance=1.1 # integer-rounded x and the upstream bottom-axis 1 px pull
                else:
                    actual=[project(*glyph.bounds[:2]) for glyph in sorted(g.glyphs,key=lambda p:p.row)]
                    expected=[(float(e.get('cx')),float(e.get('cy'))) for e in svg.iter() if e.tag.endswith('}circle')]
                    tolerance=1.0 # upstream truncates/rounds pixel coordinates
                assert len(actual)==len(expected),(name,len(actual),len(expected))
                error=max(abs(x-y) for p,q in zip(actual,expected) for x,y in zip(p,q))
                assert error<=tolerance,(name,error)
                row['max_vertex_or_anchor_pixel_error']=error
                row['assertion']='Pinned SVG vertices/row anchors within '+str(tolerance)+' px; raster IoU descriptive only'
                if name=='ridgeline':
                    row['assertion']='All complete KDE path vertices within 1.1 px in the upstream category frame; Moxi frames the previously clipped peak. Raster IoU descriptive only.'
                    row['moxi_domain_contains_every_density_sample']=True
                    row['historical_silhouette_iou_above_0_98']=row['silhouette_iou']>.98
        result[name]=row
    (a.actual/'comparison.json').write_text(json.dumps(result,indent=2)+'\n');print(json.dumps(result,indent=2))
if __name__=='__main__':main()
