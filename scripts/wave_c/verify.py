#!/usr/bin/env python3
"""Real Mojo/Python contracts, geometry, identity, rendering, events and recovery."""
import argparse, copy, csv, hashlib, json, re, statistics, subprocess
from xml.etree import ElementTree
from pathlib import Path
from PIL import Image, ImageChops
from fixtures import CASES,ROOT,figure
from moxi.specialized import layout,GlyphKind

ARC_WEIGHT_SCALES=(('normal',1e-37,False),('subnormal',1e-40,False),
                   ('underflow',1e-50,False),('deep',1e-300,False),
                   ('zero',1e-300,True),('large',1.8e37,False))

def runtime_source_hash():
    paths = sorted(p for folder in ('src/moxi', 'src/moxi_plot', 'python/moxi', 'scripts/wave_c')
                   for p in (ROOT/folder).rglob('*') if p.is_file() and p.suffix in ('.mojo', '.py'))
    paths += [ROOT/name for name in ('src/moxi_demo/scenarios.mojo', 'tests/fixtures/wave_c/cases.json',
              'tests/plot_specialized_c.mojo', 'docs/dataviz-capabilities.tsv', 'pixi.lock')]
    inputs = {str(p.relative_to(ROOT)):hashlib.sha256(p.read_bytes()).hexdigest() for p in paths}
    return hashlib.sha256(json.dumps(inputs,sort_keys=True).encode()).hexdigest()

def changed(case):
    c=copy.deepcopy(case['columns']); name=case['id']
    field=case['y'];row=0
    if name in ('treemap','sunburst'):row=3
    elif name=='tree':c[case['channels']['y2_field']][-1]='A';return c
    elif name in ('corrplot','marimekko','punchcard','barbs','tricontour'):
        field=case['layout']['series_fields'][0]
        if name=='tricontour':row=4
        if name=='barbs':row=1
    c[field][row]=c[field][row]*.7+(.05 if name=='corrplot' else 10 if name=='barbs' else 1)
    return c

def invalid(case):
    c=copy.deepcopy(case['columns']);name=case['id']
    field=case['y']
    if name in ('corrplot','marimekko','punchcard','barbs','tricontour'):field=case['layout']['series_fields'][0]
    c[field][0]=float('inf');return c

def table(lines,var,columns,numeric_kind='float'):
    lines.append(f'    var {var}=PlotDataTable()')
    for f,vs in columns.items():
        kind='string' if vs and isinstance(vs[0],str) else numeric_kind
        lines.append(f'    _ = {var}.add_{kind}_column({json.dumps(f)})')
    for i in range(len(next(iter(columns.values())))):
        lines.append(f'    _ = {var}.append_with_key({100+i*7},0,0)')
        for f,vs in columns.items():
            kind='string' if isinstance(vs[i],str) else numeric_kind
            value=json.dumps(vs[i],ensure_ascii=False)
            if value in ('Infinity','-Infinity','NaN'):value='Float32(1)/Float32(0)' if value=='Infinity' else 'Float32(0)/Float32(0)'
            lines.append(f'    _ = {var}.set_{kind}_field({json.dumps(f)},{i},{value})')

