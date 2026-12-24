const el = id => document.getElementById(id);
const original = Object.freeze({riders: "40", dispatch: "120", supported: true, note: "", rangeEnabled: false, minDemand: "0", maxDemand: "60", minDispatch: "80", maxDispatch: "160"});
let step = 0;
let checkpoint;
let alternative;
let insertion;

function read() {
  return {riders: el("riders").value, dispatch: el("dispatch").value,
          supported: el("supported").checked, note: el("note").value,
          rangeEnabled: el("rangeEnabled").checked,
          ...Object.fromEntries(["minDemand", "maxDemand", "minDispatch", "maxDispatch"].map(id => [id, el(id).value]))};
}
function apply(state) {
  for (const key of ["riders", "dispatch", "note", "minDemand", "maxDemand", "minDispatch", "maxDispatch"]) el(key).value = state[key];
  el("supported").checked = state.supported;
  el("rangeEnabled").checked = state.rangeEnabled;
  render();
}
function finding(delta) {
  if (delta === 0) return "Both proposals cost the same.";
  return (delta > 0 ? "Shuttle saves" : "Vouchers save") + " $" + Math.abs(delta) + " per run.";
}
function drawSensitivity(model, riders) {
  const container = el("chart");
  container.innerHTML = model.chart;
  const svg = container.querySelector("svg");
  const points = svg.querySelector("polyline").points;
  function mark(tag, attrs) {
    const node = document.createElementNS(svg.namespaceURI, tag);
    for (const [key, value] of Object.entries(attrs)) node.setAttribute(key, value);
    svg.appendChild(node);
    return node;
  }
  const tie = points.getItem(model.threshold);
  const left = points.getItem(0).x;
  const right = points.getItem(points.numberOfItems - 1).x;
  mark("line", {x1:left, x2:right, y1:tie.y, y2:tie.y, stroke:"#586c6b", "stroke-dasharray":"3 3"});
  mark("text", {x:left - 6, y:tie.y + 4, "text-anchor":"end", "font-size":12}).textContent = "$0";
  for (const [x, label] of [[left, "0"], [tie.x, String(model.threshold)], [right, "60"]]) {
    mark("text", {x, y:114, "text-anchor":"middle", "font-size":12}).textContent = label;
  }
  if (riders !== null) {
    const pt = points.getItem(riders);
    mark("circle", {cx:pt.x, cy:pt.y, r:5, fill:"#ac4b18", stroke:"white"});
  }
}
const RANGE_OUTCOME = Object.freeze({DEPENDENT: "dependent", SHUTTLE: "shuttle", VOUCHERS: "vouchers", TIE: "tie"});
function rangeSummary(state) {
  const low = Number(state.minDemand), high = Number(state.maxDemand);
  const dispatches = Object.keys(fixture.cases).map(Number).sort((a,b) => a-b);
  const first = Number(state.minDispatch), last = Number(state.maxDispatch);
  if (!state.supported) return {valid:false, summary:"Demand premise withdrawn. Range conclusion unavailable."};
  if ([state.minDemand,state.maxDemand,state.minDispatch,state.maxDispatch].some(value => value === "") ||
      !Number.isInteger(low) || !Number.isInteger(high) || low<0 || high>60 || low>high ||
      !dispatches.includes(first) || !dispatches.includes(last) || first>last)
    return {valid:false, summary:"Choose an ordered range of 0–60 whole riders and listed dispatch costs."};
  const pairs=[];
  for (const dispatch of dispatches.filter(value => value>=first && value<=last)) {
    for (let riders=low; riders<=high; riders++) pairs.push({riders, dispatch, delta:fixture.cases[dispatch].rows[riders].delta});
  }
  const shuttle=pairs.filter(row => row.delta>0).length;
  const vouchers=pairs.filter(row => row.delta<0).length;
  const ties=pairs.filter(row => row.delta===0);
  const outcome=shuttle && vouchers ? RANGE_OUTCOME.DEPENDENT : shuttle ? RANGE_OUTCOME.SHUTTLE : vouchers ? RANGE_OUTCOME.VOUCHERS : RANGE_OUTCOME.TIE;
  const summary=outcome===RANGE_OUTCOME.DEPENDENT ? "Depends on assumptions. Each proposal wins in some cases."
    : outcome===RANGE_OUTCOME.TIE ? "Both proposals tie throughout this range."
    : `${outcome===RANGE_OUTCOME.SHUTTLE ? "Shuttle" : "Vouchers"} ${ties.length ? "wins or ties" : "wins"} throughout this range.`;
  const minimum=Math.min(...pairs.map(row => row.delta)), maximum=Math.max(...pairs.map(row => row.delta));
  const witness=row => `${row.riders} riders / $${row.dispatch} dispatch`;
  const money=value => (value < 0 ? "−$" : "$")+Math.abs(value);
  const witnesses=value => pairs.filter(row => row.delta===value).map(witness).join(", ");
  return {valid:true, outcome, total:pairs.length, shuttle, vouchers, ties, minimum, maximum,
    scope:`${low}–${high} riders and $${first}–$${last} dispatch per run (listed cases only).`, summary,
    counts:`${pairs.length} supported pairs. Shuttle wins ${shuttle}, vouchers win ${vouchers} and ${ties.length} end in a tie.`,
    extrema:`Shuttle savings range from ${money(minimum)} at ${witnesses(minimum)} to ${money(maximum)} at ${witnesses(maximum)}. A negative value means vouchers cost less.`,
    tieText:ties.length ? "The proposals tie at "+ties.map(witness).join(", ")+"." : "No ties in this range."};
}
function render() {
  const state = read();
  const model = fixture.cases[state.dispatch];
  const valid = state.riders !== "" && el("riders").validity.valid;
  const row = valid && state.supported && model.rows[Number(state.riders)];
  if (valid) el("scrub").value = state.riders;
  el("result").classList.toggle("error", !row);
  const result = row ? finding(row.delta) : state.supported
    ? "Enter a whole number of riders from 0 to 60." : "Demand premise withdrawn. Conclusion unavailable.";
  const costs = row ? `Vouchers $${row.voucher} · Shuttle $${row.shuttle}` : "";
  if (el("result").textContent !== result) el("result").textContent = result;
  if (el("costs").textContent !== costs) el("costs").textContent = costs;
  drawSensitivity(model, row ? Number(state.riders) : null);
  el("condition").textContent = `At $${state.dispatch} dispatch, costs tie at ${model.threshold} riders. Below that demand vouchers cost less; above it the shuttle costs less.`;
  const range=state.rangeEnabled ? rangeSummary(state) : null;
  el("rangeBounds").hidden = el("rangeResult").hidden = !state.rangeEnabled;
  for (const [id,key] of [["rangeScope","scope"],["rangeSummary","summary"],["rangeCounts","counts"],["rangeExtrema","extrema"],["rangeTies","tieText"]]) el(id).textContent=range?.[key] || "";
  el("rangeSummary").classList.toggle("error", Boolean(range && !range.valid));
  el("save").disabled = el("insert").disabled = !row || Boolean(range && !range.valid);
}
const [voucherRate, shuttleRate] = fixture.rates;
el("formula").textContent = `Vouchers = $${voucherRate} × riders. Shuttle = dispatch + $${shuttleRate} × riders.`;
el("observations").textContent = "Fixture T1 (riders, voucher $, variable shuttle $): " +
  fixture.observations.map(row => "(" + row.join(", ") + ")").join(", ") +
  ". Each unit rate is fitted through zero: sum(riders × spend) / sum(riders²). Dispatch is an assumed fixed cost.";
