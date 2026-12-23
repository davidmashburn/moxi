'use strict';
const assert = require('node:assert/strict');
const {uniformDraft,withHinge,vertices,crossings,CrossingKind} = require('./independent-hinges.cjs');
const near = (a,b,message) => assert.ok(Math.abs(a-b) < 1e-8, message || (a+' != '+b));
const radians = degrees => degrees*Math.PI/180;
// Independent analytic uniform control from check.cjs / project.cpp; its 76
// camera samples use x=(i-3)*cos(tilt), y=(i%2)*sin(tilt).
const scale = 100/(10.5*Math.tan(Math.PI/8));
const project = ([x,y]) => [scale*Math.cos(-.19)*x/10,
  -scale*(Math.cos(.87)*y-Math.sin(.87)*Math.sin(-.19)*x)/10];
let uniformCases = 0, singleHingeCases = 0, rejectedCases = 0;
for (let tilt=0; tilt<=75; tilt++) for (const pitch of [10,20,30]) {
  const draft = uniformDraft(pitch,tilt), actual = vertices(draft);
  actual.forEach((point,i) => {
    const expected = [(i-3)*pitch*Math.cos(radians(tilt)),(i%2)*pitch*Math.sin(radians(tilt))];
    point.forEach((v,k) => near(v,expected[k]));
    project(point).forEach((v,k) => near(v,project(expected)[k]));
  });
  assert.deepEqual(crossings(draft),[]);
  uniformCases++;
  for (let hinge=0;hinge<5;hinge++) for (const angle of [-180,-150,-37.5,0,42.5,150,180]) {
    const before = JSON.stringify(draft), changed = withHinge(draft,hinge,angle);
    const points = vertices(changed), pivot = actual[hinge+1];
    assert.equal(JSON.stringify(draft),before);
    assert.deepEqual(changed.hinges.filter((_,i)=>i!==hinge),draft.hinges.filter((_,i)=>i!==hinge));
    // Endpoints through hinge pivot (including the entire first panel) are exact.
    assert.deepEqual(points.slice(0,hinge+2),actual.slice(0,hinge+2));
    const delta = radians(angle-draft.hinges[hinge]);
    points.forEach((point,i) => {
      if (i) near(Math.hypot(point[0]-points[i-1][0],point[1]-points[i-1][1]),pitch);
      if (i>hinge+1) {
        const x=actual[i][0]-pivot[0], y=actual[i][1]-pivot[1];
        near(point[0],pivot[0]+x*Math.cos(delta)-y*Math.sin(delta));
        near(point[1],pivot[1]+x*Math.sin(delta)+y*Math.cos(delta));
      }
    });
    singleHingeCases++;
  }
}
const draft=uniformDraft(20,30), before=JSON.stringify(draft);
assert.throws(()=>vertices({...draft,hinges:Array(5)}));
assert.throws(()=>{draft.hinges[0]=0;},TypeError);
assert.throws(()=>{draft.anchorTilt=0;},TypeError);
for (const bad of [NaN,Infinity,-Infinity,undefined,null,'30','',{},[],180.01,-180.01]) {
  assert.throws(()=>withHinge(draft,2,bad));
  assert.equal(JSON.stringify(draft),before); rejectedCases++;
}
for (const index of [-1,5,1.5,NaN,'1']) {
  assert.throws(()=>withHinge(draft,index,30));
  assert.equal(JSON.stringify(draft),before); rejectedCases++;
}
for (const [pitch,tilt] of [[NaN,30],[Infinity,30],[20,NaN],[20,Infinity],[20,76],[9,30],[20.01,30]])
  assert.throws(()=>uniformDraft(pitch,tilt));
// Closed square reports non-adjacent contacts.
let loop=uniformDraft(20,0);
for (let i=0;i<5;i++) loop=withHinge(loop,i,90);
const loopReports=crossings(loop);
assert.ok(loopReports.some(r=>r.kind===CrossingKind.TOUCH));
let overlap=uniformDraft(20,0);
overlap=withHinge(overlap,0,180); overlap=withHinge(overlap,1,180);
assert.ok(crossings(overlap).some(r=>r.kind===CrossingKind.OVERLAP));
// Diagonal return crosses the first panel at its interior.
let crossing=uniformDraft(20,0);
crossing=withHinge(crossing,0,90); crossing=withHinge(crossing,1,150);
crossing=withHinge(crossing,2,0); crossing=withHinge(crossing,3,0); crossing=withHinge(crossing,4,0);
const firstCrossing=crossings(crossing).find(r=>r.kind===CrossingKind.CROSSING && r.panels[0]===1 && r.panels[1]===4);
assert.ok(firstCrossing);
near(firstCrossing.point[0],-40-20/Math.sqrt(3)); near(firstCrossing.point[1],0);
let adjacent=withHinge(uniformDraft(20,0),0,180);
assert.ok(crossings(adjacent).some(r=>r.kind===CrossingKind.OVERLAP && r.panels[0]===1 && r.panels[1]===2));
console.log(JSON.stringify({uniformCases,singleHingeCases,rejectedCases,
  reports:{loop:loopReports,overlap:crossings(overlap),crossing:crossings(crossing)}},null,2));
console.log('PASS independent hinges: analytic uniform parity, anchoring, lengths, downstream rotation, crossings and atomic rejection.');