def generate(output):
    lines=['from moxi_plot.plot_data import PlotDataTable','from plot_specialized_c import check_case, check_rejection, check_positive, check_arc_weight_scale','']
    for case in CASES:
        lines.append('def case_'+case['id']+'() raises:')
        table(lines,'data',case['columns']);table(lines,'changed',changed(case));table(lines,'invalid',invalid(case))
        lines.append('    changed.version = data.version + 1')
        lines.append('    check_case('+','.join(json.dumps(s) for s in [case['id'],figure(case).spec.to_json()])+',data,changed,invalid,'+json.dumps(str(output))+')')
    from boundaries import negatives,positives
    for i,(case,columns,doc) in enumerate(negatives()):
        lines.append(f'def negative_{i}():')
        lines.append(f'    print("boundary|negative_{i}|{case["id"]}")')
        table(lines,'data',columns)
        lines.append('    check_rejection('+json.dumps(json.dumps(doc,separators=(",",":")))+',data)')
    for i,(case,columns) in enumerate(positives()):
        lines.append(f'def positive_{i}():')
        lines.append(f'    print("boundary|positive_{i}|{case["id"]}")')
        table(lines,'data',columns)
        f=figure(case,columns);g=layout(f.spec.layers[0],f.data)
        doc=json.loads(f.spec.to_json());doc['layers'][0].update(opacity=.5,size=12,line_width=3)
        lines.append('    check_positive('+json.dumps(json.dumps(doc,separators=(",",":")))+',data,'+str(len(g.glyphs))+')')
    arc_calls=[]
    for name in ('sunburst','chord'):
        case=next(c for c in CASES if c['id']==name)
        for suffix,scale,zero in ARC_WEIGHT_SCALES:
            label=name+'-'+suffix;func='arc_'+name+'_'+suffix
            arc_calls.append(func+'()')
            columns=copy.deepcopy(case['columns'])
            if zero:columns[case['y']][-1]=0
            scaled=copy.deepcopy(columns)
            scaled[case['y']]=[value*scale for value in columns[case['y']]]
            if name=='sunburst':
                # Branch values are validated but never enter leaf weighting.
                parents=set(columns[case['channels']['y2_field']])
                for i,node in enumerate(columns[case['x']]):
                    if node in parents:scaled[case['y']][i]=3.4028234e38
            lines.append('def '+func+'() raises:')
            table(lines,'data',columns,'float64');table(lines,'scaled',scaled,'float64')
            lines.append('    check_arc_weight_scale('+json.dumps(figure(case).spec.to_json())+',data,scaled,'+
                         json.dumps(str(output))+','+json.dumps(label)+')')
        for suffix,row,value in [('negative',3 if name=='sunburst' else 0,-1e-300),
                                 ('upper',0,1e39),('zero',-1,0)]+(
                                 [('negative_branch',0,-1e-300)] if name=='sunburst' else []):
            func='arc_reject_'+name+'_'+suffix;arc_calls.append(func+'()')
            columns=copy.deepcopy(case['columns'])
            if row<0:columns[case['y']]=[0]*len(columns[case['y']])
            else:columns[case['y']][row]=value
            lines.append('def '+func+'():')
            lines.append('    print("arc-rejection|'+name+'-'+suffix+'")')
            table(lines,'data',columns,'float64')
            lines.append('    check_rejection('+json.dumps(figure(case).spec.to_json())+',data)')
    # Dominant graph weights overflow 2*w; chord self-loops can overflow their
    # incident sum while the global edge total remains valid.
    for name,columns,scale in (
        ('graph',dict(source=['A','A','B','C','A'],target=['B','C','D','D','D'],value=[9,1,1,1,1]),2.4e37),
        ('chord',dict(source=['A'],target=['A'],value=[1]),2e38)):
        case=next(c for c in CASES if c['id']==name)
        label=name+'-dominant';func='weight_'+name+'_dominant';arc_calls.append(func+'()')
        scaled=copy.deepcopy(columns);scaled[case['y']]=[value*scale for value in columns[case['y']]]
        lines.append('def '+func+'() raises:')
        table(lines,'data',columns,'float64');table(lines,'scaled',scaled,'float64')
        lines.append('    check_arc_weight_scale('+json.dumps(figure(case).spec.to_json())+',data,scaled,'+
                     json.dumps(str(output))+','+json.dumps(label)+')')
    for name in ('graph','chord','sunburst'):
        case=next(c for c in CASES if c['id']==name)
        columns=copy.deepcopy(case['columns']);columns[case['y']]=[1e38]*len(columns[case['y']])
        func='weight_reject_'+name;arc_calls.append(func+'()')
        lines.append('def '+func+'():')
        table(lines,'data',columns,'float64')
        lines.append('    print("weight-total-rejection|'+name+'")')
        lines.append('    check_rejection('+json.dumps(figure(case).spec.to_json())+',data)')
    lines+=['def main() raises:']+['    case_'+c['id']+'()' for c in CASES]+[f'    negative_{i}()' for i,_ in enumerate(negatives())]+[f'    positive_{i}()' for i,_ in enumerate(positives())]+['    '+call for call in arc_calls]
    return '\n'.join(lines)+'\n'


