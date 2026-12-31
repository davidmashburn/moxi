#!/usr/bin/env python3
"""Cross-runtime contract, vertices, provenance, event replay and timed scenes."""
import argparse, csv, hashlib, json, subprocess, time, statistics
from pathlib import Path
from PIL import Image, ImageChops
if __package__:
    from .fixtures import load_cases, figure, ROOT
    from .annotations import score_annotations, TYPOGRAPHY_DIFFERENCES
else:
    from fixtures import load_cases, figure, ROOT
    from annotations import score_annotations, TYPOGRAPHY_DIFFERENCES
from moxi.specialized import layout, GlyphKind
from copy import deepcopy


def runtime_source_hash():
    paths = sorted(p for folder in ('src/moxi','src/moxi_plot','python/moxi','tests/fixtures/wave_b')
                   for p in (ROOT/folder).rglob('*') if p.is_file() and p.suffix in ('.mojo','.py','.json')
                   and p.name not in ('observed.json','source-state.json'))
    paths += [ROOT/'src/moxi_demo/scenarios.mojo', ROOT/'tests/plot_wave_b.mojo', ROOT/'pixi.lock']
    inputs = {str(p.relative_to(ROOT)):hashlib.sha256(p.read_bytes()).hexdigest() for p in paths}
    return hashlib.sha256(json.dumps(inputs,sort_keys=True).encode()).hexdigest()


def annotation_probes(cases):
    radar = deepcopy(next(c for c in cases if c['id'] == 'radar'))
    radar['columns']['category'] = [
        'Maximum sustainable travel velocity', 'Range with reserve capacity',
        'Total loaded vehicle weight', 'Purchase and maintenance price',
        'Maximum continuous power output']
    radar['columns']['third'] = [5., 7., 4., 8., 6.]
    radar['layout']['series_fields'] = ['value', 'other', 'third']
    for suffix, width, height in [('normal', 640, 480), ('compact', 320, 240)]:
        case = deepcopy(radar)
        case.update(width=width, height=height)
        yield 'radar-long-' + suffix, case


def generate(cases, output):
    lines=['from moxi_plot import PlotDataTable','from plot_wave_b import check_case, capture_annotations','']
    probes = list(annotation_probes(cases))
    inputs = [(c['id'], c, False) for c in cases] + [(name, c, True) for name, c in probes]
    for name, c, probe in inputs:
        columns=c['columns']
        lines += ['def case_'+name.replace('-', '_')+'() raises:','    var data = PlotDataTable()']
        for f,v in columns.items():
            method='string' if isinstance(v[0],str) else 'float'
            lines.append(f'    _ = data.add_{method}_column({json.dumps(f)})')
        for i in range(c['rows']):
            lines.append(f'    _ = data.append_with_key({c["seed"]+3*i},0,0)')
            for f,v in columns.items():
                method='string' if isinstance(v[0],str) else 'float'
                lines.append(f'    _ = data.set_{method}_field({json.dumps(f)},{i},{json.dumps(v[i])})')
        f = figure(c)
        if probe:
            f.spec.title = ''
            lines.append(f'    capture_annotations("{name}",{json.dumps(f.spec.to_json())},data,{json.dumps(str(output))},{c["width"]},{c["height"]})')
        else:
            lines.append(f'    check_case("{name}",{json.dumps(f.spec.to_json())},data,{json.dumps(str(output))})')
    lines+=['def main() raises:']+['    case_'+name.replace('-', '_')+'()' for name, _, _ in inputs]
    return '\n'.join(lines)+'\n'


