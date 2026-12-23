'use strict';
// Offline computational prototype. The UI can record normalized actions using
// this core; no browser controls or persistence keys are changed here.
const Operation = Object.freeze({ACCENT:'accent', LENGTH:'length'});
const StepAction = Object.freeze({ADVANCE:'advance', KEEP:'keep'});
const EventKind = Object.freeze({APPLY:'apply', NEXT:'next', MODE:'mode', STEP:'step', NOTE:'note', REMAP:'remap', PLAY:'play'});
const FORMAT = 'moxi-performance-trace', VERSION = 1;
const MappingVersion = Object.freeze({CURRENT:2});
const CalculationVersion = Object.freeze({PIECEWISE:1});
const NOTE_COUNT = 8;
const clone = value => JSON.parse(JSON.stringify(value));
const percent = value => Number.isInteger(value) && value >= 0 && value <= 100;
const nodeFor = (mapping,id) => mapping.modes.find(node => node.id === id);
function checkedMapping(value) {
  if (!value || value.version !== MappingVersion.CURRENT || !Array.isArray(value.modes) || value.modes.length < 1 || value.modes.length > 2)
    throw new TypeError('Expected a version 2 mapping with one or two modes.');
  const ids = value.modes.map(node => node?.id);
  if (new Set(ids).size !== ids.length || ids.some(id => !Object.values(Operation).includes(id)) || !ids.includes(value.startMode))
    throw new TypeError('Invalid mapping modes.');
  const modes = value.modes.map(node => {
    if (!node.next || !ids.includes(node.next.mode) || !Object.values(StepAction).includes(node.next.step) ||
        !node.calculation || node.calculation.version !== CalculationVersion.PIECEWISE || !percent(node.calculation.midpoint))
      throw new TypeError('Invalid response calculation or transition.');
    return {id:node.id,calculation:{version:CalculationVersion.PIECEWISE,midpoint:node.calculation.midpoint},next:{mode:node.next.mode,step:node.next.step}};
  });
  return {version:MappingVersion.CURRENT,startMode:value.startMode,modes};
}
function checkedCurves(mapping,curves) {
  if (!curves || typeof curves !== 'object' || Object.keys(curves).length !== mapping.modes.length)
    throw new TypeError('Expected exactly one built response per mode.');
  return Object.fromEntries(mapping.modes.map(({id}) => {
    const values = curves[id]?.values;
    if (!Array.isArray(values) || values.length !== 101 || !Array.from(values).every(percent))
      throw new TypeError('Expected 101 finite whole-percent response values.');
    return [id,{values:values.slice()}];
  }));
}
function checkedInitial(value) {
  const mapping = checkedMapping(value?.mapping), curves = checkedCurves(mapping,value.curves);
  if (!Array.isArray(value.score) || value.score.length !== NOTE_COUNT || !Array.from(value.score).every(note => note && percent(note.accent) && percent(note.length)))
    throw new TypeError('Expected the eight-note score.');
  const step = value.step ?? 0, mode = value.mode ?? mapping.startMode;
  if (!Number.isInteger(step) || step < 0 || step >= value.score.length || !nodeFor(mapping,mode) || (value.revision ?? 0) !== 0)
    throw new TypeError('Invalid initial cursor or mapping revision.');
  return {mapping,curves,score:value.score.map(({accent,length})=>({accent,length})),step,mode,revision:0};
}
function reduce(state,event) {
  if (!event || !Object.values(EventKind).includes(event.kind)) throw new TypeError('Unsupported performance event.');
  const expectedRevision = state.revision + (event.kind === EventKind.REMAP ? 1 : 0);
  if (event.revision !== expectedRevision) throw new TypeError('Out-of-order mapping revision.');
  const next = clone(state);
  switch (event.kind) {
    case EventKind.APPLY:
      if (!percent(event.input)) throw new TypeError('Input must be a whole percent.');
      next.score[state.step][state.mode] = state.curves[state.mode].values[event.input];
      break;
    case EventKind.NEXT: {
      const transition = nodeFor(state.mapping,state.mode).next;
      next.step = transition.step === StepAction.ADVANCE ? (state.step+1)%state.score.length : state.step;
      next.mode = transition.mode;
      break;
    }
    case EventKind.MODE:
      if (!nodeFor(state.mapping,event.mode)) throw new TypeError('Unknown performance mode.');
      next.mode = event.mode;
      break;
    case EventKind.STEP:
      if (!Number.isInteger(event.step) || event.step < 0 || event.step >= state.score.length) throw new TypeError('Unknown performance step.');
      next.step = event.step;
      break;
    case EventKind.NOTE:
      if (!Object.values(Operation).includes(event.operation) || !percent(event.value)) throw new TypeError('Invalid direct note edit.');
      next.score[state.step][event.operation] = event.value;
      break;
    case EventKind.REMAP:
      next.mapping = checkedMapping(event.mapping);
      next.curves = checkedCurves(next.mapping,event.curves);
      next.revision = event.revision;
      if (!nodeFor(next.mapping,state.mode)) next.mode = next.mapping.startMode;
      break;
    case EventKind.PLAY: break;
  }
  return next;
}
class PerformanceTrace {
  #initial; #state; #events = []; #request = 0;
  constructor(initial) { this.#initial = checkedInitial(initial); this.#state = clone(this.#initial); }
  #commit(event) {
    const next = reduce(this.#state,event);
    this.#events.push(clone(event)); this.#state = next;
    return this.state();
  }
  apply(input) { return this.#commit({kind:EventKind.APPLY,revision:this.#state.revision,input}); }
  next() { return this.#commit({kind:EventKind.NEXT,revision:this.#state.revision}); }
  selectMode(mode) { return this.#commit({kind:EventKind.MODE,revision:this.#state.revision,mode}); }
  selectStep(step) { return this.#commit({kind:EventKind.STEP,revision:this.#state.revision,step}); }
  editNote(operation,value) { return this.#commit({kind:EventKind.NOTE,revision:this.#state.revision,operation,value}); }
  play() { return this.#commit({kind:EventKind.PLAY,revision:this.#state.revision}).score; }
  async remap(value,compile) {
    const request = ++this.#request, mapping = checkedMapping(value);
    // Compile receives a copy, so a rejected or mutating builder cannot damage
    // the preceding trace. Only the most recent requested build can install.
    const built = await compile(clone(mapping));
    if (request !== this.#request) return false;
    const curves = checkedCurves(mapping,built);
    this.#commit({kind:EventKind.REMAP,revision:this.#state.revision+1,mapping,curves});
    return true;
  }
  state() { return clone(this.#state); }
  snapshot() { return {format:FORMAT,version:VERSION,initial:clone(this.#initial),events:clone(this.#events)}; }
}
function replayTrace(value) {
  if (!value || value.format !== FORMAT || value.version !== VERSION || !Array.isArray(value.events))
    throw new TypeError('Unsupported performance trace.');
  let state = checkedInitial(value.initial);
  const plays = [];
  for (const event of value.events) {
    state = reduce(state,event);
    if (event.kind === EventKind.PLAY) plays.push(clone(state));
  }
  return {state,plays};
}
module.exports = {Operation,StepAction,EventKind,PerformanceTrace,replayTrace};
