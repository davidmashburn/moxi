// Domain operations stay in the example; every visible brush comes from Moxi.
const get = id => document.getElementById(id);
const Operation = Object.freeze({NEXT: "next", HOLD: "hold", RESET: "reset", CALIBRATE: "calibrate"});
const brushes = Object.values(Mode).map(mode => {
  const panel = get("brush").content.firstElementChild.cloneNode(true);
  panel.querySelector("h2").textContent = mode;
  get("brushes").appendChild(panel);
  return {scene: panel.querySelector(".scene"), output: panel.querySelector("output")};
});
let instrument = {frame: 0, heldOpen: false, mapping: defaultCalibration,
  controllers: Object.values(Mode).map(mode => new Stroke(mode))};
let publishedInstrument = instrument;
let focusRevision = 0;
document.addEventListener("focusin", () => { focusRevision++; });
let busy = false;
let ready = false;
let failedSnapshot = null;
const controls = [...document.querySelectorAll("button, input")];

function fields(mapping) {
  for (const key of Object.values(CalibrationKey)) get(key).value = mapping[key];
}
function message(text) { get("notice").textContent = text; }
function lock(value) {
  busy = value;
  const storage = [get("save"), get("reopen")];
  for (const control of controls) {
    const unavailable = (!ready && control !== get("reset"))
      || (storage.includes(control) && (value || !!failedSnapshot));
    if (storage.includes(control)) control.setAttribute("aria-disabled", unavailable);
    // Native disabling blurs a focused button. Its handler already guards busy,
    // startup and failure states, so retain that focus with aria-disabled.
    control.disabled = unavailable && (!storage.includes(control) || document.activeElement !== control);
  }
  // A failed burst can return to the last published sample. Only a
  // rejected Next can advance from there by retrying its saved snapshot.
  get("next").disabled ||= instrument.frame === poses.length - 1
    && failedSnapshot?.operation !== Operation.NEXT;
  // Restart can retry the initial render when Moxi was unavailable at startup.
  get("reset").disabled = false;
  get("brushes").setAttribute("aria-busy", value);
}
function display(sample, response, rendered) {
  brushes.forEach((brush, i) => {
    brush.scene.innerHTML = response.svgs[i];
    brush.output.textContent = rendered.controllers[i].width.toFixed(2) + " px";
  });
  get("status").textContent = "Sample " + (rendered.frame + 1) + " / " + poses.length
    + " · " + rendered.controllers[0].state;
  get("status").dataset.timestampMs = sample.timestampMs;
  get("features").textContent = "Curl " + sample.curl.toFixed(2) + " · Spread " + sample.spread.toFixed(2)
    + " · Confidence " + sample.confidence.toFixed(2) + " · Clutch " + (sample.clutch ? "down" : "up");
  get("hold").setAttribute("aria-pressed", rendered.heldOpen);
  get("render-state").textContent = response.renderer;
  get("render-state").dataset.binarySha256 = response.binary_sha256;
}
const renders = new RenderSnapshots(async snapshot => {
  const response = await fetch("/scene", {method: "POST", headers: {"Content-Type": "application/json"},
    body: JSON.stringify({widths: snapshot.instrument.controllers.map(brush => brush.width)}),
    signal: AbortSignal.timeout(15000)});
  if (!response.ok) throw new Error("Moxi render unavailable (" + response.status + ").");
  const result = await response.json();
  if (!Array.isArray(result.svgs) || result.svgs.length !== 2
      || result.svgs.some(svg => typeof svg !== "string" || !svg.startsWith("<svg ")))
    throw new Error("Invalid Moxi scene response");
  return result;
}, (snapshot, result) => {
  ready = true;
  publishedInstrument = snapshot.instrument;
  instrument = publishedInstrument;
  failedSnapshot = null;
  display(snapshot.sample, result, snapshot.instrument);
  message(snapshot.operation === Operation.CALIBRATE
    ? "Calibration applied. Widths held; control re-anchored." : "");
  lock(false);
}, (snapshot, error) => {
  failedSnapshot = snapshot;
  instrument = publishedInstrument;
  if (!ready) get("render-state").textContent = "Moxi unavailable";
  message(error.message + " Last rendered state retained. Retry the operation or Restart.");
  const onNext = document.activeElement === get("next");
  lock(false);
  if (onNext && get("next").disabled) get("hold").focus({preventScroll: true});
  const recovery = snapshot.focusRecovery;
  if (recovery && recovery.revision === focusRevision
      && document.activeElement === recovery.replacement && !recovery.original.disabled)
    recovery.original.focus({preventScroll: true});
});
function queueSnapshot(snapshot) {
  const focused = document.activeElement;
  instrument = snapshot.instrument;
  failedSnapshot = null;
  lock(true);
  // An enabled control keeps focus naturally. Only terminal Next requires an
  // immediate replacement; later callbacks must not undo the user's focus moves.
  let focusRecovery = null;
  if (focused === get("next") && focused.disabled) {
    const replacement = get("hold");
    replacement.focus({preventScroll: true});
    focusRecovery = {original: focused, replacement, revision: focusRevision};
  }
  renders.offer({...snapshot, focusRecovery});
}
function operate(operation, mapping) {
  try {
    const applied = operation === Operation.CALIBRATE ? calibration(mapping) : null;
    if (failedSnapshot && operation === failedSnapshot.operation
        && (operation !== Operation.CALIBRATE || Object.values(CalibrationKey).every(
          key => applied[key] === failedSnapshot.instrument.mapping[key]))) {
      // A failed burst may contain many accepted transitions. Retry its exact
      // snapshot, and let any new input build on that state while it renders.
      queueSnapshot(failedSnapshot);
      return;
    }
    if (operation === Operation.NEXT && instrument.frame === poses.length - 1) return;
    const next = {...instrument, controllers: instrument.controllers.map(brush => brush.copy())};
    switch (operation) {
      case Operation.NEXT: next.frame++; break;
      case Operation.HOLD: next.heldOpen = !next.heldOpen; break;
      case Operation.RESET:
        next.frame = 0;
        next.heldOpen = false;
        next.controllers = Object.values(Mode).map(mode => new Stroke(mode, next.mapping));
        break;
      case Operation.CALIBRATE:
        next.mapping = applied;
        for (const brush of next.controllers) brush.recalibrate(next.mapping);
        break;
      default: throw new Error("Unknown operation");
    }
    const sample = {...poses[next.frame], clutch: !next.heldOpen && poses[next.frame].clutch};
    for (const brush of next.controllers) brush.accept(sample);
    // On a current failure instrument returns to the last published snapshot.
    // A different operation therefore cannot silently commit failed changes.
    if (operation === Operation.CALIBRATE) fields(next.mapping);
    queueSnapshot({instrument: next, sample, operation});
  } catch (error) {
    message(error.message);
  }
}

