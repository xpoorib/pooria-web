# POORIA Web

The full-stack web framework for [POORIA](https://github.com/xpoorib/pooria-language).
Routes, pages, forms, data access and browser interaction are all written in
POORIA, and one program, `pooria-web`, develops, builds and serves them.

```pooria
use WebApp.
use Html.

let app be WebApp.create({}).

WebApp.get(app, "/hello/:name", function(c as Context) as Any
  return Html.document("Hello", [], [Html.h1({}, ["Hello, " + WebApp.param(c, "name")])]).
end).

WebApp.get(app, "/api/time", function(c as Context) as Any
  return {"ok": true}.
end).

WebApp.run(app).
```

Text is escaped, cookies are `HttpOnly`, `Secure` and `SameSite`, forms need a
CSRF token, and requests have size and time limits, without any configuration.

## Install

Download an archive for Linux (x86-64, arm64) or macOS (arm64) from the
[releases](https://github.com/xpoorib/pooria-web/releases), unpack it and put
its `bin/` on your `PATH`. Or build from source with a C compiler, make, git
and Python 3:

```
git clone https://github.com/xpoorib/pooria-web && cd pooria-web
make            # bin/pooria-web
python3 -m venv .build/zig-0.13.0
.build/zig-0.13.0/bin/pip install ziglang==0.13.0
make wasm       # the browser runtime; needed only for client.pooria
```

Windows is not supported natively; use WSL.

## Start

```
pooria-web new shop && cd shop
pooria-web dev
```

Open http://127.0.0.1:8000 and edit `site.pooria`. The page reloads when you save;
style sheets are replaced without a reload, and a mistake is shown in the page
while the last working version keeps running.

- `pooria-web test`: run `*_test.pooria` files
- `pooria-web build`, then `start`: a self-contained production build
- `pooria-web export --base /repo`: static files for GitHub Pages
- `pooria-web routes`: list what the application serves

## What is included

- **Server**: routing with typed parameters, middleware, REST resources, JSON,
  static files, WebSockets with rooms, timers. (`WebApp`)
- **Pages**: components as functions, HTML templates, Markdown.
  (`Html`, `Views`, `Markdown`)
- **State**: signals, computed values and effects. (`State`)
- **Forms**: one schema renders, validates and re-fills a form, on the server
  and in the browser. (`Forms`)
- **Accounts**: scrypt passwords, sessions, signed API tokens. (`Auth`)
- **Data**: migrations and queries over PooriaDB, and stored sessions.
  (`Database`)
- **Uploads**: size limits and type detection from file content. (`Uploads`)
- **Browser programs**: POORIA running in the page on WebAssembly. (`Browser`)

Guides: [application guide](docs/guide.md), [browser programs](docs/client.md),
[deployment and GitHub Pages](docs/deployment.md), [security](docs/security.md),
[architecture](docs/architecture.md).

## Examples

- [`examples/website`](examples/website): a public site with a catalogue that
  filters in the browser; exports to static files
- [`examples/blog`](examples/blog): Markdown posts and an Atom feed; exports to
  static files
- [`examples/dashboard`](examples/dashboard): accounts, SQL, uploads and live
  updates over a WebSocket; needs a server
- [`examples/api`](examples/api): a REST API with tokens and validation; needs
  a server

Run one with `cd examples/blog && pooria-web dev`.

## Limits to know about

- **GitHub Pages serves files only.** An exported site can include browser
  programs, but not sessions, form handling, a database or WebSockets. Those
  need a machine that runs `pooria-web`.
- The server is one process with one thread. A slow handler delays every other
  request, and an application cannot be spread over several processes.
- It speaks HTTP/1.1 without TLS. In production put a TLS proxy in front.
- Request bodies are framed by `Content-Length` (chunked requests get 501);
  responses always carry an exact length. There are no range requests.
  Which HTTP, routing, session and WebSocket capabilities are implemented
  and tested — and which upstream repository provides what — is spelled out
  in [docs/architecture.md](docs/architecture.md).
- PooriaDB calls itself experimental: one process per file, and durability
  after power loss is not established. Keep backups.
- This is version 0.1. APIs may change before 1.0.

## Development

```
make test           # unit and end-to-end tests
make test-asan      # the same under AddressSanitizer and UBSan
make test-browser   # the browser runtime on jsdom
make test-chrome    # the examples in Chrome (CHROME=/path/to/chrome)
```
