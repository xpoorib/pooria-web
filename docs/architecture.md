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

## Records and Any

POORIA has no generic records, and a value of type `Any` has no fields. Where the
framework stores records in lists or maps it declares
`native pw_as_name(v as Any) as Name.` to read them back. That native returns its
argument; the VM looks fields up by name and checks them at run time, so a wrong
use raises an error and cannot corrupt memory. Applications can declare the same
for their own records, as the blog example does with `pw_as_post`.