def verify_arc_exports(out):
    """Compare renderer outputs within the native 2e-5 geometry contract."""
    reports={}
    number=r'([-+]?(?:[0-9]*\.[0-9]+|[0-9]+\.?)(?:[eE][-+]?[0-9]+)?)'
    for name in ('sunburst','chord','graph'):
        for suffix in (['dominant'] if name=='graph' else [entry[0] for entry in ARC_WEIGHT_SCALES]+(['dominant'] if name=='chord' else [])):
            label=name+'-'+suffix;report={}
            for extension in ('png','ppm'):
                paths=[out/('arc-'+label+'-'+variant+'.'+extension) for variant in ('ordinary','tiny')]
                images=[Image.open(path).convert('RGB') for path in paths]
                assert images[0].size==images[1].size==(640,480)
                diff=ImageChops.difference(*images).tobytes()
                changed=sum(any(diff[i:i+3]) for i in range(0,len(diff),3))
                error=sum(diff)/(len(diff)*255)
                # Subpixel boundary movement can affect raster edge pixels.
                assert error<=1e-4,(label,extension,changed,error)
                report[extension]=dict(changed_pixels=changed,normalized_l1_error=error)
            paths=[out/('arc-'+label+'-'+variant+'.svg') for variant in ('ordinary','tiny')]
            nodes=[list(ElementTree.parse(path).iter()) for path in paths]
            assert len(nodes[0])==len(nodes[1]),label
            maximum=0.0
            for a,b in zip(*nodes):
                assert a.tag==b.tag and a.text==b.text and a.attrib.keys()==b.attrib.keys(),label
                for key,value in a.attrib.items():
                    other=b.attrib[key]
                    if key in ('d','points','x','y','x1','y1','x2','y2','width','height','cx','cy','r','rx'):
                        left=re.split(number,value);right=re.split(number,other)
                        assert len(left)==len(right) and left[::2]==right[::2],(label,key)
                        maximum=max(maximum,max((abs(float(x)-float(y)) for x,y in zip(left[1::2],right[1::2])),default=0))
                    else:assert value==other,(label,key)
            # 2e-5 data-space units correspond to at most 0.008 pixels here.
            assert maximum<=.01,(label,maximum)
            report['svg']=dict(maximum_coordinate_error_pixels=maximum)
            reports[label]=report
    return reports


