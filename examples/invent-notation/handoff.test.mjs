import assert from 'node:assert/strict';
import {initial, schedule} from './score.mjs';
import {scoreKey,recoveryKey,openScore} from './persistence.mjs';
import {packNotation,unpackNotation,Handoff} from './handoff.mjs';
const starter={format:1,revision:7,selected:6,next:9,
 schema:{names:{motion:'Pulse σ',sequence:'Run →',group:'Cluster'},order:'reverse',capacity:2,beat:3},
 root:{id:1,kind:'sequence',children:[{id:2,kind:'group',children:[{id:3,kind:'sequence',children:[{id:4,kind:'motion',beats:1},{id:5,kind:'motion',beats:2},{id:6,kind:'motion',beats:3}]},{id:7,kind:'motion',beats:4}]},{id:8,kind:'motion',beats:2}]},
 sketch:{note:'腕 ☀️ — starter score',x:70,y:85,arm:40}};
const expected={serial:{duration:24,events:[{id:8,start:0,end:6},{id:6,start:6,end:15},{id:5,start:15,end:21},{id:4,start:21,end:24},{id:7,start:6,end:18}]},step:{duration:15,events:[{id:8,start:0,end:6},{id:6,start:3,end:12},{id:5,start:6,end:12},{id:4,start:9,end:12},{id:7,start:3,end:15}]}};
let checks=0;
for(const mode of ['serial','step']) {
 const doc=structuredClone(starter);
 if(mode==='step'){doc.format=2;doc.schema.timing='step';}
 const source=JSON.stringify(doc), packed=packNotation(doc), imported=unpackNotation(packed);
 assert.deepEqual(imported,doc); assert.deepEqual(schedule(imported),expected[mode]);
 imported.root.children[0].id=100;
 assert.equal(JSON.stringify(doc),source);
 const storageMap=new Map([[scoreKey,JSON.stringify(initial())],[recoveryKey,JSON.stringify(['exact prior archive Ω'])]]);
 const storage={getItem:k=>storageMap.get(k)??null,setItem:(k,v)=>storageMap.set(k,v)};
 const persistence=openScore(()=>storage);let draft=persistence.doc;
 const importRaw=raw=>{const next=unpackNotation(raw);persistence.save(next);draft=next;};
 importRaw(packed);assert.deepEqual(draft,doc);
 assert.equal(storageMap.get(recoveryKey),JSON.stringify(['exact prior archive Ω']));
 const before=JSON.stringify([...storageMap]), draftBefore=JSON.stringify(draft);
 const variants=[null,{}, {...JSON.parse(packed),version:2},{...JSON.parse(packed),kind:'other'}, {...JSON.parse(packed),grammar:'other'}];
 for(const value of variants){assert.throws(()=>importRaw(JSON.stringify(value)));checks++;}
 for(const mutate of [b=>b.score.format=999,b=>b.score.root.children[1].id=4,b=>b.score.next=4,b=>b.score.schema.timing='other',b=>b.score.schema.names.motion='',b=>b.score.root=null,b=>b.score.schema.names.future='New type']){
  const b=JSON.parse(packed);mutate(b);assert.throws(()=>importRaw(JSON.stringify(b)));checks++;
 }
 assert.throws(()=>importRaw('not-json'));assert.throws(()=>importRaw(' '.repeat(Handoff.maxBytes+1)));checks+=2;
 assert.equal(JSON.stringify([...storageMap]),before);assert.equal(JSON.stringify(draft),draftBefore);
}
console.log(`PASS: serial/step exact IDs, nesting, Unicode labels, cursor and independent schedules; ${checks} incompatible imports preserve draft and recovery archives`);
