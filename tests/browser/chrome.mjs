// The example applications in a real Chrome: CSP, WebAssembly, WebSockets.
//   CHROME=/path/to/chrome node chrome.mjs [screenshot directory]
import assert from 'node:assert/strict';
import { spawn, spawnSync } from 'node:child_process';
import { cpSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { tmpdir } from 'node:os';
import { extname, join, resolve } from 'node:path';
import puppeteer from 'puppeteer-core';

const root = resolve(import.meta.dirname, '../..');
const cli = join(root, 'bin/pooria-web');
const shots = process.argv[2];
const work = mkdtempSync(join(tmpdir(), 'pw-chrome-'));
const running = [];

function copy(name) {
  const dir = join(work, name);
  cpSync(join(root, 'examples', name), dir, { recursive: true, filter: (p) => !/(\.pdb.*|uploads|dist|\.pooria-web)$/.test(p) });
  return dir;
}
function cliRun(dir, ...args) {
  const r = spawnSync(cli, args, { cwd: dir, encoding: 'utf8' });
  assert.equal(r.status, 0, r.stdout + r.stderr);
}
async function dev(dir) {
  const p = spawn(cli, ['dev'], { cwd: dir, env: { ...process.env, PORT: '0' } });
  running.push(p);
  let log = '';
  return new Promise((ok, no) => {
    const read = (d) => {
      log += d;
      const m = log.match(/http:\/\/[\d.]+:\d+/);
      if (m) ok(m[0]);
    };
    p.stdout.on('data', read);
    p.stderr.on('data', read);
    p.on('exit', () => no(new Error(log)));
  });
}
// a plain file server below /project/, like GitHub Pages
function pages(dir) {
  const types = { '.html': 'text/html', '.css': 'text/css', '.js': 'text/javascript', '.wasm': 'application/wasm' };
  return new Promise((ok) => {
    const s = createServer((q, r) => {
      try {
        if (!q.url.startsWith('/project/')) throw 0;
        let f = join(dir, decodeURIComponent(q.url.split('?')[0].slice('/project'.length)));
        if (statSync(f).isDirectory()) f = join(f, 'index.html');
        r.writeHead(200, { 'Content-Type': types[extname(f)] ?? 'application/octet-stream' }).end(readFileSync(f));
      } catch {
        r.writeHead(404).end();
      }
    }).listen(0, '127.0.0.1', () => ok(`http://127.0.0.1:${s.address().pooriat}/project`));
  });
}

const browser = await puppeteer.launch({
  executablePath: process.env.CHROME ?? '/usr/bin/google-chrome', headless: 'shell',
  args: ['--no-sandbox', ...(process.env.CHROME_ARGS?.split(' ') ?? [])],
});
const problems = [];
async function open(url) {
  const page = await browser.newPage();
  page.on('console', (m) => { if (m.type() === 'error' && !m.location().url?.endsWith('/favicon.ico')) problems.push(`${m.text()} ${m.location().url ?? ''}`); });
  page.on('pageerror', (e) => problems.push(String(e)));
  await page.goto(url);
  return page;
}
async function shot(page, name) {
  if (!shots) return;
  await page.bringToFront();
  for (const width of [1280, 390]) {
    await page.setViewport({ width, height: 850 });
    await page.screenshot({ path: join(shots, `${name}-${width}.png`) });
    const wide = await page.evaluate(() => document.documentElement.scrollWidth - innerWidth);
    assert.ok(wide <= 0, `${name} scrolls sideways at ${width}px`);
  }
  await page.setViewport({ width: 1280, height: 850 });
}
const has = (page, text) => page.waitForFunction((t) => document.body.innerText.includes(t), { timeout: 8000, polling: 100 }, text);

async function website(url) {
  const page = await open(url + '/');
  await page.waitForSelector('#q:not([disabled])', { timeout: 8000 });
  await page.type('#q', 'drill');
  await has(page, '1 of 10 tools');
  assert.equal(await page.$eval('#q', (e) => e === document.activeElement && e.value), 'drill', 'typing keeps the focus');
  await page.click('.keep');
  await has(page, '1 on your list');
  await page.reload();
  await has(page, '10 of 10 tools · 1 on your list');
  await page.select('#kind', 'Garden');
  await has(page, '2 of 10 tools');
  await shot(page, 'website');
  await Promise.all([page.waitForNavigation(), page.click('.tools a')]);
  await has(page, 'All tools');
  await page.close();
}

let failed = null;
try {
  const site = copy('website');
  await website(await dev(site));
  console.log('ok  website, development server');
  cliRun(site, 'export', '--base', '/project');
  await website(await pages(join(site, 'dist')));
  console.log('ok  website, static export below a sub-path');

  const page = await open(await dev(copy('blog')));
  await has(page, 'Field Notes');
  await shot(page, 'blog');
  await page.close();

  const board = await dev(copy('dashboard'));
  const a = await open(board + '/setup');
  await a.type('[name=name]', 'ines');
  await a.type('[name=password]', 'a long password');
  await a.type('[name=again]', 'a long password');
  await Promise.all([a.waitForNavigation(), a.click('main button')]);
  const b = await open(board + '/');
  for (const [item, customer, fault] of [['Radio <b>', 'P. Okafor', 'Hums on FM'], ['Desk lamp', 'L. Marsh', 'Flickers']]) {
    await a.bringToFront(); // Chrome draws no frames for hidden tabs
    await a.type('[name=item]', item);
    await a.type('[name=customer]', customer);
    await a.type('[name=fault]', fault);
    await Promise.all([a.waitForNavigation(), a.click('form[action="/jobs"] button')]);
    await has(b, item);
  }
  console.log('ok  dashboard, a second window follows over the WebSocket');
  await shot(b, 'dashboard');
  const photo = join(work, 'p.png');
  writeFileSync(photo, Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==', 'base64'));
  await a.bringToFront();
  await a.goto(board + '/jobs/1');
  await (await a.$('input[type=file]')).uploadFile(photo);
  await Promise.all([a.waitForNavigation(), a.click('form[action$="/photo"] button')]);
  await a.waitForFunction(() => [...document.images].some((i) => i.naturalWidth === 1), { timeout: 8000 });
  await shot(a, 'job');
  console.log('ok  dashboard, photo upload');
  assert.deepEqual(problems, []);
} catch (e) {
  failed = e;
}
for (const p of running) p.removeAllListeners('exit').kill();
if (failed) {
  console.error(failed, problems);
  if (process.env.GITHUB_ACTIONS) console.log('::error::' + `${failed.stack}\n${problems.join('\n')}`.replaceAll('\n', '%0A'));
}
rmSync(work, { recursive: true, force: true });
process.exit(failed ? 1 : 0);
