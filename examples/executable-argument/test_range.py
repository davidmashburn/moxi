"""Offline browser regression for bounded demand/dispatch sensitivity.

PYTHONPATH=python python3 examples/executable-argument/test_range.py OUTPUT
"""
import argparse
import json
from pathlib import Path
import unittest

from playwright.sync_api import sync_playwright
from build import build
import test_model


def oracle(low, high, first, last):
    # Independent closed-form calculation; never reads the app fixture or summary.
    pairs=[dict(riders=n,dispatch=d,delta=4*n-d)
           for d in (80,120,160) if first<=d<=last for n in range(low,high+1)]
    return dict(total=len(pairs),shuttle=sum(row['delta']>0 for row in pairs),
                vouchers=sum(row['delta']<0 for row in pairs),
                ties=[row for row in pairs if row['delta']==0],
                minimum=min(row['delta'] for row in pairs),maximum=max(row['delta'] for row in pairs))


def check_history(page, app, away):
    # Chrome can restore form values after the first render, without input events.
    page.goto(app.as_uri())
    page.locator('#riders').fill('29')
    page.locator('#dispatch').select_option('160')
    page.locator('#rangeEnabled').check()
    page.locator('#minDemand').fill('20')
    page.goto(away.as_uri())
    page.go_back()
    assert page.locator('#riders').input_value()=='29'
    assert page.locator('#dispatch').input_value()=='160'
    assert page.locator('#costs').inner_text()=='Vouchers $174 · Shuttle $218'
    assert page.locator('#scrub').input_value()=='29'
    assert page.locator('#rangeBounds').is_visible()
    assert '123 supported pairs' in page.locator('#rangeCounts').inner_text()
    page.locator('#insert').click()
    assert '29 riders at $160 dispatch. Vouchers $174 · Shuttle $218. Vouchers save $44 per run.' in page.locator('#inserted').inner_text()

    page.locator('#riders').fill('61')
    page.goto(away.as_uri())
    page.go_back()
    assert page.locator('#riders').input_value()=='61'
    assert page.locator('#save').is_disabled() and page.locator('#insert').is_disabled()
    assert page.locator('#costs').inner_text()==''


