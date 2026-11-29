import {readFileSync, readdirSync} from 'node:fs';
import {createHash} from 'node:crypto';
import {fileURLToPath} from 'node:url';
import path from 'node:path';
import {inflateSync} from 'node:zlib';

function crc32(bytes) {
  let value = 0xffffffff;
  for (const byte of bytes) {
    value ^= byte;
    for (let bit = 0; bit < 8; bit++) value = (value >>> 1) ^ ((value & 1) ? 0xedb88320 : 0);
  }
  return (value ^ 0xffffffff) >>> 0;
}

// 只检查本目录规范化的 STORED 测试包；不是应用的 ZIP 解码实现。
function checkAssets(bytes) {
  let offset = 0;
  while (bytes.readUInt32LE(offset) === 0x04034b50) {
    if (bytes.readUInt16LE(offset + 8) !== 0) throw new Error('Expected canonical STORED fixture');
    const size = bytes.readUInt32LE(offset + 18), nameSize = bytes.readUInt16LE(offset + 26), extra = bytes.readUInt16LE(offset + 28);
    const name = bytes.toString('utf8', offset + 30, offset + 30 + nameSize);
    const start = offset + 30 + nameSize + extra, payload = bytes.subarray(start, start + size);
    if (payload.length !== size || crc32(payload) !== bytes.readUInt32LE(offset + 14)) throw new Error(`Invalid ZIP payload: ${name}`);
    if (name.endsWith('.png')) {
      if (payload.subarray(0, 8).toString('hex') !== '89504e470d0a1a0a') throw new Error('Invalid PNG signature');
      const imageData = [];
      for (let i = 8; i < payload.length;) {
        const length = payload.readUInt32BE(i), end = i + 8 + length;
        if (crc32(payload.subarray(i + 4, end)) !== payload.readUInt32BE(end)) throw new Error(`Invalid PNG chunk CRC: ${name}`);
        if (payload.toString('ascii', i + 4, i + 8) === 'IDAT') imageData.push(payload.subarray(i + 8, end));
        i = end + 4;
      }
      if (!inflateSync(Buffer.concat(imageData)).length) throw new Error('Empty PNG data');
    }
    offset = start + size;
  }
}

const directory = fileURLToPath(new URL('../../compatibility-tests/fixtures/', import.meta.url));
const manifest = JSON.parse(readFileSync(path.join(directory, 'manifest.json'), 'utf8'));
if (manifest.schema !== 1 || !/^[a-f0-9]{40}$/.test(manifest.androidBaseline)) throw new Error('Invalid corpus provenance');
const names = new Set();
for (const fixture of manifest.fixtures) {
  if (!/^[a-z0-9-]+\.(xnote|xcanvas)$/.test(fixture.file) || names.has(fixture.file)) throw new Error('Unsafe or duplicate fixture name');
  names.add(fixture.file);
  const bytes = readFileSync(path.join(directory, fixture.file));
  const digest = createHash('sha256').update(bytes).digest('hex');
  if (digest !== fixture.sha256) throw new Error(`Golden hash mismatch: ${fixture.file}`);
  checkAssets(bytes);
}
const actual = readdirSync(directory).filter(name => /\.(xnote|xcanvas)$/.test(name));
if (names.size < 8 || actual.length !== names.size || actual.some(name => !names.has(name))) throw new Error('Corpus is missing fixtures or has unregistered packages');
console.log(`PASS: ${names.size} golden packages match their recorded SHA-256`);
