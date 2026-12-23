'use strict';
// Fixed six-panel cross-section. Signed hinge angles are relative turns, in
// degrees: negative is a mountain, positive a valley. The first panel retains
// the pose selected at creation; changing hinge i moves only panels i+2 onward.
const PANEL_COUNT = 6;
const HINGE_COUNT = PANEL_COUNT - 1;
const CrossingKind = Object.freeze({CROSSING:'crossing', TOUCH:'touch', OVERLAP:'overlap'});
const radians = degrees => degrees * Math.PI / 180;
const validPitch = pitch => Number.isFinite(pitch) && pitch >= 10 && pitch <= 30 &&
  pitch === Math.round(pitch * 10) / 10;
function checked(draft) {
  if (!draft || !validPitch(draft.pitch) || !Number.isInteger(draft.anchorTilt) ||
      draft.anchorTilt < 0 || draft.anchorTilt > 75 || !Array.isArray(draft.hinges) ||
      draft.hinges.length !== HINGE_COUNT || !Array.from(draft.hinges).every(angle =>
        typeof angle === 'number' && Number.isFinite(angle) && angle >= -180 && angle <= 180))
    throw new TypeError('Expected a six-panel draft with finite signed hinge angles in [-180, 180].');
  return draft;
}
function freeze(draft) {
  checked(draft);
  return Object.freeze({...draft, hinges:Object.freeze(draft.hinges.slice())});
}
function uniformDraft(pitch, tilt) {
  return freeze({pitch, anchorTilt:tilt,
    hinges:Array.from({length:HINGE_COUNT}, (_,i) => (i % 2 ? 2 : -2) * tilt)});
}
function withHinge(draft, index, angle) {
  checked(draft);
  if (!Number.isInteger(index) || index < 0 || index >= HINGE_COUNT)
    throw new RangeError('Hinge index must be 0 through 4.');
  const hinges = draft.hinges.slice();
  hinges[index] = angle;
  return freeze({...draft, hinges});
}
function vertices(draft) {
  const {pitch, anchorTilt, hinges} = checked(draft);
  let heading = anchorTilt;
  const points = [[-3 * pitch * Math.cos(radians(anchorTilt)), 0]];
  for (let panel = 0; panel < PANEL_COUNT; panel++) {
    if (panel) heading += hinges[panel - 1];
    const [x,y] = points[panel];
    points.push([x + pitch * Math.cos(radians(heading)), y + pitch * Math.sin(radians(heading))]);
  }
  return points;
}
const cross = (a,b) => a[0]*b[1] - a[1]*b[0];
const sub = (a,b) => [a[0]-b[0], a[1]-b[1]];
// Report intersecting panel pairs in the extrusion's cross-section.
// Adjacent panels share an intended hinge; their overlaps are still reported.
// this is a zero-thickness geometric report, not a material collision solver.
function crossings(draft) {
  const points = vertices(draft), reports = [];
  const epsilon = 1e-9;
  for (let i = 0; i < PANEL_COUNT; i++) for (let j = i+1; j < PANEL_COUNT; j++) {
    const a = points[i], b = points[j];
    const r = sub(points[i+1],a), s = sub(points[j+1],b), delta = sub(b,a);
    const denominator = cross(r,s), panels = [i+1,j+1];
    if (Math.abs(denominator) > epsilon) {
      const t = cross(delta,s)/denominator, u = cross(delta,r)/denominator;
      if (j > i+1 && t >= -epsilon && t <= 1+epsilon && u >= -epsilon && u <= 1+epsilon)
        reports.push({panels,kind:t > epsilon && t < 1-epsilon && u > epsilon && u < 1-epsilon
          ? CrossingKind.CROSSING : CrossingKind.TOUCH,
          point:[a[0]+t*r[0], a[1]+t*r[1]]});
    } else if (Math.abs(cross(delta,r)) <= epsilon) {
      const axis = Math.abs(r[0]) >= Math.abs(r[1]) ? 0 : 1;
      const t0 = (b[axis]-a[axis])/r[axis], t1 = (points[j+1][axis]-a[axis])/r[axis];
      const lo = Math.max(0,Math.min(t0,t1)), hi = Math.min(1,Math.max(t0,t1));
      if (hi >= lo-epsilon && (j > i+1 || hi-lo > epsilon)) reports.push({panels,
        kind:hi-lo > epsilon ? CrossingKind.OVERLAP : CrossingKind.TOUCH,
        interval:[lo,hi].map(t => [a[0]+t*r[0],a[1]+t*r[1]])});
    }
  }
  return reports;
}
module.exports = {PANEL_COUNT,HINGE_COUNT,CrossingKind,uniformDraft,withHinge,vertices,crossings};
