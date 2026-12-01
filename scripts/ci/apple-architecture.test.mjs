import test from 'node:test';
import assert from 'node:assert/strict';
import {spawnSync} from 'node:child_process';

const shell = process.env.TEST_BASH || 'bash';
function select(arch) {
  return spawnSync(shell, ['-c', 'set -eu; uname() { printf "%s\\n" "$TEST_ARCH"; }; . scripts/ipados/apple-architecture.sh; printf "%s,%s,%s,%s,%s" "$SIMULATOR_ARCH" "$KOTLIN_HOST_TARGET" "$KOTLIN_HOST_TASK" "$KOTLIN_SIM_TARGET" "$KOTLIN_SIM_TASK"'],
    {encoding: 'utf8', env: {...process.env, TEST_ARCH: arch}});
}
test('Intel native tests and simulator select x64 artifacts', () => {
  const result = select('x86_64');
  assert.equal(result.status, 0, result.stderr || String(result.error));
  assert.equal(result.stdout, 'x86_64,macosX64,MacosX64,iosX64,IosX64');
});
test('Apple Silicon retains its existing native and simulator targets', () => {
  const result = select('arm64');
  assert.equal(result.status, 0, result.stderr || String(result.error));
  assert.equal(result.stdout, 'arm64,macosArm64,MacosArm64,iosSimulatorArm64,IosSimulatorArm64');
});
test('unknown architecture fails before invoking Apple build tools', () => {
  const result = select('riscv64');
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /Unsupported Apple runner architecture/);
  assert.equal(result.stdout, '');
});

for (const [unit, build, expected] of [[9, 0, 9], [0, 11, 11]]) {
  test(`application build runs independently and preserves failure (${unit}, ${build})`, () => {
    const result = spawnSync(shell, ['-c',
      'uname() { echo x86_64; }; ruby() { echo "{}"; }; swift() { return "$UNIT_STATUS"; }; xcodebuild() { echo XCODEBUILD_INVOKED; return "$BUILD_STATUS"; }; . scripts/ipados/check.sh',
      'scripts/ipados/check.sh'], {encoding: 'utf8', env: {...process.env, UNIT_STATUS: String(unit), BUILD_STATUS: String(build)}});
    assert.equal(result.status, expected, result.stderr || String(result.error));
    assert.match(result.stdout, /XCODEBUILD_INVOKED/);
  });
}

test('CI app-only mode delegates unit tests to the required independent job', () => {
  const result = spawnSync(shell, ['-c',
    'uname() { echo x86_64; }; ruby() { echo "{}"; }; swift() { echo UNEXPECTED_UNIT_TEST; return 9; }; xcodebuild() { echo XCODEBUILD_INVOKED; }; set -- --app-only; . scripts/ipados/check.sh',
    'scripts/ipados/check.sh'], {encoding: 'utf8'});
  assert.equal(result.status, 0, result.stderr || String(result.error));
  assert.match(result.stdout, /XCODEBUILD_INVOKED/);
  assert.doesNotMatch(result.stdout, /UNEXPECTED_UNIT_TEST/);
});
