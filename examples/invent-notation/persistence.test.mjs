import test from "node:test";
import assert from "node:assert/strict";
import {Kind, Timing, initial, append, edit, revise, schedule} from "./score.mjs";
import {openScore, scoreKey, recoveryKey} from "./persistence.mjs";

function memory(entries = []) {
  const values = new Map(entries), writes = [];
  return {
    writes,
    getItem(key) { return values.get(key) ?? null; },
    setItem(key, value) { writes.push(key); values.set(key, value); }
  };
}

test("a retained editor detects a later active save while accepting its own saves", () => {
  const raw = JSON.stringify(initial(), null, 2);
  const storage = memory([[scoreKey, raw]]);
  const first = openScore(() => storage);
  assert.equal(first.isCurrent(), true);
  const second = openScore(() => storage);
  const newer = append(second.doc, Kind.motion);
  second.save(newer);
  assert.equal(first.isCurrent(), false);
  assert.throws(() => first.save(initial()), /saved score changed/);
  assert.deepEqual(storage.writes, [scoreKey]);
  assert.equal(second.isCurrent(), true);
  const reopened = openScore(() => storage);
  assert.deepEqual(reopened.doc, newer);
  assert.equal(reopened.isCurrent(), true);
  reopened.save(edit(newer, d => { d.sketch.note = "New visit edit"; }));
  assert.equal(reopened.isCurrent(), true);
  assert.equal(second.isCurrent(), false);
});

test("freshness checks preserve source identity and fail closed when storage is unreadable", () => {
  const storage = memory();
  const empty = openScore(() => storage);
  assert.equal(empty.isCurrent(), true);
  storage.setItem(scoreKey, "unreadable external source");
  assert.equal(empty.isCurrent(), false);
  const failed = openScore(() => storage);
  assert.equal(failed.isCurrent(), true);
  const read = storage.getItem;
  storage.getItem = () => { throw Error("Read denied"); };
  assert.equal(failed.isCurrent(), false);
  const denied = openScore(() => storage);
  storage.getItem = read;
  assert.equal(failed.isCurrent(), true);
  assert.equal(denied.isCurrent(), false);
});

const unsupported = {...initial(), format: 99};
let incompatible = append(initial(), Kind.group);
incompatible = edit(incompatible, d => { d.selected = 2; });
incompatible = append(append(incompatible, Kind.motion), Kind.motion);
incompatible.schema.capacity = 1;

for (const [name, raw] of [
  ["malformed", ' \r\n {"unfinished": "original ☀️ source"'],
  ["unsupported", JSON.stringify(unsupported, null, 2) + "\r\n"],
  ["incompatible", JSON.stringify(incompatible, null, 2) + "\r\n"],
  ["empty", ""]
]) {
  test(`${name} saved source survives starter selection, editing and reload byte for byte`, () => {
    const storage = memory([[scoreKey, raw]]);
    const session = openScore(() => storage);
    assert.equal(session.loadFailed, true);
    assert.deepEqual(session.doc, initial());
    assert.equal(storage.getItem(scoreKey), raw);
    assert.deepEqual(session.recoverySources(), [raw]);

    const selection = edit(session.doc, d => { d.selected = 1; });
    session.save(selection);
    assert.deepEqual(storage.writes, [recoveryKey, scoreKey]);
    const changed = edit(append(selection, Kind.motion), d => { d.sketch.note = "Starter edit"; });
    session.save(changed);
    const reopened = openScore(() => storage);
    assert.equal(reopened.loadFailed, false);
    assert.deepEqual(reopened.doc, changed);
    assert.deepEqual(reopened.recoverySources(), [raw]);
    assert.deepEqual(JSON.parse(storage.getItem(recoveryKey)), [raw]);
  });
}

test("a failed recovery write blocks replacement and can be retried", () => {
  const raw = "unreadable original", storage = memory([[scoreKey, raw]]);
  const session = openScore(() => storage), write = storage.setItem;
  storage.setItem = () => { throw new Error("Storage full"); };
  assert.throws(() => session.save(append(session.doc, Kind.motion)), /Storage full/);
  assert.equal(storage.getItem(scoreKey), raw);
  assert.equal(storage.getItem(recoveryKey), null);
  assert.equal(session.unreadableSource, raw);
  assert.deepEqual(openScore(() => storage).recoverySources(), [raw]);
  storage.setItem = write;
  session.save(append(session.doc, Kind.motion));
  assert.equal(openScore(() => storage).doc.root.children.length, 1);
  assert.deepEqual(openScore(() => storage).recoverySources(), [raw]);
});

