// POORIA Web browser host. It loads the WebAssembly VM and a compiled client
// program, applies the element trees the program renders, and queues events
// for it. It contains no application logic.
const enc = new TextEncoder();
const dec = new TextDecoder();
const SVG = 'http://www.w3.org/2000/svg';

export async function start({ program, wasm, window = globalThis.window, onError, base = '' }) {
  const document = window.document;
  const queue = [];
  const sockets = new Map();
  const timers = new Map();
  let running = false;
  let stopped = false;
  let result = new Uint8Array(0);
  let vm;

  const report = onError || ((message) => console.error('POORIA: ' + message));
  const bytes = (ptr, n) => new Uint8Array(vm.memory.buffer, ptr, n);
  const text = (ptr, n) => dec.decode(bytes(ptr, n));
  const cstr = (ptr) => {
    const all = new Uint8Array(vm.memory.buffer, ptr);
    return dec.decode(all.subarray(0, all.indexOf(0)));
  };

  // ---- running the program -------------------------------------------------
  function pump() {
    if (running || stopped || !vm) return;
    running = true;
    try {
      while (queue.length) {
        const error = vm.pw_pump();
        if (error) { stopped = true; report(cstr(error)); return; }
      }
    } catch (e) {
      stopped = true;
      report('the runtime stopped: ' + e.message);
    } finally {
      running = false;
    }
  }
  function post(event) { queue.push(JSON.stringify(event)); pump(); }

  // ---- applying trees ----------------------------------------------------------
  // A tree is text, or [tag, attributes, handlers, children, key, raw].
  function merge(kids) {
    const out = [];
    for (const k of kids) {
      if (typeof k === 'string' && typeof out[out.length - 1] === 'string') out[out.length - 1] += k;
      else if (k !== '') out.push(k);
    }
    return out;
  }
  function listen(el, type) {
    el.addEventListener(type, (e) => {
      const id = el.pwOn && el.pwOn[type];
      if (id === undefined) return;
      if (type === 'click' && el.tagName === 'A') {
        if (e.button || e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return;
        e.preventDefault();
      }
      if (type === 'submit') e.preventDefault();
      const t = e.target || el;
      const info = { type, name: t.name || '', value: typeof t.value === 'string' ? t.value : '',
        checked: !!t.checked, key: e.key || '', data: { ...el.dataset } };
      const form = type === 'submit' ? el : t.form;
      if (form) {
        info.form = {};
        for (const [k, v] of new window.FormData(form)) if (typeof v === 'string') info.form[k] = v;
      }
      post({ kind: 'dom', handler: id, event: info });
    });
  }
  function apply(el, [, attrs, on, kids, , raw]) {
    for (const { name } of [...el.attributes]) if (!(name in attrs)) el.removeAttribute(name);
    for (const name in attrs) {
      if (/^on/i.test(name)) continue;
      if (el.getAttribute(name) !== attrs[name]) el.setAttribute(name, attrs[name]);
    }
    el.pwSeen ||= new Set();
    for (const type in on) if (!el.pwSeen.has(type)) { el.pwSeen.add(type); listen(el, type); }
    el.pwOn = on;
    if (raw) {
      if (el.pwRaw !== raw) { if (el.innerHTML !== raw) el.innerHTML = raw; el.pwRaw = raw; }
    } else {
      el.pwRaw = undefined;
      children(el, kids);
    }
    // live properties drift from their attributes once the user interacts
    if ('checked' in el && el.type !== undefined && (el.type === 'checkbox' || el.type === 'radio')) el.checked = 'checked' in attrs;
    if (el.tagName === 'INPUT' && 'value' in attrs && el.value !== attrs.value) el.value = attrs.value;
    if (el.tagName === 'TEXTAREA' && typeof kids[0] === 'string') {
      const v = kids.join('').replace(/^\n/, '');
      if (el.value !== v) el.value = v;
    }
    if (el.tagName === 'OPTION') el.selected = 'selected' in attrs;
  }
  function children(parent, list) {
    const kids = merge(list);
    const old = [...parent.childNodes];
    const keyed = new Map();
    for (const n of old) if (n.pwKey) keyed.set(n.pwKey, n);
    const free = old.filter((n) => !n.pwKey);
    const used = new Set();
    let at = parent.firstChild;
    for (const kid of kids) {
      const isText = typeof kid === 'string';
      const key = isText ? '' : kid[4];
      let node = null;
      if (key) {
        node = keyed.get(key);
        if (node && (used.has(node) || node.localName !== kid[0])) node = null;
      }
      if (!node) {
        // reuse the next node only when it is the same kind of thing
        while (free.length && used.has(free[0])) free.shift();
        const next = free[0];
        if (next && (isText ? next.nodeType === 3 : next.nodeType === 1 && next.localName === kid[0])) node = free.shift();
      }
      if (!node) {
        node = isText ? document.createTextNode(kid)
          : kid[0] === 'svg' || (parent.namespaceURI === SVG && parent.localName !== 'foreignObject')
            ? document.createElementNS(SVG, kid[0]) : document.createElement(kid[0]);
      }
      used.add(node);
      if (key) node.pwKey = key;
      if (isText) { if (node.data !== kid) node.data = kid; } else apply(node, kid);
      if (node === at) at = at.nextSibling;
      else parent.insertBefore(node, at);
    }
    for (const n of old) if (!used.has(n)) n.remove();
  }

  const find = (selector) => {
    const el = document.querySelector(selector);
    if (!el) throw new Error('no element matches ' + selector);
    return el;
  };
  const place = () => {
    const full = window.location.pathname;
    const path = base && (full === base || full.startsWith(base + '/')) ? full.slice(base.length) || '/' : full;
    return { path, query: window.location.search.slice(1), hash: window.location.hash.slice(1) };
  };

  // ---- what the program may ask for ------------------------------------------------
  const ops = {
    event: () => queue.shift() || '',
    error: (a) => { report(a); return ''; },
    render: (a) => { const { at, tree } = JSON.parse(a); children(find(at), tree); return ''; },
    islands: () => JSON.stringify([...document.querySelectorAll('[data-pw-island]')].map((el, i) => {
      el.dataset.pwId = String(i);
      return { at: `[data-pw-id="${i}"]`, name: el.dataset.pwIsland, props: JSON.parse(el.dataset.pwProps || '{}') };
    })),
    page_data: (id) => { const el = document.getElementById(id); return el ? el.textContent : 'null'; },
    title: (a) => { document.title = a; return ''; },
    focus: (a) => { find(a).focus(); return ''; },
    value: (a) => String(find(a).value ?? ''),
    base: () => base,
    location: () => JSON.stringify(place()),
    go: (a) => { window.history.pushState(null, '', a); return ''; },
    visit: (a) => { window.location.assign(a); return ''; },
    store_get: (a) => { try { return JSON.stringify(window.localStorage.getItem(a)); } catch { return 'null'; } },
    store_set: (a) => {
      const [k, v] = JSON.parse(a);
      try { if (v === null) window.localStorage.removeItem(k); else window.localStorage.setItem(k, v); } catch { return 'false'; }
      return 'true';
    },
    timer: (a) => {
      const { id, ms, repeat } = JSON.parse(a);
      const fire = () => { if (!repeat) timers.delete(id); post({ kind: 'timer', id }); };
      timers.set(id, repeat ? setInterval(fire, ms) : setTimeout(fire, ms));
      return '';
    },
    timer_stop: (a) => { clearTimeout(timers.get(+a)); clearInterval(timers.get(+a)); timers.delete(+a); return ''; },
    fetch: (a) => {
      const { id, url, method, headers, body } = JSON.parse(a);
      const init = { method, headers, credentials: 'same-origin' };
      if (body !== null) init.body = body;
      window.fetch(new URL(url, document.baseURI), init)
        .then(async (r) => post({ kind: 'fetch', id, status: r.status, body: await r.text() }))
        .catch((e) => post({ kind: 'fetch', id, status: 0, body: String(e.message) }));
      return '';
    },
    socket: (a) => {
      const { id, url } = JSON.parse(a);
      const u = new URL(url, document.baseURI);
      u.protocol = u.protocol.replace('http', 'ws');
      const ws = new window.WebSocket(u.href);
      sockets.set(id, ws);
      ws.onopen = () => post({ kind: 'socket', id, what: 'open', text: '' });
      ws.onmessage = (e) => { if (typeof e.data === 'string') post({ kind: 'socket', id, what: 'message', text: e.data }); };
      ws.onclose = () => { sockets.delete(id); post({ kind: 'socket', id, what: 'close', text: '' }); };
      return '';
    },
    socket_send: (a) => {
      const [id, message] = JSON.parse(a);
      const ws = sockets.get(id);
      if (!ws || ws.readyState !== 1) return 'false';
      ws.send(message);
      return 'true';
    },
    socket_close: (a) => { const ws = sockets.get(+a); if (ws) ws.close(); return ''; },
  };

  // ---- WebAssembly imports --------------------------------------------------------------
  const lines = ['', '', ''];
  const wasi = {
    fd_write(fd, iov, n, out) {
      const view = new DataView(vm.memory.buffer);
      let total = 0;
      let s = '';
      for (let i = 0; i < n; i++) {
        const len = view.getUint32(iov + i * 8 + 4, true);
        s += text(view.getUint32(iov + i * 8, true), len);
        total += len;
      }
      view.setUint32(out, total, true);
      const parts = ((lines[fd] || '') + s).split('\n');
      lines[fd] = parts.pop();
      for (const line of parts) (fd === 2 ? console.error : console.log)(line);
      return 0;
    },
    clock_time_get(id, _precision, out) {
      const ms = id === 0 ? Date.now() : performance.now();
      new DataView(vm.memory.buffer).setBigUint64(out, BigInt(Math.round(ms * 1e6)), true);
      return 0;
    },
    random_get(ptr, n) { for (let i = 0; i < n; i += 65536) crypto.getRandomValues(bytes(ptr + i, Math.min(65536, n - i))); return 0; },
    environ_sizes_get(count, size) {
      const view = new DataView(vm.memory.buffer);
      view.setUint32(count, 0, true);
      view.setUint32(size, 0, true);
      return 0;
    },
    environ_get: () => 0,
    fd_prestat_get: () => 8, // EBADF: no preopened directories
    fd_fdstat_get(_fd, out) { bytes(out, 24).fill(0); bytes(out, 1)[0] = 2; return 0; },
    proc_exit(code) { throw new Error('exit ' + code); },
  };
  const imports = {
    pooria_web: {
      host(op, nop, arg, narg) {
        try {
          const name = text(op, nop);
          if (!Object.hasOwn(ops, name)) throw new Error('unknown operation ' + name);
          result = enc.encode(ops[name](text(arg, narg)));
          return result.length;
        } catch (e) {
          result = enc.encode(String(e.message)).slice(0, 1024);
          return -1;
        }
      },
      take(dst, n) {
        const part = result.subarray(0, n);
        bytes(dst, part.length).set(part);
        return part.length;
      },
    },
  };

  const load = async (source) => {
    if (source instanceof Uint8Array) return source;
    const r = await window.fetch(source);
    if (!r.ok) throw new Error(`${source}: HTTP ${r.status}`);
    return new Uint8Array(await r.arrayBuffer());
  };
  const [engine, code] = await Promise.all([load(wasm), load(program)]);
  const module = await WebAssembly.compile(engine);
  imports.wasi_snapshot_preview1 = Object.fromEntries(WebAssembly.Module.imports(module)
    .filter((i) => i.module === 'wasi_snapshot_preview1')
    .map((i) => [i.name, wasi[i.name] || (() => 52 /* ENOSYS */)]));
  vm = (await WebAssembly.instantiate(module, imports)).exports;
  vm._initialize();
  const ptr = vm.pw_alloc(code.length);
  bytes(ptr, code.length).set(code);
  window.addEventListener('popstate', () => post({ kind: 'location' }));
  running = true;
  let error;
  try { error = vm.pw_start(ptr, code.length); } finally { running = false; }
  if (error) { stopped = true; report(cstr(error)); throw new Error('the client program did not start'); }
  pump();
  return { post, stop() { stopped = true; for (const ws of sockets.values()) ws.close(); for (const t of timers.values()) { clearTimeout(t); clearInterval(t); } } };
}

const tag = globalThis.document?.querySelector('script[data-program]');
if (tag) {
  start({ program: tag.dataset.program, wasm: tag.dataset.wasm, base: tag.dataset.base })
    .then(() => document.documentElement.setAttribute('data-pw-ready', ''))
    .catch((e) => console.error('POORIA Web: ' + e.message));
}