def main():
    p=argparse.ArgumentParser();p.add_argument('output',type=Path);a=p.parse_args();out=a.output.resolve();out.mkdir(parents=True,exist_ok=True)
    source_hash=runtime_source_hash()
    driver=out/'driver.mojo';driver.write_text(generate(out))
    r=subprocess.run(['pixi','run','mojo','run','-I','src','-I','tests',str(driver)],cwd=ROOT,text=True,capture_output=True)
    (out/'run.log').write_text(r.stdout+r.stderr)
    if r.returncode:raise SystemExit('Mojo failed: '+str(out/'run.log'))
    glyphs={c['id']:[] for c in CASES};bench={c['id']:[] for c in CASES};selections={}
    for line in r.stdout.splitlines():
        a=[s.strip() for s in line.split('|')]
        if a[0]=='spec':assert json.loads(a[2])==json.loads(figure(next(c for c in CASES if c['id']==a[1])).spec.to_json())
        elif a[0]=='glyph':glyphs[a[1]].append(a[2:])
        elif a[0]=='benchmark':bench[a[1]].append(float(a[3]))
        elif a[0]=='selection':selections[a[1]]=dict(row_key=int(a[2]),row_index=(int(a[2])-100)//7,x=float(a[3]),y=float(a[4]),source_keys=a[5])
    recovery={}
    for case in CASES:
        name=case['id'];f=figure(case);g=layout(f.spec.layers[0],f.data).glyphs
        actual=glyphs[name];assert len(g)==len(actual),(name,len(g),len(actual))
        for expected,a in zip(g,actual):
            kind={GlyphKind.RECT:1,GlyphKind.SEGMENT:2,GlyphKind.POINT:3,GlyphKind.TRIANGLE:5,GlyphKind.POLYGON:4}[expected.kind]
            assert (kind,100+expected.row*7)==(int(a[0]),int(a[1])),(name,a,expected)
            assert expected.part==a[2] or (name=='tricontour' and expected.part.split(':level:')[0]==a[2].split(':level:')[0]),(name,a,expected)
            coords=expected.bounds+(expected.vertices[0] if expected.kind is GlyphKind.TRIANGLE else (0,0))
            assert max(abs(x-float(y)) for x,y in zip(coords,a[3:9]))<2e-5,(name,a,expected)
            assert a[9]==','.join(str(100+7*i) for i in expected.source_rows),(name,a,expected)
            assert (a[10]=='True')==expected.interactive
            assert abs(float(a[11])-expected.size)<1e-4
            assert abs(float(a[12])-expected.stroke_width)<1e-4
        with (out/(name+'-table.csv')).open() as file:rows=list(csv.DictReader(file))
        assert len(rows)==len(next(iter(case['columns'].values())))
        for i,row in enumerate(rows):
            assert int(row['key'])==100+7*i
            for field,values in case['columns'].items():assert row[field]==values[i] if isinstance(values[i],str) else float(row[field])==values[i]
        (out/(name+'-python.png')).write_bytes(f.to_png())
        f.save(out/(name+'-python.svg'));f.save(out/(name+'-python.pdf'))
        original=Image.open(out/(name+'-canvas.png')).convert('RGB')
        assert ImageChops.difference(original,Image.open(out/(name+'-restored.png')).convert('RGB')).getbbox() is None,name
        updated=Image.open(out/(name+'-updated.png')).convert('RGB')
        assert ImageChops.difference(original,updated).getbbox() is not None,name+' update'
        for suffix in ('rejected','request-rejected'):
            rejected=Image.open(out/(name+'-'+suffix+'.png')).convert('RGB')
            assert ImageChops.difference(updated,rejected).getbbox() is None,(name,suffix,'changed valid pixels')
        recovery[name]=dict(updated_differs_from_original=True,
            rejected_replace_preserves_updated_pixels=True,
            rejected_request_preserves_updated_pixels=True,
            rejected_calls_preserve_source_table=True,
            rejected_request_has_no_pending_data=True,
            restore_matches_original_pixels=True,
            artifact_sha256={suffix:hashlib.sha256((out/(name+'-'+suffix+'.png')).read_bytes()).hexdigest()
                for suffix in ('canvas','updated','rejected','request-rejected','restored')})
    (out/'arc-weight-exports.json').write_text(json.dumps(verify_arc_exports(out),indent=2)+'\n')
    summary={k:dict(samples_seconds=v,n=len(v),iterations=10,median=statistics.median(v),stdev=statistics.stdev(v),excludes='Compilation, rasterization, PNG/SVG export, browser, native input') for k,v in bench.items()}
    (out/'benchmarks.json').write_text(json.dumps(summary,indent=2));(out/'selections.json').write_text(json.dumps(selections,indent=2))
    (out/'recovery.json').write_text(json.dumps(recovery,indent=2)+'\n')
    assert source_hash == runtime_source_hash(), 'Runtime inputs changed during verification; rerun before recording evidence'
    (out/'results.json').write_text(json.dumps(dict(runtime_source_sha256=source_hash,
        driver_sha256=hashlib.sha256(driver.read_bytes()).hexdigest(), case_count=len(CASES)),indent=2)+'\n')
    print('12 Wave C cases and 14 weight scale/export cases passed; '+str(out/'run.log'))
if __name__=='__main__':main()