for (const id of ["riders", "dispatch", "supported", "rangeEnabled", "minDemand", "maxDemand", "minDispatch", "maxDispatch"]) el(id).oninput = render;
el("scrub").oninput = () => { el("riders").value = el("scrub").value; render(); };

const steps = [
  "Follow five actions, or edit the exploration copy directly.",
  "Start with the authored demand and dispatch assumptions.",
  "Trace both cost rates to the synthetic observations.",
  "Set demand to the break-even point. Checkpoint saved.",
  "Reduce demand by ten riders and compare the costs.",
  "Raise demand above break-even and inspect the reversal."
];
function showStep() {
  el("stepText").textContent = step ? `${step} / 5 · ${steps[step]}` : steps[0];
  el("next").disabled = step === 5;
  el("checkpoint").disabled = !checkpoint;
}
el("next").onclick = () => {
  step++;
  // Each action names a complete state so an intervening edit cannot alter playback.
  const threshold = fixture.cases[original.dispatch].threshold;
  const demand = [null, 40, 40, threshold, threshold - 10, threshold + 10][step];
  apply({...original, riders: String(demand)});
  el("details").open = step >= 2;
  if (step === 3) checkpoint = read();
  showStep();
};
el("checkpoint").onclick = () => {
  step = 3;
  apply(checkpoint);
  el("details").open = true;
  showStep();
  const findingAnchor = narrowLayout.matches ? el("currentFinding") : el("conclusionHeading");
  findingAnchor.scrollIntoView({block: "nearest"});
};
el("restore").onclick = () => {
  step = 0;
  el("details").open = false;
  apply(original);
  showStep();
};
el("save").onclick = () => {
  alternative = read();
  el("saved").textContent = `Saved for this session: ${alternative.riders} riders, $${alternative.dispatch} dispatch. ${alternative.note}${alternative.rangeEnabled ? " Range of assumptions. "+rangeSummary(alternative).scope : ""}`;
  el("reopen").disabled = false;
};
el("reopen").onclick = () => apply(alternative);
el("insert").onclick = () => {
  const state = read();
  insertion = {
    text: `${state.riders} riders at $${state.dispatch} dispatch. ${el("costs").textContent}. ${el("result").textContent} ${state.note}`,
    condition: el("condition").textContent, chart: el("chart").innerHTML,
    range: state.rangeEnabled ? rangeSummary(state) : null
  };
  el("inserted").textContent = insertion.text + (insertion.range ? " Range of assumptions. "+insertion.range.scope+" "+insertion.range.summary : "") + " Source: fixture T1, through-zero cost fit.";
  el("export").disabled = false;
};
el("export").onclick = () => {
  const doc = document.implementation.createHTMLDocument("Shuttle cost comparison");
  doc.documentElement.lang = "en";
  doc.head.prepend(document.querySelector("meta[charset]").cloneNode(true));
  doc.head.append(document.querySelector('meta[name="viewport"]').cloneNode(true));
  doc.head.append(document.querySelector("style").cloneNode(true));
  const main = doc.body.appendChild(doc.createElement("main"));
  function add(tag, text) { main.appendChild(doc.createElement(tag)).textContent = text; }
  add("h1", "When does the shuttle cost less?");
  add("h2", "Authored argument");
  add("p", "At 40 riders and $120 dispatch: vouchers $240, shuttle $200. Shuttle saves $40 per run.");
  add("h2", "Inserted comparison");
  add("p", insertion.text);
  add("p", insertion.condition);
  if (insertion.range) {
    add("h2", "Range of assumptions");
    for (const key of ["scope", "summary", "counts", "extrema", "tieText"]) add("p", insertion.range[key]);
    add("p", "Every pair counts equally. The results show how the choice changes across cases. They do not estimate probabilities.");
  }
  const figure = main.appendChild(doc.createElement("figure"));
  figure.className = "chart";
  figure.innerHTML = insertion.chart;
  add("p", document.querySelector("figcaption").textContent);
  add("h2", "Model, source and limit");
  for (const id of ["formula", "observations"]) add("p", el(id).textContent);
  add("p", el("source").lastElementChild.textContent);
  const url = URL.createObjectURL(new Blob(["<!doctype html>", doc.documentElement.outerHTML], {type:"text/html"}));
  const link = document.createElement("a");
  link.href = url;
  link.download = "shuttle-comparison.html";
  link.click();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
};
const narrowLayout = matchMedia("(max-width: 700px)");
function placeFinding() {
  const anchor = narrowLayout.matches ? el("scrub") : el("conclusionHeading");
  if (anchor.nextElementSibling !== el("currentFinding")) anchor.after(el("currentFinding"));
}
narrowLayout.addEventListener("change", placeFinding);
placeFinding();
// History navigation can restore the premise controls silently after load.
// Recalculate the finding before it can be inserted into the static essay.
window.addEventListener("pageshow", render);
render();
showStep();