def main():
    p=argparse.ArgumentParser();p.add_argument('output',type=Path);p.add_argument('--strict-annotations',action='store_true',help='Fail on independently reported annotation differences');a=p.parse_args();out=a.output.resolve();out.mkdir(parents=True,exist_ok=True)
    source_hash=runtime_source_hash()
    cases=load_cases();driver=out/'driver.mojo';driver.write_text(generate(cases,out))
    r=subprocess.run(['pixi','run','mojo','run','-I','src','-I','tests',str(driver)],cwd=ROOT,capture_output=True,text=True)
    (out/'run.log').write_text(r.stdout+r.stderr)
    if r.returncode:raise SystemExit(f'Mojo failed: {out}/run.log')
    results={c['id']:dict(glyphs=[],vertices={},sources={},samples=[]) for c in cases}
    for line in r.stdout.splitlines():
        p=[v.strip() for v in line.split('|')]
        if p[0] not in ('spec','glyph','vertex','source','benchmark','selection'):continue
        dst=results[p[1]]
        if p[0]=='spec':dst['spec']=json.loads(p[2])
        elif p[0]=='glyph':dst['glyphs'].append(p[2:])
        elif p[0]=='vertex':dst['vertices'].setdefault(int(p[2]),[]).append(tuple(map(float,p[3:])))
        elif p[0]=='source':dst['sources'].setdefault(int(p[2]),[]).append(int(p[3]))
        elif p[0]=='benchmark':dst['samples'].append(float(p[3]))
        else:dst['selection']=dict(key=int(p[2]),x=float(p[3]),y=float(p[4]))
    report={}
    for c in cases:
        name=c['id'];f=figure(c);dst=results[name];expected=layout(f.spec.layers[0],f.data,560,400).glyphs
        assert dst['spec']==json.loads(f.spec.to_json()),name
        assert len(expected)==len(dst['glyphs']),(name,len(expected),len(dst['glyphs']))
        for i,(g,raw) in enumerate(zip(expected,dst['glyphs'])):
            kind={GlyphKind.RECT:1,GlyphKind.SEGMENT:2,GlyphKind.POINT:3,GlyphKind.POLYGON:4}[g.kind]
            assert (kind,c['seed']+g.row*3,g.part)==(int(raw[0]),int(raw[1]),raw[2]),(name,i,raw)
            assert max(abs(a-float(b)) for a,b in zip(g.bounds,raw[3:]))<2e-5,(name,i,g.bounds,raw)
            assert dst['sources'][i]==[c['seed']+3*r for r in g.source_rows],(name,i,'source')
            vertices=dst['vertices'].get(i,[])
            if g.kind is GlyphKind.POLYGON:
                assert len(vertices)==len(g.vertices),(name,i,len(vertices),len(g.vertices))
                assert max(abs(a-b) for v,w in zip(vertices,g.vertices) for a,b in zip(v,w))<2e-5,(name,i,'vertices')
        rows=list(csv.DictReader((out/(name+'-table.csv')).open()))
        assert len(rows)==c['rows']
        for i,row in enumerate(rows):
            assert int(row['key'])==c['seed']+3*i
            for field,values in c['columns'].items():
                assert row[field]==values[i] if isinstance(values[i],str) else abs(float(row[field])-values[i])<2e-5
        def diff(a,b):return ImageChops.difference(Image.open(out/(name+'-'+a+'.png')).convert('RGB'),Image.open(out/(name+'-'+b+'.png')).convert('RGB')).getbbox()
        assert diff('canvas','restored') is None,name+' restore'
        assert diff('updated','rejected') is None,name+' rejection'
        assert diff('canvas','updated') is not None,name+' update'
        (out/(name+'-python.png')).write_bytes(f.to_png())
        samples=[]
        for _ in range(30):
            start=time.perf_counter();layout(f.spec.layers[0],f.data,560,400);samples.append(time.perf_counter()-start)
        def summary(s):return dict(n=len(s),median_seconds=statistics.median(s),min_seconds=min(s),max_seconds=max(s),stdev_seconds=statistics.stdev(s),samples_seconds=s)
        report[name]=dict(rows=c['rows'],glyphs=len(expected),vertices=sum(len(g.vertices) for g in expected),selection=dst['selection'],mojo_layout_scene=summary(dst['samples']),python_layout=summary(samples))
    annotations = {}
    for name, case in annotation_probes(cases):
        f = figure(case)
        f.spec.title = ''
        expected_svg = f.to_svg()
        (out/(name+'-python.svg')).write_bytes(expected_svg)
        annotations[name] = score_annotations(expected_svg, (out/(name+'-scene.svg')).read_bytes(), case['height'])
    (out/'annotation-results.json').write_text(json.dumps(dict(
        pass_=all(all(row['pass_'] for row in scores.values()) for scores in annotations.values()),
        cases=annotations, typography_differences=TYPOGRAPHY_DIFFERENCES,
        reference='Current Python annotation contract; no fresh upstream legend comparison'), indent=2)+'\n')
    assert source_hash == runtime_source_hash(), 'Runtime inputs changed during verification; rerun before recording evidence'
    (out/'results.json').write_text(json.dumps(dict(runtime_source_sha256=source_hash,driver_sha256=hashlib.sha256(driver.read_bytes()).hexdigest(),exclusions='Compilation, Canvas rasterization, file IO, browser capture and native/GPU/human latency are excluded from timings.',cases=report),indent=2)+'\n')
    annotations_pass = all(all(row['pass_'] for row in scores.values()) for scores in annotations.values())
    print('Annotation contract:', 'PASS' if annotations_pass else 'FAIL (see annotation-results.json)')
    if a.strict_annotations:
        assert annotations_pass, 'Annotation differences: see annotation-results.json'
    print('14 Wave B contracts, vertices/source keys, Canvas/SVG, click/keyboard/linked selection, table, update/rejection/recovery passed')

if __name__=='__main__':main()
