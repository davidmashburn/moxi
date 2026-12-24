"""Offline CSV regression: explicit units, independent RMS ranking and history.

Run with PYTHONPATH=python python3 examples/spring-linkage/test_csv.py OUTPUT.
Chrome/Playwright are required; OUTPUT contains the replayable page and evidence.
"""
import argparse
import csv
import io
import json
import math
from pathlib import Path

from playwright.sync_api import sync_playwright
from build import ANGLES, build
import check


def run(output):
    output.mkdir(parents=True, exist_ok=True)
    app = output / 'candidate.html'
    build(app)
    curves = check.check_mechanics()  # Retains all 546 independent force checks.
    rows = []
    with sync_playwright() as pw:
        browser = pw.chromium.launch(channel='chrome', headless=True,
                                    args=['--disable-background-networking', '--no-first-run'])
        check.OUT = output
        check.check_sweep(browser, app, curves)
        check.replay(browser, app)  # Existing preview, cutoff, undo and narrow checks.
        page = browser.new_page(viewport=dict(width=1120, height=1040))
        page.context.set_offline(True)
        errors = []
        page.on('pageerror', lambda error: errors.append(str(error)))
        page.goto(app.as_uri())
        page.locator('details').first.locator('summary').click()

        def csv_text(values):
            # Reversed input proves samples are joined by angle, not row position.
            return 'angle_deg,force_N\n' + '\n'.join(
                f'{angle},{value:.16g}' for angle, value in reversed(list(zip(ANGLES, values))))

        def state():
            return page.evaluate('({targetIndex, history: history.length, targets: model.targets.length, design:[design.arm,design.anchor], preview:preview&&[preview.arm,preview.anchor], actual:el("actual").getAttribute("points"),goal:el("goal").getAttribute("points")})')

        def compare(name, values):
            page.locator('#curveCsv').fill(csv_text(values))
            page.locator('#importCurve').click()
            assert 'Imported all 13 poses' in page.locator('#csvStatus').inner_text()
            ranked = sorted((math.sqrt(math.fsum((a-b)**2 for a,b in zip(curve,values))/13), pair)
                            for pair,curve in curves.items())
            expected = [candidate for candidate in ranked if candidate[0] <= .16][:3]
            page.locator('#sweep').click()
            actual = page.locator('#choices label').all_inner_texts()
            assert actual == [f' {arm} mm arm · {anchor} mm depth · {score:.3f} N RMS'
                              for score,(arm,anchor) in expected], (name, actual, expected)
            recovered = page.evaluate('[preview.arm,preview.anchor]')
            best = ranked[0][0]
            tied = [list(pair) for score,pair in ranked if math.isclose(score,best,abs_tol=1e-9)]
            assert recovered in tied
            assert page.locator('#residuals tr').count() == 13
            actual_values = page.evaluate('(preview||design).values')
            cells = page.locator('#residuals tr').evaluate_all('rows=>rows.map(row=>Array.from(row.cells,cell=>cell.textContent))')
            for cells_row,a,t,v in zip(cells,ANGLES,values,actual_values):
                assert int(cells_row[0]) == a
                assert all(math.isclose(float(text),wanted,abs_tol=.000501)
                           for text,wanted in zip(cells_row[1:],[t,v,v-t]))
            rows.append(dict(name=name,recovered=recovered,rms=best,ties=tied,top3=expected))

        for pair,values in curves.items():
            compare(f'known-{pair[0]}-{pair[1]}', values)
        for size in [.01,.03,.07]:
            values = [value + size*math.sin(i*1.7) for i,value in enumerate(curves[140,80])]
            compare(f'noisy-{size}', values)
        page.locator('details').nth(1).locator('summary').click()
        page.screenshot(path=output/'csv-residuals.png',full_page=True)
        before = state()
        good = csv_text(curves[140,80])
        invalid = [good.replace('force_N','force_lbf'), '\n'.join(good.splitlines()[:-1]),
                   good.replace('75,','70,',1), good.replace('75,','74,',1),
                   good.replace(good.splitlines()[1], '75,NaN'),
                   good.replace(good.splitlines()[1], '75,Infinity'),
                   good.replace(good.splitlines()[1], '75,5.01'),
                   good.replace(good.splitlines()[1], '75,-1'),
                   good.replace(good.splitlines()[1], '75,')]
        for text in invalid:
            page.locator('#curveCsv').fill(text)
            page.locator('#importCurve').click()
            assert 'preserved' in page.locator('#csvStatus').inner_text()
            assert state() == before
        page.locator('#cancel').click()
        page.locator('#undo').click()
        assert state()['history'] == before['history']-1
        assert page.locator('#csvStatus').inner_text() == ''
        # Download is a round-trippable target, and residuals match the display source.
        for selector,name in [('#downloadTarget','target.csv'),('#downloadResiduals','comparison.csv')]:
            with page.expect_download() as event:
                page.locator(selector).click()
            event.value.save_as(output/name)
        downloaded = list(csv.reader(io.StringIO((output/'comparison.csv').read_text())))
        assert downloaded[0] == ['angle_deg','target_force_N','response_force_N','residual_N']
        assert len(downloaded) == 14
        for angle,t,v,residual in downloaded[1:]:
            assert int(angle) in ANGLES
            assert math.isclose(float(residual),float(v)-float(t),abs_tol=1e-12)
        target_csv=(output/'target.csv').read_text()
        assert page.evaluate('text=>parseCurveCsv(text)',target_csv) == page.evaluate('target().values')
        page.set_viewport_size(dict(width=390,height=844))
        assert page.evaluate('document.documentElement.scrollWidth<=innerWidth')
        page.screenshot(path=output/'csv-mobile.png',full_page=True)

        # Back can rebuild the document but silently restore the old form fields.
        page.locator('#arm').fill('110')
        page.locator('#anchor').fill('50')
        page.locator('#hand button').click()
        page.locator('#pose').press('ArrowRight')
        page.locator('#target').select_option(label='High load')
        page.goto('about:blank')
        page.go_back()
        assert page.locator('#undo').is_disabled()
        assert page.locator('#target option:checked').inner_text() == 'Firm assist'
        assert [page.locator('#' + key).input_value() for key in ('arm', 'anchor', 'pose')] == ['100', '40', '45']
        fresh = state()
        for summary in page.locator('summary').all():
            if not summary.evaluate('node => node.parentElement.open'):
                summary.click()
        with page.expect_download() as event:
            page.locator('#downloadResiduals').click()
        with event.value.path().open() as stream:
            restored = list(csv.DictReader(stream))
        assert [int(row['angle_deg']) for row in restored] == ANGLES
        for row, target, response in zip(restored, curves[120, 60], curves[100, 40]):
            assert math.isclose(float(row['target_force_N']), target)
            assert math.isclose(float(row['response_force_N']), response)
            assert math.isclose(float(row['residual_N']), response-target, abs_tol=1e-12)
        page.locator('#curveCsv').fill(good)
        page.locator('#importCurve').click()
        page.locator('#undo').click()
        assert page.locator('#undo').is_disabled()
        assert page.locator('#target option:checked').inner_text() == 'Firm assist'
        assert state() == dict(fresh, targets=fresh['targets'] + 1)
        assert not errors, errors
        report=dict(force_checks=546,known_recoveries=42,noisy_cases=3,invalid_cases=len(invalid),
                    existing_replay=True,chrome=browser.version,offline=True,rankings=rows)
        (output/'results.json').write_text(json.dumps(report,indent=2)+'\n')
        browser.close()
    print('PASS: 546 force checks; original replay; 42 known + 3 noisy rankings; 9 invalid imports; CSV round trips; mobile fit')


if __name__ == '__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('output',type=Path)
    run(parser.parse_args().output.resolve())
