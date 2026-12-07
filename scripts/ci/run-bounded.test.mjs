import test from 'node:test';
import assert from 'node:assert/strict';
import {spawnSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import {mkdtempSync, existsSync, rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {runBounded} from './run-bounded.mjs';

test('bounded commands preserve success and assertion failure', async () => {
  assert.equal(await runBounded(process.execPath, ['-e', 'process.exit(0)'], {timeoutMs: 5000}), 0);
  assert.equal(await runBounded(process.execPath, ['-e', 'process.exit(7)'], {timeoutMs: 5000}), 7);
});
test('a timeout cannot be reported as a passing test', async () => {
  assert.equal(await runBounded(process.execPath, ['-e', 'setInterval(()=>{},100)'], {timeoutMs: 300, graceMs: 100, killMs: 100}), 124);
});
test('termination escalates when a child ignores graceful signals', {skip: process.platform === 'win32'}, async () => {
  const before = Date.now();
  assert.equal(await runBounded(process.execPath, ['-e', "process.on('SIGINT',()=>{});process.on('SIGTERM',()=>{});setInterval(()=>{},100)"],
    {timeoutMs: 500, graceMs: 100, killMs: 100}), 124);
  assert.ok(Date.now() - before < 5000);
});
test('a missing command fails and invalid budgets do not execute', async () => {
  assert.equal(await runBounded('xnotes-command-that-does-not-exist', [], {timeoutMs: 1000}), 127);
  const result = spawnSync(process.execPath, [fileURLToPath(new URL('./run-bounded.mjs', import.meta.url)), 'bad', process.execPath, '-e', 'process.exit(0)']);
  assert.equal(result.status, 2);
});
test('interruption also stops descendants after the parent exits', {skip: process.platform === 'win32'}, async () => {
  const directory = mkdtempSync(path.join(tmpdir(), 'xnotes-bounded-'));
  const ready = path.join(directory, 'ready'), leaked = path.join(directory, 'leaked');
  try {
    const descendant = `process.on('SIGINT',()=>{});process.on('SIGTERM',()=>{});require('fs').writeFileSync(${JSON.stringify(ready)},'ready');setTimeout(()=>require('fs').writeFileSync(${JSON.stringify(leaked)},'leaked'),1500);setInterval(()=>{},100);`;
    const parent = `require('child_process').spawn(process.execPath,['-e',${JSON.stringify(descendant)}],{stdio:'inherit'});setInterval(()=>{},100);`;
    assert.equal(await runBounded(process.execPath, ['-e', parent], {timeoutMs: 700, graceMs: 100, killMs: 100}), 124);
    assert.ok(existsSync(ready), 'descendant must actually have started');
    await new Promise(resolve => setTimeout(resolve, 1200));
    assert.equal(existsSync(leaked), false, 'a descendant survived its timed-out test group');
  } finally { rmSync(directory, {recursive: true, force: true}); }
});
