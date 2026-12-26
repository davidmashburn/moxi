"""Exercise portable local I/O and import policy without any UI framework."""
import ctypes as c
import fcntl
import hashlib
import os
from pathlib import Path
import sys
import tempfile
lib=c.CDLL(sys.argv[1])
for name, args in {'read':[c.c_char_p], 'destination':[c.c_char_p], 'draft_path':[c.c_char_p], 'write':[c.c_char_p]*3+[c.c_int], 'recover':[c.c_char_p], 'import':[c.c_char_p]}.items():
    f=getattr(lib,'moxi_mm_'+name); f.argtypes=args; f.restype=c.c_uint64
for name,args,ret in [('result_ok',[c.c_uint64],c.c_int),('result_length',[c.c_uint64,c.c_int],c.c_int),('result_codepoint',[c.c_uint64,c.c_int,c.c_int],c.c_int),('result_free',[c.c_uint64],None)]:
    f=getattr(lib,'moxi_mm_'+name);f.argtypes=args;f.restype=ret

def call(name,*args):
    h=getattr(lib,'moxi_mm_'+name)(*[a.encode() if isinstance(a,str) else a for a in args]); fields=[]
    try:
        for f in range(3):
            out='';i=0
            while i<lib.moxi_mm_result_length(h,f):
                cp=lib.moxi_mm_result_codepoint(h,f,i);out+=chr(cp);i+=2 if cp>65535 else 1
            fields.append(out)
        return bool(lib.moxi_mm_result_ok(h)),fields
    finally:lib.moxi_mm_result_free(h)

