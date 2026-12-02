import {readFileSync, appendFileSync} from 'node:fs';
import {execFileSync} from 'node:child_process';
import {pathToFileURL} from 'node:url';

export function selectChecks(paths, {full = false, milestone = false} = {}) {
  const infrastructure = paths.some(p => /^(\.github\/|scripts\/|gradle\/|[^/]*\.gradle\.kts$|gradle\.properties$|gradlew)/.test(p));
  const shared = paths.some(p => /^(shared\/|probes\/|compatibility-tests\/|app\/)/.test(p));
  const apple = paths.some(p => p.startsWith('ios/'));
  const code = infrastructure || shared || apple;
  const all = milestone || (full && code) || infrastructure || shared;
  // Android 功能冻结；只在格式输入变化或阶段验收时运行独立格式对照。
  const reference = paths.some(p => /^(shared\/|compatibility-tests\/|app\/|probes\/kmp\/|gradle\/|[^/]*\.gradle\.kts$|gradle\.properties$|ios\/Sources\/(NoteArchive|DocumentStore|LocalStorage)\/|scripts\/ci\/|\.github\/workflows\/ipados\.yml$|scripts\/ipados\/(prepare-format-probe\.rb|check-format-roundtrip\.sh|check-shared-ios\.sh|check-shared-core\.sh|check-document-store\.sh)$)/.test(p));
  return {android: milestone || reference, kmp: all || apple, ios: all || apple,
    mode: milestone ? 'milestone' : full ? 'full' : 'development'};
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const event = JSON.parse(readFileSync(process.env.GITHUB_EVENT_PATH, 'utf8'));
  const name = process.env.GITHUB_EVENT_NAME;
  let paths = [];
  let full = false;
  const milestone = name === 'workflow_dispatch' && event.inputs?.suite === 'milestone';
  if (name === 'workflow_dispatch') { paths = ['compatibility-tests/fixtures/manifest.json']; full = true; }
  else {
    const head = event.pull_request?.head.sha || event.after;
    const base = event.pull_request?.base.sha || event.before;
    if (!base || /^0+$/.test(base)) paths = ['compatibility-tests/fixtures/manifest.json'];
    else paths = execFileSync('git', ['diff', '--name-only', `${base}...${head}`], {encoding:'utf8'}).trim().split('\n').filter(Boolean);
    full = name === 'pull_request' ? !event.pull_request.draft : process.env.GITHUB_REF === 'refs/heads/master';
  }
  const selected = selectChecks(paths, {full,milestone});
  const scenarios = [{runtime:'26.0', name:'en-light-portrait', language:'en', appearance:'light', orientation:'portrait'}];
  if (milestone) {
    // 先取得另一运行时的诊断证据；四种场景全部保留，日常主环境仍为 26.0。
    scenarios.unshift({runtime:'18.5',name:'en-dark-landscape',language:'en',appearance:'dark',orientation:'landscape'});
    scenarios.push(
      {runtime:'26.0',name:'zh-dark-landscape',language:'zh-Hans',appearance:'dark',orientation:'landscape'},
      {runtime:'18.5',name:'zh-light-portrait',language:'zh-Hans',appearance:'light',orientation:'portrait'});
  }
  for (const [key,value] of Object.entries({...selected,matrix:JSON.stringify({include:scenarios}),retention:milestone?30:7})) {
    appendFileSync(process.env.GITHUB_OUTPUT, `${key}=${value}\n`);
  }
  console.log(JSON.stringify({paths,...selected,scenarios},null,2));
}
