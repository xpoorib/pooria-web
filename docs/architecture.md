# Architecture

## What is reused, what is new

`tools/versions.env` pins three repositories. The build fetches them and
compiles their source unmodified.

- **pooria-language**: compiler, bytecode, virtual machine, standard library
  (JSON, Files, Time, Encoding, HTTP client and more), test runner, package
  commands.
- **pooria-db** and the SQL binding of **pooria-framework**.

`pooria-web` is that toolchain with more modules built in, so all commands of
`por`, including installing packages from POORIA Hub, work as they do there.
Desktop features stay in pooria-framework.

New here, and why:

- `runtime/pw_http.c`: the core `Web` module handles one connection at a time and
  has no keep-alive or WebSockets. This is a `poll` loop with strict parsing.
- `runtime/pw_crypto.c`: SHA, HMAC, scrypt and random tokens, checked against
  Python's `hashlib` in `tests/run.py`.
- `runtime/pw_sys.c`: starting processes, watching files, safe file lookup.
- `framework/*.pooria`: everything that is a decision rather than a mechanism, such
  as routing, cookies, sessions, CSRF, forms and escaping, is POORIA code.
- `cli/Cli.pooria`: the command line, also in POORIA.
- `browser/`: the same VM as a WebAssembly module, and its JavaScript host.

## A request

C reads and checks the framing, then hands over a map. `WebApp` builds a
`Context`, runs the middleware around the route, turns the result into a
response, adds cookies and headers, and passes it back to be written. One
request is handled at a time; reading and writing do not block each other.

## The browser

`pooria-web.wasm` has the bytecode loader, verifier and VM, without the compiler.
The page fetches `client.pbc`, built from `client.pooria`, and the program's views
return trees. `pooria-web.js` applies a tree to the page and queues events for the
program. It is the same file for every application and has no application logic.

## Development and export

`pooria-web dev` owns the listening socket and gives it to the application, so a
restart does not refuse connections. It compiles first, and replaces the running
application only if that succeeds. `export` starts the application in a mode where
`WebApp.run` calls its own routes and writes the results.

## Responsibility boundary

Four repositories meet in one binary. The boundary is enforced by the build,
not by convention:

| Repository | What `pooria-web` takes from it | What it does **not** provide here |
|---|---|---|
| **pooria-language** (pinned in `tools/versions.env`) | Compiler, bytecode verifier, VM, standard library (`Strings`, `JSON`, `Files`, the HTTP *client*, ...), and the pass-through `por` commands (`run`, `check`, `test`, `fmt`, compiler `build FILE -o OUT`). Compiled unmodified. | No server, routing, sessions or web policy. |
| **pooria-db** (pinned) | The PooriaDB SQL engine sources in `src/database`, compiled unmodified. | No web layer; SQL policy (migrations, sessions table) lives in `framework/Database.pooria` here. |
| **pooria-framework** (pinned) | Only the SQL binding: `framework/PooriaDB.pooria`, `framework/PooriaDBNative.pooria` and `runtime/pf_pooriadb.c`. | Its desktop modules (`Framework`, its `Auth`, `Store`, `Config`, `Resources`, ...) are **not** embedded. `pooria-web`'s own `Auth.pooria` (scrypt passwords, sessions, bearer tokens) is the web-shaped counterpart and is what ships. |
| **pooria-api** | Nothing. It is a separate ecosystem repository with its own language fork, standard library (`Web`, `App`, SQLite) and server stack. It is not fetched, pinned or linked by this build. | Pooria-web applications use `WebApp` from this repository, not pooria-api's `App`/`Web` modules; the two stacks are alternatives, and a binary contains only one of them. Share POORIA source files between applications, not runtime layers. |
| **pooria-web** (this repository) | Everything web-shaped: the `pw_http` transport, `pw_crypto`, `pw_sys`, the `WebApp`/`Router`/`Html`/`Views`/`Markdown`/`Forms`/`Auth`/`State`/`Uploads`/`Database` modules, the `new`/`dev`/`build`/`start`/`export`/`routes`/`doctor` commands, the browser runtime, and the HTTP integration tests in `tests/run.py`. | No compiler or SQL engine of its own. |

Rules that keep the boundary where it is drawn:

- Policy that can be written in POORIA is written in POORIA
  (`framework/*.pooria`). C is used only for primitives the language lacks:
  sockets and framing, cryptography, processes and file fingerprints.
