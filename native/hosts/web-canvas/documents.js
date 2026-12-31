// Small device-local values are independent of document selection and history.
function createPreferences(api) {
  const DAMAGED = -2;
  const capacity = key => key>=0 && key<32 ? 256 : key>=64 && key<68 ? 64*1024 : 0;
  const name = key => 'moxi.preference.' + appName + '.' + key;
  return {
    preference_read(key,ptr,limit) {
      if (limit<=0 || limit>capacity(key)) return -1;
      try {
        const encoded=localStorage.getItem(name(key));
        if (encoded===null) return 0;
        const invalid = limit===capacity(key) ? DAMAGED : -1;
        if (encoded.length>4*Math.ceil(limit/3)) return invalid;
        let value;
        try { value=atob(encoded); } catch { return invalid; }
        if (!value.length || value.length>limit || btoa(value)!==encoded) return invalid;
        const bytes=new Uint8Array(api.memory.buffer,Number(ptr),value.length);
        for (let i=0;i<value.length;i++) bytes[i]=value.charCodeAt(i);
        return bytes.length;
      } catch { return -1; }
    },
    preference_write(key,ptr,count) {
      if (!capacity(key) || count<0 || count>capacity(key)) return 0;
      try {
        if (!count) localStorage.removeItem(name(key));
        else {
          const bytes=new Uint8Array(api.memory.buffer,Number(ptr),count);
          let binary="";
          for (let i=0;i<count;i+=4096)
            binary+=String.fromCharCode(...bytes.subarray(i,i+4096));
          localStorage.setItem(name(key),btoa(binary));
        }
        return 1;
      } catch { return 0; }
    },
  };
}

// A simple download needs neither an origin database nor a drawing library.
function createExport(api,read,invalidate) {
  const IDLE=0,PENDING=1,SAVED=2,FAILED=4;
  let status=IDLE;
  return {
    offer_file_export(name,type,ptr,count) {
      if (status!==IDLE || count<0 || count>64*1024*1024) return 1;
      const blob=new Blob([new Uint8Array(api.memory.buffer,Number(ptr),count)],{type:read(type)});
      const a=document.createElement('a');
      a.href=URL.createObjectURL(blob); a.download=read(name);
      status=PENDING;
      queueMicrotask(() => {
        try { a.click(); status=SAVED; } catch { status=FAILED; }
        setTimeout(() => URL.revokeObjectURL(a.href),30000);
        invalidate();
      });
      return 0;
    },
    file_export_status: () => status,
    ack_file_export() { status=IDLE; },
  };
}