test("a failed active write keeps the original and its recovery copy; retry does not duplicate it", () => {
  const raw = "unknown document", storage = memory([[scoreKey, raw]]);
  const session = openScore(() => storage), write = storage.setItem;
  storage.setItem = (key, value) => {
    if (key === scoreKey) throw new Error("Active write failed");
    write(key, value);
  };
  assert.throws(() => session.save(append(session.doc, Kind.motion)), /Active write failed/);
  assert.equal(storage.getItem(scoreKey), raw);
  assert.deepEqual(JSON.parse(storage.getItem(recoveryKey)), [raw]);
  assert.equal(session.unreadableSource, raw);
  storage.setItem = write;
  session.save(append(session.doc, Kind.motion));
  assert.equal(session.unreadableSource, null);
  assert.deepEqual(openScore(() => storage).recoverySources(), [raw]);
});

test("recovery retains earlier sources and deduplicates exact copies", () => {
  const storage = memory([[scoreKey, "new original"], [recoveryKey, JSON.stringify(["older original"])]]);
  openScore(() => storage).save(initial());
  storage.setItem(scoreKey, "new original");
  openScore(() => storage).save(initial());
  assert.deepEqual(openScore(() => storage).recoverySources(), ["older original", "new original"]);
});

test("an unreadable recovery archive is never overwritten to make room for a starter", () => {
  for (const archive of ["malformed", '{"format":99}']) {
    const storage = memory([[scoreKey, "original"], [recoveryKey, archive]]);
    assert.throws(() => openScore(() => storage).save(initial()));
    assert.equal(storage.getItem(scoreKey), "original");
    assert.equal(storage.getItem(recoveryKey), archive);
    assert.deepEqual(storage.writes, []);
  }
});

test("failed initial reads block writes even if storage later becomes writable", () => {
  const raw = JSON.stringify(append(initial(), Kind.motion));
  const storage = memory([[scoreKey, raw]]);
  const session = openScore(() => { throw new Error("Access denied"); });
  assert.equal(session.loadFailed, true);
  assert.throws(() => session.save(initial()), /Reload once storage is available/);
  const read = storage.getItem;
  storage.getItem = () => { throw new Error("Read denied"); };
  const deniedRead = openScore(() => storage);
  storage.getItem = read;
  assert.throws(() => deniedRead.save(initial()), /Reload once storage is available/);
  assert.equal(storage.getItem(scoreKey), raw);
  assert.deepEqual(storage.writes, []);
  assert.equal(openScore(() => storage).doc.root.children.length, 1);
});

test("a pre-timing save opens unchanged, then a step revision survives reopening", () => {
  const raw = JSON.stringify({
    format: 1, revision: 4, selected: 3, next: 4,
    schema: {names: {motion:"Hit", sequence:"Bar", group:"Chord"}, order:"forward", capacity:2, beat:2},
    root: {id:1, kind:"sequence", children:[
      {id:2, kind:"motion", beats:3}, {id:3, kind:"motion", beats:2}]},
    sketch: {note:"Keep this", x:70, y:85, arm:30}
  }, null, 2);
  const storage = memory([[scoreKey, raw]]);
  const session = openScore(() => storage);
  assert.deepEqual(session.doc, JSON.parse(raw));
  assert.equal(schedule(session.doc).duration, 10);
  assert.deepEqual(storage.writes, []);
  assert.equal(storage.getItem(scoreKey), raw);
  const step = revise(session.doc, {...session.doc.schema, timing:Timing.step});
  session.save(step);
  const reopened = openScore(() => storage);
  assert.deepEqual(reopened.doc, {...JSON.parse(raw), format:2, revision:5, schema:step.schema});
  assert.deepEqual(schedule(reopened.doc), {duration:6, events:[
    {id:2,start:0,end:6}, {id:3,start:2,end:6}]});
  assert.deepEqual(storage.writes, [scoreKey]);
});
