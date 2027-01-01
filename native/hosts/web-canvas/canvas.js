const canvas = document.querySelector('canvas');
const overlay = document.querySelector('#overlay');
const notice = document.querySelector('#notice');
function report(error) {
  notice.textContent = String(error);
  notice.hidden = false;
}
window.addEventListener('error', e => report(e.message));
window.addEventListener('unhandledrejection', e => report(e.reason));
const color = c => '#' + (c >>> 0).toString(16).padStart(8, '0');
const icons = {
  restore:'⤾', 'mirror-horizontally':'↔', 'mirror-vertically':'↕', expand:'⛶',
  undo:'↶', redo:'↷', constrain:'∠', confirm:'✓', outline:'○', filled:'●',
  documents:'▤', erase:'▱', 'sample-color':'◉', 'free-select':'∿', decrease:'−',
  ellipse:'◯', fill:'◒', brush:'✎', trace:'≋', pen:'✒', increase:'+', insert:'⊕',
  duplicate:'⧉', 'edit-nodes':'⌘', rectangle:'□', 'box-select':'⬚',
  'rounded-rectangle':'▢', transform:'⤢', 'rotate-left':'↺', 'rotate-right':'↻',
  target:'⊙', layers:'▧', shapes:'△', star:'☆', delete:'⌫', cancel:'×',
};
function createControls(api, heap, read, invalidate) {
  const items = new Map();
  const ACTION = 20, SLIDER = 2, SWITCH = 3, SWATCH = 3, TOOL = 4, WELL = 5;
  function place(id, type, label, x, y, w, h) {
    let node = items.get(id);
    if (node && node.dataset.type !== type) { node.remove(); node = null; }
    if (!node) {
      node = document.createElement(['range','color','checkbox','text'].includes(type) ? 'input' : type);
      if (node instanceof HTMLInputElement) node.type = type;
      node.dataset.type = type;
      items.set(id, node);
      overlay.append(node);
      const send = value => { api.moxi_app_input(ACTION, id, value, 0); invalidate(); };
      if (type === 'text' || type === 'textarea') {
        const commit = () => {
          const data = new TextEncoder().encode(node.value+'\0');
          const ptr = heap.alloc(1,data.length);
          try {
            new Uint8Array(api.memory.buffer,Number(ptr),data.length).set(data);
            api.moxi_app_text_input(id,ptr);
          } finally { heap.free(ptr); }
          invalidate();
        };
        node.oncompositionstart = () => { node.composing = true; };
        node.oncompositionend = () => { node.composing = false; commit(); };
        node.oninput = e => { if (!e.isComposing && !node.composing) commit(); };
      }
      if (type === 'button') node.onclick = () => send(0);
      if (type === 'range') node.oninput = () => send(node.valueAsNumber);
      if (type === 'color') node.onchange = () => send(parseInt(node.value.slice(1), 16));
      if (type === 'checkbox') node.onchange = () => send(+node.checked);
    }
    node.used = true;
    Object.assign(node.style, {left:x+'px', top:y+'px', width:w+'px', height:h+'px'});
    node.setAttribute('aria-label', label);
    node.title = label;
    return node;
  }
  return {
    text_field(id,x,y,w,h,value,hint,label,size,fill,fg,border,r,multi) {
      const node = place(id,multi ? 'textarea' : 'text',read(label),x,y,w,h);
      const text = read(value);
      if (!node.composing && node.value !== text) {
        const {selectionStart,selectionEnd} = node;
        node.value = text;
        node.setSelectionRange(selectionStart,selectionEnd);
      }
      node.placeholder = read(hint);
      node.disabled = false;
      Object.assign(node.style,{boxSizing:'border-box',padding:'5px',resize:'none',
        background:color(fill),color:color(fg),border:'1px solid '+color(border),
        borderRadius:r+'px',fontSize:size+'px',whiteSpace:multi?'pre-wrap':'nowrap',userSelect:'text'});
    },
    begin_accessibility() {
      for (const node of items.values()) node.removeAttribute('aria-description');
    },
    set_accessibility_node(index,id,parent,role,label,value,hint,x,y,w,h,enabled,focused,selected,checked,expanded,range,min,max,now,actions) {
      const node = items.get(id);
      if (!node) return;
      if (read(label)) node.setAttribute('aria-label',read(label));
      if (read(hint)) node.setAttribute('aria-description',read(hint));
      node.disabled = !enabled;
      if (node.type === 'range' && range) node.setAttribute('aria-valuenow',now);
    },
    end_accessibility() {
      // Native controls already implement activation, editing and focus.
      for (const node of items.values()) if (node.used) node.tabIndex = node.disabled || node.tagName === 'SPAN' ? -1 : 0;
    },
    control(kind,id,x,y,w,h,label,glyph,r,value,min,max,style,fill,fg) {
      const type = kind === SLIDER ? 'range' : kind === SWITCH ? 'checkbox' :
        style === WELL ? 'color' : 'button';
      const title = read(label), icon = read(glyph);
      const el = place(id,type,title,x,y,w,h);
      Object.assign(el.style,{background:color(fill),color:color(fg),borderRadius:r+'px',
        accentColor:color(fill)});
      if (type === 'color') el.value = color(fill).slice(0,7);
      if (type === 'range') Object.assign(el,{min,max,step:'any',value});
      if (type === 'checkbox') el.checked = !!value;
      if (type === 'button') {
        el.className = style === TOOL ? 'icon' : '';
        const symbol = icon.startsWith('tool:') ? icons[icon.slice(5)] : icon;
        const text = style === SWATCH ? '' : (style === TOOL ? symbol || title : [symbol,title].filter(Boolean).join(' '));
        if (el.textContent !== text) el.textContent = text;
        el.style.fontSize = text.length > 2 ? Math.min(14, (w-6)/(text.length*.57))+'px' : '';
      }
      el.disabled = false;
      el.removeAttribute('aria-pressed');
    },
    control_state(id,enabled,selected) {
      const node = items.get(id);
      if (!node) return;
      node.disabled = !enabled;
      node.setAttribute('aria-pressed',String(!!selected));
    },
    label(id,text,...rect) {
      const el = place('label'+id,'span',text,...rect);
      if (el.textContent !== text) el.textContent = text;
    },
    end() {
      for (const [key,node] of items) {
        if (!node.used) { node.remove(); items.delete(key); }
        node.used = false;
      }
    },
  };
}

