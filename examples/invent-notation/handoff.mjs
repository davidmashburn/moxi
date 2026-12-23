import {Kind, validate} from './score.mjs';
export const Handoff = Object.freeze({kind:'moxi.notation-starter',version:1,grammar:'moxi.phrase-studio.v1',maxBytes:131072});
function validatePortable(doc) {
  validate(doc);
  const keys = Object.keys(doc.schema.names), kinds = Object.values(Kind);
  if (keys.length !== kinds.length || !keys.every(key => kinds.includes(key)))
    throw new Error('Incompatible notation vocabulary.');
  return doc;
}
export function packNotation(doc) {
  const score = structuredClone(validatePortable(doc));
  return JSON.stringify({kind:Handoff.kind,version:Handoff.version,grammar:Handoff.grammar,score},null,2);
}
export function unpackNotation(source) {
  if (typeof source !== 'string' || new TextEncoder().encode(source).length > Handoff.maxBytes)
    throw new Error('Notation bundle is too large.');
  const bundle = JSON.parse(source);
  if (!bundle || bundle.kind !== Handoff.kind || bundle.version !== Handoff.version || bundle.grammar !== Handoff.grammar)
    throw new Error('Incompatible notation bundle.');
  return structuredClone(validatePortable(bundle.score));
}
