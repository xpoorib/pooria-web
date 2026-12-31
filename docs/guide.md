# Application guide

Complete programs on this page can be saved as `app.pooria` and run with
`pooria-web dev`.

## From source to a running application

Build the toolchain (this fetches the pinned pooria-language, pooria-db and
pooria-framework sources listed in `tools/versions.env` and compiles them
unmodified), then run the test suite — POORIA unit tests plus the real-HTTP
end-to-end tests in `tests/run.py`:

```
git clone https://github.com/xpoorib/pooria-web && cd pooria-web
make                  # bin/pooria-web
make test
```

`make wasm` additionally builds the browser runtime; it is needed only for
applications with a `client.pooria`. Then either scaffold an application or
write one file by hand. This complete program is enough to start from:

```pooria
use WebApp.
use Html.

let app be WebApp.create({}).

WebApp.get(app, "/hello/:name", function(c as Context) as Any
  return Html.p({}, ["Hello, ", WebApp.param(c, "name")]).
end).

WebApp.run(app).
```

Save it as `app.pooria` and run it any of these ways:

```
pooria-web dev                      # http://127.0.0.1:8000, reloads on save
pooria-web run app.pooria           # plain server on PORT (default 8000)
pooria-web test                     # *_test.pooria files in this directory
pooria-web routes                   # list routes without serving
pooria-web build && pooria-web start   # dist/ production build
```

For a production server, set `POORIA_WEB_SECRET` (32+ characters;
`pooria-web doctor` prints one) and put a TLS proxy in front: the built-in
server speaks plain HTTP/1.1. Deployment details are in
[deployment](deployment.md), the security model in [security](security.md),
and which repository owns what in [architecture](architecture.md).

## Routes and responses

A handler takes a `Context` and returns what to send:

- a `Node`: an HTML page (`Html.fragment` makes one node from a list)
- a `Text`: plain text
- a `Map`, a `List`, a number or a `Bool`: JSON
- `nil`: 204, no content
- a `Response` from `WebApp.json`, `html`, `text`, `redirect`, `file`,
  `download` or `respond`: exactly that

```pooria
use WebApp.
use Html.

let app be WebApp.create({}).

WebApp.named(WebApp.get(app, "/posts/:id<int>", function(c as Context) as Any
  let id as Int be WebApp.param_int(c, "id").
  if id > 100 then
    WebApp.abort(404, "There is no such post.").
  end
  return Html.p({}, ["Post ", id, ", page ", WebApp.query_int(c, "page", 1)]).
end), "post").

WebApp.get(app, "/latest", function(c as Context) as Any
  return WebApp.redirect(WebApp.url_for(app, "post", {"id": 7})).
end).

WebApp.get(app, "/docs/*path", function(c as Context) as Any
  return WebApp.param(c, "path").
end).

WebApp.static(app, "/assets", "public").
WebApp.run(app).
```

Patterns are matched by how specific they are, not by order: a literal beats
`:id<int>`, which beats `:slug`, which beats `*rest`. A known path with the
wrong method gets 405 with an `Allow` header. `WebApp.asset(app, "/assets/a.css")`
adds a content hash to the address, so that browsers can cache it for good.

`WebApp.redirect` refuses addresses on other sites; use `redirect_external`
when you mean one.

## Middleware

A layer receives the context and `next`, and returns a response:

```pooria
use WebApp.
use Time.

let app be WebApp.create({}).

WebApp.middleware(app, WebApp.request_log()).
WebApp.middleware(app, function(c as Context, next as Func) as Any
  let began as Int be Time.now().
  let r be next().
  WebApp.set_header(c, "Server-Timing", "app;dur=" + to_text(Time.now() - began)).
  return r.
end).

let admin be WebApp.get(app, "/admin", function(c as Context) as Any
  return "for a few".
end).
WebApp.guarded(admin, WebApp.rate_limit(5, 60000)).

WebApp.run(app).
```

`WebApp.middleware` applies to everything, including missing pages and
WebSocket requests; `guarded` applies to one route. Layers can keep values for
the handler in `c.state`. Ready-made: `request_log`, `rate_limit(max, ms)`,
`cors(origins)`, `Auth.required(login_path)`, `Auth.token_required()`.

## REST APIs

`WebApp.resource` maps `index`, `create`, `show`, `update` (PUT and PATCH) and
`remove` to the usual methods and paths; actions you leave out answer 405.

```pooria
use WebApp.
use Forms.
use Collections.

let app be WebApp.create({}).
let notes as List[Any] be [].
fix schema be Forms.schema([Forms.text("title", {"required": true, "max": 80})]).

WebApp.resource(app, "/api/notes", {
  "index": function(c as Context) as Any
    return WebApp.json(200, notes).
  end,
  "create": function(c as Context) as Any
    let r be Forms.validate(schema, WebApp.read_json_map(c)).
    if not r.ok then
      return WebApp.json(422, {"errors": r.errors}).
    end
    Collections.push(notes, r.values).
    return WebApp.json(201, r.values).
  end
}).

WebApp.run(app).
```

