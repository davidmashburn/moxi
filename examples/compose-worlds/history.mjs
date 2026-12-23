export const RuleEvent = Object.freeze({shared: 'shared', local: 'local', inherit: 'inherit', promote: 'promote', undo: 'undo'});
export function recordRuleEvent(events, kind, name, before, after) {
  return [...events, structuredClone({kind, name, before, after})];
}
// Frozen inputs explain the historical result; the current draft is never read.
export function inspectTrial(trial) {
  const {settings, name, seed, midpoint, prediction, observed, events = []} = structuredClone(trial);
  const effective = branch => settings.overrides[branch] ?? settings.shared;
  if (effective(name) !== midpoint) throw new Error('Trial inputs disagree with the recorded rule.');
  const branches = Object.keys(settings.overrides).map(branch => ({name: branch,
    midpoint: effective(branch), source: settings.overrides[branch] === null ? RuleEvent.inherit : RuleEvent.local}));
  const changes = events.map((event, i) => ({number: i + 1, ...event}));
  if (changes.length && JSON.stringify(changes.at(-1).after) !== JSON.stringify(settings))
    throw new Error('Rule history disagrees with trial inputs.');
  return {seed, name, midpoint, shared: settings.shared, prediction, observed, branches, changes};
}
export function describeTrial(trial) {
  const receipt = inspectTrial(trial);
  return [`${receipt.name} trial · seed ${receipt.seed} · predicted ${receipt.prediction}, observed ${receipt.observed}`,
    `Reference: knots(0, ${receipt.shared}, 100). Branch: knots(0, ${receipt.midpoint}, 100).`,
    ...receipt.branches.map(b => `${b.name}: ${b.midpoint}% · ${b.source === RuleEvent.inherit ? 'Inherited shared rule' : 'Local override'}`),
    ...receipt.changes.map(e => `${e.number}. ${e.kind} ${e.name}: shared ${e.before.shared}% → ${e.after.shared}%` + (e.name in e.after.overrides ? `; local ${e.before.overrides[e.name] ?? 'inherited'} → ${e.after.overrides[e.name] ?? 'inherited'}` : ''))
  ].join('\n');
}