function save() {
  if (busy || !ready || failedSnapshot) return;
  try {
    localStorage.setItem(SAVED_MAPPING_KEY, savedMapping(instrument.mapping));
    message("Applied mapping saved in this browser. Reopen it after reload at this address.");
  } catch (error) { message("Mapping not saved: " + error.message); }
}
function reopen() {
  if (busy || !ready || failedSnapshot) return;
  try {
    const text = localStorage.getItem(SAVED_MAPPING_KEY);
    if (text === null) throw new Error("No saved mapping at this address");
    void operate(Operation.CALIBRATE, reopenedMapping(text));
  } catch (error) { message("Mapping not reopened: " + error.message); }
}
get("next").onclick = () => void operate(Operation.NEXT);
get("hold").onclick = () => void operate(Operation.HOLD);
get("reset").onclick = () => void operate(Operation.RESET);
get("mapping").onsubmit = event => {
  event.preventDefault();
  void operate(Operation.CALIBRATE,
    Object.fromEntries(Object.values(CalibrationKey).map(key => [key, get(key).valueAsNumber])));
};
get("revert").onclick = () => { fields(instrument.mapping); message("Draft reverted to applied calibration."); };
get("save").onclick = save;
get("reopen").onclick = reopen;
document.addEventListener("keydown", event => {
  if ((event.metaKey || event.ctrlKey) && ["s", "o"].includes(event.key.toLowerCase())) {
    event.preventDefault();
    if (event.key.toLowerCase() === "s") save(); else reopen();
  } else if (event.key === "Escape" && get("mapping").contains(event.target) && !busy) {
    fields(instrument.mapping);
    message("Draft reverted to applied calibration.");
  }
});
fields(instrument.mapping);
void operate(Operation.RESET);
