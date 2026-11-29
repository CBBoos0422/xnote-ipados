import test from 'node:test';
import assert from 'node:assert/strict';
import {selectChecks} from './select-checks.mjs';
test('documentation can report a gate without expensive builds',()=>{
  assert.deepEqual(selectChecks(['README.md'],{full:true}),{android:false,kmp:false,ios:false,mode:'full'});
});
test('Swift development still builds the matching KMP artifact',()=>{
  assert.deepEqual(selectChecks(['ios/App/XNotesApp.swift']),{android:false,kmp:true,ios:true,mode:'development'});
});
test('ready code PR and milestone require every platform',()=>{
  for (const options of [{full:true},{milestone:true}]) {
    const checks=selectChecks(['ios/App/XNotesApp.swift'],options);
    assert.ok(checks.android && checks.kmp && checks.ios);
  }
});
test('shared inputs and CI changes cannot bypass Android regression',()=>{
  for (const path of ['shared/model.kt','app/src/model.kt','compatibility-tests/fixtures/a.xnote','gradle.properties','.github/workflows/ipados.yml','scripts/ci/select-checks.mjs']) {
    const checks=selectChecks([path]); assert.ok(checks.android && checks.kmp && checks.ios,path);
  }
});
