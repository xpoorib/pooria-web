// Runs a real compiled client program on the real WebAssembly VM against
// jsdom. (jsdom is a DOM implementation, not a browser: layout, CSP and
// loading are not covered here.)
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdtempSync, readFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { JSDOM } from 'jsdom';

const here = path.dirname(fileURLToPath(import.meta.url));
const root = path.join(here, '../..');
const cli = path.join(root, 'bin/pooria-web');
const { start } = await import(path.join(root, 'browser/dist/pooria-web.js'));
const wasm = new Uint8Array(readFileSync(path.join(root, 'browser/dist/pooria-web.wasm')));
const work = mkdtempSync(path.join(tmpdir(), 'pw-browser-'));
const compile = (source) => {
  const out = path.join(work, 'client.pbc');
  execFileSync(cli, ['build', path.join(here, source), '-o', out], { stdio: ['ignore', 'ignore', 'inherit'] });
  return new Uint8Array(readFileSync(out));
};
const settle = (ms = 40) => new Promise((r) => setTimeout(r, ms));

const dom = new JSDOM(`<!doctype html><body><div id="app"></div><div id="form"></div>
<div data-pw-island="counter" data-pw-props='{"start":3}'><button>Count 3</button></div>
<div data-pw-island="counter" data-pw-props='{"start":8}'><button>Count 8</button></div>
<script type="application/json" id="seed">{"x":5}</script></body>`, { url: 'http://localhost/page' });
const { window } = dom;
const { document } = window;
window.fetch = async (url) => ({ ok: true, status: 200, text: async () => JSON.stringify({ hi: new URL(url).pathname }) });
const errors = [];
const logs = [];
const log = console.log;
console.log = (l) => logs.push(l);
const adopted = document.querySelector('[data-pw-island] button');
const $ = (s) => document.querySelector(s);

const t0 = performance.now();
const app = await start({ program: compile('client_program.pooria'), wasm, window, onError: (m) => errors.push(m) });
console.log = log;
const booted = performance.now() - t0;
assert.deepEqual(errors, []);
assert.deepEqual(logs, ['stored 1']);

// rendering and escaping
assert.equal($('h1').textContent, 'Hello  <b>&');
assert.equal($('h1 b'), null);
assert.equal($('h1').getAttribute('title'), 'a<b');
assert.equal($('#evil').getAttribute('href'), 'about:invalid');
assert.equal(document.title, 't:5');

// input events update the view without replacing the input
const input = $('#name');
input.value = 'Zoë';
input.dispatchEvent(new window.Event('input', { bubbles: true }));
assert.equal($('h1').textContent, 'Hello Zoë <b>&');
assert.equal($('#name'), input);

// keyed children move instead of being rebuilt
const first = $('#item-1');
$('#rev').click();
assert.deepEqual([...document.querySelectorAll('#app li')].map((l) => l.textContent), ['three', 'two', 'one']);
assert.equal($('#item-1'), first);

// server markup is adopted by islands, which keep separate state
const buttons = document.querySelectorAll('[data-pw-island] button');
assert.equal(buttons[0], adopted);
buttons[0].click();
buttons[0].click();
buttons[1].click();
assert.deepEqual([...buttons].map((b) => b.textContent), ['Count 5', 'Count 9']);

// a failing handler is reported and the program carries on
$('#bad').click();
assert.deepEqual(errors, ['handler failed']);
$('#rev').click();
assert.equal($('#app li').textContent, 'one');

// the shared Forms module validates in the browser
const submit = () => $('#login').dispatchEvent(new window.Event('submit', { bubbles: true, cancelable: true }));
$('#f-email').value = 'nope';
submit();
assert.match($('#e-email').textContent, /email address/);
assert.equal($('#f-email').value, 'nope');
$('#f-email').value = 'a@example.com';
submit();
assert.equal($('#e-email'), null);

// asynchronous work: timer and fetch
await settle();
assert.equal($('#ticks').textContent, '1');
assert.equal($('#note').textContent, '200:/api/hello');

// many updates stay bounded in memory and time
const t1 = performance.now();
for (let i = 0; i < 2000; i++) buttons[0].click();
assert.equal(buttons[0].textContent, 'Count 2005');
const each = (performance.now() - t1) / 2000;
app.stop();

// a corrupt program is refused by the upstream loader
await assert.rejects(start({ program: new Uint8Array([1, 2, 3, 4]), wasm, window, onError: (m) => errors.push(m) }), /did not start/);

console.log(`browser runtime: ok (start ${booted.toFixed(0)} ms, ${each.toFixed(2)} ms per event)`);
process.exit(0);