// One record per key. A cursor releases each replay batch before fetching the next.
// add (never put) makes competing tabs fail visibly instead of overwriting history.
async function createDocuments(api,heap,painter,invalidate) {
  const dialog = document.querySelector('dialog'), picker = document.querySelector('input[type=file]');
  const READY = 0, WAITING = -1, NO_SELECTION = -2, FAILED = -3, SAVING = -5;
  const IDLE = 0, PENDING = 1, SAVED = 2, CANCELLED = 3, EXPORT_FAILED = 4;
  const ACCEPTED = 1, INVALID = -1, FULL = -2, BUSY = -3, READ_ONLY = -4, WRITE_FAILED = -5;
  const MAX_QUEUE = 20*1024*1024, MAX_PENDING = 512;
  const LIST = 0, IMPORT = 1, COPY = 2, PLACE = 3, EDITABLE = 1, PATHS = 2, IMAGE = 4;
  const MORE = 1, DONE = 2;
  const key = 'moxi-' + appName;
  function request(r) {
    return new Promise((resolve,reject) => {
      r.onsuccess = () => resolve(r.result);
      r.onerror = () => reject(r.error);
    });
  }
  const open = indexedDB.open(key,1);
  open.onupgradeneeded = () => {
    open.result.createObjectStore('names');
    open.result.createObjectStore('records');
  };
  const db = await request(open);
  db.onversionchange = () => db.close();
  const names = () => db.transaction('names').objectStore('names');
  const choice = key + '.open';
  let doc = null;
  async function selectDocument(restore,create) {
    // A picker choice crosses one reload even when auto-restore is disabled.
    const explicit = sessionStorage[choice];
    const selected = explicit || (restore && (sessionStorage[key] || localStorage[key] || 'default'));
    // Serialize the empty check and initial insert across tabs.
    const tx = db.transaction('names','readwrite');
    const store = tx.objectStore('names');
    let id = null;
    if (selected && await request(store.get(selected)) !== undefined) id = selected;
    else if (restore && selected !== 'default' && await request(store.get('default')) !== undefined)
      id = 'default';
    else if (create && await request(store.count()) === 0) {
      id = 'default';
      await request(store.add('Drawing 1',id));
    }
    await new Promise((resolve,reject) => {
      tx.oncomplete = resolve;
      tx.onabort = () => reject(tx.error);
    });
    if (explicit) sessionStorage.removeItem(choice);
    if (id) sessionStorage[key] = id;
    doc = id;
    loading = false;
    invalidate();
  }
  let seq = 0, used = 0, limit = 0, pending = 0, queued = 0, failed = false, loading = false, eof = false;
  const batch = [];
  function fail() {
    failed = true;
    report('Storage failed or another tab changed this drawing. Export a copy before closing.');
    invalidate();
  }
  function fetchPage() {
    loading = true;
    let bytes = 0;
    const tx = db.transaction('records');
    const range = IDBKeyRange.bound([doc,seq],[doc,Number.MAX_SAFE_INTEGER]);
    const r = tx.objectStore('records').openCursor(range);
    r.onsuccess = () => {
      const c = r.result;
      if (!c) { eof = true; return; }
      if (c.key[1] !== seq || !c.value.length || used+c.value.length > limit) { fail(); return; }
      batch.push(c.value);
      seq++; bytes += c.value.length; used += c.value.length;
      if (batch.length < 256 && bytes < 1024*1024) c.continue();
    };
    tx.onabort = fail;
    tx.oncomplete = () => { loading = false; invalidate(); };
  }
  function admit(n,header) {
    if (failed) return WRITE_FAILED;
    if (!eof) return READ_ONLY;
    if (n <= 0 || header < 0) return INVALID;
    if (queued + (header ? 2 : 1) > MAX_PENDING) return BUSY;
    if (used+n+header > limit) return FULL;
    return pending+n+header > MAX_QUEUE ? BUSY : ACCEPTED;
  }
  window.addEventListener('beforeunload', event => {
    if (pending || failed) { event.preventDefault(); event.returnValue = true; }
  });
  function switchTo(id) {
    if (pending || failed) throw Error('Wait for saving to finish or export a copy first.');
    sessionStorage[key] = localStorage[key] = id;
    sessionStorage[choice] = id;
    location.reload();
  }
  async function publish(title,records) {
    const id = crypto.randomUUID();
    const tx = db.transaction(['names','records'],'readwrite');
    try {
      tx.objectStore('names').add(title,id);
      const store = tx.objectStore('records');
      records.forEach((bytes,i) => store.add(bytes,[id,i]));
    } catch (error) {
      // A synchronous exception can leave earlier requests queued for commit.
      tx.abort();
      throw error;
    }
    await new Promise((resolve,reject) => {
      tx.oncomplete = resolve;
      tx.onabort = () => reject(tx.error);
    });
    switchTo(id);
  }
  function button(label,action) {
    const b = document.createElement('button');
    b.textContent = label;
    b.onclick = () => Promise.resolve().then(action).catch(report);
    dialog.append(b);
  }
  async function library() {
    dialog.replaceChildren();
    dialog.showModal();
    button('Close', () => dialog.close());
    button('New drawing', () => publish(new Date().toLocaleString(),[]));
    const ids = await request(names().getAllKeys());
    for (const id of ids) {
      const name = await request(names().get(id));
      button((id === doc ? '✓ ' : '')+name, () => switchTo(id));
    }
  }
  let input,offset,staged,total;
  async function transfer(file,place=false) {
    dialog.textContent = file ? 'Importing…' : 'Copying…';
    dialog.showModal();
    staged = []; total = 0;
    try {
      if (file) {
        const prefix = new Uint8Array(await file.slice(0,256).arrayBuffer());
        const p = heap.alloc(8,256);
        heap.range(p,prefix.length).set(prefix);
        const kind = api.moxi_app_import_kind(p,BigInt(prefix.length),BigInt(file.size));
        heap.free(p);
        if (kind !== EDITABLE && kind !== PATHS && kind !== IMAGE) throw Error('Unsupported or oversized drawing.');
        if (place && kind !== IMAGE) throw Error('Choose a PNG or JPEG for the new layer.');
        input = new Uint8Array(await file.arrayBuffer()); offset = 0;
        if (place) {
          const prepared = api.moxi_app_prepare_image(1n,api.moxi_app_image_budget());
          if (!prepared || !api.moxi_app_finish_image(prepared,1))
            throw Error('Could not add this image. Check PNG or JPEG format, size and drawing space.');
          invalidate();
          return;
        }
        const load = kind === IMAGE ? api.moxi_app_import_image :
          kind === EDITABLE ? api.moxi_app_import_drawing : api.moxi_app_import_paths;
        if (!load(1n)) throw Error(kind === IMAGE ?
          'Cannot import this image. No drawing was changed.' : kind === EDITABLE ?
          'Cannot import this editable drawing. No drawing was changed.' : 'Cannot import this SVG. No drawing was changed.');
      } else {
        let result = api.moxi_app_drawing_copy_slice(1n,1);
        while (result === MORE) {
          await new Promise(requestAnimationFrame);
          result = api.moxi_app_drawing_copy_slice(1n,0);
        }
        if (result !== DONE) throw Error('Copy failed.');
      }
      await publish(file?.name ?? 'Copy '+new Date().toLocaleString(),staged);
    } finally {
      staged = input = null;
      dialog.close();
    }
  }
  dialog.oncancel = e => { if (staged) e.preventDefault(); };
  const openTypes = picker.accept;
  let placing = false;
  picker.onchange = () => {
    if (picker.files.length) transfer(picker.files[0],placing).catch(report);
    picker.value = '';
  };
  const SVG = 0, EDITABLE_SVG = 1, OPENRASTER = 2; // moxi_app.h
  let status = IDLE, chunks, extension, mime, png, acquired = false;
  function beginDocument(format) {
    if (status !== IDLE) return 0;
    if (format === OPENRASTER) {
      extension = 'ora';
      mime = 'image/openraster';
    } else if (format === SVG || format === EDITABLE_SVG) {
      extension = format === EDITABLE_SVG ? 'ink.svg' : 'svg';
      mime = 'image/svg+xml';
    } else return 0;
    status = PENDING;
    chunks = [];
    return 1;
  }
  function finish(result) { status = result; invalidate(); }
  async function save(blob,ext) {
    if (!blob) return finish(EXPORT_FAILED);
    const a = document.createElement('a');
    a.href = URL.createObjectURL(blob);
    a.download = 'Drawing.'+ext;
    a.click();
    setTimeout(() => URL.revokeObjectURL(a.href),30000);
    finish(SAVED); // Browser acknowledges handoff only.
  }
  return {
    open_library(max,restore,create) {
      if (limit || failed) return;
      if (max <= 0) return fail();
      limit = Number(max);
      loading = true;
      selectDocument(restore,create).catch(fail);
    },
    recovery_next() {
      if (failed) return FAILED;
      if (loading) return WAITING;
      if (!doc) return NO_SELECTION;
      if (batch.length) return batch[0].length;
      if (!eof) { fetchPage(); return WAITING; }
      return pending ? SAVING : READY;
    },
    recovery_admit: admit,
    recovery_remaining: () => BigInt(limit-used),
    recovery_read(p,n) {
      if (batch[0]?.length !== n) return 0;
      heap.range(p,n).set(batch.shift());
      return 1;
    },
    recovery_write(p,n) {
      if (admit(n,0) !== ACCEPTED) return 0;
      try {
        const tx = db.transaction('records','readwrite');
        tx.objectStore('records').add(heap.range(p,n).slice(),[doc,seq++]);
        if (!pending) canvas.setAttribute('aria-busy','true');
        pending += n; used += n; queued++;
        tx.onabort = fail;
        tx.oncomplete = () => {
          pending -= n; queued--;
          if (!pending && !failed) {
            canvas.setAttribute('aria-busy','false');
            invalidate();
          }
        };
        return 1;
      } catch { fail(); return 0; }
    },
    drawings(action) {
      if (action === LIST) library().catch(report);
      if (action === IMPORT || action === PLACE) {
        placing = action === PLACE;
        picker.accept = placing ? 'image/png,.png,image/jpeg,.jpg,.jpeg' : openTypes;
        picker.click();
      }
      if (action === COPY) queueMicrotask(() => transfer().catch(report));
    },
    drawing_read(handle,p,n) {
      const bytes = input.subarray(offset,offset+Number(n));
      heap.range(p,bytes.length).set(bytes); offset += bytes.length;
      return BigInt(bytes.length);
    },
    drawing_write(handle,p,n) {
      if ((total += n) > limit) return 0;
      staged.push(heap.range(p,n).slice());
      return 1;
    },
    document_begin: beginDocument,
    svg_begin: editable => beginDocument(editable ? EDITABLE_SVG : SVG),
    svg_ready: () => 1,
    svg_write(handle,p,n) { chunks.push(heap.range(p,n).slice()); return n; },
    svg_finish(result) {
      if (result === SAVED) save(new Blob(chunks,{type:mime}),extension).catch(() => finish(EXPORT_FAILED));
      else finish(result);
      chunks = null;
    },
    png_begin(w,h) {
      if (status !== IDLE || w*h > 16*1024*1024 || Math.max(w,h) > 16384) return 0;
      png = painter.surface(w,h);
      if (!png) return 0;
      status = PENDING;
      return 1;
    },
    png_acquire(row) {
      if (row || !png) return -1;
      painter.push(png); acquired = true;
      return png.canvas.height;
    },
    png_margin: () => 0,
    png_submit() {
      painter.pop(); acquired = false;
      png.canvas.toBlob(blob => save(blob,'png').catch(() => finish(EXPORT_FAILED)));
      png = null;
      return 1;
    },
    png_cancel() {
      if (acquired) painter.pop();
      acquired = false; png = null;
      finish(CANCELLED);
    },
    file_export_status: () => status,
    ack_file_export() { status = IDLE; },
  };
}
