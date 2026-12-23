"""Annotation fault injections preserve radial mark geometry at both sizes."""
import sys
from pathlib import Path
from xml.etree import ElementTree as ET

import pytest

sys.path.insert(0, str(Path(__file__).parents[2]))
from scripts.wave_b.annotations import score_annotations
from scripts.wave_b.fixtures import load_cases, figure
from scripts.wave_b.verify import annotation_probes


def probes():
    for _, case in annotation_probes(load_cases()):
        fig = figure(case)
        fig.spec.title = ''
        yield case['height'], fig.to_svg()


def marks(root):
    return [ET.tostring(e) for e in root.iter() if e.get('data-mark')]


@pytest.mark.parametrize('height,svg', list(probes()), ids=['normal', 'compact'])
@pytest.mark.parametrize('fault', ['clean', 'swatch', 'missing', 'order', 'anchor'])
def test_annotation_scores_detect_independent_faults(height, svg, fault):
    root = ET.fromstring(svg)
    legend = [e for e in root.iter() if e.tag.endswith('text') and float(e.get('y', 0)) >= height-30]
    swatches = [e for e in root.iter() if e.tag.endswith('rect') and e.get('width') == '9']
    before = marks(root)
    if fault == 'swatch':
        a, b = swatches[:2]
        a_color = a.get('fill')
        a.set('fill', b.get('fill'))
        b.set('fill', a_color)
    elif fault == 'missing':
        for parent in root.iter():
            for node in list(parent):
                if node is legend[1] or node is swatches[1]:
                    parent.remove(node)
    elif fault == 'order':
        for nodes in (legend, swatches):
            x = nodes[0].get('x')
            nodes[0].set('x', nodes[1].get('x'))
            nodes[1].set('x', x)
    elif fault == 'anchor':
        label = next(e for e in root.iter() if e.tag.endswith('text') and float(e.get('y', 0)) < height-30)
        label.set('x', str(float(label.get('x'))+12))
    assert marks(root) == before
    scores = score_annotations(svg, ET.tostring(root), height)
    passed = {key: row['pass_'] for key, row in scores.items()}
    if fault == 'clean':
        assert all(passed.values())
    elif fault == 'swatch':
        assert passed == dict(legend_order=True, swatches=False, text_anchors=True)
    elif fault == 'anchor':
        assert passed == dict(legend_order=True, swatches=True, text_anchors=False)
    elif fault == 'order':
        assert not passed['legend_order']
        assert passed['swatches']
    else:
        assert not passed['legend_order'] and not passed['swatches']


@pytest.mark.parametrize('height,svg', list(probes()), ids=['normal', 'compact'])
@pytest.mark.parametrize('missing', [True, False], ids=['missing-swatch', 'swapped-swatches'])
def test_duplicate_legend_names_keep_swatch_position_identity(height, svg, missing):
    root = ET.fromstring(svg)
    legend = [e for e in root.iter() if e.tag.endswith('text') and float(e.get('y', 0)) >= height-30]
    swatches = [e for e in root.iter() if e.tag.endswith('rect') and e.get('width') == '9']
    legend[0].text = legend[1].text = 'same'
    expected = ET.tostring(root)
    if missing:
        for parent in root.iter():
            for node in list(parent):
                if node is swatches[0]:
                    parent.remove(node)
    else:
        color = swatches[0].get('fill')
        swatches[0].set('fill', swatches[1].get('fill'))
        swatches[1].set('fill', color)
    scores = score_annotations(expected, ET.tostring(root), height)
    assert {key: row['pass_'] for key, row in scores.items()} == dict(
        legend_order=True, swatches=False, text_anchors=True)