def run(output):
    output.mkdir(parents=True,exist_ok=True)
    suite=unittest.defaultTestLoader.loadTestsFromModule(test_model)
    result=unittest.TextTestRunner().run(suite)
    assert result.wasSuccessful()
    app=output/'candidate.html'
    build(app)
    cases=[]
    with sync_playwright() as pw:
        browser=pw.chromium.launch(channel='chrome',headless=True,
                                   args=['--disable-background-networking','--no-first-run'])
        page=browser.new_page(viewport=dict(width=1120,height=1220))
        page.context.set_offline(True)
        errors=[]
        page.on('pageerror',lambda error:errors.append(str(error)))
        page.goto(app.as_uri())
        page.locator('#rangeEnabled').check()

        def assert_range(low,high,first,last):
            wanted=oracle(low,high,first,last)
            state=dict(supported=True,minDemand=str(low),maxDemand=str(high),
                       minDispatch=str(first),maxDispatch=str(last))
            actual=page.evaluate('state=>rangeSummary(state)',state)
            assert actual['valid']
            for key,value in wanted.items():
                assert actual[key]==value,(state,key,actual[key],value)
            if wanted['shuttle'] and wanted['vouchers']:
                assert 'Depends on assumptions' in actual['summary']
            return actual

        # Every supported pair is checked as a singleton, with exact extrema and ties.
        for dispatch in (80,120,160):
            for riders in range(61):
                assert_range(riders,riders,dispatch,dispatch)
        # Every ordered endpoint pair across the three dispatch bounds at fixed
        # demand tests tie boundaries and winner reversals, beyond the 183 singletons.
        for riders in range(61):
            for first,last in [(80,120),(80,160),(120,160)]:
                assert_range(riders,riders,first,last)
        for bounds in [(0,60,80,160),(41,60,80,160),(0,19,80,160),
                       (30,30,120,120),(20,40,80,160),(20,20,80,80),
                       (0,60,80,80),(0,60,120,160)]:
            low,high,first,last=bounds
            for selector,value in [('#minDemand',low),('#maxDemand',high)]:
                page.locator(selector).fill(str(value))
            for selector,value in [('#minDispatch',first),('#maxDispatch',last)]:
                page.locator(selector).select_option(str(value))
            actual=assert_range(*bounds)
            assert page.locator('#rangeSummary').inner_text()==actual['summary']
            assert page.locator('#rangeCounts').inner_text()==actual['counts']
            assert page.locator('#rangeExtrema').inner_text()==actual['extrema']
            cases.append(dict(bounds=bounds,**actual))
        page.locator('#minDemand').fill('0')
        page.locator('#maxDemand').fill('60')
        page.locator('#minDispatch').select_option('80')
        page.locator('#maxDispatch').select_option('160')
        page.locator('#note').fill('Range retained — synthetic demand, café departure.')
        page.locator('#save').click()
        page.locator('#insert').click()
        frozen=page.evaluate('insertion.range')
        assert frozen['total']==183 and frozen['shuttle']==90 and frozen['vouchers']==90
        page.screenshot(path=output/'range-live.png',full_page=True)
        # Invalid live edits cannot replace the inserted snapshot or saved alternative.
        invalid=[('#minDemand',''),('#minDemand','-1'),('#maxDemand','61'),
                 ('#minDemand','0.5'),('#minDemand','60')]
        for selector,value in invalid:
            page.locator('#minDemand').fill('0')
            page.locator('#maxDemand').fill('40')
            page.locator(selector).fill(value)
            assert page.locator('#insert').is_disabled()
            assert page.locator('#save').is_disabled()
            assert page.evaluate('insertion.range')==frozen
        page.locator('#reopen').click()
        assert page.locator('#maxDemand').input_value()=='60'
        assert page.locator('#rangeEnabled').is_checked()
        assert page.locator('#rangeCounts').inner_text()==frozen['counts']
        page.locator('#minDispatch').select_option('160')
        page.locator('#maxDispatch').select_option('80')
        assert page.locator('#insert').is_disabled()
        page.locator('#reopen').click()
        page.locator('#supported').uncheck()
        assert 'unavailable' in page.locator('#rangeSummary').inner_text()
        assert page.locator('#insert').is_disabled()
        page.locator('#reopen').click()
        # Change the live range to a definite shuttle winner after insertion.
        page.locator('#minDemand').fill('41')
        assert 'Shuttle wins throughout' in page.locator('#rangeSummary').inner_text()
        page.set_viewport_size(dict(width=390,height=844))
        assert page.evaluate('document.documentElement.scrollWidth<=innerWidth')
        page.screenshot(path=output/'range-mobile.png',full_page=True)
        with page.expect_download() as event:
            page.locator('#export').click()
        static=output/'frozen-range.html'
        event.value.save_as(static)
        page.goto(static.as_uri())
        page.reload()
        text=page.locator('main').inner_text()
        for key in ['scope','summary','counts','extrema','tieText']:
            assert frozen[key] in text
        assert 'Depends on assumptions' in text
        assert page.locator('script,input,button,select').count()==0
        assert page.evaluate('document.documentElement.scrollWidth<=innerWidth')
        page.set_viewport_size(dict(width=1120,height=1220))
        page.screenshot(path=output/'range-frozen.png',full_page=True)
        check_history(page,app,static)
        assert not errors,errors
        (output/'results.json').write_text(json.dumps(dict(
            supported_pairs=183,singleton_cases=183,dispatch_interval_cases=183,
            live_cases=cases,invalid_cases=6,original_model_tests=result.testsRun,
            frozen=frozen,chrome=browser.version,offline=True),indent=2)+'\n')
        browser.close()
    print('PASS: 183 independent pairs; extrema, ties, reversals; original model checks; frozen range; mobile fit')


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('output',type=Path)
    run(parser.parse_args().output.resolve())
