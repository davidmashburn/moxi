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
    assert rows[2][2:9] == ['1','-1','0','0','1',label+r'\nline\ttwo','']
    assert rows[3][2] == '2' and rows[3][9] == 'https://example.org'
    assert rows[4][2] == '1' and rows[4][7] == '右'
    assert rows[5] == ['L','1','4','3','λ']
    assert 'richcontent' in report and 'VSHIFT' in report
    # Rich-only labels and separate notes need actionable loss
    # reports. Nested markup stays inert, while ordinary labels remain intact.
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
    assert rows[1][7:9] == ['', '']
    assert rows[2][7] == r'Ordinary & label\n  kept'
    assert 'Rich labels omitted: convert rich labels to plain text in Freeplane' in report
    assert 'Rich notes omitted: copy their text from Freeplane into Moxi notes' in report
    assert 'richcontent TYPE=NODE' in report and 'richcontent TYPE=NOTE' in report
    # Repeated rich nodes do not consume one bounded-report entry per topic.
    rich.write_text('<map><node>' + ('<node><richcontent TYPE="NOTE"><html><body>n</body></html></richcontent></node>' * 130) + '</node></map>')
    assert call('import', str(rich))[0]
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
    p.write_bytes(b'x'*8388609);assert not call('read',str(p))[0]
print('PASS portable atomic save, SHA-256, revision/lock guards, recovery, private drafts, UTF-8, symlink/FIFO/size/depth/ID/XXE/malformed rejection, inert loss report')
