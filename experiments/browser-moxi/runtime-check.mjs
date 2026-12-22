import {join} from 'node:path';
import {fileURLToPath} from 'node:url';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {instantiateMoxi,instantiateAuditFixture,RuntimeState} from './runtime.mjs';
const dist = process.env.MOXI_DIST || fileURLToPath(new URL('./dist/',import.meta.url));
const bytes=await readFile(join(dist,'runtime-test.wasm'));
await assert.rejects(instantiateMoxi(bytes), /requires moxi_abi_version/);
const exitFixture = await instantiateAuditFixture(bytes);
assert.throws(()=>exitFixture.invoke('moxi_exit'),WebAssembly.RuntimeError);
assert.equal(exitFixture.stats().state,RuntimeState.failed);
exitFixture.dispose();
const runtime=await instantiateAuditFixture(bytes);
for(let lane=0;lane<16;lane++)for(let index=0;index<256;index++)assert.equal(runtime.invoke('moxi_table',index,lane),index<16?index+11:0);
assert.equal(runtime.invoke('moxi_float32'),Math.fround(Math.fround(.56)+Math.fround(.56)));
const imports = WebAssembly.Module.imports(await WebAssembly.compile(bytes));
assert.ok(imports.every(({name}) => !['fmin','fminf','fmax','fmaxf'].includes(name)));
for (const suffix of ['f32', 'f64']) {
  for (const a of [-Infinity, -3, -0, +0, 5, Infinity, NaN]) {
    for (const b of [-Infinity, -3, -0, +0, 5, Infinity, NaN]) {
      for (const [op, compare] of [['min', Math.min], ['max', Math.max]]) {
        const expected = Number.isNaN(a) ? b : Number.isNaN(b) ? a : compare(a, b);
        assert.equal(runtime.invoke(`moxi_${op}_${suffix}`, a, b), expected);
      }
    }
  }
}
const limbs=[0n,1n,-1n,0x8000000000000000n,0x0123456789abcdefn];
let products=0;
for(const al of limbs)for(const ah of limbs)for(const bl of limbs)for(const bh of limbs){
 const a=(BigInt.asUintN(64,ah)<<64n)|BigInt.asUintN(64,al),b=(BigInt.asUintN(64,bh)<<64n)|BigInt.asUintN(64,bl), product=BigInt.asUintN(128,a*b);
 assert.equal(BigInt.asUintN(64,runtime.invoke('moxi_multiply',al,ah,bl,bh,0)),BigInt.asUintN(64,product));
 assert.equal(BigInt.asUintN(64,runtime.invoke('moxi_multiply',al,ah,bl,bh,1)),product>>64n);products++;
}
assert.throws(()=>runtime.invoke('moxi_fail'),/Unsupported Mojo diagnostic path/);
assert.equal(runtime.stats().state,RuntimeState.failed);
assert.throws(()=>runtime.invoke('moxi_table',0,0),/runtime failed/);
runtime.dispose();assert.equal(runtime.stats().state,RuntimeState.disposed);
const unknown=Buffer.from(bytes),before=Buffer.from('KGEN_CompilerRT_GetStackTrace'),after=Buffer.from('x'.repeat(before.length));
for(let offset=unknown.indexOf(before);offset>=0;offset=unknown.indexOf(before,offset+after.length))after.copy(unknown,offset);
await assert.rejects(instantiateAuditFixture(unknown),/Unapproved runtime import/);
console.log(JSON.stringify({tableLookups:4096,products,float32:true,exitTrap:true,missingABI:true,diagnosticPoisoning:true,unknownImportRejection:true}));