with tempfile.TemporaryDirectory(prefix='moxi-d04-storage-') as temp:
    p=Path(temp)/'map.moxi'; text='MOXI-MINDMAP\t1\t1\t2\t0\nT\t1\t-1\t1\t0\t0\t0\t日本語 🙂\t\t\t\t\n'
    ok,r=call('write',str(p),text,'absent',0);assert ok,r
    digest=r[2];assert p.read_text()==text
    assert digest==hashlib.sha256(text.encode()).hexdigest()
    assert call('read',str(p))[1][0]==text
    assert not call('write',str(p),'bad','absent',0)[0] and p.read_text()==text
    assert call('write',str(p),text+'\n',digest,1)[0]
    assert call('recover',str(p))[1][0]==text+'\n' and p.read_text()==text
    # A plain read or a replacement confirmation cannot claim a pending
    # recovery. Its base revision is unchanged even after another writer edits.
    assert 'Recover' in call('read',str(p))[1][1]
    snapshot = Path(str(p)+'.recovery')
    before = snapshot.read_bytes()
    for recovery in (0, 1):
        assert not call('write',str(p),text+'competing',digest,recovery)[0]
        assert snapshot.read_bytes() == before and p.read_text() == text
    p.write_text('external');assert not call('recover',str(p))[0]
    # The stale snapshot no longer belongs to this revision.
    assert call('write',str(p),text,call('read',str(p))[1][2],1)[0]
    for data in (b'\xff', b'nul\x00value', b'\xc0\xaf', b'\xed\xa0\x80', b'\xf4\x90\x80\x80'):
        p.write_bytes(data); assert not call('read',str(p))[0]
        assert not call('import',str(p))[0]
    # Interrupted envelope and failed destination leave the saved file intact.
    p.write_text(text)
    Path(str(p)+'.recovery').write_text('MOXI-RECOVERY\t1\ttruncated')
    assert not call('recover',str(p))[0] and p.read_text()==text
    assert not call('write',str(Path(temp)/'missing'/'map.moxi'),text,'absent',0)[0]
    symlink=Path(temp)/'symlink';symlink.symlink_to(p)
    assert not call('read',str(symlink))[0]
    assert not call('write',str(symlink),'bad',digest,0)[0]
    fifo=Path(temp)/'fifo';os.mkfifo(fifo)
    assert not call('read',str(fifo))[0]
    # Revision hashes match an independent implementation across padding blocks,
    # and destination inspection hashes bytes without treating them as text.
    for data in (b'', b'abc', b'a'*55, b'a'*56, b'a'*64, b'\x00\xff'*1000):
        p.write_bytes(data)
        ok,r=call('destination',str(p));assert ok,r
        assert r[2]==hashlib.sha256(data).hexdigest()
    lock=Path(str(p)+'.lock')
    with lock.open('a') as held:
        fcntl.flock(held,fcntl.LOCK_EX|fcntl.LOCK_NB)
        before=p.read_bytes()
        assert not call('write',str(p),'locked',hashlib.sha256(before).hexdigest(),0)[0]
        assert p.read_bytes()==before
    directory=Path(temp)/'private'/'recovery'
    ok,r=call('draft_path',str(directory));assert ok,r
    first=Path(r[0]);assert first.parent==directory and first.suffix=='.moxi'
    assert not first.exists() and r[2]=='absent'
    assert directory.stat().st_mode & 0o777==0o700
    ok,r=call('draft_path',str(directory));assert ok and r[0]!=str(first)
    for name in ('supported','loss'):
        path=Path('tests/mindmap/fixtures')/(name+'.mm');before=path.read_bytes()
        ok,r=call('import',str(path));assert ok,r
        assert r[2]==hashlib.sha256(before).hexdigest()
        assert path.read_bytes()==before and 'never become' not in r[0]
        if name=='supported':
            assert r[0].startswith('MOXI-MINDMAP\t1\t1\t5\t0\n')
            assert 'Field notes · 日本語' in r[0] and 'café é 🙂' in r[0]
            assert 'L\t1\t4\t3\trelated\n' in r[0]
        if name=='loss':assert 'Element omitted' in r[1] and 'javascript' not in r[0]
    # XML character references retain whitespace. Fields outside the subset
    # must surface in the loss report, not masquerade as native attributes.
    mixed = Path(temp)/'mixed.mm'
    label = '  العربية  日本語  café é 🙂 ' + 'long branch ' * 12
    mixed.write_text(
        '<map version="freeplane 1.13.3"><node ID="root" TEXT="Root">'
        f'<node ID="a" TEXT="{label}&#10;line&#9;two" FOLDED="true" POSITION="left" VSHIFT="7">'
        '<richcontent TYPE="NOTE"><html><body>Rich note</body></html></richcontent>'
        '<node ID="b" TEXT="x" LINK="https://example.org"/></node>'
        '<node ID="c" TEXT="右"><arrowlink DESTINATION="b" MIDDLE_LABEL="λ"/></node></node></map>'
    )
    before = mixed.read_bytes()
    ok, (payload, report, _) = call('import',str(mixed))
    assert ok and mixed.read_bytes() == before
    rows = [line.split('\t') for line in payload.splitlines()]
    assert rows[2][2:9] == ['1','-1','0','0','1',label+r'\nline\ttwo','Rich note']
    assert rows[3][2] == '2' and rows[3][9] == 'https://example.org'
    assert rows[4][2] == '1' and rows[4][7] == '右'
    assert rows[5] == ['L','1','4','3','λ']
    assert 'richcontent' in report and 'VSHIFT' in report
    # Rich labels and notes retain text and breaks in their own native fields.
    rich = Path(temp)/'rich-only.mm'
    rich.write_text(
        '<map version="freeplane 1.13.3"><node ID="rich">'
        '<richcontent TYPE="NODE"><html><body><p>  First &amp; '
        '<b>café</b> &#x1F642;</p><p>next&#9;line</p></body></html></richcontent>'
        '<richcontent TYPE="NOTE"><html><body><p>Separate &lt;note&gt;'
        '&#10;  spaced</p></body></html></richcontent>'
        '<node TEXT="Ordinary &amp; label&#10;  kept">'
        '<richcontent TYPE="NOTE"><html><body><p>Child note</p></body></html></richcontent>'
        '</node></node></map>'
    )
    before = rich.read_bytes()
    ok, (payload, report, digest) = call('import', str(rich))
    assert ok and rich.read_bytes() == before
    assert digest == hashlib.sha256(before).hexdigest()
    rows = [line.split('\t') for line in payload.splitlines()]
    assert len(rows) == 3
    assert rows[1][7:9] == [r'  First & café 🙂\nnext\tline', r'Separate <note>\n  spaced']
    assert rows[2][7:9] == [r'Ordinary & label\n  kept', 'Child note']
    assert 'richcontent TYPE=NODE' in report and 'richcontent TYPE=NOTE' in report

    # Nested inline formatting, explicit breaks and native escaping.
    rich.write_text(
        '<map version="freeplane 1.13.3"><node ID="rich">'
        '<richcontent TYPE="NODE"><html><body><p>  First &amp; '
        '<span><b>café</b> <span>日本語</span></span> &#x1F642;</p>'
        '<p>next&#9;line &#92; path</p></body></html></richcontent>'
        '<richcontent TYPE="NOTE"><html><body><p>Separate &lt;note&gt;'
        '<br/>  spaced&#10;    indented</p></body></html></richcontent>'
        '<node TEXT="Ordinary &amp; label&#10;  kept">'
        '<richcontent TYPE="NOTE"><html><body><p>Child note</p></body></html></richcontent>'
        '</node></node></map>'
    )
    before = rich.read_bytes()
    ok, (payload, report, digest) = call('import', str(rich))
    assert ok and rich.read_bytes() == before
    assert digest == hashlib.sha256(before).hexdigest()
    rows = [line.split('\t') for line in payload.splitlines()]
    assert len(rows) == 3
    assert rows[1][:3] == ['T', '1', '-1']
    assert rows[1][7:9] == [
        r'  First & café 日本語 🙂\nnext\tline \\ path',
        r'Separate <note>\n  spaced\n    indented',
    ]
    assert rows[2][:3] == ['T', '2', '1']
    assert rows[2][7:9] == [r'Ordinary & label\n  kept', 'Child note']
    assert 'richcontent TYPE=NODE' in report and 'richcontent TYPE=NOTE' in report
    assert 'formatting' in report and 'topic 1' in report
    imported_native = Path(temp)/'rich-import.moxi'
    ok, saved = call('write', str(imported_native), payload, 'absent', 0)
    assert ok, saved
    native_bytes = payload.encode('utf-8')
    assert imported_native.read_bytes() == native_bytes
    ok, reopened = call('read', str(imported_native))
    assert ok, reopened
    assert reopened[0].encode('utf-8') == native_bytes
    assert reopened[2] == saved[2] == hashlib.sha256(native_bytes).hexdigest()
    # Repeated formatting warnings are counted without one entry per topic.
    repeated_note = ('<node><richcontent TYPE="NOTE"><html><body>'
                     '<b>n</b></body></html></richcontent></node>')
    rich.write_text('<map><node>' + repeated_note * 130 + '</node></map>')
    ok, (_, repeated_report, _) = call('import', str(rich))
    assert ok, repeated_report
    _, _, warnings = repeated_report.partition('\n')
    assert warnings.count('richcontent TYPE=NOTE') == 1
    assert 'Count 130, first at topic 2' in warnings
    # A plain label or earlier note wins. Skipped descendants cannot become
    # topics, links, icons or text, even when they contain recognized markup.
    rich.write_text(
        '<map version="freeplane 1.13.3"><node ID="root" TEXT="  Keep  ">'
        '<richcontent TYPE="NODE"><p>other label</p></richcontent>'
        '<node ID="leaf" TEXT=""><richcontent TYPE="NODE"><html><head>'
        '<title>private</title></head><body>\n  <p>A</p>\n  <p/>\n  '
        '<p><span>B</span> <a href="data:,ignored">C</a></p>\n</body></html></richcontent>'
        '<richcontent TYPE="NOTE"><p>before<script>ignored</script>'
        '<img src="data:,ignored"/><img/><node ID="root"><span>hidden</span></node>'
        '<arrowlink DESTINATION="root"/><icon BUILTIN="ignored"/>'
        '<![CDATA[<literal>]]>after</p></richcontent>'
        '<richcontent TYPE="NOTE">other note</richcontent>'
        '<richcontent TYPE="DETAILS">details</richcontent></node>'
        '<richcontent TYPE="NOTE"><body><span>parent</span>&#10;<i>after</i>'
        '&#9;<b>child</b></body></richcontent>'
        '</node></map>'
    )
    ok, (payload, report, _) = call('import', str(rich))
    assert ok, report
    rows = [line.split('\t') for line in payload.splitlines()]
    assert len(rows) == 3 and rows[1][7:9] == ['  Keep  ', r'parent\nafter\tchild']
    assert rows[2][7:] == [r'A\n\nB C', 'before<literal>after', '', '', '']
    assert 'topic 1: Kept existing text, skipped additional richcontent TYPE=NODE' in report
    assert 'topic 2: Kept existing text, skipped additional richcontent TYPE=NOTE' in report
    assert 'Count 2, first at topic 2: Rich note omitted unsupported subtree: img' in report
    assert all(word in report for word in (': script', ': head', ': node', 'TYPE=DETAILS'))
    assert 'ignored' not in report

    def with_note(body):
        return ('<map version="freeplane 1.13.3"><node><richcontent TYPE="NOTE">'
                + body + '</richcontent></node></map>')

    # Authored breaks survive XML text-event boundaries and inline markup.
    for body, expected in (
        ('<body><span>A</span>\n  <p>B</p></body>', r'A\nB'),
        ('<body><span>A</span>\n  <i>B</i></body>', r'A\n  B'),
        ('<body><span>A</span><![CDATA[\n  ]]><p>B</p></body>', r'A\n  \nB'),
        ('<body><span>A</span>&#10;</body>', r'A\n'),
        ('<body><span>A</span>' + ' ' * 65537 + '<p>B</p></body>', r'A\nB'),
        ('<body><p>A</p>&#10;<span>B</span></body>', r'A\n\nB'),
        ('<body><p>A</p><![CDATA[\n]]><i>B</i></body>', r'A\n\nB'),
        ('<body><p>A</p><span><![CDATA[]]></span><p>B</p></body>', r'A\nB'),
        ('<body>&#10;A</body>', r'\nA'),
        ('<body>&#10;<span>A</span></body>', r'\nA'),
        ('<body><![CDATA[\n]]><span>A</span></body>', r'\nA'),
        ('<body><p>A</p><span><![CDATA[]]></span></body>', 'A'),
        ('<html>\n  <body>\n    <p>A</p>\n    <p>B</p>\n  </body>\n</html>', r'A\nB'),
    ):
        rich.write_text(with_note(body))
        ok, (payload, report, _) = call('import', str(rich))
        assert ok, (body, report)
        assert payload.splitlines()[1].split('\t')[8] == expected, (body, payload)

    # Inline elements may split a run before, after or inside whitespace.
    # Paragraph indentation is discarded, explicit breaks are additive.
    for run in ('A&#10;  ', '<span>A</span>&#10;  ', 'A<span>&#10;  </span>',
                '<b>A&#10;</b>  ', 'A&#10; <i> </i>'):
        for tail, expected in (('<p>B</p>', r'A\n\nB'), ('<b>B</b>', r'A\n  B'),
                               ('', r'A\n  ')):
            rich.write_text(with_note(f'<body>{run}{tail}</body>'))
            ok, (payload, report, _) = call('import', str(rich))
            assert ok and payload.splitlines()[1].split('\t')[8] == expected, (run, tail, report)
    for body, expected in (
        ('<br/><p>A<br/></p><p><br/>B</p><br/>', r'\nA\n\n\nB\n'),
        ('<p>A</p><br/><p>B</p>', r'A\n\nB'),
        ('<br/><span><br/></span>', r'\n\n'),
        ('<p>A<span>&#10;  </span></p><p>B</p>', r'A\n  \nB'),
        ('A' + ' ' * 65537 + '<p>B</p>', r'A\nB'),
    ):
        rich.write_text(with_note(f'<body>{body}</body>'))
        ok, (payload, report, _) = call('import', str(rich))
        assert ok and payload.splitlines()[1].split('\t')[8] == expected, report

    # A numeric CR survives XML line normalization. Inline markup must
    # neither move it across a paragraph separator nor consume the next LF.
    for ref in ('&#13;', '&#xD;'):
        for run in (ref, f'<span>{ref}</span>'):
            body = f'<body><p>A</p>{run}B&#10;<p>C</p></body>'
            rich.write_text('<map><node>' +
                            ''.join(f'<richcontent TYPE="{kind}">{body}</richcontent>'
                                    for kind in ('NODE', 'NOTE')) +
                            '</node></map>')
            ok, (payload, report, _) = call('import', str(rich))
            assert ok, report
            assert payload.splitlines()[1].split('\t')[7:9] == [r'A\r\nB\n\nC'] * 2, (run, payload)

    # Adjacent CDATA sections may be read together or separated by markup.
    for prefix, line, expected in ((' ', '\n', r'A \n\nB\n\nC'), ('', '\r', r'A\r\nB\n\nC')):
        section = f'<![CDATA[{line}]]>'
        for run in (section, f'<span>{section}</span>'):
            body = f'<body><p>A</p>{prefix}{run}<![CDATA[B]]>&#10;<p>C</p></body>'
            rich.write_text('<map><node>' +
                            ''.join(f'<richcontent TYPE="{kind}">{body}</richcontent>'
                                    for kind in ('NODE', 'NOTE')) +
                            '</node></map>')
            ok, (payload, report, _) = call('import', str(rich))
            assert ok, report
            assert payload.splitlines()[1].split('\t')[7:9] == [expected] * 2, (run, payload)

    # The origin of a break survives other XML syntax and skipped content.
    noise = ('<?xml version="1.0"?>\r\n<!-- &#10; --><?test &#10;?>\n'
             '<map version="freeplane 1.12.15"><node TEXT="> &#10;">\r\n'
             '<script>\n&#10;<![CDATA[&#10;\n]]></script>')
    for body, expected in (
        ('&#10;', r'\n'), ('&#x000A;', r'\n'), ('&#13;', r'\r'),
        ('&#010;<p>A</p>&#xa;', r'\nA\n'),
        ('A\r\n  <p>B</p>', r'A\nB'),
        ('<span>A\n </span> <p>B</p>', r'A\nB'),
        ('A&#10;  <p>B</p>', r'A\n\nB'),
        ('<p>A</p>\n  <p>B</p>\n', r'A\nB'),
        ('<p>A</p>&#10;<p>B</p>', r'A\n\nB'),
        ('<![CDATA[&#10;]]>&#10;', r'&#10;\n'),
    ):
        rich.write_text(noise + '<richcontent TYPE="NOTE"><body>' + body +
                        '</body></richcontent></node></map>')
        ok, (payload, report, _) = call('import', str(rich))
        assert ok and 'Unrecognized map version' not in report, report
        assert payload.splitlines()[1].split('\t')[8] == expected, (body, payload)

    for foreign in ('<node xmlns="urn:x">', '<f:node xmlns:f="urn:x">'):
        closing = '</node>' if foreign.startswith('<node ') else '</f:node>'
        rich.write_text('<map><node>' + foreign + '<node xmlns="" TEXT="Hidden"/>' + closing +
                        '<node TEXT="Child"/></node></map>')
        ok, (payload, _, _) = call('import', str(rich))
        assert ok and 'Child' in payload and 'Hidden' not in payload and len(payload.splitlines()) == 3

    # libxml2 can diagnose namespace errors but still read to EOF normally.
    for malformed in (
        '<span xmlns:a="urn:p" xmlns:b="urn:p" a:key="1" b:key="2"/>',
        '<span xmlns:xml="urn:bad"/>', '<u:span/>', '<span u:key="1"/>',
        '<span xmlns:f=""/>', '<span xmlns:f="http://www.w3.org/2000/xmlns/"/>',
    ):
        for content in (malformed, f'<script>{malformed}</script>',
                        'x' * 65537 + malformed):
            rich.write_text(with_note(content))
            ok, (payload, report, _) = call('import', str(rich))
            assert not ok and not payload and 'Malformed XML' in report, (malformed, report)
    rich.write_text('<map><node><u:richcontent TYPE="NOTE"/></node></map>')
    assert not call('import', str(rich))[0]
    rich.write_text(with_note('<span xmlns:a="urn:a" xmlns:b="urn:b" a:key="1" b:key="2">OK</span>'))
    assert call('import', str(rich))[0]

    # Equivalent namespace URIs have the same effect with or without prefixes.
    xhtml = 'http://www.w3.org/1999/xhtml'
    for body in (
        '<html><body><p>A<span>B</span><br/>C</p><span>D</span></body></html>',
        f'<html xmlns="{xhtml}"><body><p>A<span>B</span><br/>C</p><span>D</span></body></html>',
        f'<h:html xmlns:h="{xhtml}"><h:body><h:p>A<h:span>B</h:span>'
        '<h:br/>C</h:p><h:span>D</h:span></h:body></h:html>',
    ):
        rich.write_text(with_note(body))
        ok, (payload, report, _) = call('import', str(rich))
        assert ok and 'unsupported subtree' not in report, (body, report)
        assert payload.splitlines()[1].split('\t')[8] == r'AB\nC\nD', (body, payload)
    for subtree in (
        '<span xmlns="urn:foreign">Hidden<span xmlns="">Nested</span></span>',
        '<f:span xmlns:f="urn:foreign">Hidden<span>Nested</span></f:span>',
    ):
        rich.write_text(with_note(f'<body>{subtree}Visible</body>'))
        ok, (payload, report, _) = call('import', str(rich))
        assert ok and 'unsupported subtree' in report, (subtree, report)
        assert payload.splitlines()[1].split('\t')[8] == 'Visible', (subtree, payload)

    # XHTML belongs inside the unnamespaced Freeplane wrapper. Neither a
    # default nor a prefixed namespace can claim a field or inject a topic.
    for uri in ('urn:foreign', xhtml):
        for prefix, declaration in (('', 'xmlns'), ('f:', 'xmlns:f')):
            rich.write_text(
                '<map version="freeplane 1.13.3"><node>'
                f'<{prefix}richcontent {declaration}="{uri}" TYPE="NOTE">'
                f'Foreign<node xmlns="" TEXT="Hidden"/></{prefix}richcontent>'
                '<richcontent TYPE="NOTE">Valid</richcontent>'
                '<node TEXT="Child"/></node></map>'
            )
            ok, (payload, report, _) = call('import', str(rich))
            assert ok and 'Count 1, first at topic 1: Namespaced richcontent wrapper omitted' in report
            rows = [line.split('\t') for line in payload.splitlines()]
            assert len(rows) == 3 and rows[1][8] == 'Valid' and rows[2][7] == 'Child'
            assert 'skipped additional' not in report

    # Bound the decoded field across runs, including generated separators.
    limit = '<p>' + '🙂' * 16383 + '</p><p>abc</p>'
    rich.write_text(with_note(limit))
    ok, (payload, report, _) = call('import', str(rich))
    assert ok and payload.splitlines()[1].split('\t')[8] == '🙂' * 16383 + r'\nabc', report

    # Discard only the overflowing field, and keep importing following topics.
    def map_with_oversized_field(field_type, body):
        label = ' TEXT="Source label"' if field_type == 'NOTE' else ''
        note = '<richcontent TYPE="NOTE"><p>Source note</p></richcontent>' if field_type == 'NODE' else ''
        return (
            '<map version="freeplane 1.13.3"><node ID="root" TEXT="Root">'
            f'<node ID="branch"{label}>'
            f'<richcontent TYPE="{field_type}">{body}</richcontent>{note}'
            '<node ID="child" TEXT="Child"><richcontent TYPE="NOTE"><p>Child note</p></richcontent>'
            '</node></node><node ID="sibling" TEXT="Sibling"/></node></map>'
        )

    too_long = '<p>' + 'a' * 65537 + '</p>'
    for field_type, body in (
        ('NOTE', too_long),
        ('NOTE', '<span>' + 'a' * 65536 + '</span> '),
        ('NOTE', limit + '<span>x</span>'),
        ('NOTE', '<p>' + 'a' * 65536 + '<br/></p>'),
        ('NODE', too_long),
    ):
        source_bytes = map_with_oversized_field(
            field_type, body + '<node ID="ignored" TEXT="Hidden"/>'
        ).encode('utf-8')
        rich.write_bytes(source_bytes)
        ok, (payload, report, digest) = call('import', str(rich))
        assert ok, report
        assert rich.read_bytes() == source_bytes and digest == hashlib.sha256(source_bytes).hexdigest()
        kind = 'Rich note' if field_type == 'NOTE' else 'Rich label'
        assert f'Count 1, first at topic 2: {kind} omitted: byte limit' in report, report
        rows = [line.split('\t') for line in payload.splitlines()]
        assert [row[:3] for row in rows[1:]] == [
            ['T', '1', '-1'], ['T', '2', '1'], ['T', '3', '2'], ['T', '4', '1'],
        ]
        assert rows[1][7:9] == ['Root', '']
        assert rows[2][7:9] == (['Source label', ''] if field_type == 'NOTE' else ['', 'Source note'])
        assert rows[3][7:9] == ['Child', 'Child note']
        assert rows[4][7:9] == ['Sibling', '']

    # A later valid field can fill the gap. Many overflows share one warning.
    branch = (f'<node><richcontent TYPE="NOTE">{too_long}</richcontent>'
              '<richcontent TYPE="NOTE">Replacement</richcontent></node>')
    rich.write_text('<map><node>' + branch * 3 + '</node></map>')
    ok, (payload, report, _) = call('import', str(rich))
    assert ok and payload.count('Replacement') == 3, report
    assert 'Count 3, first at topic 2: Rich note omitted: byte limit' in report
    assert len(report) < 1024

    # XML and resource guards still apply after the field has overflowed.
    for trailing_xml in (
        '<p>broken</b>',
        '<span>' * 510 + '</span>' * 510,
        '<span data="' + 'x' * 65537 + '"/>',
        '<span ' + ' '.join(f'a{i}="1"' for i in range(101)) + '/>',
    ):
        rich.write_text(map_with_oversized_field('NOTE', too_long + trailing_xml))
        ok, (payload, _, _) = call('import', str(rich))
        assert not ok and not payload

    # Keep the first eight distinct field/name pairs. Repeats still count
    # against their original category. Only the outer skipped element counts.
    diverse = ''.join(f'<unsupported{i}/>' for i in range(128))
    note = f'<richcontent TYPE="NOTE">Left{diverse}Right</richcontent>'
    rich.write_text(
        '<map version="freeplane 1.13.3"><node TEXT="Keep">' + note +
        '<node TEXT="Child"><richcontent TYPE="NOTE"><unsupported0/>'
        '<unsupported9><unsupported10/></unsupported9><unsupported9/>'
        'Child note</richcontent></node></node></map>'
    )
    ok, (payload, report, _) = call('import', str(rich))
    assert ok, report
    rows = [line.split('\t') for line in payload.splitlines()]
    assert len(rows) == 3 and rows[1][7:9] == ['Keep', 'LeftRight']
    assert rows[2][2] == '1' and rows[2][7:9] == ['Child', 'Child note']
    assert 'Count 2, first at topic 1: Rich note omitted unsupported subtree: unsupported0' in report
    assert 'Count 122, first at topic 1: Additional unsupported rich subtrees omitted' in report
    assert report.count('omitted unsupported subtree:') == 8 and len(report.encode()) < 2048

    # Rich warning detail yields to ordinary categories in either order.
    # The base also accepts a dangling connector resolved after category 128.
    # Ten rich categories fit exactly alongside 118 ordinary ones.
    for count in (118, 119, 127, 128, 129):
        ordinary = ''.join(f'<plain{i}/>' for i in range(count))
        dangling = '<arrowlink DESTINATION="missing"/>' if count == 128 else ''
        for content in (ordinary + note, note + ordinary, ordinary):
            rich.write_text('<map version="freeplane 1.13.3"><node TEXT="Keep">'
                            + content + dangling + '<node TEXT="Child"/></node></map>')
            ok, (payload, report, _) = call('import', str(rich))
            if count == 129:
                assert not ok and not payload and 'Unsupported feature report limit' in report
                continue
            assert ok and 'Keep' in payload and 'Child' in payload, report
            assert report.count('Element omitted, never executed: plain') == count
            assert len(report.splitlines()) <= 129 and len(report.encode()) < 16384
            assert ('Dangling/self connector omitted' in report) == bool(dangling)
            summary = 'Count 129, first at topic 1: Rich content warnings'
            assert (summary in report) == (note in content and count > 118)
            assert ('Additional unsupported rich subtrees' in report) == (note in content and count == 118)
            assert ('LeftRight' in payload) == (note in content)

    # Losing a whole field needs its own topic IDs even if the report is full.
    for count in (0, 127, 128):
        ordinary = ''.join(f'<plain{i}/>' for i in range(count))
        rich.write_text(
            '<map version="freeplane 1.13.3"><node ID="r" TEXT="Keep">' + ordinary +
            '<richcontent TYPE="NOTE">Root note</richcontent>'
            '<node TEXT="Child" LINK="https://example.org">'
            f'<richcontent TYPE="NOTE">{too_long}</richcontent>'
            '<arrowlink DESTINATION="r" MIDDLE_LABEL="back"/></node>'
            f'<node><richcontent TYPE="NODE">{too_long}</richcontent>'
            f'<richcontent TYPE="NOTE">{too_long}</richcontent></node>'
            '<node TEXT="Last"/></node></map>'
        )
        before = rich.read_bytes()
        ok, (payload, report, digest) = call('import', str(rich))
        assert ok and rich.read_bytes() == before and digest == hashlib.sha256(before).hexdigest()
        assert len(report.splitlines()) <= 129 and len(report.encode()) < 16384
        assert 'Count 2, first at topic 2: Rich note omitted: byte limit (topics: 2, 3)' in report
        assert 'Count 1, first at topic 3: Rich label omitted: byte limit' in report
        rows = [line.split('\t') for line in payload.splitlines()]
        assert [row[7:10] for row in rows[1:5]] == [
            ['Keep', 'Root note', ''], ['Child', '', 'https://example.org'],
            ['', '', ''], ['Last', '', '']]
        assert rows[5] == ['L', '1', '2', '1', 'back']

    # Saturating rich detail never stops XML and resource validation.
    for body in ('<p>broken</b>', '<span>' * 510 + '</span>' * 510,
                 '<script data="' + 'x' * 65537 + '"/>'):
        for prefix in ('', diverse):
            rich.write_text(with_note(prefix + body))
            ok, (payload, _, _) = call('import', str(rich))
            assert not ok and not payload
    # Native escaping can exceed the document limit even for a legal input.
    escaped = '<node><richcontent TYPE="NOTE">' + '\\' * 65536 + '</richcontent></node>'
    rich.write_text('<map><node>' + escaped * 64 + '</node></map>')
    assert not call('import', str(rich))[0]

    # Native notes remain opaque text, including whitespace and entities. The
    # storage layer must not reinterpret them as imported HTML.
    native_note = text.replace('日本語 🙂\t\t', '日本語 🙂\t  &amp; <b>café</b>\\n\\t🙂  \t')
    native = Path(temp)/'native-note.moxi'
    ok, saved = call('write', str(native), native_note, 'absent', 0)
    assert ok and call('read', str(native))[1][0] == native_note
    assert saved[2] == hashlib.sha256(native_note.encode()).hexdigest()
    for suffix in ('.mm', '.MM', '.Mm', '.RECOVERY'):
        original = Path(temp)/('source'+suffix)
        original.write_bytes(Path('tests/mindmap/fixtures/supported.mm').read_bytes())
        before = original.read_bytes()
        assert not call('destination',str(original))[0]
        assert not call('write',str(original),text,hashlib.sha256(before).hexdigest(),0)[0]
        assert original.read_bytes() == before
    bad=['<map><node ID="x"><node ID="x"/></node></map>','<!DOCTYPE map [<!ENTITY x SYSTEM "file:///etc/passwd">]><map><node TEXT="&x;"/></map>','<map><node></map>','<map><node/><node/></map>', '<map>'+('<node>'*258)+('</node>'*258)+'</map>', '<map><node TEXT="'+('a'*65537)+'"/></map>', '<map><node>'+('<node/>'*10000)+'</node></map>']
    for i,data in enumerate(bad):
        path=Path(temp)/f'bad{i}.mm';path.write_text(data);assert not call('import',str(path))[0],i
    path=Path(temp)/'misnested.mm'
    path.write_text('<map><node><icon BUILTIN="x"><node TEXT="misnested"/></icon></node></map>')
    assert not call('import',str(path))[0]
    path.write_text('<map extra="x"><node POSITION="unknown" FOLDED="unknown"><icon BUILTIN="x" extra="y"/></node></map>')
    ok, report=call('import',str(path)); assert ok, report
    assert all(word in report[1] for word in ('POSITION','FOLDED','Map attribute','Icon attribute'))
    # Long valid XML attribute names produce bounded legacy warnings.
    long_key = 'x' * 100_000
    path.write_text(
        f'<map version="freeplane 1.13.3" {long_key}="1">'
        f'<node ID="root" TEXT="Keep" {long_key}="2">'
        f'<icon BUILTIN="flag" {long_key}="3"/>'
        f'<arrowlink DESTINATION="child" {long_key}="4"/>'
        '<node ID="child" TEXT="Child"/></node></map>'
    )
    ok, (payload, report, _) = call('import', str(path))
    assert ok, report[:1024]
    assert payload.splitlines()[1].split('\t')[7] == 'Keep'
    lines = report.splitlines()
    for category in ('Map', 'Node', 'Icon', 'Connector'):
        matching = [line for line in lines if f'{category} attribute' in line]
        assert len(matching) == 1 and len(matching[0].encode('utf-8')) < 1024, category
    p.write_bytes(b'x'*8388609);assert not call('read',str(p))[0]
print('PASS portable atomic save, SHA-256, revision/lock guards, recovery, private drafts, UTF-8, symlink/FIFO/size/depth/ID/XXE/malformed rejection, inert loss report')