Errors are JSON for clients that ask for JSON, and pages for browsers.

## Pages and components

A component is a function that returns a `Node`. `Html` has functions for common
elements, and `Html.el(tag, attributes, children)` makes any other. Children may
be nodes, text, numbers, nested lists, or `nil` for nothing.

```pooria
use WebApp.
use Html.

function card(title as Text, body as List[Any]) as Node
  return Html.section({"class": "card"}, [Html.h2({}, [title]), body]).
end

let app be WebApp.create({}).
WebApp.get(app, "/", function(c as Context) as Any
  return Html.document("Tides", [], [
    card("Today", [Html.each(["High 06:12", "Low 12:31"], function(t as Any) as Any
      return Html.p({}, [t]).
    end)])
  ]).
end).
WebApp.run(app).
```

Text and attribute values are escaped. `javascript:` addresses become
`about:invalid`, and inline handlers such as `onclick` are refused; use a
browser program instead. `Html.unsafe_html` inserts markup as it is: never give
it anything a visitor can influence.

### Templates

`Views.render("visit", data)` fills `views/visit.html`:

```
<h1>{{title}}</h1>
{{#if hours}}
  <ul>{{#each hours}}<li>{{day}}: {{open}}</li>{{/each}}</ul>
{{else}}
  <p>Closed this week.</p>
{{/if}}
{{> footer}}
```

Values are escaped, in URL attributes too. `{{&name}}` inserts a `Node`. A
missing name is an error, not an empty string.

### Markdown

`Markdown.render(text)` returns a `Node`, and `Markdown.load(path)` also reads
`key: value` front matter. It covers headings, lists, quotes, code, links,
images and emphasis; there are no tables. HTML in the source is shown as text,
so it is safe for visitors' content.

## Forms

```pooria
use WebApp.
use Html.
use Forms.

let app be WebApp.create({}).
fix signup be Forms.schema([
  Forms.text("email", {"label": "Email", "required": true, "email": true}),
  Forms.whole("age", {"label": "Age", "min": 18}),
  Forms.choice("plan", {"label": "Plan", "options": [["m", "Monthly"], ["y", "Yearly"]]}),
  Forms.checkbox("terms", {"label": "I accept the terms", "required": true})
]).

function page(c as Context, r as Result) as Node
  return Html.document("Join", [], [
    Html.h1({}, ["Join"]),
    WebApp.form_tag(c, {"action": "/join"}, [Forms.fields(signup, r), Html.button({}, ["Join"])])
  ]).
end

WebApp.get(app, "/join", function(c as Context) as Any
  return page(c, Forms.blank({})).
end).
WebApp.post(app, "/join", function(c as Context) as Any
  let r be Forms.validate(signup, WebApp.form(c)).
  if not r.ok then
    return WebApp.html(422, page(c, r)).
  end
  # r.values has an Int age, a Bool terms, and only the declared fields
  return Html.p({}, ["Welcome, ", to_text(r.values["email"])]).
end).
WebApp.run(app).
```

`WebApp.form_tag` adds the CSRF token. Field kinds: `text`, `multiline`,
`password`, `whole`, `number`, `checkbox`, `choice`. Rules: `label`, `required`,
`default`, `min`, `max`, `email`, `pattern`, `options`, `same_as`.
`Forms.also(schema, check)` adds a check across fields.

## Sessions and accounts

`WebApp.session_get`, `session_put` and `session_forget` keep values for a
visitor; `flash` and `take_flash` carry a message across one redirect.

```pooria
use WebApp.
use Html.
use Auth.

let app be WebApp.create({}).
let hash as Text be Auth.hash_password("only for this example").

WebApp.get(app, "/login", function(c as Context) as Any
  return WebApp.form_tag(c, {"action": "/login"}, [
    Html.label({"for": "p"}, ["Password"]),
    Html.field({"id": "p", "type": "password", "name": "password"}),
    Html.button({}, ["Sign in"])
  ]).
end).
WebApp.guarded(WebApp.post(app, "/login", function(c as Context) as Any
  if not Auth.check_password(to_text(WebApp.form(c)["password"]), hash) then
    WebApp.abort(422, "Wrong password.").
  end
  Auth.login(c, 1).
  return WebApp.redirect("/").
end), WebApp.rate_limit(10, 60000)).

WebApp.guarded(WebApp.get(app, "/", function(c as Context) as Any
  return "Signed in as " + to_text(Auth.user_id(c)).
end), Auth.required("/login")).
WebApp.run(app).
```

