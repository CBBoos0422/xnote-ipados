import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {uiSuites, validateUISuites} from './ui-suites.mjs';

test('UI sharding retains every test class and unique screenshot', () => {
  validateUISuites();
  const screenshots = Object.values(uiSuites).flatMap(suite => suite.screenshots);
  assert.equal(new Set(screenshots).size, screenshots.length);
  assert.deepEqual(uiSuites.interaction.tests, ['PagedInkTests', 'WorkspaceTests']);
  assert.deepEqual(uiSuites.files.tests, ['LibraryManagementTests']);
});
test('the workflow runs every UI suite against a successfully built test application', () => {
  const workflow = readFileSync(new URL('../../.github/workflows/ipados.yml', import.meta.url), 'utf8');
  for (const name of Object.keys(uiSuites)) {
    const step = workflow.split('      - name: ').find(step => step.includes(`' ${name} 2>&1`));
    assert.ok(step, `missing ${name}`);
    assert.ok(step.includes("steps.ui_build.outcome == 'success'"), `${name} must require the test build`);
    assert.equal((workflow.match(new RegExp(`' ${name} 2>&1`, 'g')) ?? []).length, 1);
  }
});
