
const el = id => document.getElementById(id);
const seed = 2407;
const branchNames = Array.from(el('active').options, option => option.value);
function initialSettings() {
  return {shared: BASE, overrides: Object.fromEntries(branchNames.map(name => [name, null]))};
}
let settings = initialSettings();
let promotions = [];
let ruleEvents = [];
const current = () => el('active').value;
const effective = name => settings.overrides[name] ?? settings.shared;
let baseline = run(seed, rules[BASE].values);
let branch = baseline;
const trials = [];
el('seed').textContent = seed;

function draw(id, world) {
  const canvas = el(id), size = 12;
  canvas.width = WIDTH * size;
  canvas.height = HEIGHT * size;
  const ctx = canvas.getContext('2d');
  world.forEach(({kelp, grazers}, i) => {
    const x = i % WIDTH * size, y = Math.floor(i / WIDTH) * size;
    ctx.fillStyle = `rgb(${15 + 65 * kelp},${46 + 125 * kelp},${51 + 55 * kelp})`;
    ctx.fillRect(x, y, size, size);
    if (grazers > 0) {
      ctx.fillStyle = '#ffbf66';
      ctx.beginPath();
      ctx.arc(x + size/2, y + size/2, 5 * Math.sqrt(grazers), 0, 2*Math.PI);
      ctx.fill();
    }
  });
}

function inspect() {
  const season = Number(el('season').value);
  el('seasonValue').textContent = season;
  for (const [id, stats, world] of [['reference', 'baseStats', baseline[season]],
                                     ['branch', 'branchStats', branch[season]]]) {
    draw(id, world);
    el(stats).textContent = ['kelp', 'grazers'].map(key =>
      `${cover(world, key).toFixed(2)}% ${key}`).join(' · ');
  }
}

function showRule() {
  const midpoint = effective(current());
  el('rule').value = midpoint;
  el('shared').value = settings.shared;
  el('sharedValue').textContent = settings.shared + '%';
  el('branchName').textContent = current();
  const inherited = name => settings.overrides[name] === null;
  el('settings').textContent = branchNames.map(name =>
    `${name} ${effective(name)}% (${inherited(name) ? 'shared' : 'local'})`).join(' · ');
  el('source').textContent = `${current()} · ${inherited(current()) ? 'Inherited' : 'Local override'}. Select the chart to edit its formula.`;
  el('promote').disabled = el('inherit').disabled = inherited(current());
  el('undo').disabled = !promotions.length;
  el('formulaPanel').hidden = true;
  el('curve').innerHTML = rules[midpoint].svg;
  el('curve').setAttribute('aria-label', `Edit feeding formula. Feeding strength at zero, half and full kelp cover: 0, ${midpoint} and 100 percent`);
  el('value').textContent = midpoint + '%';
}

function rewind(message) {
  showRule();
  resetBeds(message);
}

function resetBeds(message) {
  baseline = run(seed, rules[settings.shared].values);
  branch = baseline;
  el('season').value = 0;
  el('season').disabled = true;
  el('status').textContent = message;
  inspect();
}

function compare(trial, replay) {
  if (replay) {
    settings = structuredClone(trial.settings);
    promotions = structuredClone(trial.promotions);
    ruleEvents = structuredClone(trial.events);
    el('active').value = trial.name;
  }
  baseline = run(seed, rules[settings.shared].values);
  el('prediction').value = trial.prediction;
  branch = run(seed, rules[trial.midpoint].values);
  const observed = outcome(baseline[SEASONS], branch[SEASONS]);
  if (!replay) trial.observed = observed;
  el('season').disabled = false;
  el('season').value = SEASONS;
  el('status').textContent = `Season 12 · Predicted ${trial.prediction}, observed ${observed}. Prediction ${observed === trial.prediction ? 'matched' : 'missed'}.`;
  showRule();
  inspect();
  if (replay) return;
  trials.push(trial);
  const row = document.createElement('li');
  row.append(`${trial.name} · Shared ${settings.shared}% · Midpoint ${trial.midpoint}% · Predicted ${trial.prediction} · Observed ${observed} `);
  const button = document.createElement('button');
  button.textContent = `Replay trial ${trials.length}`;
  button.onclick = () => compare(trial, true);
  row.append(button);
  const inspectButton = document.createElement('button');
  const number = trials.length;
  inspectButton.textContent = `Inspect trial ${number}`;
  inspectButton.onclick = () => { el('receipt').textContent = `Trial ${number} · ${describeTrial(trial)}`; };
  row.append(inspectButton);
  el('history').append(row);
}

