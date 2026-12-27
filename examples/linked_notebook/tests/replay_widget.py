"""Real widget + headless Chrome regression; no server, external network or accounts.

Run with MOXI_LINKED_BINARY, this example on PYTHONPATH, and Playwright installed:
    python -B tests/replay_widget.py OUTPUT_DIRECTORY
"""
import argparse
import base64
import json
import os
from pathlib import Path
from playwright.sync_api import sync_playwright
from moxi_linked_notebook.widget import HERE, LinkedPlot, static_html


def check_dispose_completed_view(page, host, widget):
    """Freezing drops unsent filter/selection previews and keeps the saved view."""
    completed = page.evaluate('''() => ({
      selected:app.linked.frame.selectedKeys,minimum:app.linked.frame.minimum,
      marks:[...app.querySelectorAll('.svg [data-key]')].map(m=>['d','fill','opacity'].map(k=>m.getAttribute(k))),
      details:app.querySelector('.details').textContent,
      label:app.querySelector('.svg svg').getAttribute('aria-label')})''')
    assert completed['selected'] and completed['minimum'] != 100
    frame = widget.frame
    # Paused heartbeats and an infinite throttle hold both actions off the wire.
    page.evaluate('app.linked.channel.lastSend=Infinity')
    host.locator('.clear').click()
    host.locator('select').select_option('100')
    assert page.evaluate('app.linked.channel.pending.selected') == []
    assert page.evaluate('app.linked.channel.pending.minimum') == 100
    assert page.evaluate('model.sent.length') == 0
    host.locator('.dispose').click()
    assert page.evaluate('app.linked.life') == 'disposed'
    assert page.evaluate('model.sent.map(m=>m.kind)') == ['dispose']
    assert host.locator('select').input_value() == str(completed['minimum'])
    assert host.locator('.svg [data-key]').evaluate_all("marks=>marks.map(m=>['d','fill','opacity'].map(k=>m.getAttribute(k)))") == completed['marks']
    assert host.locator('tbody button[aria-pressed="true"]').evaluate_all('buttons=>buttons.map(b=>Number(b.dataset.key))') == completed['selected']
    assert host.locator('.details').text_content() == completed['details']
    assert host.locator('.svg svg').get_attribute('aria-label') == completed['label']
    assert host.locator('button:enabled, select:enabled').count() == 0
    assert widget.frame is frame
    snapshot = widget.snapshot().data
    assert f'minimum response {completed["minimum"]}.' in snapshot
    assert snapshot.count('<td>Selected</td>') == len(completed['selected'])
    print('disposal: PASS (completed plot, filter, selection and accessible details)')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    widget = LinkedPlot(slot='offline-regression', binary=os.environ['MOXI_LINKED_BINARY'])
    replies = []
    widget.send = replies.append
    with sync_playwright() as pw:
        browser = pw.chromium.launch(channel='chrome', headless=True, args=[
            '--disable-background-networking', '--disable-component-update', '--disable-sync',
            '--no-first-run', '--no-default-browser-check'])
        context = browser.new_context(offline=True, viewport={'width': 1100, 'height': 900})
        # The route supplies a secure localhost origin; it never opens a socket.
        context.route('**/*', lambda route: route.fulfill(content_type='text/html', body=(
            '<button id="before">Before</button><div id="app"></div><button id="after">After</button>')))
        page = context.new_page()
        page.goto('http://localhost/linked-regression')
        source = base64.b64encode((HERE / 'widget.mjs').read_bytes()).decode()
        page.evaluate('''async ({source, traits}) => {
          const adapter=(await import('data:text/javascript;base64,'+source)).default;
          const handlers=new Map();
          window.model={traits,sent:[],get(k){return this.traits[k]},
            on(k,f){if(!handlers.has(k))handlers.set(k,new Set());handlers.get(k).add(f)},
            off(k,f){handlers.get(k)?.delete(f)},
            send(m){this.sent.push(m)}, emit(k,m){for(const f of handlers.get(k)??[])f(m)},
            replace(frame){this.traits.initial=frame;this.emit('change:initial')}};
          window.cleanup=adapter.render({model,el:document.querySelector('#app')});
          // Drive tick explicitly through the held gestures and replacement.
          // A real heartbeat must not take the flight before the next click.
          clearInterval(app.linked.timer);
        }''', {'source': source, 'traits': {key: getattr(widget, key) for key in ('session','generation','initial','title')}})

        def receive(deliver=True, expected_kind=None):
            messages = page.evaluate('model.sent.splice(0)')
            if expected_kind is not None:
                assert [m['kind'] for m in messages] == [expected_kind]
            replies.clear()
            for message in messages:
                widget._receive(widget, message, [])
            result = list(replies)
            if deliver:
                for reply in result:
                    page.evaluate("m=>model.emit('msg:custom',m)", reply)
            return result

        def flush():
            # There is at most one flight and one coalesced pending state.
            # Advance the throttle explicitly rather than wait on wall time.
            result = []
            for _ in range(3):
                page.evaluate('app.linked.channel.lastSend=-Infinity;app.linked.channel.flush()')
                result.extend(receive())
            return result

        def inspect():
            return page.evaluate('''() => ({
              keys:app.linked.frame.rows.map(r=>r.key),labels:[...app.querySelectorAll('tbody button')].map(b=>b.textContent),
              selected:app.linked.frame.selectedKeys, detail:app.querySelector('.details').textContent,
              dataVersion:app.linked.frame.dataVersion,life:app.linked.life,
              marks:[...app.querySelectorAll('.svg [data-key]')].map(m=>m.dataset.key),
              markStyles:[...app.querySelectorAll('.svg [data-key]')].map(m=>['d','fill','opacity'].map(k=>m.getAttribute(k))),
              tabstops:[...app.querySelectorAll('tbody button[tabindex="0"]')].map(b=>b.dataset.key),
              focused:document.activeElement?.dataset.key??document.activeElement?.id??document.activeElement?.className,
              preview:app.querySelector('.preview').style.display})''')

        receive()
        assert inspect()['life'] == 'live'
        # Deliver the prior selection's ACK while the next button is held.
        for keyboard in (False, True):
            prior = widget.finals
            page.evaluate("""() => {
              app.linked.channel.lastSend=-Infinity;
              app.querySelector('tbody button[data-key="0"]').click();
            }""")
            held = receive(deliver=False, expected_kind='state')
            assert held[-1]['frame']['selectedKeys'] == [0]
            target = page.locator('tbody button[data-key="1"]')
            if keyboard:
                target.focus()
                page.keyboard.down('Space')
            else:
                target.hover()
                page.mouse.down()
            for reply in held:
                page.evaluate("m=>model.emit('msg:custom',m)", reply)
            if keyboard:
                page.keyboard.up('Space')
            else:
                page.mouse.up()
            page.evaluate('''() => {
              const channel=app.linked.channel;
              if(channel.pending){channel.lastSend=-Infinity;channel.flush();}
            }''')
            receive()
            assert inspect()['selected'] == [1] and widget.finals == prior + 2
            assert target.get_attribute('aria-pressed') == 'true'
        page.evaluate('''() => {
          app.linked.channel.lastSend=-Infinity;
          app.querySelector('tbody button[data-key="3"]').click();
          // A multi-selection and filter coalesce while the first request is held.
          for(const key of [5,7])app.querySelector(`.svg [data-key="${key}"]`).dispatchEvent(new MouseEvent('click',{bubbles:true,shiftKey:true}));
          const filter=app.querySelector('select');filter.value='70';filter.dispatchEvent(new Event('change'));
        }''')
        delayed = receive(deliver=False, expected_kind='state')
        assert delayed and delayed[-1]['frame']['dataVersion'] == 1
        assert page.evaluate('app.linked.channel.pending.minimum') == 70
        replacement = [dict(label=f'New {i}', x=i*11, y=90-i*8) for i in range(8)]
        # The new version reuses key 1. A repeat must not arm its new button.
        page.locator('tbody button[data-key="1"]').focus()
        page.keyboard.down('Space')
        widget.update(replacement)
        page.evaluate('frame=>{model.replace(frame);clearInterval(app.linked.timer)}', widget.initial)
        for reply in delayed:
            page.evaluate("m=>model.emit('msg:custom',m)", reply)
        receive(expected_kind='hello')
        assert inspect()['focused'] == '1'
        page.keyboard.down('Space')  # native auto-repeat
        page.keyboard.up('Space')
        page.evaluate('app.linked.channel.lastSend=-Infinity;app.linked.channel.flush()')
        assert page.evaluate('model.sent.length === 0 && !app.linked.channel.pending')
        current = inspect()
        assert current['dataVersion'] == 2 and current['selected'] == []
        assert current['keys'] == list(range(8)) and current['marks'] == list(map(str, range(8)))
        assert current['labels'] == [row['label'] for row in replacement]
        assert 'Sample' not in current['detail'] and current['life'] == 'live'
        # The replacement drops pending input. Heartbeats acknowledge only
        # the cumulative count actually received by the kernel.
        assert widget.finals == delayed[-1]['finals']
        assert page.locator('.status').inner_text().endswith(f' {widget.finals} final actions acknowledged')
        page.evaluate('app.linked.channel.lastSend=-Infinity;app.linked.channel.tick()')
        heartbeat = receive(expected_kind='ping')
        assert 'frame' not in heartbeat[-1] and heartbeat[-1]['finals'] == widget.finals
        assert page.locator('.status').inner_text().endswith(f' {widget.finals} final actions acknowledged')
        before = widget.frame
        original_binary = widget.binary
        widget.binary = Path('/nonexistent/moxi-linked-regression')
        try:
            widget.update(replacement)
        except OSError:
            pass
        else:
            raise AssertionError('failed replacement accepted')
        assert widget.frame is before and inspect() == current
        widget.binary = original_binary
        # A fresh press still selects the replacement. Exercise the real
        # filter ACK with the interval paused, before Retry restarts it.
        def check_activation(key):
            page.evaluate('app.linked.channel.lastSend=-Infinity;app.linked.channel.flush()')
            assert not page.evaluate('!!app.linked.channel.pending')
            if key is None:
                assert page.evaluate('model.sent.length') == 0
            else:
                receive(expected_kind='state')
                assert inspect()['selected'] == [key]

        page.keyboard.press('Space')
        check_activation(1)
        assert 'New 1' in inspect()['detail']

        def set_minimum(value):
            page.evaluate("""value => {
              const filter=app.querySelector('select');
              filter.value=value;
              filter.dispatchEvent(new Event('change'));
              app.linked.channel.lastSend=-Infinity;
              app.linked.channel.flush();
            }""", str(value))

        for keyboard in (False, True):
            for key in (1, 3):
                page.locator('.clear').click()
                flush()
                set_minimum(70)
                held = receive(deliver=False, expected_kind='state')
                prior = widget.finals
                target = page.locator(f'tbody button[data-key="{key}"]')
                if keyboard:
                    target.focus()
                    page.keyboard.down('Space')
                else:
                    target.hover()
                    page.mouse.down()
                for reply in held:
                    page.evaluate("m=>model.emit('msg:custom',m)", reply)
                retained = key == 1
                state = inspect()
                assert state['keys'] == [0, 1, 2] and state['selected'] == []
                assert state['tabstops'] == [state['focused']] == (['1'] if retained else ['0'])
                if keyboard:
                    if not retained:
                        page.keyboard.down('Space')  # repeat on fallback
                    page.keyboard.up('Space')
                else:
                    page.mouse.up()
                check_activation(key if retained else None)
                assert widget.finals == prior + int(retained)
                set_minimum(0)
                receive(expected_kind='state')
                assert inspect()['labels'] == [row['label'] for row in replacement]

        # Enter activates on keydown. A repeat on the fallback must not
        # select it, but a fresh press must still work.
        page.locator('tbody button[data-key="3"]').focus()
        page.keyboard.down('Enter')
        check_activation(3)
        set_minimum(70)
        receive(expected_kind='state')
        assert inspect()['focused'] == '0' and inspect()['selected'] == []
        page.keyboard.down('Enter')
        page.keyboard.up('Enter')
        check_activation(None)
        page.keyboard.press('Enter')
        check_activation(0)
        set_minimum(0)
        receive(expected_kind='state')
        page.locator('.clear').click()
        flush()
        # Real error response, then the actual Retry button and handshake.
        page.locator('tbody button[data-key="1"]').click()
        page.evaluate('app.linked.channel.lastSend=-Infinity;app.linked.channel.flush()')
        widget.set_backend_available(False)
        receive()
        assert inspect()['life'] == 'failed'
        widget.set_backend_available(True)
        page.locator('.retry').click()
        # Retry starts a new heartbeat. Continue driving it explicitly.
        page.evaluate('clearInterval(app.linked.timer)')
        receive()
        assert inspect()['life'] == 'live' and inspect()['selected'] == []
        assert page.locator('.status').inner_text().endswith(f' {widget.finals} final actions acknowledged')
        page.screenshot(path=str(args.output / 'replacement.png'))
        (args.output / 'replacement.json').write_text(json.dumps(inspect(), indent=2)+'\n')
        # Save completed views, then reopen actual files with JavaScript disabled.
        snapshots = []
        initial_fallback = args.output / 'initial-fallback.html'
        initial_fallback.write_text(static_html(widget.initial))
        page.evaluate('app.linked.channel.lastSend=-Infinity')
        page.locator('tbody button[data-key="0"]').click()
        page.locator('.svg [data-key="1"]').click(modifiers=['Shift'])
        page.select_option('select', '70')
        receive()
        flush()
        assert inspect()['selected'] == [0, 1] and inspect()['keys'] == [0, 1, 2]
        assert inspect()['detail'] == '2 records selected · New 0, New 1'
        acknowledged = inspect()
        # A new browser selection remains unsent; the saved file must retain [0,1].
        page.locator('tbody button[data-key="2"]').click()
        path = widget.save_snapshot(args.output / 'pending-selection.html')
        snapshots.append((path, acknowledged))
        flush()
        page.select_option('select', '100')
        flush()
        assert inspect()['keys'] == [] and inspect()['selected'] == []
        snapshots.append((widget.save_snapshot(args.output / 'empty.html'), inspect()))
        offline = browser.new_context(offline=True, java_script_enabled=False)
        saved_page = offline.new_page()
        saved_page.goto(initial_fallback.resolve().as_uri())
        assert saved_page.locator('tbody tr').count() == 8
        assert saved_page.locator('script').count() == 0
        for path, expected in snapshots:
            saved_page.goto(path.resolve().as_uri())
            assert saved_page.locator('script').count() == 0
            assert saved_page.locator('tbody tr').count() == len(expected['keys'])
            assert [int(key) for key in saved_page.locator('tbody tr').evaluate_all('(rows)=>rows.map(r=>r.dataset.key)')] == expected['keys']
            selected = saved_page.locator('tbody tr').evaluate_all('''rows=>rows.filter(r=>r.lastElementChild.textContent==='Selected').map(r=>Number(r.dataset.key))''')
            assert selected == expected['selected']
            assert saved_page.locator('svg g[clip-path] > path, svg g[clip-path] > rect[rx]').count() == len(expected['keys'])
            assert saved_page.locator('svg g[clip-path] > path, svg g[clip-path] > rect[rx]').evaluate_all("marks=>marks.map(m=>['d','fill','opacity'].map(k=>m.getAttribute(k)))") == expected['markStyles']
            saved_page.screenshot(path=str(path.with_suffix('.png')))
        offline.close()
        (args.output / 'snapshots.json').write_text(json.dumps([
            {'file': path.name, 'expected': expected} for path, expected in snapshots], indent=2)+'\n')
        print('snapshots: PASS (actual files, offline Chrome, JavaScript disabled)')
        # Keyboard focus survives removal, empty data, restoration and resize.
        page.select_option('select', '0')
        flush()
        page.locator('tbody button[data-key="3"]').focus()
        page.keyboard.press('Enter')
        flush()
        assert 'New 3' in inspect()['detail'] and inspect()['preview'] == 'block'
        # Go directly from a selected middle row to no rows, then restore.
        page.evaluate('''() => {
          const filter=app.querySelector('select');filter.value='100';filter.dispatchEvent(new Event('change'));
        }''')
        flush()
        assert inspect()['keys'] == [] and inspect()['tabstops'] == []
        assert inspect()['selected'] == [] and inspect()['preview'] == 'none'
        assert page.locator('.surface').evaluate('(el)=>el===document.activeElement')
        assert 'No record selected' in inspect()['detail']
        page.screenshot(path=str(args.output / 'focus-empty.png'))
        page.evaluate('''() => {
          const filter=app.querySelector('select');filter.value='0';filter.dispatchEvent(new Event('change'));
        }''')
        flush()
        assert page.locator('.surface').evaluate('(el)=>el===document.activeElement')
        page.locator('tbody button[data-key="3"]').focus()
        page.keyboard.press('Enter')
        flush()
        # A background filter preserves row focus ownership while removing it.
        page.evaluate('''() => {
          const filter=app.querySelector('select');filter.value='70';filter.dispatchEvent(new Event('change'));
        }''')
        flush()
        assert inspect()['focused'] == '0' and inspect()['tabstops'] == ['0']
        assert inspect()['selected'] == [] and 'No record selected' in inspect()['detail']
        page.keyboard.press('ArrowDown')
        assert inspect()['focused'] == '1'
        page.keyboard.press('ArrowUp')
        assert inspect()['focused'] == '0'
        page.keyboard.press('Shift+Tab')
        assert page.locator('.surface').evaluate('(el)=>el===document.activeElement')
        page.keyboard.press('Tab')
        assert inspect()['focused'] == '0'
        page.evaluate('''() => {
          const filter=app.querySelector('select');filter.value='100';filter.dispatchEvent(new Event('change'));
        }''')
        flush()
        empty_focus = inspect()
        assert empty_focus['keys'] == [] and empty_focus['tabstops'] == []
        assert page.locator('.surface').evaluate('(el)=>el===document.activeElement')
        assert empty_focus['preview'] == 'none', empty_focus
        page.keyboard.press('Tab')
        assert page.locator('#after').evaluate('(el)=>el===document.activeElement')
        # An unrelated focused control keeps focus during restoration.
        page.evaluate('''() => {
          const filter=app.querySelector('select');filter.value='0';filter.dispatchEvent(new Event('change'));
        }''')
        flush()
        assert page.locator('#after').evaluate('(el)=>el===document.activeElement')
        assert inspect()['tabstops'] == ['0'] and inspect()['preview'] == 'none'
        page.keyboard.press('Shift+Tab')
        assert inspect()['focused'] == '0'
        page.keyboard.press('End')
        assert inspect()['focused'] == '7'
        page.keyboard.press('Home')
        assert inspect()['focused'] == '0'
        page.set_viewport_size({'width': 480, 'height': 900})
        assert inspect()['focused'] == '0' and inspect()['tabstops'] == ['0']
        page.keyboard.press('ArrowDown')
        page.keyboard.press('Space')
        flush()
        assert inspect()['selected'] == [1] and 'New 1' in inspect()['detail']
        page.screenshot(path=str(args.output / 'focus-narrow.png'))
        (args.output / 'focus.json').write_text(json.dumps(inspect(), indent=2)+'\n')
        # Keep a separately bound real widget focused during a background update.
        neighbor = LinkedPlot(slot='offline-neighbor', binary=widget.binary)
        neighbor_replies = []
        neighbor.send = neighbor_replies.append
        page.evaluate('''async ({source,traits}) => {
          const adapter=(await import('data:text/javascript;base64,'+source)).default;
          const host=document.createElement('div');host.id='neighbor';document.body.append(host);
          const handlers=new Map();
          window.otherModel={traits,sent:[],get(k){return this.traits[k]},
            on(k,f){if(!handlers.has(k))handlers.set(k,new Set());handlers.get(k).add(f)},
            off(k,f){handlers.get(k)?.delete(f)},send(m){this.sent.push(m)}};
          window.otherDeliver=m=>{for(const f of handlers.get('msg:custom')??[])f(m)};
          window.otherCleanup=adapter.render({model:otherModel,el:host});
        }''', {'source': source, 'traits': {key: getattr(neighbor,key) for key in ('session','generation','initial','title')}})
        for message in page.evaluate('otherModel.sent.splice(0)'):
            neighbor._receive(neighbor, message, [])
        for reply in neighbor_replies:
            page.evaluate('otherDeliver', reply)
        page.locator('#neighbor tbody button[data-key="4"]').focus()
        page.keyboard.press('Enter')
        page.evaluate('neighbor.linked.channel.lastSend=-Infinity;neighbor.linked.channel.flush()')
        neighbor_replies.clear()
        for message in page.evaluate('otherModel.sent.splice(0)'):
            neighbor._receive(neighbor, message, [])
        for reply in neighbor_replies:
            page.evaluate('otherDeliver', reply)
        assert page.evaluate('neighbor.linked.frame.selectedKeys') == [4]
        page.evaluate('''() => {
          const filter=app.querySelector('select');filter.value='100';filter.dispatchEvent(new Event('change'));
        }''')
        flush()
        assert page.locator('#neighbor tbody button[data-key="4"]').evaluate('(el)=>el===document.activeElement')
        assert page.evaluate('neighbor.linked.frame.selectedKeys') == [4]
        assert page.locator('#neighbor .details').get_attribute('aria-live') == 'polite'
        assert 'Sample 05' in page.locator('#neighbor .details').inner_text()
        page.screenshot(path=str(args.output / 'focus-neighbor.png'))
        page.evaluate('otherCleanup()')
        neighbor.close()
        print('focus: PASS (forward/reverse, empty/restore, independent widget, resize)')
        # Filter away the first row. Record numbers must still match source keys.
        rows = [dict(label='Low', x=10, y=10), dict(label='Dupe', x=20, y=82),
                dict(label='Dupe', x=60, y=84), dict(label='   ', x=80, y=100)]
        widget.update(rows)
        page.evaluate('frame=>{model.replace(frame);clearInterval(app.linked.timer)}', widget.initial)
        receive(expected_kind='hello')
        host = page.locator('#app')
        host.locator('select').select_option('70')
        flush()
        assert inspect()['labels'] == ['Dupe', 'Dupe', 'Record 4']
        assert [row['label'] for row in widget.frame['rows']] == ['Dupe', 'Dupe', '   ']
        names = ['Dupe · Record 2', 'Dupe · Record 3', 'Record 4']
        for key, name in enumerate(names, 1):
            button = host.get_by_role('button', name=name, exact=True)
            assert button.get_attribute('data-key') == str(key)
            button.press('Enter')
            flush()
            assert inspect()['selected'] == [key] and inspect()['detail'].splitlines()[0] == name
        for key in (1, 2):
            host.locator(f'.svg [data-key="{key}"]').click(modifiers=['Shift'])
            flush()
        summary = ', '.join(names)
        assert sorted(inspect()['selected']) == [1, 2, 3]
        assert inspect()['detail'] == '3 records selected · ' + summary
        assert host.locator('.svg svg').get_attribute('aria-label') == '3 assay records; selected records ' + summary
        assert 'Selected records: ' + summary in widget.snapshot().data
        assert '<td>Record 4</td>' in static_html(widget.initial)
        host.locator('select').select_option('100')
        flush()
        assert host.locator('option:checked').text_content() == '100'
        assert inspect()['keys'] == inspect()['selected'] == [3]
        assert inspect()['detail'].startswith('Record 4\n')
        assert host.get_by_role('button', name=names[2], exact=True).get_attribute('aria-pressed') == 'true'
        # Canonically equivalent labels need distinct names even with no blank row.
        rows = [dict(label='Caf\u00e9', x=20, y=82), dict(label='Cafe\u0301', x=60, y=84)]
        widget.update(rows)
        page.evaluate('frame=>{model.replace(frame);clearInterval(app.linked.timer)}', widget.initial)
        receive(expected_kind='hello')
        for key in (0, 1):
            host.locator(f'.svg [data-key="{key}"]').click(modifiers=['Shift'])
            flush()
        summary = 'Caf\u00e9 · Record 1, Cafe\u0301 · Record 2'
        assert inspect()['detail'] == '2 records selected · ' + summary
        assert host.locator('.svg svg').get_attribute('aria-label') == '2 assay records; selected records ' + summary
        print('record names and inclusive minimum: PASS')
        check_dispose_completed_view(page, host, widget)
        page.evaluate('cleanup()')
        receive()
        context.close()
        browser.close()
    widget.close()
    print('replacement: PASS (real widget + offline headless Chrome)')


if __name__ == '__main__':
    main()
