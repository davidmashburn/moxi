import {Kind, Timing, nodes, selected, edit, append, revise, schedule, angleAt} from "./score.mjs";
import {openScore} from "./persistence.mjs";
import {Handoff, packNotation, unpackNotation} from "./handoff.mjs";

const $ = id => document.getElementById(id);
const fields = $("rules").elements;
const persistence = openScore();
let doc = persistence.doc, history = [], recoveryURLs = [];
let compiled, plotRequest = 0;
function report(message) { $("status").textContent = message; }
let pendingImport = null;
function cancelImport() {
  if (!pendingImport) return;
  pendingImport = null;
  report("Import cancelled to keep your edits. Choose the file again to import.");
}
for (const id of ["rules", "note", "beats", "radius"]) {
  $(id).addEventListener("input", cancelImport);
}
function change(fn, message, reset = false) {
  try {
    const next = fn(doc);
    persistence.save(next);
    cancelImport();
    history.push(doc);
    doc = next;
    if (reset) resetForm();
    draw();
    report(message);
  } catch (error) {
    draw();
    report("Edit rejected. " + error.message);
  }
}
function schemaInput() {
  return {names: Object.fromEntries(Object.values(Kind).map(k => [k, fields[k].value.trim()])),
    ...(fields.timing.value === Timing.serial ? {} : {timing: fields.timing.value}),
    order: fields.order.value, capacity: fields.capacity.valueAsNumber, beat: fields.beat.valueAsNumber};
}
function resetForm() {
  for (const [k,v] of Object.entries(doc.schema.names)) fields[k].value = v;
  for (const k of ["order","capacity","beat"]) fields[k].value = doc.schema[k];
  fields.timing.value = doc.schema.timing ?? Timing.serial;
}
function preview() {
  $("timing-help").hidden = fields.timing.value !== Timing.step;
  try {
    const {duration} = schedule(revise(doc, schemaInput()));
    $("candidate").textContent = `Proposed score · ${duration} ticks`;
  } catch (error) { $("candidate").textContent = "Cannot apply · " + error.message; }
}
$("rules").oninput = preview;
$("rules").onsubmit = event => {
  event.preventDefault();
  change(d => revise(d, schemaInput()), "Revision applied. Score slots retained.");
};
function selectSlot(id) {
  try {
    const next = edit(doc, d => { d.selected = id; });
    persistence.save(next);
    cancelImport();
    doc = next;
    draw();
    $("slot-" + id).focus();
  } catch (error) { report(error.message); }
}
$("slots").onkeydown = event => {
  const list = nodes(doc.root);
  const index = list.findIndex(n => "slot-" + n.id === event.target.id);
  const step = {ArrowDown: 1, ArrowUp: -1}[event.key];
  if (index < 0 || !step) return;
  event.preventDefault();
  selectSlot(list[Math.max(0, Math.min(list.length - 1, index + step))].id);
};
function slots(n, depth) {
  const button = document.createElement("button");
  button.id = "slot-" + n.id;
  button.textContent = `${doc.schema.names[n.kind]} · #${n.id} · ${n.kind === Kind.motion ? n.beats + " beats" : n.children.length + " slots"}`;
  button.style.marginLeft = Math.min(depth,4) * 10 + "px";
  button.setAttribute("aria-pressed", String(n.id === doc.selected));
  button.onclick = () => selectSlot(n.id);
  $("slots").append(button);
  n.children?.forEach(child => slots(child, depth + 1));
}
function drawRecoveries() {
  recoveryURLs.forEach(url => URL.revokeObjectURL(url));
  recoveryURLs = [];
  $("recovery-links").replaceChildren();
  let sources = [], error = "";
  try { sources = persistence.recoverySources(); }
  catch {
    if (persistence.unreadableSource !== null) sources = [persistence.unreadableSource];
    error = "The recovery archive could not be read. Reload once storage is available; unreadable saved source will not be replaced.";
  }
  sources.forEach((source, index) => {
    const link = document.createElement("a");
    link.href = URL.createObjectURL(new Blob([source], {type:"application/json"}));
    recoveryURLs.push(link.href);
    link.download = `moxi-score-recovery-${index + 1}.json`;
    link.textContent = `Download saved source ${index + 1}`;
    $("recovery-links").append(link);
  });
  $("recovery-error").textContent = error;
  $("recovery").hidden = !sources.length && !error;
}
async function plotCurve() {
  const request = ++plotRequest;
  const sampleCount = Math.min(512, Math.max(2, compiled.duration * 4));
  const angles = Array.from({length: sampleCount + 1}, (_, i) => angleAt(compiled.events, compiled.duration * i / sampleCount));
  try {
    const response = await fetch("/curve", {method:"POST", body:JSON.stringify(angles)});
    if (!response.ok) throw new Error();
    const blob = await response.blob();
    if (request !== plotRequest) return;
    URL.revokeObjectURL($("curve").src);
    $("curve").src = URL.createObjectURL(blob);
    $("curve").hidden = false;
    $("plotError").textContent = "";
  } catch {
    if (request === plotRequest) {
      $("curve").hidden = true;
      $("plotError").textContent = "Motion plot unavailable.";
    }
  }
}
function scrub() {
  const tick = Number($("tick").value);
  const angle = angleAt(compiled.events, tick);
  $("readout").textContent = `Tick ${tick.toFixed(2)} · joint ${angle.toFixed(1)}°`;
  const length = doc.sketch.arm ?? 0;
  $("arm").setAttribute("x2", doc.sketch.x + length*Math.cos(angle*Math.PI/180));
  $("arm").setAttribute("y2", doc.sketch.y - length*Math.sin(angle*Math.PI/180));
  $("arm").style.display = length ? "" : "none";
}
function draw() {
  $("revision").textContent = "rev " + doc.revision;
  $("slots").replaceChildren();
  slots(doc.root, 0);
  const n = selected(doc);
  $("duration").hidden = n.kind !== Kind.motion;
  $("beats").value = n.beats ?? 1;
  for (const k of Object.values(Kind)) {
    const b = $("add-" + k);
    b.textContent = "+ " + doc.schema.names[k];
    b.disabled = n.kind === Kind.motion;
  }
  compiled = schedule(doc);
  $("active-step").hidden = doc.schema.timing !== Timing.step;
  $("summary").textContent = `${compiled.events.length} motions · ${compiled.duration} ticks`;
  $("timeline").replaceChildren(...compiled.events.map(e => {
    const row = document.createElement("div");
    row.textContent = `#${e.id}  ${doc.schema.names.motion}   ${e.start} → ${e.end}`;
    return row;
  }));
  $("tick").max = compiled.duration;
  $("note").value = $("annotation").textContent = doc.sketch.note;
  $("formal").hidden = doc.sketch.arm !== null;
  $("length").hidden = doc.sketch.arm === null;
  $("radius").value = doc.sketch.arm;
  $("undo").disabled = !history.length;
  drawRecoveries();
  scrub(); preview(); plotCurve();
}
for (const k of Object.values(Kind)) {
  const b = document.createElement("button");
  b.id = "add-" + k;
  b.onclick = () => change(d => append(d, k), "Phrase added to selected slot.");
  $("insert").append(b);
}
$("tick").oninput = scrub;
$("beats").onchange = () => change(d => edit(d, x => { selected(x).beats = $("beats").valueAsNumber; }), "Timing updated.");
$("formal").onclick = () => change(d => edit(d, x => { x.sketch.arm = 40; }), "Arm attached. Scrub the preview tick.");
$("note").onchange = () => change(d => edit(d, x => { x.sketch.note = $("note").value; }), "Note saved.");
$("radius").onchange = () => change(d => edit(d, x => { x.sketch.arm = $("radius").valueAsNumber; }), "Arm length updated.");
$("undo").onclick = () => {
  if (!history.length) return;
  try {
    persistence.save(history.at(-1));
    cancelImport();
    doc = history.pop();
    resetForm(); draw(); report("Edit undone.");
  } catch (error) { report(error.message); }
};
// A fresh Back navigation can restore browser form values after module startup.
// Reopen from the active document, as on reload. A retained page can also be
// stale when a later visit in the same tab changed the active save.
window.addEventListener("pageshow", event => {
  if (event.persisted) {
    if (!persistence.isCurrent()) {
      pendingImport = null;
      location.reload();
    }
    return;
  }
  if (performance.getEntriesByType("navigation")[0]?.type !== "back_forward") return;
  resetForm();
  draw();
});
resetForm(); draw(); report(persistence.loadFailed ? "Saved score could not be opened. Showing the starter score. Original saved source will not be replaced without a recovery copy." : "");

$("export-notation").onclick = () => {
  const url = URL.createObjectURL(new Blob([packNotation(doc)], {type:'application/json'}));
  const link = document.createElement('a');
  link.href = url; link.download = 'moxi-notation-starter.json'; link.click();
  setTimeout(() => URL.revokeObjectURL(url), 0);
};
$("import-notation").onchange = async event => {
  const file = event.target.files[0];
  if (!file) return;
  event.target.value = "";
  const request = pendingImport = {};
  report("Reading notation…");
  try {
    if (file.size > Handoff.maxBytes) throw new Error('Notation bundle is too large.');
    const source = await file.text();
    if (pendingImport !== request) return;
    const next = unpackNotation(source);
    pendingImport = null;
    change(() => next, 'Notation and starter score imported.', true);
  } catch (error) {
    if (pendingImport !== request) return;
    pendingImport = null;
    report('Import rejected. ' + error.message);
  }
};
