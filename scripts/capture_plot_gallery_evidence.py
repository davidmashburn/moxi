#!/usr/bin/env python3
"""Capture the scoped E02/E03 local HTML pages with headless Chrome.

Use after wave_b/evidence.py and wave_c/evidence.py; the server must serve
artifacts/demo-slideshows at --base-url. This never renders a substitute chart.
"""
import argparse
from datetime import datetime, timezone
import hashlib
from importlib.metadata import version
import json
from pathlib import Path
import platform
import re
import shutil
from urllib.parse import urlparse

from playwright.sync_api import sync_playwright

ROOT = Path(__file__).resolve().parents[1]
REVIEW = ROOT / 'artifacts/demo-slideshows/plot-wave-b-c-review'
GAP_PAGES = {'e02-contour': 'reference-gap.html', 'e02-contourf': 'reference-gap.html',
             'e03-tricontour': 'reference.html'}
FRAME_PAGES = {'01-source.png': 'source.html', '03-comparison.png': 'comparison.html',
               '04-selection.png': 'selection.html'}
METRICS = """base => ({innerWidth, innerHeight, devicePixelRatio,
  scrollWidth: document.documentElement.scrollWidth,
  scrollHeight: document.documentElement.scrollHeight,
  userAgent: navigator.userAgent,
  images: [...document.images].map(i => ({src: i.currentSrc.startsWith(base) ? i.currentSrc.slice(base.length - 1) : i.currentSrc,
    complete: i.complete, naturalWidth: i.naturalWidth,
    naturalHeight: i.naturalHeight}))})"""


def verified_inputs(folder, page_name, base_url, metrics, responses):
    """Bind the screenshot to the local page and actual decoded chart inputs."""
    images = [image['src'] for image in metrics['images']]
    comparison = ['moxi.png'] if folder.name in GAP_PAGES else ['02-reference.png', 'moxi.png']
    expected = {'selection.html': ['selected.png'], 'comparison.html': comparison}
    if images != [f'/{folder.name}/{name}' for name in expected.get(page_name, [])]:
        raise ValueError(f'Unexpected charts on {folder.name}/{page_name}: {images}')
    hashes = {}
    for path in [f'/{folder.name}/{page_name}', *images]:
        if Path(path).parent != Path('/') / folder.name:
            raise ValueError(f'Unexpected gallery input: {path}')
        response = responses.get(base_url.rstrip('/') + path)
        if response is None or response.status != 200:
            raise ValueError(f'Missing local response: {path}')
        digest = hashlib.sha256(response.body()).hexdigest()
        if digest != hashlib.sha256((folder / Path(path).name).read_bytes()).hexdigest():
            raise ValueError(f'Served bytes differ from local evidence: {path}')
        hashes[path] = digest
    return hashes


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--base-url', default='http://127.0.0.1:8796/')
    parser.add_argument('--browser', help='Chrome/Chromium executable; otherwise locate local Chrome')
    parser.add_argument('--plan', type=Path, default=REVIEW/'capture-plan.json', help='Capture only this plan (default: historical batch plan)')
    parser.add_argument('--record', type=Path, default=REVIEW/'captures.json', help='Capture-provenance destination')
    args = parser.parse_args()
    assert urlparse(args.base_url).hostname in ('127.0.0.1', 'localhost'), 'Local evidence only'
    base = args.base_url.rstrip('/') + '/'
    executable = args.browser or shutil.which('google-chrome') or shutil.which('chromium')
    mac_chrome = Path('/Applications/Google Chrome.app/Contents/MacOS/Google Chrome')
    if not executable and mac_chrome.exists():
        executable = str(mac_chrome)
    plan = json.loads(args.plan.read_text())
    records = []
    with sync_playwright() as pw:
        browser = pw.chromium.launch(headless=True, executable_path=executable)
        context = browser.new_context(device_scale_factor=1, color_scheme='light', locale='en-US')
        page = context.new_page()
        # Disable HTTP caching so each frame has independently readable bodies.
        page.route('**/*', lambda route: route.continue_()
                   if route.request.url.startswith(base) else route.abort())
        responses = {}
        page.on('response', lambda response: responses.update({response.url: response}))
        page.set_default_timeout(30000)
        errors, requests = [], []
        page.on('pageerror', lambda error: errors.append(str(error)))
        page.on('console', lambda message: errors.append(dict(text=message.text, location=message.location)) if message.type == 'error' else None)
        page.on('requestfailed', lambda request: requests.append(dict(url=request.url, failure=request.failure)))
        page.on('response', lambda response: requests.append(dict(url=response.url, status=response.status)) if response.status >= 400 else None)
        for entry in plan:
            responses.clear()
            errors.clear()
            requests.clear()
            target = ROOT / entry['target']
            assert target.parent.parent == ROOT/'artifacts/demo-slideshows'
            assert target.parent.name.startswith(('e02-', 'e03-'))
            source = Path(entry['page'])
            if source.parent != Path(target.parent.name) or source.suffix != '.html':
                raise ValueError(f'Page outside target gallery: {source}')
            if target.name == '02-reference.png':
                if source.name != GAP_PAGES.get(target.parent.name):
                    raise ValueError(f'Cannot replace an upstream reference: {target}')
            elif (target.parent.name == 'e03-tricontour'
                  and re.fullmatch(r'02-reference-status-\d{4}-\d{2}-\d{2}\.png', target.name)):
                if source.name != 'reference-status.html':
                    raise ValueError(f'Wrong status page: {source}')
            elif source.name != FRAME_PAGES.get(target.name):
                raise ValueError(f'Unexpected capture target or page: {target.name}, {source}')
            page.set_viewport_size(dict(width=entry['width'], height=entry['height']))
            response = page.goto(base + entry['page'], wait_until='networkidle')
            assert response and response.status == 200
            page.evaluate('async () => { await document.fonts.ready; await Promise.all([...document.images].map(i => i.decode())); }')
            metrics = page.evaluate(METRICS, base)
            if metrics['scrollHeight'] > metrics['innerHeight']:
                page.set_viewport_size(dict(width=entry['width'], height=metrics['scrollHeight']))
                metrics = page.evaluate(METRICS, base)
            assert metrics['scrollWidth'] <= metrics['innerWidth'], entry
            assert metrics['scrollHeight'] <= metrics['innerHeight'], entry
            inputs = verified_inputs(target.parent, source.name, args.base_url, metrics, responses)
            # Python's static server has no optional site icon. Chrome logs
            # that request outside Playwright's response/request events.
            ignored = [e for e in errors if isinstance(e, dict) and e['location'].get('url', '').endswith('/favicon.ico')]
            unexpected = [e for e in errors if e not in ignored]
            assert not unexpected and not requests, dict(entry=entry, errors=errors, failed_requests=requests)
            page.screenshot(path=str(target), full_page=False, scale='css', animations='disabled')
            records.append(dict(target=entry['target'], page_path=entry['page'],
                input_sha256=inputs,
                captured_at=datetime.now(timezone.utc).isoformat(),
                capture_tool=f'Playwright Python {version("playwright")} / local headless Chrome',
                browser_version=browser.version, platform=platform.platform(),
                requested_viewport=dict(width=entry['width'], height=entry['height']),
                page=dict(value=metrics), console_errors=unexpected, ignored_browser_errors=ignored, failed_requests=list(requests),
                sha256=hashlib.sha256(target.read_bytes()).hexdigest()))
        browser.close()
    args.record.write_text(json.dumps(records, indent=2)+'\n')
    print(f'Captured {len(records)} browser frames; no page errors or failed requests.')


if __name__ == '__main__':
    main()
