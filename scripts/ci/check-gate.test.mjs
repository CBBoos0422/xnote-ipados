import test from 'node:test';
import assert from 'node:assert/strict';
import {spawnSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';
const gate=new URL('./check-gate.mjs',import.meta.url);
const run=needs=>spawnSync(process.execPath,[fileURLToPath(gate)],{env:{...process.env,CI_NEEDS:JSON.stringify(needs)},encoding:'utf8'});
const all={plan:{result:'success',outputs:{android:'true',kmp:'true',ios:'true'}},android:{result:'success'},kmp:{result:'success'},'swift-unit':{result:'success'},'swift-and-app':{result:'success'}};
test('gate accepts all required successes',()=>assert.equal(run(all).status,0));
test('required failures, cancellation, skipped and absent jobs fail closed',()=>{
  for(const job of ['swift-unit','swift-and-app']) for(const result of ['failure','cancelled','skipped',undefined]) {
    const needs=structuredClone(all); needs[job]={result}; assert.notEqual(run(needs).status,0);
  }
});
test('documentation skips are explicit and planning failure still fails',()=>{
  const docs={plan:{result:'success',outputs:{android:'false',kmp:'false',ios:'false'}},android:{result:'skipped'},kmp:{result:'skipped'},'swift-unit':{result:'skipped'},'swift-and-app':{result:'skipped'}};
  assert.equal(run(docs).status,0); docs.plan.result='failure'; assert.notEqual(run(docs).status,0);
});
test('missing selection outputs cannot silently skip every check',()=>{
  const needs=structuredClone(all); needs.plan.outputs={}; assert.notEqual(run(needs).status,0);
});