Give `check_password` `nil` when the account does not exist: it takes as long as
a real check, so timing does not reveal which accounts exist. A check takes
about a tenth of a second on purpose, so always limit the rate of sign-in
attempts.

Sessions are in memory unless you store them:
`WebApp.use_sessions(app, Database.sessions(db))`.

For APIs, `Auth.issue_token(c, claims, ttl_ms)` makes a signed token and
`Auth.token_required()` checks it, leaving the claims in `c.state["claims"]`. The
holder can read the claims, and a token cannot be withdrawn before it expires.

## Data

```pooria
use WebApp.
use Database.
use PooriaDB.

let db as Int be Database.open("notes.pdb", [
  ["001-notes", "CREATE TABLE notes (id INT PRIMARY KEY, body TEXT)"]
]).
let app be WebApp.create({}).
WebApp.use_sessions(app, Database.sessions(db)).

WebApp.get(app, "/notes", function(c as Context) as Any
  return WebApp.json(200, PooriaDB.query(db, "SELECT id, body FROM notes ORDER BY id DESC LIMIT 20", [])).
end).
WebApp.post(app, "/notes", function(c as Context) as Any
  let id as Int be Database.next_id(db, "notes").
  Database.insert(db, "notes", {"id": id, "body": to_text(WebApp.read_json_map(c)["body"])}).
  return WebApp.json(201, Database.first_or_404(db, "SELECT id, body FROM notes WHERE id = ?", [id])).
end).
WebApp.run(app).
```

Always pass values as `?` parameters. Migrations are named and run once, in
order; never edit one that has been deployed. PooriaDB implements a subset of
SQL: `AS` is not accepted in a select list, and the result of `COUNT(*)` is read
with `Database.scalar`.

The core `DB` module (key and value) and the HTTP client also work in
applications, but a call to a slow service blocks the server while it waits.

## Uploads

```pooria
use WebApp.
use Html.
use Uploads.

let app be WebApp.create({"max_body": 5000000}).
WebApp.get(app, "/", function(c as Context) as Any
  return WebApp.form_tag(c, {"action": "/photo", "enctype": "multipart/form-data"}, [
    Html.field({"type": "file", "name": "photo", "aria-label": "Photo"}), Html.button({}, ["Send"])
  ]).
end).
WebApp.post(app, "/photo", function(c as Context) as Any
  let saved be Uploads.save(c, "photo", "uploads", 4000000, ["image/png", "image/jpeg"]).
  return saved.name + " is " + saved.media.
end).
WebApp.run(app).
```

The type is detected from the content, and files are stored under random names.
Requests are held in memory, so keep `max_body` modest: the default is 1 MiB.

## WebSockets

```pooria
use WebApp.

let app be WebApp.create({}).
WebApp.socket(app, "/chat", {
  "open": function(s as Socket) as Void
    WebApp.join(s, "lobby").
  end,
  "message": function(s as Socket, text as Text) as Void
    WebApp.broadcast(app, "lobby", text).
  end
}).
WebApp.every(30000, function() as Void
  WebApp.broadcast(app, "lobby", "still here").
end).
WebApp.run(app).
```

Handshakes from other sites are refused. `s.context` has the request, so
`Auth.user_id(s.context)` works. Messages are text; `max_message` limits them,
64 KiB by default. Binary frames are refused (close code 1003), as are
reserved-bit and unmasked frames (1002); there are no extensions or
subprotocol negotiation.

## State

`State` works the same on the server and in the browser:

```pooria
use State.

let price be State.signal(20).
let count be State.signal(2).
let total be State.computed(function() as Any
  return State.int(price) * State.int(count).
end).
State.effect(function() as Void
  print("total " + to_text(State.get(total))).
end).
State.put(count, 3).
```

Effects run again when a signal they read changes. `State.batch` groups several
changes, and `State.update` changes a list or map in place.

## Tests

`WebApp.request` runs a request through the application without a network, so
build the application in a function and test that:

```pooria
use WebApp.
use Strings.

function build() as App
  let app be WebApp.create({}).
  WebApp.get(app, "/", function(c as Context) as Any
    return "It works".
  end).
  return app.
end

let r be WebApp.request(build(), "GET", "/", {}, "").
assert(r.status == 200 and Strings.contains(r.body, "works"), "the home page answers").
```

Name files `*_test.pooria` and run `pooria-web test`.

## Options

`WebApp.create` takes `secret`, `host`, `port`, `base`, `csp`, `secure_cookies`,
`trust_proxy`, `allowed_hosts`, `session_ttl_ms`, `csrf`, `max_body`,
`max_header`, `max_message`, `request_timeout_ms` and `idle_timeout_ms`. The
comments in `framework/WebApp.pooria` give the defaults. That file and its
neighbours are the full reference: every public function has a comment.
