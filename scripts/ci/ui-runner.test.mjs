import test from 'node:test';
import assert from 'node:assert/strict';
import {spawnSync} from 'node:child_process';
import {mkdtempSync, mkdirSync, writeFileSync, readFileSync, rmSync} from 'node:fs';
import path from 'node:path';
import {fileURLToPath} from 'node:url';

const root = fileURLToPath(new URL('../../', import.meta.url));
const bash = process.env.XNOTES_TEST_BASH || 'bash';
// 在隔离目录运行真实 check-ui.sh；这里只模拟 Xcode/证据工具的进程退出，不模拟通过的 UI。
for (const suite of ['core', 'writing', 'studio']) for (const [testStatus, exportStatus, expected] of [[124, 64, 124], [7, 64, 7], [7, 0, 7], [0, 64, 64]]) {
  test(`UI ${suite} runner preserves test ${testStatus} and export ${exportStatus} as ${expected}`, {
    skip: process.platform === 'win32' && !process.env.XNOTES_TEST_BASH
  }, () => {
    mkdirSync(path.join(root, 'tmp'), {recursive: true});
    const folder = mkdtempSync(path.join(root, 'tmp/ui-runner-test-'));
    try {
      mkdirSync(path.join(folder, 'scripts/ipados'), {recursive: true});
      mkdirSync(path.join(folder, 'bin'));
      for (const name of ['check-ui.sh', 'apple-architecture.sh']) {
        writeFileSync(path.join(folder, 'scripts/ipados', name), readFileSync(path.join(root, 'scripts/ipados', name), 'utf8').replace(/\r\n/g, '\n'));
      }
      const script = (name, source) => writeFileSync(path.join(folder, 'bin', name), '#!/bin/bash\n' + source, {mode: 0o755});
      // bounded 子进程的退出状态由其独立测试覆盖；本夹具检查外层 shell 是否保留该状态。
      script('node', 'if [ "$1" = scripts/ci/run-bounded.mjs ]; then printf "%s\\n" "$2" > bounded-budget; shift 2; exec "$@"; fi\nexit 0\n');
      script('xcodebuild', 'printf "%s\\n" "$@" > xcode-arguments\nwhile [ "$#" -gt 0 ]; do if [ "$1" = -resultBundlePath ]; then shift; mkdir -p "$1"; break; fi; shift; done\nexit "$FIXTURE_TEST_STATUS"\n');
      script('xcrun', 'echo "$@" >> simulator-calls\nif [ "$1" = xcresulttool ]; then echo fixture-export >> export-called; exit "$FIXTURE_EXPORT_STATUS"; fi\nexit 0\n');
      const result = spawnSync(bash, ['-c', `export PATH="$PWD/bin:$PATH"; bash scripts/ipados/check-ui.sh fixture-device ${suite}`], {
        cwd: folder, encoding: 'utf8', timeout: 15000,
        env: {...process.env, XNOTES_CI_DEVICE: 'fixture-device', TEST_CASE_NAME: 'fixture', UI_TEST_TIMEOUT_SECONDS: '', FIXTURE_TEST_STATUS: String(testStatus), FIXTURE_EXPORT_STATUS: String(exportStatus)}
      });
      assert.equal(result.error, undefined, result.error?.message);
      assert.equal(result.status, expected, result.stdout + result.stderr);
      assert.equal(readFileSync(path.join(folder, 'export-called'), 'utf8').trim(), 'fixture-export', 'failed tests must still attempt attachment export');
      assert.equal(readFileSync(path.join(folder, 'bounded-budget'), 'utf8').trim(), suite === 'core' ? '600' : '420');
      const argumentsText = readFileSync(path.join(folder, 'xcode-arguments'), 'utf8');
      if (suite === 'writing' || suite === 'studio') {
        const argumentsList = argumentsText.trim().split(/\r?\n/);
        for (const [option, value] of [['test-timeouts-enabled','YES'], ['default-test-execution-time-allowance','240'], ['maximum-test-execution-time-allowance','240']]) {
          const position = argumentsList.indexOf('-' + option);
          assert.ok(position >= 0, option);
          assert.equal(argumentsList[position + 1], value, option);
        }
      } else assert.doesNotMatch(argumentsText, /test-execution-time-allowance/);
      const calls = () => readFileSync(path.join(folder, 'simulator-calls'), 'utf8');
      assert.doesNotMatch(calls(), /shutdown|bootstatus/);
      assert.match(calls(), /simctl spawn fixture-device log stream/);
      if (suite === 'studio' && testStatus === 124) {
        const next = spawnSync(bash, ['-c', 'export PATH="$PWD/bin:$PATH"; bash scripts/ipados/check-ui.sh fixture-device math'], {
          cwd: folder, encoding: 'utf8', timeout: 15000,
          env: {...process.env, XNOTES_CI_DEVICE: 'fixture-device', TEST_CASE_NAME: 'fixture', FIXTURE_TEST_STATUS: '7', FIXTURE_EXPORT_STATUS: '0'}
        });
        assert.equal(next.status, 7, next.stderr);
        assert.match(calls(), /simctl shutdown fixture-device\r?\nsimctl bootstatus fixture-device -b\r?\nsimctl ui fixture-device/);
        assert.equal(readFileSync(path.join(folder, 'tmp/ci/ui/recover-device'), 'utf8'), '');
      }
    } finally { rmSync(folder, {recursive: true, force: true}); }
  });
}
