import test from 'node:test';
import assert from 'node:assert/strict';
import {selectChecks} from './select-checks.mjs';
import {mkdtempSync,writeFileSync,readFileSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {spawnSync} from 'node:child_process';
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
  for (const path of ['shared/model.kt','app/src/model.kt','compatibility-tests/fixtures/a.xnote','gradle.properties',
    'ios/Sources/NoteArchive/NoteArchive.swift','ios/Sources/DocumentStore/DocumentRepository.swift','ios/Sources/LocalStorage/DocumentPDFLease.swift',
    'scripts/ipados/check-format-roundtrip.sh','.github/workflows/ipados.yml','scripts/ci/select-checks.mjs']) {
    const checks=selectChecks([path]); assert.ok(checks.android && checks.kmp && checks.ios,path);
  }
  for (const path of ['scripts/ipados/ci-simulator.rb','ios/App/DocumentLibraryScreen.swift']) {
    const checks=selectChecks([path]); assert.ok(!checks.android && checks.kmp && checks.ios,path);
  }
});

for (const [name,event] of [
  ['workflow_dispatch',{inputs:{suite:'full'}}],
  ['push',{before:'0'.repeat(40),after:'1'.repeat(40)}]
]) test(`${name} without a known diff includes format verification`,()=>{
  const directory=mkdtempSync(path.join(tmpdir(),'xnotes-ci-plan-'));
  try {
    const eventPath=path.join(directory,'event.json'),output=path.join(directory,'output');
    writeFileSync(eventPath,JSON.stringify(event));
    const result=spawnSync(process.execPath,[fileURLToPath(new URL('./select-checks.mjs',import.meta.url))],
      {env:{...process.env,GITHUB_EVENT_NAME:name,GITHUB_EVENT_PATH:eventPath,GITHUB_OUTPUT:output},encoding:'utf8'});
    assert.equal(result.status,0,result.stderr);
    const values=readFileSync(output,'utf8');
    for(const flag of ['android','kmp','ios']) assert.match(values,new RegExp(`^${flag}=true$`,'m'));
  } finally { rmSync(directory,{recursive:true,force:true}); }
});