- Upstream code is compiled unmodified. The seams are in this repository's
  build: the Makefile stages modules as `.por` for the pinned upstream
  embedder (module names are unchanged), rewrites the one PooriaDB import,
  and `pw_main.c` routes compiler `build -o` around the web `build`
  command.
- A capability is documented as supported only when `tests/run.py` exercises
  it over a real socket (or a `*_test.pooria` unit test exercises the pure
  part). The matrix below is the current result of that audit.

## Capability matrix

Implemented and tested:

- **HTTP/1.1 server** (`runtime/pw_http.c`): one `poll` loop, keep-alive
  (HTTP/1.1, and HTTP/1.0 with `Connection: keep-alive`), pipelining, `HEAD`,
  `Expect: 100-continue`, strict framing (duplicate `Host`/`Content-Length`,
  folded or space-before-colon headers, bare LF and `Transfer-Encoding` are
  refused; see docs/security.md). At most 512 connections; header, body,
  message and time limits from `WebApp.create` options.
- **Routing**: literal, `:param`, `:param<int>` and trailing `*rest`
  segments, most-specific-wins, 405 with `Allow`, automatic `HEAD` and
  `OPTIONS`, named routes with `url_for`, REST `resource` routes.
- **Middleware**: application-wide layers (including 404s and WebSocket
  admission) and per-route `guarded` layers, around `next()`. Built in:
  `request_log`, `rate_limit`, `cors`, `Auth.required`, `Auth.token_required`.
- **Request/response objects**: `Context` (params, query, headers, cookies,
  body, form fields, files, session, per-request `state`), handler return
  coercion to `Response`, `json`/`html`/`text`/`redirect`/`file`/`download`
  helpers, `abort(status, message)` for client-visible errors.
- **Cookies and sessions**: `HttpOnly`, `SameSite=Lax`, `Secure` and the
  `__Host-` prefix outside development; server-side sessions keyed by the
  hash of a random id (a planted id is never adopted), rotation at sign-in,
  sliding expiry, in-memory or `Database.sessions` storage, flash messages.
- **Input validation**: `Forms` schemas shared by server and browser
  rendering, `read_json`/`read_json_map` (415/400 on the wrong shape),
  `param_int`/`query_int`, upload type detection from content.
- **CSRF and cross-origin policy**: form tokens bound to the visitor (and to
  the session once signed in), `Origin`/`Sec-Fetch-Site` refusal for
  state-changing browser requests, opt-in CORS that never honours cookies.
- **Templates and rendering**: `Html` node trees with escaping, `Views`
  file templates (interpolation in unquoted attributes is refused),
  `Markdown`, and browser islands (`Browser` module, Wasm client programs).
- **Static files**: ETag/`If-None-Match`, content-hashed `?v=` caching,
  refusal of dotfiles, traversal and escaping symlinks.
- **WebSockets**: text messages with fragmentation, ping/pong, heartbeat
  timeouts, rooms and broadcast, same-origin admission through middleware.
  Binary frames are refused (close 1003).
- **Lifecycle**: one thread handling one request at a time; `every(ms, job)`
  timers run between requests; SIGINT/SIGTERM flushes current responses
  (up to 2 s) and then stops with exit code 0.

Not implemented — do not assume these:

- **HTTPS/TLS in-process**, HTTP/2 and HTTP/3. Put a TLS proxy in front
  (docs/deployment.md); `Secure` cookies assume that HTTPS exists there.
- **Chunked request bodies** (`Transfer-Encoding` gets 501) and chunked
  responses (every response carries an exact `Content-Length`). No `Range`
  requests and no `If-Modified-Since`; conditional revalidation is ETag-only.
- **Server-Sent Events** and WebSocket extensions (compression,
  subprotocols, binary messages).
- **Multi-process or threaded serving**: a handler that blocks or loops
  blocks the whole server. There is no per-handler deadline, only transport
  deadlines for sending requests and responses.
- **OAuth, two-factor sign-in, account lockout and audit logs** (see
  docs/security.md). Bearer tokens from `Auth.issue_token` cannot be revoked
  before they expire.
- JSON bodies nested deeper than the upstream parser's limit (65 levels)
  are refused with 400.

## Records and Any

POORIA has no generic records, and a value of type `Any` has no fields. Where the
framework stores records in lists or maps it declares
`native pw_as_name(v as Any) as Name.` to read them back. That native returns its
argument; the VM looks fields up by name and checks them at run time, so a wrong
use raises an error and cannot corrupt memory. Applications can declare the same
for their own records, as the blog example does with `pw_as_post`.