function createPainter(controls,read,api) {
  const root = canvas.getContext('2d');
  const SPLIT = 3;
  const layers = [{}, {}, {}, {}], stack = [];
  let ctx = root, scale = 1;
  // Retain one accessible label while painting its lines in the supplied box.
  // Leave single-line controls and anonymous scene text on the fast path.
  let words;
  function paragraph(value,x,y,w,h,size) {
    words ??= new Intl.Segmenter(undefined,{granularity:'word'});
    const lines = [];
    for (const row of value.split(/\r\n?|\n/)) {
      let line = '';
      for (const {segment} of words.segment(row)) {
        if (line && segment.trim() && ctx.measureText(line + segment).width > w) {
          lines.push(line.trimEnd());
          line = '';
        }
        line += segment;
      }
      lines.push(line.trimEnd());
    }
    const step = size * 1.25;
    const scale = Math.min(1,h / (lines.length * step));
    ctx.save();
    ctx.translate(x,y+h/2);
    ctx.scale(1,scale);
    for (let i=0;i<lines.length;i++) {
      ctx.fillText(lines[i],0,(i-(lines.length-1)/2)*step,w);
    }
    ctx.restore();
  }
  function surface(w,h,options) {
    const c = document.createElement('canvas');
    c.width = w; c.height = h;
    return c.getContext('2d',options);
  }
  function push(next) { stack.push(ctx); ctx = next; }
  function pop() { ctx = stack.pop(); }
  function composite(image,alpha = 1,mode = 0) {
    ctx.save();
    ctx.resetTransform();
    ctx.globalAlpha = alpha;
    ctx.globalCompositeOperation = modes[mode];
    ctx.drawImage(image,0,0);
    ctx.restore();
  }
  function beginLayer(slot,epoch,count) {
    const split = layers[SPLIT];
    if (split.ctx && split.epoch !== epoch) {
      split.ctx.canvas.width = 0;
      split.ctx = null;
      split.epoch = null;
    }
    // One visible surface plus four equal RGBA stores must still fit.
    if (slot === SPLIT && 20*canvas.width*canvas.height > 96*1024*1024) return -1n;
    const layer = layers[slot];
    if (!layer.ctx) {
      layer.ctx = surface(canvas.width,canvas.height);
      if (!layer.ctx) return -1n;
    }
    if (layer.epoch !== epoch || count < layer.count) {
      layer.ctx.clearRect(0,0,canvas.width,canvas.height);
      layer.epoch = epoch; layer.count = 0n;
    }
    push(layer.ctx);
    ctx.setTransform(scale,0,0,scale,0,0);
    return layer.count;
  }
  function endLayer(slot,done) {
    layers[slot].count = done;
    pop();
    composite(layers[slot].ctx.canvas);
    return 1;
  }
  function rounded(x,y,w,h,r) {
    ctx.beginPath();
    ctx.roundRect(x,y,w,h,Math.max(0,r));
  }
  function oval(x,y,w,h) {
    ctx.beginPath();
    ctx.ellipse(x+w/2,y+h/2,Math.abs(w/2),Math.abs(h/2),0,0,Math.PI*2);
  }
  const offsets = new Float32Array(5), stopColors = new Uint32Array(5);
  let stopCount = 0;
  function addStops(gradient,a,b) {
    gradient.addColorStop(0,color(a));
    for (let i=1; i<=stopCount; ++i) gradient.addColorStop(offsets[i],color(stopColors[i]));
    gradient.addColorStop(1,color(b));
  }
  let pathRule = 'nonzero';
  function paint(fill,opacity,stroke,width,alpha,rule = 'nonzero') {
    if (opacity > 0) {
      ctx.fillStyle = color(fill); ctx.globalAlpha = opacity; ctx.fill(rule);
    }
    if (width > 0 && alpha > 0) {
      ctx.lineCap = ctx.lineJoin = 'round';
      ctx.strokeStyle = color(stroke); ctx.globalAlpha = alpha; ctx.lineWidth = width; ctx.stroke();
    }
    ctx.globalAlpha = 1;
  }
  const groups = [];
  const modes = ['source-over', 'multiply', 'screen', 'overlay', 'darken',
                 'lighten', 'color-dodge', 'color-burn', 'soft-light', 'hard-light',
                 'difference', 'exclusion', 'hue', 'saturation', 'color',
                 'luminosity'];
  // Screen-sized scratch only. Never retain export buffers or allocate
  // another backing store for every pen update. Release after inactivity.
  const scratch = [null,null];
  let idle;
  function releaseScratch() {
    for (let i=0; i<scratch.length; ++i) {
      if (scratch[i]) scratch[i].canvas.width = 0;
      scratch[i] = null;
    }
  }
  document.addEventListener('visibilitychange', () => {
    if (document.hidden) releaseScratch();
  });
  function beginGroup(percent,mode = 0) {
    const {width,height} = ctx.canvas;
    const depth = groups.length;
    const reusable = depth < scratch.length && width === canvas.width && height === canvas.height;
    let layer = reusable && scratch[depth];
    if (!layer) {
      layer = surface(width,height);
      if (reusable) scratch[depth] = layer;
    } else {
      layer.clearRect(0,0,width,height);
    }
    groups.push({alpha:percent/100,mode,reusable});
    layer.save();
    layer.setTransform(ctx.getTransform());
    push(layer);
  }
  function linear_gradient(x,y,w,h,x1,y1,x2,y2,a,b,opacity) {
    const gradient = ctx.createLinearGradient(x1,y1,x2,y2);
    gradient.addColorStop(0,color(a)); gradient.addColorStop(1,color(b));
    ctx.save(); ctx.globalAlpha = opacity; ctx.fillStyle = gradient;
    ctx.fillRect(x,y,w,h); ctx.restore();
  }
  let raster, spare, border;
  function upload(ptr,count,pw,ph,pad=false) {
    if (pw<=0 || ph<=0 || count!==pw*ph*4 || count>64*1024*1024) return false;
    // Rewriting a GPU-backed source immediately after drawImage can
    // substitute a later tile on WebKit. Keep only this upload buffer
    // CPU-backed. The drawing destination retains its normal acceleration.
    const width=pad ? pw+2 : pw, height=pad ? ph+2 : ph;
    // Snapping can alternate integral and fractional scales on adjacent
    // tiles. Reuse both upload sizes without retaining a second large image.
    if (!raster || raster.canvas.width!==width || raster.canvas.height!==height) {
      const previous=raster;
      raster=spare && spare.canvas.width===width && spare.canvas.height===height
        ? spare : surface(width,height,{willReadFrequently:true});
      spare=previous && previous.canvas.width*previous.canvas.height<=128*128
        ? previous : null;
    }
    const pixels=new Uint8ClampedArray(api.memory.buffer,Number(ptr),count);
    if (pad) {
      // At an exact edge tie the inverse transform can land at pw or
      // ph. Extend the edge texels so it cannot wrap to the far edge.
      if (!border || border.width!==width || border.height!==height)
        border=new ImageData(width,height);
      const data=border.data, stride=width*4;
      for (let j=0;j<ph;j++) {
        const row=(j+1)*stride;
        data.set(pixels.subarray(j*pw*4,(j+1)*pw*4),row+4);
        data.copyWithin(row,row+4,row+8);
        data.copyWithin(row+stride-4,row+stride-8,row+stride-4);
      }
      data.copyWithin(0,stride,2*stride);
      data.copyWithin((ph+1)*stride,ph*stride,(ph+1)*stride);
      raster.putImageData(border,0,0);
    } else {
      raster.putImageData(new ImageData(pixels,pw,ph),0,0);
    }
    return true;
  }
  function bitmap_tile(ptr,count,pw,ph,x,y,right,bottom,replace) {
    const m=ctx.getTransform(), {a,b,c,d,e,f}=m;
    const aligned=(!b && !c) || (!a && !d);
    if (right<=x || bottom<=y) return;
    const w=right-x, h=bottom-y;
    if (aligned) {
      // Round the same two device coordinates on both sides of each
      // edge. Keep the ordinary, unrotated case on the drawImage path.
      const sx=a||b, sy=d||c, tx=a ? e : f, ty=d ? f : e;
      const x0=Math.round(x*sx+tx), x1=Math.round(right*sx+tx);
      const y0=Math.round(y*sy+ty), y1=Math.round(bottom*sy+ty);
      // A tile can collapse to no samples at overview scales. Reject it
      // before touching its RGBA buffer, including for swapped device axes.
      const extentX=a ? ctx.canvas.width : ctx.canvas.height;
      const extentY=a ? ctx.canvas.height : ctx.canvas.width;
      if (x1===x0 || y1===y0 || Math.max(x0,x1)<=0 || Math.max(y0,y1)<=0 ||
          Math.min(x0,x1)>=extentX || Math.min(y0,y1)>=extentY) return;
      const dw=Math.abs(x1-x0), dh=Math.abs(y1-y0);
      const smooth=dw<pw || dh<ph;
      const fractional=!smooth && (dw%pw!==0 || dh%ph!==0);
      if (!upload(ptr,count,pw,ph,fractional)) return;
      ctx.save();
      // Preserve the orientation using an exact device-space transform.
      // Undoing a fractional scale can change nearest-sample ties on replay.
      if (a) ctx.setTransform(Math.sign(a),0,0,Math.sign(d),x0,y0);
      else ctx.setTransform(0,Math.sign(b),Math.sign(c),0,y0,x0);
      if (replace) ctx.clearRect(0,0,dw,dh);
      ctx.imageSmoothingEnabled=smooth;
      if (fractional) {
        // WebKit filters patterns even with smoothing off. Draw a padded
        // image behind an integer clip to avoid antialiasing its edges.
        // Source edges are spaced in units of 1/pw (or 1/ph) device
        // pixels. A quarter of that unit resolves center ties toward the
        // next texel without crossing any non-tie.
        const clip=new Path2D();
        clip.rect(0,0,dw,dh);
        ctx.clip(clip);
        const dx=dw/pw, dy=dh/ph;
        ctx.drawImage(raster.canvas,-dx-0.25/pw,-dy-0.25/ph,dw+2*dx,dh+2*dy);
      } else {
        ctx.drawImage(raster.canvas,0,0,dw,dh);
      }
    } else {
      // Canvas antialiases even opaque image edges independently. At
      // arbitrary angles fill complete device samples inside the tile.
      // Visit the same edge in the same direction in both neighbors.
      const p=[[x,y],[right,y],[right,bottom],[x,bottom]].map(
        ([u,v])=>[a*u+c*v+e,b*u+d*v+f]);
      const first=Math.max(0,Math.round(Math.min(...p.map(q=>q[1]))));
      const stop=Math.min(ctx.canvas.height,Math.round(Math.max(...p.map(q=>q[1]))));
      let spans;
      for (let row=first;row<stop;row++) {
        let lo=Infinity, hi=-Infinity;
        for (let i=0;i<4;i++) {
          let u=p[i], v=p[(i+1)%4];
          if (u[1]>v[1]) { const tmp=u; u=v; v=tmp; }
          if (u[1]>=row+0.5 || v[1]<row+0.5) continue;
          const edge=Math.round(u[0]+(v[0]-u[0])*(row+0.5-u[1])/(v[1]-u[1]));
          lo=Math.min(lo,edge); hi=Math.max(hi,edge);
        }
        if (hi>lo && hi>0 && lo<ctx.canvas.width) {
          if (!spans) spans=new Path2D();
          spans.rect(lo,row,hi-lo,1);
        }
      }
      if (!spans || !upload(ptr,count,pw,ph,true)) return;
      ctx.save();
      // A non-repeating pattern adds an antialiased clip on WebKit
      // when zoomed out. Only the integer spans own coverage here.
      const pattern=ctx.createPattern(raster.canvas,'repeat');
      pattern.setTransform(m.translate(x,y).scale(w/pw,h/ph).translate(-1,-1));
      ctx.resetTransform();
      ctx.imageSmoothingEnabled=false;
      // Canvas "copy" would also erase the rest of the layer.
      if (replace) {
        ctx.clip(spans);
        ctx.clearRect(0,0,ctx.canvas.width,ctx.canvas.height);
      }
      ctx.fillStyle=pattern;
      ctx.fill(spans);
    }
    ctx.restore();
  }
  return {push,pop,surface,linear_gradient,bitmap_tile,
    vertical_gradient: (x,y,w,h,a,b) => linear_gradient(x,y,w,h,x,y,x,y+h,a,b,1),
    bitmap(ptr,count,pw,ph,x,y,w,h,opacity) {
      if (!upload(ptr,count,pw,ph)) return;
      ctx.save(); ctx.globalAlpha=opacity; ctx.drawImage(raster.canvas,x,y,w,h); ctx.restore();
    },
    set_content_extent(width,height) {
      document.body.style.height = Math.max(innerHeight,height)+'px';
      document.body.style.overflowY = height>innerHeight ? 'auto' : 'hidden';
      if (height>innerHeight && !canvas.dataset.capture) canvas.style.touchAction='pan-y';
    },
    begin(bg) {
      // Keep the three backing stores and the visible surface within 96 MiB.
      const next = Math.min(devicePixelRatio, Math.sqrt(6*1024*1024/(innerWidth*innerHeight)));
      const w = Math.round(innerWidth*next), h = Math.round(innerHeight*next);
      if (canvas.width !== w || canvas.height !== h || next !== scale) {
        releaseScratch();
        scale = next; canvas.width = w; canvas.height = h;
        for (const l of layers) { l.ctx = null; l.epoch = null; }
      }
      ctx.setTransform(scale,0,0,scale,0,0);
      ctx.fillStyle = color(bg); ctx.fillRect(0,0,innerWidth,innerHeight);
      ctx.translate(0,-scrollY);
    },
    begin_ink_layer: (e,n) => beginLayer(0,e,n),
    begin_active_ink_layer: (e,n) => beginLayer(1,e,n),
    begin_split_ink_layer: (e,n) => beginLayer(SPLIT,e,n),
    begin_upper_ink_layer: (e,n) => beginLayer(2,e,n),
    end_ink_layer: n => endLayer(0,n),
    end_active_ink_layer: n => endLayer(1,n),
    end_split_ink_layer: n => endLayer(SPLIT,n),
    end_upper_ink_layer: n => endLayer(2,n),
    relabel_ink_layer(i,epoch,expected,logical) {
      const l = layers[i];
      if (!l || l.epoch !== epoch || l.count !== expected) return 0;
      l.count = logical;
      return 1;
    },
    begin_ink_opacity: beginGroup,
    begin_ink_group: beginGroup,
    end_ink_opacity() {
      const image = ctx.canvas;
      const {alpha,mode,reusable} = groups.pop();
      ctx.restore();
      pop(); composite(image,alpha,mode);
      if (!reusable) image.width = 0;
      else if (!groups.length) {
        clearTimeout(idle);
        idle = setTimeout(releaseScratch,1500);
      }
    },
    clip(...args) { ctx.save(); rounded(...args); ctx.clip(); },
    push_transform(a,b,c,d,x,y) { ctx.save(); ctx.transform(a,b,c,d,x,y); },
    pop_clip() { ctx.restore(); },
    rect(x,y,w,h,r,c) { rounded(x,y,w,h,r); paint(c,1); },
    stroke_rounded_rect(x,y,w,h,r,s,c) { rounded(x,y,w,h,r); paint(0,0,c,s,1); },
    ellipse(x,y,w,h,c) { oval(x,y,w,h); paint(c,1); },
    stroke_ellipse(x,y,w,h,s,c) { oval(x,y,w,h); paint(0,0,c,s,1); },
    line(x,y,a,b,s,c) { ctx.beginPath(); ctx.moveTo(x,y); ctx.lineTo(a,b); paint(0,0,c,s,1); },
    path_begin() { stopCount = 0; pathRule = 'nonzero'; ctx.beginPath(); },
    path_clip() { ctx.save(); ctx.clip(pathRule); },
    path_even_odd() { pathRule = 'evenodd'; },
    path_move: (x,y) => ctx.moveTo(x,y),
    path_line: (x,y) => ctx.lineTo(x,y),
    path_quad: (...args) => ctx.quadraticCurveTo(...args),
    path_cubic: (...args) => ctx.bezierCurveTo(...args),
    path_close: () => ctx.closePath(),
    path_gradient_stop(t,c) {
      if (stopCount < 4 && t > offsets[stopCount] && t < 1) {
        offsets[++stopCount] = t;
        stopColors[stopCount] = c;
      }
    },
    path_gradient(x1,y1,x2,y2,a,b) {
      ctx.save();
      if (x1 === x2 && y1 === y2) ctx.fillStyle = color(a);
      else {
        const gradient = ctx.createLinearGradient(x1,y1,x2,y2);
        addStops(gradient,a,b);
        ctx.fillStyle = gradient;
      }
      ctx.fill(pathRule); ctx.restore();
    },
    path_radial(x,y,ux,uy,vx,vy,a,b) {
      ctx.save();
      ctx.transform(ux,uy,vx,vy,x,y);
      const gradient = ctx.createRadialGradient(0,0,0,0,0,1);
      addStops(gradient,a,b);
      ctx.fillStyle = gradient;
      ctx.fill(pathRule); ctx.restore();
    },
    path_paint: (fill,opacity,stroke,width,alpha) => paint(fill,opacity,stroke,width,alpha,pathRule),
    text(id,x,y,w,h,ptr,size,face,bold,align,c) {
      const text = read(ptr);
      if (id) controls.label(id,text,x,y,w,h);
      ctx.font = (bold?'bold ':'') + size+'px '+['system-ui','serif','monospace'][face];
      ctx.textAlign = ['left','center','right'][align];
      ctx.textBaseline = 'middle'; ctx.fillStyle = color(c);
      if (id && size > 0 && w > 0 && h >= 2*size &&
          (/[\r\n]/.test(text) || ctx.measureText(text).width > w)) {
        paragraph(text,x+w*align/2,y,w,h,size);
      } else {
        ctx.fillText(text,x+w*align/2,y+h/2,w);
      }
    },
  };
}

