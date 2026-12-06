import test from 'node:test';
import assert from 'node:assert/strict';
import {spawnSync} from 'node:child_process';
import {mkdtempSync, mkdirSync, copyFileSync, writeFileSync, readFileSync, rmSync} from 'node:fs';
import path from 'node:path';
import {fileURLToPath} from 'node:url';

const root = fileURLToPath(new URL('../../', import.meta.url));
const bash = process.env.XNOTES_TEST_BASH || 'bash';
// 在隔离目录运行真实 check-ui.sh；这里只模拟 Xcode/证据工具的进程退出，不模拟通过的 UI。
for (const [testStatus, exportStatus, expected] of [[124, 64, 124], [7, 64, 7], [7, 0, 7], [0, 64, 64]]) {
  test(`UI runner preserves test ${testStatus} and export ${exportStatus} as ${expected}`, {
    skip: process.platform === 'win32' && !process.env.XNOTES_TEST_BASH
  }, () => {
    mkdirSync(path.join(root, 'tmp'), {recursive: true});
    const folder = mkdtempSync(path.join(root, 'tmp/ui-runner-test-'));
    try {
      mkdirSync(path.join(folder, 'scripts/ipados'), {recursive: true});
      mkdirSync(path.join(folder, 'bin'));
      for (const name of ['check-ui.sh', 'apple-architecture.sh']) {
        copyFileSync(path.join(root, 'scripts/ipados', name), path.join(folder, 'scripts/ipados', name));
      }
      const script = (name, source) => writeFileSync(path.join(folder, 'bin', name), '#!/bin/bash\n' + source, {mode: 0o755});
      // bounded 子进程的退出状态由其独立测试覆盖；本夹具检查外层 shell 是否保留该状态。
      script('node', 'if [ "$1" = scripts/ci/run-bounded.mjs ]; then shift 2; exec "$@"; fi\nexit 0\n');
      script('xcodebuild', 'while [ "$#" -gt 0 ]; do if [ "$1" = -resultBundlePath ]; then shift; mkdir -p "$1"; break; fi; shift; done\nexit "$FIXTURE_TEST_STATUS"\n');
      script('xcrun', 'if [ "$1" = xcresulttool ]; then echo fixture-export >> export-called; exit "$FIXTURE_EXPORT_STATUS"; fi\nexit 0\n');
      const result = spawnSync(bash, ['-c', 'export PATH="$PWD/bin:$PATH"; bash scripts/ipados/check-ui.sh fixture-device core'], {
        cwd: folder, encoding: 'utf8', timeout: 15000,
        env: {...process.env, TEST_CASE_NAME: 'fixture', FIXTURE_TEST_STATUS: String(testStatus), FIXTURE_EXPORT_STATUS: String(exportStatus)}
      });
      assert.equal(result.error, undefined, result.error?.message);
      assert.equal(result.status, expected, result.stdout + result.stderr);
      assert.equal(readFileSync(path.join(folder, 'export-called'), 'utf8').trim(), 'fixture-export', 'failed tests must still attempt attachment export');
    } finally { rmSync(folder, {recursive: true, force: true}); }
  });
}