function editOverride(value) {
  const before = structuredClone(settings);
  promotions = [];
  settings.overrides[current()] = value;
  ruleEvents = recordRuleEvent(ruleEvents, value === null ? RuleEvent.inherit : RuleEvent.local, current(), before, settings);
  rewind('Branch updated. Both beds are at season zero.');
}

el('rule').oninput = () => editOverride(Number(el('rule').value));
el('shared').oninput = () => {
  const before = structuredClone(settings);
  settings.shared = Number(el('shared').value);
  ruleEvents = recordRuleEvent(ruleEvents, RuleEvent.shared, 'shared', before, settings);
  promotions = [];
  rewind('Shared midpoint updated.');
};
el('inherit').onclick = () => editOverride(null);
el('promote').onclick = () => {
  const before = structuredClone(settings);
  promotions.push(structuredClone(settings));
  settings.shared = effective(current());
  settings.overrides[current()] = null;
  ruleEvents = recordRuleEvent(ruleEvents, RuleEvent.promote, current(), before, settings);
  rewind(`${current()} midpoint promoted to shared.`);
};
el('undo').onclick = () => {
  const before = structuredClone(settings);
  settings = promotions.pop();
  ruleEvents = recordRuleEvent(ruleEvents, RuleEvent.undo, branchNames.find(name => before.overrides[name] !== settings.overrides[name]), before, settings);
  rewind('Restored the settings before promotion.');
};
el('active').onchange = () => rewind('Draft ready. Both beds are at season zero.');
// A prediction changes the trial, but leaves the branch and its editor intact.
el('prediction').onchange = () => resetBeds('Prediction updated. Both beds are at season zero.');
el('season').oninput = inspect;
el('compare').onclick = () => {
  if (!el('formulaPanel').hidden && formula.value !== currentFormula()) {
    el('formulaError').textContent = 'Apply the formula or discard the draft before comparing.';
    formula.focus();
    return;
  }
  compare({
    seed, midpoint: effective(current()), prediction: el('prediction').value, name: current(),
    settings: structuredClone(settings), promotions: structuredClone(promotions), events: structuredClone(ruleEvents)
  }, false);
};
el('reset').onclick = () => {
  ruleEvents = [];
  settings = initialSettings();
  promotions = [];
  el('active').selectedIndex = 0;
  el('prediction').value = Prediction.more;
  rewind('Beds and rule reset. Replay any recorded trial.');
};

const formula = el('formula');
const currentFormula = () => `knots(0, ${effective(current())}, 100)`;
formula.oninput = () => { el('formulaError').textContent = ''; };
el('discard').onclick = () => {
  el('formulaPanel').hidden = true;
  el('curve').focus();
};
el('curve').onclick = () => {
  if (el('formulaPanel').hidden) {
    formula.value = currentFormula();
    el('formulaPanel').hidden = false;
    el('formulaError').textContent = '';
    const start = formula.value.indexOf(', ') + 2;
    formula.setSelectionRange(start, formula.value.indexOf(',', start));
  }
  formula.focus();
};
el('apply').onclick = () => {
  const match = /^\s*knots\(\s*0\s*,\s*(0|[1-9]0|100)\s*,\s*100\s*\)\s*$/.exec(formula.value);
  if (!match) {
    el('formulaError').textContent = 'Use knots(0, midpoint, 100) with a midpoint from 0 to 100 in steps of ten.';
    formula.focus();
    return;
  }
  editOverride(Number(match[1]));
  el('curve').focus();
};

let selection;
el('define').onclick = () => {
  selection = [formula.selectionStart, formula.selectionEnd, formula.selectionDirection];
  el('definition').showModal();
};
el('back').onclick = () => el('definition').close();
el('definition').onclose = () => {
  formula.focus();
  formula.setSelectionRange(...selection);
};
// Back may restore individual controls without the trial or its override history.
// Keep a resumed document intact. For a fresh one, publish the actual settings
// after form restoration, retaining the selected branch and prediction.
window.addEventListener('pageshow', event => {
  if (!event.persisted) rewind('Choose a prediction and a branch rule.');
});
