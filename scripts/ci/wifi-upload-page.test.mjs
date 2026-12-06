import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import vm from 'node:vm';

// 执行应用实际发送的脚本；模拟浏览器事件与 HTTP 响应，不把它计为真实局域网验收。
const source = readFileSync(new URL('../../ios/Sources/LocalTransfer/WiFiUploadServer.swift', import.meta.url), 'utf8');
const script = source.match(/<script>([\s\S]*?)<\/script>/)[1];
function page(token = 'a'.repeat(64)) {
  const elements = Object.fromEntries(['file','send','cancel','status','progress','queue'].map(name => [name, {
    files: [], disabled: name === 'send', hidden: name === 'cancel', value: '', textContent: '', children: [],
    replaceChildren() { this.children = []; }, append(item) { this.children.push(item); }
  }]));
  const requests = [];
  class Request {
    upload = {}; headers = {}; status = 0; responseText = '';
    constructor() { requests.push(this); }
    open(method, path) { this.method = method; this.path = path; }
    setRequestHeader(name, value) { this.headers[name] = value; }
    send(file) { this.file = file; }
    abort() { this.onabort(); }
    respond(status, text = '') { this.status = status; this.responseText = text; this.onload(); }
  }
  const context = {document: {querySelector: name => elements[name.slice(1)], createElement: () => ({textContent: ''})},
    location: {hash: '#' + token, pathname: '/'}, history: {replaceState() {}}, TextEncoder, XMLHttpRequest: Request};
  vm.runInNewContext(script, context);
  return {...elements, requests, select(files) { elements.file.files = files; elements.file.onchange(); }};
}
const file = (name, size = 100) => ({name, size});

test('batch uploads are sequential and preserve completion status for each file', () => {
  const ui = page(); ui.select([file('课程.pdf'), file('Network.xnotebook')]); ui.send.onclick();
  assert.equal(ui.requests.length, 1); assert.ok(ui.file.disabled); assert.equal(ui.cancel.hidden, false);
  assert.equal(ui.requests[0].headers['X-Filename'], encodeURIComponent('课程.pdf'));
  ui.requests[0].upload.onprogress({lengthComputable: true, loaded: 25, total: 100}); assert.equal(ui.progress.value, 25);
  ui.requests[0].respond(201); assert.equal(ui.requests.length, 2);
  assert.match(ui.queue.children[0].textContent, /Received/);
  ui.requests[1].respond(201); assert.match(ui.status.textContent, /All received/);
  assert.ok(ui.queue.children.every(row => row.textContent.includes('Received')));
  assert.equal(ui.file.disabled, false); assert.ok(ui.cancel.hidden); assert.ok(ui.send.disabled);
});
test('cancel keeps received files, stops the queue and ignores late callbacks', () => {
  const ui = page(); ui.select([file('one.pdf'), file('two.pdf'), file('three.pdf')]); ui.send.onclick();
  ui.requests[0].respond(201); ui.cancel.onclick();
  assert.match(ui.queue.children[0].textContent, /Received/);
  assert.match(ui.queue.children[1].textContent, /Not confirmed/);
  assert.match(ui.queue.children[2].textContent, /Not sent/);
  assert.match(ui.status.textContent, /Check the iPad inbox/);
  ui.requests[1].respond(201); assert.equal(ui.requests.length, 2);
});
test('HTTP errors and timeouts stop without silently retrying', () => {
  for (const reason of ['status','timeout','network']) {
    const ui = page(); ui.select([file('one.pdf'), file('two.pdf')]); ui.send.onclick();
    if (reason === 'status') ui.requests[0].respond(413, 'Inbox full');
    else if (reason === 'timeout') ui.requests[0].ontimeout(); else ui.requests[0].onerror();
    assert.equal(ui.requests.length, 1); assert.match(ui.queue.children[1].textContent, /Not sent/);
    assert.ok(ui.send.disabled); assert.equal(ui.file.disabled, false);
    if (reason === 'status') assert.match(ui.status.textContent, /Inbox full/);
  }
});
test('validation rejects missing tokens, unsupported names and oversized batches before sending', () => {
  const badToken = page('bad'); badToken.select([file('note.pdf')]); badToken.send.onclick(); assert.equal(badToken.requests.length, 0);
  const invalid = [[], [file('file.exe')], [file('../outside.pdf')], [file('a\u0000.pdf')], [file('课程'.repeat(34)+'.pdf')],
    [file('empty.pdf',0)], [file('large.pdf',1073741825)], Array.from({length:11},()=>file('note.pdf')),
    [file('one.pdf',1073741824),file('two.pdf',1073741824),file('three.pdf',1)]];
  for (const files of invalid) { const ui = page(); ui.select(files); ui.send.onclick(); assert.equal(ui.requests.length, 0); }
});
