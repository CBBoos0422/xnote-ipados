import test from 'node:test';
import assert from 'node:assert/strict';
import {selectChecks} from './select-checks.mjs';
test('documentation can report a gate without expensive builds',()=>{
  assert.deepEqual(selectChecks(['README.md'],{full:true}),{android:false,kmp:false,ios:false,mode:'full'});
});
test('Swift development still builds the matching KMP artifact',()=>{
  assert.deepEqual(selectChecks(['ios/App/XNotesApp.swift']),{android:false,kmp:true,ios:true,mode:'development'});
});
test('ready iPad PR does not require Android product regression',()=>{
  const checks=selectChecks(['ios/App/XNotesApp.swift'],{full:true});
  assert.ok(!checks.android && checks.kmp && checks.ios);
  const milestone=selectChecks(['ios/App/XNotesApp.swift'],{milestone:true});
  assert.ok(milestone.android && milestone.kmp && milestone.ios);
});
test('format inputs require the frozen Android oracle',()=>{
  for (const path of ['shared/model.kt','app/src/model.kt','compatibility-tests/fixtures/a.xnote','gradle.properties']) {
    const checks=selectChecks([path]); assert.ok(checks.android && checks.kmp && checks.ios,path);
  }
  for (const path of ['.github/workflows/ipados.yml','scripts/ci/select-checks.mjs']) {
    const checks=selectChecks([path]); assert.ok(!checks.android && checks.kmp && checks.ios,path);
  }
});