async function run() {
  if (!supportsMemory64()) throw Error('This browser needs WebAssembly memory64 support.');
  let api, queued = false, last = performance.now();
  function invalidate() {
    if (queued) return;
    queued = true;
    requestAnimationFrame(time => {
      queued = false;
      const dt = Math.min(.1, (time-last)/1000);
      last = time;
      if (api.moxi_app_frame(innerWidth,innerHeight,0,0,dt)) invalidate();
    });
  }
  const heap = createMemory64Allocator({memory: () => api.memory, heapLimit: 512*1024*1024});
  const decoder = new TextDecoder();
  function read(p) {
    if (!p) return '';
    const bytes = new Uint8Array(api.memory.buffer);
    return decoder.decode(bytes.subarray(Number(p),bytes.indexOf(0,Number(p))));
  }
  const module = await WebAssembly.compile(Uint8Array.from(atob(source), c => c.charCodeAt(0)));
  const env = {...compilerImports(heap),
    // Caught parser errors also request a trace. There are no native frames.
    KGEN_CompilerRT_GetStackTrace: () => 0n,
    __floattidf: (lo,hi) => Number((hi << 64n) | BigInt.asUintN(64,lo)), sin: Math.sin, cos: Math.cos, tan: Math.tan,
    atan2: Math.atan2, atan2f: Math.atan2, acos: Math.acos,
    sinf: Math.sin, cosf: Math.cos, log10: Math.log10, log10f: Math.log10, pow: Math.pow, powf: Math.pow,
    fma: (a,b,c) => a*b+c, fmaf: (a,b,c) => Math.fround(a*b+c), clock_gettime_nsec_np: () => BigInt(Math.round(performance.now()*1e6))};
  const host = {};
  for (const {name} of WebAssembly.Module.imports(module)) {
    if (name.startsWith('moxi_host_')) env[name] = (...args) => host[name.slice(10)](...args);
  }
  env.moxi_svg_sink_write = (...args) => host.svg_write(...args);
  api = (await WebAssembly.instantiate(module, {env})).exports;
  heap.initialize(api.__heap_base.value);
  const state = heap.alloc(16,16384);
  const controls = createControls(api,heap,read,invalidate);
  const painter = createPainter(controls,read,api);
  const documents = WebAssembly.Module.imports(module).some(i => i.name === 'moxi_host_open_library')
    ? await createDocuments(api,heap,painter,invalidate) : createExport(api,read,invalidate);
  Object.assign(host, {app_state: () => state}, controls, painter, documents, createPreferences(api),
    connectInput(canvas,api,heap,invalidate));
  for (const {name} of WebAssembly.Module.imports(module))
    if (name.startsWith('moxi_host_') && !host[name.slice(10)]) throw Error('Missing service '+name);
  api.moxi_app_reset();
  window.addEventListener('resize',invalidate);
  window.addEventListener('scroll',invalidate);
  invalidate();
}
run().catch(error => { report(error); console.error(error); });
