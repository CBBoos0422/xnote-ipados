import {readFileSync, readdirSync} from 'node:fs';
import {createHash} from 'node:crypto';
import {fileURLToPath} from 'node:url';
import path from 'node:path';

const directory = fileURLToPath(new URL('../../compatibility-tests/fixtures/', import.meta.url));
const manifest = JSON.parse(readFileSync(path.join(directory, 'manifest.json'), 'utf8'));
if (manifest.schema !== 1 || !/^[a-f0-9]{40}$/.test(manifest.androidBaseline)) throw new Error('Invalid corpus provenance');
const names = new Set();
for (const fixture of manifest.fixtures) {
  if (!/^[a-z0-9-]+\.(xnote|xcanvas)$/.test(fixture.file) || names.has(fixture.file)) throw new Error('Unsafe or duplicate fixture name');
  names.add(fixture.file);
  const digest = createHash('sha256').update(readFileSync(path.join(directory, fixture.file))).digest('hex');
  if (digest !== fixture.sha256) throw new Error(`Golden hash mismatch: ${fixture.file}`);
}
const actual = readdirSync(directory).filter(name => /\.(xnote|xcanvas)$/.test(name));
if (names.size < 8 || actual.length !== names.size || actual.some(name => !names.has(name))) throw new Error('Corpus is missing fixtures or has unregistered packages');
console.log(`PASS: ${names.size} golden packages match their recorded SHA-256`);
