'use strict';
// Offline Node check: execute the existing app's actual Apply, Next, Build and
// Play handlers. The AudioContext stand-in only captures scheduling operations;
// deterministic sine/envelope synthesis below has no device or browser access.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const crypto = require('node:crypto');
const {PerformanceTrace,replayTrace,Operation,StepAction,EventKind} = require('./performance-trace.cjs');
const source = fs.readFileSync(path.join(__dirname,'index.html'),'utf8');
const clone = value => JSON.parse(JSON.stringify(value));
const initialScore = Array.from({length:8},()=>({accent:70,length:80}));
const mode = (id,midpoint,next,step) => ({id,calculation:{version:1,midpoint},next:{mode:next,step}});
const firstMapping = {version:2,startMode:Operation.ACCENT,modes:[
  mode(Operation.ACCENT,50,Operation.LENGTH,StepAction.KEEP),
  mode(Operation.LENGTH,50,Operation.ACCENT,StepAction.ADVANCE)]};
const roundEven = n => n-Math.floor(n) === 0.5 ? Math.floor(n)+(Math.floor(n)%2) : Math.round(n);
const pitches=fs.readFileSync(path.join(__dirname,'../data/workbench-tail.csv'),'utf8').trim().split('\n').slice(1,9).map(line=>60+roundEven(Number(line.split(',')[1])));
function compile(mapping) {
  return Object.fromEntries(mapping.modes.map(node => [node.id,{values:Array.from({length:101},(_,x)=>
    roundEven(x<=50 ? node.calculation.midpoint*x/50 : node.calculation.midpoint+(100-node.calculation.midpoint)*(x-50)/50))}]));
}
const initial={mapping:firstMapping,curves:compile(firstMapping),score:initialScore};
function between(start,end) {
  const i=source.indexOf(start), j=source.indexOf(end,i);
  assert.ok(i>=0 && j>i,'Baseline handler boundaries changed.');
  return source.slice(i,j);
}
function baseline() {
  const elements=new Map();
  const $=id=> { if(!elements.has(id)) elements.set(id,{value:50,textContent:'',disabled:false,setAttribute(){},removeAttribute(){}}); return elements.get(id); };
  const schedules=[];
  class CaptureContext {
    currentTime=0; destination={};
    async resume() {}
    createOscillator() {
      const note={frequency:null,start:null,end:null,envelope:[]}; schedules.push(note);
      return {frequency:{set value(value){note.frequency=value;}},connect(gain){note.envelope=gain.envelope;return gain;},
        start(t){note.start=t;},stop(t){note.end=t;}};
    }
    createGain() {
      const envelope=[];
      return {envelope,gain:{setValueAtTime(value,time){envelope.push([time,value]);},linearRampToValueAtTime(value,time){envelope.push([time,value]);}},connect(){return this;}};
    }
  }
  const context=vm.createContext({$,fixture:{pitches},AudioContext:CaptureContext,
    setTimeout:callback=>callback(),console,initial:clone(initial),compileFixture:compile,
    Operation,StepAction,clone,schedules});
  vm.runInContext(`
    let mapping=initial.mapping,curves=initial.curves,score=initial.score,step=0,activeMode=mapping.startMode;
    let editor=clone(mapping),revision=0,request=0,previewCurves=curves;
    const input=$('input'),scoreKey='score',mappingKey='mapping';
    const nodeFor=(value,id)=>value.modes.find(n=>n.id===id);
    const output=(built,id)=>built[id].values[Number(input.value)];
    const description=()=>activeMode;
    const persist=()=>true,render=()=>{},syncEditor=()=>{};
    const validateMapping=()=>{};
    let rejectBuild=false;
    const compile=async value=>{if(rejectBuild)throw new Error('fixture build failure');return compileFixture(value);};
  `+between('function apply() {','async function compile(value) {')+
    between('async function build(value, install, message) {','function draftChanged()')+
    between('let context;','async function start()'),context);
  return {
    apply(input){context.amount=input;vm.runInContext("input.value=amount;apply();",context);},
    next(){vm.runInContext('advance();',context);},
    mode(mode){context.mode=mode;vm.runInContext('activeMode=mode;',context);},
    step(step){context.index=step;vm.runInContext('step=index;',context);},
    note(operation,value){context.edit={operation,value};vm.runInContext('score[step]={...score[step],[edit.operation]:edit.value};',context);},
    async remap(value,fail=false){context.newMapping=clone(value);context.fail=fail;await vm.runInContext("rejectBuild=fail;build(newMapping,true,'saved');",context);},
    state(){return clone(vm.runInContext('({mapping,curves,score,step,mode:activeMode})',context));},
    async play(score){if(score){context.newScore=score;vm.runInContext('score=newScore;',context);} schedules.length=0;await vm.runInContext("$('listen').onclick();",context);return clone(schedules);}
  };
}
function pcm(schedule,rate) {
  const samples=new Float32Array(Math.ceil(2.05*rate));
  for(const note of schedule) {
    const [[start],[apex,peak],[end]]=note.envelope;
    for(let sample=Math.ceil(start*rate);sample<Math.min(samples.length,Math.ceil(end*rate));sample++) {
      const time=sample/rate;
      const gain=time<=apex ? peak*(time-start)/(apex-start) : peak*(end-time)/(end-apex);
      samples[sample]+=Math.sin(2*Math.PI*note.frequency*(time-start))*gain;
    }
  }
  return samples;
}
const hash=samples=>crypto.createHash('sha256').update(Buffer.from(samples.buffer,samples.byteOffset,samples.byteLength)).digest('hex');
async function main() {
  const control=baseline(),recording=new PerformanceTrace(initial),checkpoints=[],actions=[];
  function same() {
    const {revision,...state}=recording.state();
    assert.deepEqual(state,control.state());
    assert.deepEqual(replayTrace(recording.snapshot()).state,recording.state());
  }
  function action(kind,value,second) {
    actions.push({kind,value,second});
    if(kind===EventKind.APPLY){recording.apply(value);control.apply(value);}
    else if(kind===EventKind.NEXT){recording.next();control.next();}
    else if(kind===EventKind.MODE){recording.selectMode(value);control.mode(value);}
    else if(kind===EventKind.STEP){recording.selectStep(value);control.step(value);}
    else if(kind===EventKind.NOTE){recording.editNote(value,second);control.note(value,second);}
    same();
  }
  async function play() {
    const score=recording.play(); const schedule=await control.play();
    assert.deepEqual(score,control.state().score);
    checkpoints.push({score:clone(score),schedule});same();
  }
  same();
  const phrase=[[25,80],[50,40],[100,80],[0,100],[75,0],[100,1],[100,2],[75,100]];
  for(const pair of phrase) for(const input of pair) {action(EventKind.APPLY,input);action(EventKind.NEXT);}
  assert.deepEqual(recording.state().score,phrase.map(([accent,length])=>({accent,length})));
  assert.equal(recording.state().step,0); assert.equal(recording.state().mode,Operation.ACCENT);
  await play();
  const second=clone(firstMapping);
  second.modes[0].calculation.midpoint=75;
  second.modes[1].calculation.midpoint=37;
  second.modes[0].next.step=StepAction.ADVANCE;
  second.modes[1].next.step=StepAction.KEEP;
  assert.equal(await recording.remap(second,compile),true);await control.remap(second);same();
  for(const input of [10,50,90,25,75,0,100,2]) {action(EventKind.APPLY,input);action(EventKind.NEXT);}
  action(EventKind.MODE,Operation.LENGTH);action(EventKind.STEP,7);action(EventKind.NOTE,Operation.ACCENT,45);
  await play();
  const beforeFailure=recording.snapshot(),beforeState=recording.state();
  await assert.rejects(()=>recording.remap(second,async value=>{value.modes.length=0;throw new Error('fixture build failure');}));
  await control.remap(second,true);
  assert.deepEqual(recording.snapshot(),beforeFailure);assert.deepEqual(recording.state(),beforeState);same();
  await assert.rejects(()=>recording.remap(second,()=>({accent:{values:[]}})));
  assert.deepEqual(recording.snapshot(),beforeFailure);same();
  // Removing the active mode must select the remap's start mode; score and step survive.
  const third={version:2,startMode:Operation.ACCENT,modes:[mode(Operation.ACCENT,25,Operation.ACCENT,StepAction.ADVANCE)]};
  await recording.remap(third,compile);await control.remap(third);same();
  action(EventKind.APPLY,50);action(EventKind.NEXT);await play();
  const trace=recording.snapshot(),roundtrip=JSON.parse(JSON.stringify(trace)),replayed=replayTrace(roundtrip);
  assert.deepEqual(replayed.state,recording.state());
  assert.equal(replayed.plays.length,3);
  assert.deepEqual(trace.events.filter(event=>event.kind===EventKind.REMAP).map(event=>event.revision),[1,2]);
  const hashes=[];
  for(let i=0;i<replayed.plays.length;i++) {
    const replaySchedule=await baseline().play(replayed.plays[i].score);
    assert.deepEqual(replaySchedule,checkpoints[i].schedule,'Exact original Play event schedule at checkpoint '+i);
    for(const rate of [44100,48000]) {
      const expected=pcm(checkpoints[i].schedule,rate),actual=pcm(replaySchedule,rate);
      assert.ok(actual.every(Number.isFinite));
      assert.deepEqual(actual,expected,'PCM differs at '+rate+' Hz checkpoint '+i);
      hashes.push({checkpoint:i,rate,samples:actual.length,sha256:hash(actual)});
    }
  }
  assert.notDeepEqual(replayed.plays[0].score,replayed.state.score);
  assert.notDeepEqual(replayed.plays[1].score,replayed.state.score);
  // The same ending score admits different input histories. It cannot identify
  // the earlier two phrases, mapping revisions, cursor or mode transitions.
  const alternate=new PerformanceTrace({...initial,score:replayed.state.score});
  assert.deepEqual(alternate.state().score,replayed.state.score);
  assert.equal(replayTrace(alternate.snapshot()).plays.length,0);
  const malformedInitial=clone(initial);malformedInitial.curves.accent.values=Array(101);
  assert.throws(()=>new PerformanceTrace(malformedInitial));
  const sparseScore=clone(initial);sparseScore.score=Array(8);assert.throws(()=>new PerformanceTrace(sparseScore));
  const stable=recording.snapshot();
  for(const invalid of [NaN,Infinity,-1,101,0.5,'50',null]) assert.throws(()=>recording.apply(invalid));
  assert.throws(()=>recording.selectMode('unknown'));assert.throws(()=>recording.selectStep(8));
  assert.deepEqual(recording.snapshot(),stable);
  const tampered=clone(trace);tampered.events[0].revision=999;assert.throws(()=>replayTrace(tampered));
  const unsupported=clone(trace);unsupported.version=2;assert.throws(()=>replayTrace(unsupported));
  // A pending build cannot overwrite a newer successful build.
  const racing=new PerformanceTrace(initial);let release;
  const old=racing.remap(second,()=>new Promise(resolve=>{release=resolve;}));
  await racing.remap(third,compile);release(compile(second));assert.equal(await old,false);
  assert.equal(racing.state().revision,1);assert.deepEqual(racing.state().mapping,third);
  const superseded=new PerformanceTrace(initial);let releaseOlder;
  const older=superseded.remap(second,()=>new Promise(resolve=>{releaseOlder=resolve;}));
  await assert.rejects(()=>superseded.remap(third,async()=>{throw new Error('newer failed');}));
  releaseOlder(compile(second));assert.equal(await older,false);
  assert.equal(superseded.state().revision,0);assert.deepEqual(superseded.snapshot().events,[]);
  // Returned snapshots have no aliases into the recording.
  const detached=recording.snapshot();detached.events.length=0;detached.initial.score[0].accent=0;
  assert.deepEqual(recording.snapshot(),stable);
  if(process.env.TRACE_OUTPUT) fs.writeFileSync(process.env.TRACE_OUTPUT,JSON.stringify({trace,hashes,actions},null,2)+'\n');
  console.log(JSON.stringify({events:trace.events.length,plays:replayed.plays.length,mappingRevisions:[0,1,2],hashes},null,2));
  console.log('PASS input trace: original-handler score/cursor parity, keep/advance, successful revisions, atomic build failure, replay and deterministic software PCM.');
}
main().catch(error=>{console.error(error);process.exitCode=1;});
