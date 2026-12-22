# WebApp: the server side of POORIA Web. Routing, middleware, requests and
# responses, sessions, CSRF protection, WebSockets and static export.
#
#   use WebApp.
#   use Html.
#   let app be WebApp.create({}).
#   WebApp.get(app, "/", function(c as Context) as Any
#     return Html.document("Hello", [], [Html.h1({}, ["Hello"])]).
#   end).
#   WebApp.run(app).
#
# A handler returns a Node (HTML page), Text (plain text), a Map, List or
# record (JSON), nil (204), or a Response built with the helpers below.

use Strings.
use Collections.
use Conversion.
use JSON.
use Files.
use Time.
use Html.
use Router.
use PwNative.

type Response {
  status as Int,
  headers as List[Any],
  body as Text,
  file as Text
}

type App {
  options as Map[Any, Any],
  routes as List[Any],
  middleware as List[Any],
  mounts as List[Any],
  sockets as Map[Any, Any],
  rooms as Map[Any, Any],
  error_page as Any,
  sessions as Any,
  secret as Text,
  mode as Text
}

type Context {
  app as App,
  id as Int,
  method as Text,
  path as Text,
  target as Text,
  remote as Text,
  headers as Map[Any, Any],
  params as Map[Text, Text],
  query as Map[Text, Text],
  cookies as Map[Text, Text],
  body as Text,
  body_is_text as Bool,
  multipart as Bool,
  state as Map[Any, Any],
  out_headers as List[Any],
  session as Any,
  csrf_seed as Text,
  form_cache as Any,
  file_cache as List[Any],
  exporting as Bool
}

type Session {
  id as Text,
  data as Map[Any, Any],
  expires as Int,
  changed as Bool,
  fresh as Bool
}

# Where sessions live. load(key) returns a Map {data, expires} or nil.
type SessionStore { load as Func, save as Func, remove as Func }

type Upload {
  field as Text,
  filename as Text,
  media as Text,
  size as Int,
  request as Int,
  offset as Int
}

type Mount { prefix as Text, dir as Text }
type SocketRoute { path as Text, open as Any, message as Any, close as Any }
type Socket { id as Int, context as Context, route as SocketRoute, data as Map[Any, Any], rooms as List[Any] }

# Checked downcasts; see docs/architecture.md ("Records and Any").
native pw_as_response(v as Any) as Response.
native pw_as_route(v as Any) as Route.
native pw_as_mount(v as Any) as Mount.
native pw_as_session(v as Any) as Session.
native pw_as_store(v as Any) as SessionStore.
native pw_as_socket(v as Any) as Socket.
native pw_as_socket_route(v as Any) as SocketRoute.
native pw_as_node(v as Any) as Node.
native pw_as_upload(v as Any) as Upload.

fix ABORT as Text be "pw-abort:".
fix SECURITY_HEADERS as List[Any] be [
  "X-Content-Type-Options", "nosniff",
  "Referrer-Policy", "strict-origin-when-cross-origin",
  "Cross-Origin-Opener-Policy", "same-origin"
].
fix DEFAULT_CSP as Text be "default-src 'self'; img-src 'self' data:; object-src 'none'; base-uri 'self'; form-action 'self'; script-src 'self' 'wasm-unsafe-eval'".
fix MIME as Map[Any, Any] be {
  "html": "text/html; charset=utf-8", "htm": "text/html; charset=utf-8",
  "css": "text/css; charset=utf-8", "js": "text/javascript; charset=utf-8",
  "mjs": "text/javascript; charset=utf-8", "json": "application/json",
  "map": "application/json", "txt": "text/plain; charset=utf-8",
  "md": "text/plain; charset=utf-8", "por": "text/plain; charset=utf-8",
  "xml": "application/xml", "webmanifest": "application/manifest+json",
  "svg": "image/svg+xml", "png": "image/png", "jpg": "image/jpeg",
  "jpeg": "image/jpeg", "gif": "image/gif", "webp": "image/webp",
  "avif": "image/avif", "ico": "image/x-icon", "woff": "font/woff",
  "woff2": "font/woff2", "ttf": "font/ttf", "pdf": "application/pdf",
  "mp4": "video/mp4", "webm": "video/webm", "mp3": "audio/mpeg",
  "wasm": "application/wasm", "pbc": "application/octet-stream"
}.

# ---- small helpers ----------------------------------------------------------

function option(m as Map[Any, Any], key as Any, fallback as Any) as Any
  if Collections.has(m, key) then
    return m[key].
  end
  return fallback.
end

function header_value(list as List[Any], name as Text) as Text
  let i as Int be 0.
  while i + 1 < len(list) do
    if Strings.lower(to_text(list[i])) == name then
      return to_text(list[i + 1]).
    end
    set i to i + 2.
  end
  return "".
end

function add_header(list as List[Any], name as Text, value as Text) as Void
  Collections.push(list, name).
  Collections.push(list, value).
end

function content_type(path as Text) as Text
  let parts be Strings.split(path, ".").
  let ext as Text be Strings.lower(Conversion.expect_text(parts[len(parts) - 1])).
  return to_text(option(MIME, ext, "application/octet-stream")).
end

function log(message as Text) as Void
  print(PwNative.pw_utc(Time.now()) + " " + message).
end

# ---- creating an application ---------------------------------------------------

# Options (all optional):
#   secret          signing key, 32+ characters; default POORIA_WEB_SECRET
#   host, port      default 127.0.0.1:8000, or HOST and PORT
#   base            path prefix when served below a sub-path ("/project")
#   csp             Content-Security-Policy value ("" disables it)
#   secure_cookies  default true, except under `pooria-web dev`
#   trust_proxy     take the client address from X-Forwarded-For
#   allowed_hosts   list of Host values to accept; [] accepts all
#   session_ttl_ms  idle lifetime, default 7 days
#   csrf            default true
#   max_body, max_header, max_message, request_timeout_ms, idle_timeout_ms
function create(options as Map[Any, Any]) as App
  let mode as Text be Files.env_or("POORIA_WEB_ENV", "production").
  let secret as Text be to_text(option(options, "secret", Files.env_or("POORIA_WEB_SECRET", ""))).
  if secret == "" then
    set secret to PwNative.pw_random_token(32).
    if mode == "production" and Files.env_or("POORIA_WEB_EXPORT", "") == "" then
      set options["generated_secret"] to true.
    end
  else if Strings.length(secret) < 32 then
    raise "WebApp: the secret must have at least 32 characters (pooria-web doctor prints a new one)".
  end
  let base as Text be to_text(option(options, "base", Files.env_or("POORIA_WEB_BASE", ""))).
  Html.set_base(base).
  return App {
    options: options, routes: [], middleware: [], mounts: [Mount { prefix: "/_pw", dir: client_dir() }], sockets: {}, rooms: {},
    error_page: nil, sessions: memory_sessions(10000), secret: secret, mode: mode
  }.
end

function on(app as App, method as Text, pattern as Text, handler as Func) as Route
  let r be Router.route(Strings.upper(method), pattern, handler, []).
  Collections.push(app.routes, r).
  return r.
end
function get(app as App, pattern as Text, handler as Func) as Route
  return on(app, "GET", pattern, handler).
end
function post(app as App, pattern as Text, handler as Func) as Route
  return on(app, "POST", pattern, handler).
end
function put(app as App, pattern as Text, handler as Func) as Route
  return on(app, "PUT", pattern, handler).
end
function patch(app as App, pattern as Text, handler as Func) as Route
  return on(app, "PATCH", pattern, handler).
end
function delete(app as App, pattern as Text, handler as Func) as Route
  return on(app, "DELETE", pattern, handler).
end

# Name a route so url_for can build links to it.
function named(route as Route, name as Text) as Route
  set route.name to name.
  return route.
end

# Middleware for one route, run after the application's own.
function guarded(route as Route, middleware as Func) as Route
  Collections.push(route.middleware, middleware).
  return route.
end

# Parameter sets for static export: [{"slug": "a"}, {"slug": "b"}].
function exports(route as Route, params as List[Any]) as Route
  set route.export_params to params.
  return route.
end

# REST routes from a map with any of index, show, create, update, remove.
function resource(app as App, path as Text, actions as Map[Any, Any]) as Void
  let table as List[Any] be [
    ["index", "GET", ""], ["create", "POST", ""], ["show", "GET", "/:id"],
    ["update", "PUT", "/:id"], ["update", "PATCH", "/:id"], ["remove", "DELETE", "/:id"]
  ].
  for row in table do
    let r as List[Any] be Conversion.expect_list(row).
    if Collections.has(actions, r[0]) then
      on(app, to_text(r[1]), path + to_text(r[2]), Conversion.expect_func(actions[r[0]])).
    end
  end
end

# middleware(c as Context, next as Func) as Any. It runs for every request,
# including ones that end in 404. next() returns the Response.
function middleware(app as App, layer as Func) as Void
  Collections.push(app.middleware, layer).
end

# page(c as Context, status as Int, message as Text) as Any
function on_error(app as App, page as Func) as Void
  set app.error_page to page.
end

# Serve the files below `dir` at `prefix`. Dotfiles are never served.
function static(app as App, prefix as Text, dir as Text) as Void
  if not Strings.starts_with(prefix, "/") then
    raise "WebApp: static prefix '" + prefix + "' must start with /".
  end
  Collections.push(app.mounts, Mount { prefix: prefix, dir: dir }).
end

let client_warned as Bool be false.

# Load the browser program (client.por). Put the result in the page's <head>.
# `dev`, `build` and `export` compile it; see docs/client.md.
function client(app as App) as Node
  let dir as Text be client_dir().
  if not Files.exists(dir + "/client.pbc") then
    # `run` and `test` do not compile it; the page still works without it
    if not client_warned then
      set client_warned to true.
      log("client.por is not compiled, leaving it out: dev, build and export compile it").
    end
    return Html.fragment([]).
  end
  return Html.el("script", {
    "type": "module", "src": asset(app, "/_pw/pooria-web.js"), "data-base": Html.base_path(),
    "data-program": Html.with_base(asset(app, "/_pw/client.pbc")), "data-wasm": Html.with_base(asset(app, "/_pw/pooria-web.wasm"))
  }, []).
end
function client_dir() as Text
  return Files.env_or("POORIA_WEB_CLIENT", ".pooria-web/client").
end

function url_for(app as App, name as Text, params as Map[Any, Any]) as Text
  for item in app.routes do
    let r be pw_as_route(item).
    if r.name == name then
      return Router.build(r.pattern, params).
    end
  end
  raise "WebApp: no route is named '" + name + "'".
end

# ---- responses --------------------------------------------------------------------

function respond(status as Int, media as Text, body as Text) as Response
  return Response { status: status, headers: ["Content-Type", media], body: body, file: "" }.
end
function html(status as Int, node as Any) as Response
  return respond(status, "text/html; charset=utf-8", Html.render(node)).
end
function text(status as Int, body as Text) as Response
  return respond(status, "text/plain; charset=utf-8", body).
end
function json(status as Int, value as Any) as Response
  return respond(status, "application/json", JSON.stringify(value)).
end

# Redirect within the site. Absolute and protocol-relative targets are refused
# so a user-supplied `?next=` cannot send people elsewhere.
function redirect(path as Text) as Response
  if not local_path(path) then
    raise "WebApp: redirect needs a path on this site; use redirect_external for other sites".
  end
  return redirect_external(Html.with_base(path)).
end
function redirect_external(url as Text) as Response
  return Response { status: 303, headers: ["Location", url, "Cache-Control", "no-store"], body: "", file: "" }.
end
function local_path(path as Text) as Bool
  if not Strings.starts_with(path, "/") or Strings.starts_with(path, "//") or Strings.contains(path, "\\") then
    return false.
  end
  for ch in path do
    if Strings.ord(ch) < 33 then
      return false.
    end
  end
  return true.
end

# Send a file from disk. The caller is responsible for choosing the path.
function file(path as Text) as Response
  return Response { status: 200, headers: ["Content-Type", content_type(path)], body: "", file: path }.
end
function download(path as Text, filename as Text) as Response
  let r be file(path).
  add_header(r.headers, "Content-Disposition", "attachment; filename*=UTF-8''" + Router.encode(filename)).
  return r.
end
function with_header(r as Response, name as Text, value as Text) as Response
  add_header(r.headers, name, value).
  return r.
end
function with_status(r as Response, status as Int) as Response
  set r.status to status.
  return r.
end

# Stop handling this request with an HTTP error the client may see.
function abort(status as Int, message as Text) as Void
  raise ABORT + to_text(status) + ":" + message.
end

# Set a header on whatever response this request ends with.
function set_header(c as Context, name as Text, value as Text) as Void
  add_header(c.out_headers, name, value).
end

# ---- requests -------------------------------------------------------------------------

function header(c as Context, name as Text) as Text
  return to_text(option(c.headers, Strings.lower(name), "")).
end
function param(c as Context, name as Text) as Text
  return c.params[name].
end
function param_int(c as Context, name as Text) as Int
  let v as Text be c.params[name].
  if not Router.digits(v) then
    abort(404, "Not found").
  end
  return to_int(v).
end
function query(c as Context, name as Text, fallback as Text) as Text
  if Collections.has(c.query, name) then
    return c.query[name].
  end
  return fallback.
end
function query_int(c as Context, name as Text, fallback as Int) as Int
  let v as Text be query(c, name, "").
  if Router.digits(v) then
    return to_int(v).
  end
  return fallback.
end

function parse_pairs(raw as Text) as Map[Text, Text]
  let out as Map[Text, Text] be {}.
  if raw == "" then
    return out.
  end
  let parts be Strings.split(raw, "&").
  if len(parts) > 1000 then
    abort(413, "Too many fields").
  end
  for item in parts do
    let part as Text be Conversion.expect_text(item).
    if part != "" then
      let at as Int be Strings.find(part, "=").
      let name as Text be part.
      let value as Text be "".
      if at >= 0 then
        set name to Strings.slice(part, 0, at).
        set value to Strings.slice(part, at + 1, Strings.length(part)).
      end
      set out[PwNative.pw_url_decode(name, true)] to PwNative.pw_url_decode(value, true).
    end
  end
  return out.
end

function media_type(c as Context) as Text
  return Strings.lower(Strings.trim(to_text(Strings.split(header(c, "content-type"), ";")[0]))).
end

function load_form(c as Context) as Void
  if c.form_cache != nil then
    return.
  end
  let fields as Map[Text, Text] be {}.
  if c.multipart then
    for item in PwNative.pw_multipart(c.id) do
      let p as Map[Any, Any] be Conversion.expect_map(item).
      let offset as Int be Conversion.expect_int(p["offset"]).
      let size as Int be Conversion.expect_int(p["length"]).
      if p["filename"] == nil then
        set fields[to_text(p["name"])] to PwNative.pw_body_text(c.id, offset, size).
      else if to_text(p["filename"]) != "" or size > 0 then
        Collections.push(c.file_cache, Upload {
          field: to_text(p["name"]), filename: to_text(p["filename"]),
          media: to_text(p["type"]), size: size, request: c.id, offset: offset
        }).
      end
    end
  else if media_type(c) == "application/x-www-form-urlencoded" then
    if not c.body_is_text then
      abort(400, "The form is not valid UTF-8").
    end
    set fields to parse_pairs(c.body).
  end
  set c.form_cache to fields.
end

# Submitted fields, from urlencoded or multipart forms.
function form(c as Context) as Map[Any, Any]
  load_form(c).
  return Conversion.expect_map(c.form_cache).
end
# Uploaded files as List of Upload; validate and store them with Uploads.save.
function files(c as Context) as List[Any]
  load_form(c).
  return c.file_cache.
end

# The request's JSON body; aborts with 415 or 400 when it is not JSON.
function read_json(c as Context) as Any
  let media as Text be media_type(c).
  if media != "application/json" and not Strings.ends_with(media, "+json") then
    abort(415, "Expected Content-Type: application/json").
  end
  if not c.body_is_text then
    abort(400, "The body is not valid UTF-8").
  end
  let out as Any be nil.
  attempt
    set out to JSON.parse(c.body).
  rescue e as Error
    abort(400, "The body is not valid JSON").
  end
  return out.
end
function read_json_map(c as Context) as Map[Any, Any]
  let v as Any be read_json(c).
  if type_of(v) != "Map" then
    abort(400, "Expected a JSON object").
  end
  return Conversion.expect_map(v).
end

function wants_json(c as Context) as Bool
  let accept as Text be header(c, "accept").
  if Strings.contains(accept, "text/html") then
    return false.
  end
  return Strings.contains(accept, "json") or Strings.contains(media_type(c), "json") or Strings.starts_with(c.path, "/api/").
end

# ---- cookies ------------------------------------------------------------------------------

function secure_cookies(app as App) as Bool
  return option(app.options, "secure_cookies", app.mode != "development") != false.
end

# HttpOnly, SameSite=Lax, Path=/ and (outside development) Secure. max_age in
# seconds; 0 deletes the cookie, -1 makes it last for the browser session.
function set_cookie(c as Context, name as Text, value as Text, max_age as Int) as Void
  for ch in name + value do
    let n as Int be Strings.ord(ch).
    if n < 33 or n > 126 or ch == ";" or ch == "," or ch == "\"" or ch == "\\" then
      raise "WebApp: cookie names and values must be plain ASCII; encode the value first".
    end
  end
  let line as Text be name + "=" + value + "; Path=/; HttpOnly; SameSite=Lax".
  if secure_cookies(c.app) then
    set line to line + "; Secure".
  end
  if max_age >= 0 then
    set line to line + "; Max-Age=" + to_text(max_age).
  end
  add_header(c.out_headers, "Set-Cookie", line).
end
function cookie(c as Context, name as Text) as Text
  if Collections.has(c.cookies, name) then
    return c.cookies[name].
  end
  return "".
end
function cookie_name(c as Context, name as Text) as Text
  if secure_cookies(c.app) then
    return "__Host-" + name.
  end
  return name.
end

function parse_cookies(raw as Text) as Map[Text, Text]
  let out as Map[Text, Text] be {}.
  for item in Strings.split(raw, ";") do
    let part as Text be Strings.trim(Conversion.expect_text(item)).
    let at as Int be Strings.find(part, "=").
    if at > 0 then
      let name as Text be Strings.slice(part, 0, at).
      if not Collections.has(out, name) then
        set out[name] to Strings.slice(part, at + 1, Strings.length(part)).
      end
    end
  end
  return out.
end

# ---- sessions --------------------------------------------------------------------------------

# Bounded in-process store: sessions end when the server restarts.
function memory_sessions(limit as Int) as SessionStore
  let table as Map[Any, Any] be {}.
  let sweep be function() as Void
    let now as Int be Time.now().
    for k in Collections.keys(table) do
      if Conversion.expect_int(Conversion.expect_map(table[k])["expires"]) < now then
        Collections.remove(table, k).
      end
    end
    # Still full: drop an eighth so sweeping stays cheap per request.
    if len(table) >= limit then
      let drop as Int be limit / 8 + 1.
      for k in Collections.keys(table) do
        if drop > 0 then
          Collections.remove(table, k).
          set drop to drop - 1.
        end
      end
    end
  end.
  return SessionStore {
    load: function(key as Text) as Any
      if Collections.has(table, key) then
        return table[key].
      end
      return nil.
    end,
    save: function(key as Text, data as Map[Any, Any], expires as Int) as Void
      if len(table) >= limit and not Collections.has(table, key) then
        sweep().
      end
      set table[key] to {"data": JSON.stringify(data), "expires": expires}.
    end,
    remove: function(key as Text) as Void
      Collections.remove(table, key).
    end
  }.
end

function use_sessions(app as App, store as SessionStore) as Void
  set app.sessions to store.
end

function session_ttl(app as App) as Int
  return Conversion.expect_int(option(app.options, "session_ttl_ms", 604800000)).
end

# The visitor's session. It is stored, and its cookie sent, only after a
# session_put. Values must be JSON: Text, Int, Num, Bool, lists and maps.
function session(c as Context) as Session
  if c.exporting then
    raise "sessions need a running server, so this page cannot be exported".
  end
  if c.session != nil then
    return pw_as_session(c.session).
  end
  let id as Text be cookie(c, cookie_name(c, "pw_session")).
  if Strings.length(id) == 64 then
    let found as Any be pw_as_store(c.app.sessions).load(PwNative.pw_sha256(id)).
    if found != nil then
      let row as Map[Any, Any] be Conversion.expect_map(found).
      let expires as Int be Conversion.expect_int(row["expires"]).
      if expires > Time.now() then
        let live be Session {
          id: id, data: Conversion.expect_map(JSON.parse(to_text(row["data"]))),
          expires: expires, changed: false, fresh: false
        }.
        # sliding expiry, written at most once per tenth of the lifetime
        if expires - Time.now() < session_ttl(c.app) / 10 * 9 then
          set live.changed to true.
        end
        set c.session to live.
        return live.
      end
    end
  end
  let made be Session { id: PwNative.pw_random_token(32), data: {}, expires: 0, changed: false, fresh: true }.
  set c.session to made.
  return made.
end
function session_get(c as Context, key as Text) as Any
  return option(session(c).data, key, nil).
end
function session_put(c as Context, key as Text, value as Any) as Void
  let s be session(c).
  set s.data[key] to value.
  set s.changed to true.
end
function session_forget(c as Context, key as Text) as Void
  let s be session(c).
  if Collections.remove(s.data, key) then
    set s.changed to true.
  end
end

# New id, same data. Called on login so a planted session id is worthless.
function session_rotate(c as Context) as Void
  let s be session(c).
  if not s.fresh then
    pw_as_store(c.app.sessions).remove(PwNative.pw_sha256(s.id)).
  end
  set s.id to PwNative.pw_random_token(32).
  set s.fresh to true.
  set s.changed to true.
end
function session_end(c as Context) as Void
  let s be session(c).
  if not s.fresh then
    pw_as_store(c.app.sessions).remove(PwNative.pw_sha256(s.id)).
    set_cookie(c, cookie_name(c, "pw_session"), "", 0).
  end
  set c.session to Session { id: PwNative.pw_random_token(32), data: {}, expires: 0, changed: false, fresh: true }.
end

function save_session(c as Context) as Void
  if c.session == nil then
    return.
  end
  let s be session(c).
  if s.changed then
    let ttl as Int be session_ttl(c.app).
    pw_as_store(c.app.sessions).save(PwNative.pw_sha256(s.id), s.data, Time.now() + ttl).
    set_cookie(c, cookie_name(c, "pw_session"), s.id, ttl / 1000).
  end
end

# One-time message shown after a redirect.
function flash(c as Context, message as Text) as Void
  session_put(c, "_flash", message).
end
function take_flash(c as Context) as Text
  let m as Any be session_get(c, "_flash").
  if m == nil then
    return "".
  end
  session_forget(c, "_flash").
  return to_text(m).
end

# ---- CSRF and origin checks ---------------------------------------------------------------------

function csrf_for(c as Context, seed as Text) as Text
  let bound as Text be "".
  let s be session(c).
  if not s.fresh then
    set bound to s.id.
  end
  return PwNative.pw_hmac_sha256(c.app.secret, "csrf:" + seed + ":" + bound).
end

function csrf_token(c as Context) as Text
  if c.exporting then
    raise "forms that post to the server need a running server, so this page cannot be exported".
  end
  if c.csrf_seed == "" then
    let sent as Text be cookie(c, cookie_name(c, "pw_csrf")).
    if Strings.length(sent) == 64 then
      set c.csrf_seed to sent.
    else
      set c.csrf_seed to PwNative.pw_random_token(32).
      set_cookie(c, cookie_name(c, "pw_csrf"), c.csrf_seed, -1).
    end
  end
  return csrf_for(c, c.csrf_seed).
end
function csrf_field(c as Context) as Node
  return Html.field({"type": "hidden", "name": "_csrf", "value": csrf_token(c)}).
end

# A POST form with its CSRF field.
function form_tag(c as Context, attrs as Map[Any, Any], kids as List[Any]) as Node
  if not Collections.has(attrs, "method") then
    set attrs["method"] to "post".
  end
  return Html.form(attrs, [csrf_field(c), kids]).
end

function origin_host(origin as Text) as Text
  let at as Int be Strings.find(origin, "://").
  if at < 0 then
    return "".
  end
  return Strings.lower(Strings.slice(origin, at + 3, Strings.length(origin))).
end
# True when the browser says the request came from this site, or when it
# carries no browser provenance at all (curl, other servers).
function same_origin(c as Context) as Bool
  let site as Text be header(c, "sec-fetch-site").
  if site != "" then
    return site == "same-origin" or site == "none".
  end
  let origin as Text be header(c, "origin").
  return origin == "" or origin_host(origin) == Strings.lower(header(c, "host")).
end
function cross_origin_allowed(c as Context) as Bool
  return Collections.has(c.state, "cors_allowed").
end

function check_csrf(c as Context) as Void
  if c.method == "GET" or c.method == "HEAD" or c.method == "OPTIONS" or option(c.app.options, "csrf", true) == false then
    return.
  end
  if cross_origin_allowed(c) then
    return.
  end
  if not same_origin(c) then
    abort(403, "Cross-site request refused").
  end
  # A form on another site can only send POST with a form content type.
  # Everything else needs a CORS preflight, which this server does not grant.
  let media as Text be media_type(c).
  if c.method != "POST" or header(c, "authorization") != "" or media == "application/json" or Strings.ends_with(media, "+json") then
    return.
  end
  let token as Text be header(c, "x-csrf-token").
  if token == "" and (c.multipart or media == "application/x-www-form-urlencoded") then
    set token to to_text(option(form(c), "_csrf", "")).
  end
  let seed as Text be cookie(c, cookie_name(c, "pw_csrf")).
  if Strings.length(seed) != 64 or not PwNative.pw_constant_equal(token, csrf_for(c, seed)) then
    abort(403, "This form has expired. Go back, reload the page and try again.").
  end
end

# ---- ready-made middleware -------------------------------------------------------------------------

# At most about `max` requests per client address in any `window_ms`. The
# previous window counts in proportion to how much of it is still in range, so
# a burst across the boundary gets no second allowance.
function rate_limit(max as Int, window_ms as Int) as Func
  let hits as Map[Any, Any] be {}.
  let before as Map[Any, Any] be {}.
  let window as Int be 0.
  return function(c as Context, next as Func) as Any
    let time as Int be Time.now().
    let now as Int be time / window_ms.
    if now != window or len(hits) > 50000 then
      if now == window + 1 then
        set before to hits.
      else if now != window then
        set before to {}.
      end
      set window to now.
      set hits to {}.
    end
    let n as Int be Conversion.expect_int(option(hits, c.remote, 0)) + 1.
    set hits[c.remote] to n.
    let left as Int be window_ms - (time - now * window_ms).
    if n + Conversion.expect_int(option(before, c.remote, 0)) * left / window_ms > max then
      set_header(c, "Retry-After", to_text(window_ms / 1000 + 1)).
      abort(429, "Too many requests. Try again later.").
    end
    return next().
  end.
end

# Let the listed origins ("https://app.example.com") call this API from a
# browser. Credentials are not allowed; use bearer tokens.
function cors(origins as List[Any]) as Func
  return function(c as Context, next as Func) as Any
    let origin as Text be header(c, "origin").
    set_header(c, "Vary", "Origin").
    if origin == "" or not Collections.contains(origins, origin) then
      return next().
    end
    set_header(c, "Access-Control-Allow-Origin", origin).
    # cookies are never honoured for cross-origin callers
    set c.cookies to {}.
    set c.state["cors_allowed"] to true.
    if c.method == "OPTIONS" and header(c, "access-control-request-method") != "" then
      return Response { status: 204, headers: [
        "Access-Control-Allow-Methods", "GET, POST, PUT, PATCH, DELETE",
        "Access-Control-Allow-Headers", "Content-Type, Authorization",
        "Access-Control-Max-Age", "600"
      ], body: "", file: "" }.
    end
    return next().
  end.
end

# One line per request.
function request_log() as Func
  return function(c as Context, next as Func) as Any
    let start as Int be Time.now().
    let r be pw_as_response(next()).
    log(c.method + " " + c.path + " " + to_text(r.status) + " " + to_text(Time.now() - start) + "ms").
    return r.
  end.
end

# ---- dispatch ------------------------------------------------------------------------------------------

function to_response(v as Any) as Response
  let kind as Text be type_of(v).
  if kind == "Response" then
    return pw_as_response(v).
  end
  if kind == "Node" then
    return html(200, v).
  end
  if kind == "Text" then
    return text(200, to_text(v)).
  end
  if kind == "Nil" then
    return Response { status: 204, headers: [], body: "", file: "" }.
  end
  return json(200, v).
end

function status_title(status as Int) as Text
  let names as Map[Any, Any] be {400: "Bad request", 401: "Sign in required", 403: "Forbidden", 404: "Not found", 405: "Method not allowed", 413: "Too large", 415: "Unsupported media type", 422: "Invalid input", 429: "Too many requests", 500: "Something went wrong"}.
  return to_text(option(names, status, "Error " + to_text(status))).
end

function error_response(c as Context, status as Int, message as Text) as Response
  if wants_json(c) then
    return json(status, {"error": {"status": status, "message": message}}).
  end
  if c.app.error_page != nil then
    attempt
      let page as Func be Conversion.expect_func(c.app.error_page).
      let r be to_response(page(c, status, message)).
      if r.status == 200 then
        set r.status to status.
      end
      return r.
    rescue e as Error
      log("error page failed: " + e.message).
    end
  end
  return html(status, Html.document(status_title(status), [], [
    Html.main({}, [Html.h1({}, [status_title(status)]), Html.p({}, [message]), Html.p({}, [Html.a({"href": "/"}, ["Home"])])])
  ])).
end

function failure(c as Context, e as Error) as Response
  if Strings.starts_with(e.message, ABORT) then
    let rest as Text be Strings.slice(e.message, Strings.length(ABORT), Strings.length(e.message)).
    let at as Int be Strings.find(rest, ":").
    return error_response(c, to_int(Strings.slice(rest, 0, at)), Strings.slice(rest, at + 1, Strings.length(rest))).
  end
  if e.kind == "input" then
    # the runtime could not decode what the client sent
    return error_response(c, 400, "The request is malformed: " + e.message + ".").
  end
  log("error in " + c.method + " " + c.path + ": " + e.message).
  if c.app.mode == "development" then
    return error_response(c, 500, e.message).
  end
  return error_response(c, 500, "The server could not complete this request.").
end

function find_static(app as App, raw_path as Text) as Any
  for item in app.mounts do
    let m be pw_as_mount(item).
    let prefix as Text be m.prefix.
    if not Strings.ends_with(prefix, "/") then
      set prefix to prefix + "/".
    end
    if Strings.starts_with(raw_path, prefix) then
      let relative as List[Any] be Router.decode_segments(Strings.slice(raw_path, Strings.length(prefix), Strings.length(raw_path))).
      let hidden as Bool be len(relative) == 0.
      for part in relative do
        if Strings.starts_with(to_text(part), ".") or Strings.contains(to_text(part), "/") or Strings.contains(to_text(part), Strings.chr(92)) then
          set hidden to true.
        end
      end
      if not hidden then
        let found as Any be PwNative.pw_locate(m.dir, Strings.join(relative, "/")).
        if found != nil then
          return found.
        end
      end
    end
  end
  return nil.
end

function static_response(c as Context, found as Any) as Response
  let info as Map[Any, Any] be Conversion.expect_map(found).
  let path as Text be to_text(info["path"]).
  let etag as Text be to_text(info["etag"]).
  let cache as Text be "no-cache".
  if Collections.has(c.query, "v") and c.app.mode != "development" then
    set cache to "public, max-age=31536000, immutable".
  end
  if header(c, "if-none-match") == etag then
    return Response { status: 304, headers: ["ETag", etag, "Cache-Control", cache], body: "", file: "" }.
  end
  let r be file(path).
  add_header(r.headers, "ETag", etag).
  add_header(r.headers, "Cache-Control", cache).
  return r.
end

let asset_cache as Map[Any, Any] be {}.
# "/assets/app.css" with a content hash, so it can be cached forever and still
# changes the moment the file does.
function asset(app as App, path as Text) as Text
  let found as Any be find_static(app, path).
  if found == nil then
    raise "WebApp: no static file at " + path.
  end
  let info as Map[Any, Any] be Conversion.expect_map(found).
  let key as Text be to_text(info["path"]) + to_text(info["etag"]).
  if not Collections.has(asset_cache, key) then
    set asset_cache[key] to Strings.slice(PwNative.pw_sha256_file(to_text(info["path"])), 0, 10).
  end
  return path + "?v=" + to_text(asset_cache[key]).
end

function route_request(c as Context) as Any
  let m be Router.find(c.app.routes, c.method, c.path).
  if m.route != nil then
    let r be pw_as_route(m.route).
    set c.params to m.params.
    return run_layers(c, r.middleware, 0, r.handler).
  end
  if c.method == "GET" or c.method == "HEAD" then
    let found as Any be find_static(c.app, c.path).
    if found != nil then
      return static_response(c, found).
    end
  end
  if len(m.allow) > 0 then
    set_header(c, "Allow", Strings.join(m.allow, ", ")).
    if c.method == "OPTIONS" then
      return nil.
    end
    abort(405, "This address does not accept " + c.method + ".").
  end
  abort(404, "There is nothing at this address.").
  return nil.
end

# Errors become responses at the layer where they happen, so the middleware
# around it (logging, for one) still sees every outcome.
function run_layers(c as Context, layers as List[Any], at as Int, last as Func) as Response
  attempt
    if at >= len(layers) then
      return to_response(last(c)).
    end
    let layer as Func be Conversion.expect_func(layers[at]).
    return to_response(layer(c, function() as Any
      return run_layers(c, layers, at + 1, last).
    end)).
  rescue e as Error
    if c.exporting then
      raise e.
    end
    return failure(c, e).
  end
end

function guarded_route(c as Context) as Any
  check_csrf(c).
  return route_request(c).
end

function handle(c as Context) as Response
  let r be Response { status: 500, headers: [], body: "", file: "" }.
  attempt
    let hosts as List[Any] be Conversion.expect_list(option(c.app.options, "allowed_hosts", [])).
    if len(hosts) > 0 and not c.exporting and not Collections.contains(hosts, Strings.lower(header(c, "host"))) then
      abort(400, "Unknown host").
    end
    set r to run_layers(c, c.app.middleware, 0, guarded_route).
  rescue e as Error
    set r to failure(c, e).
  end
  attempt
    save_session(c).
  rescue e as Error
    log("could not save the session: " + e.message).
    set r to error_response(c, 500, "The server could not complete this request.").
  end
  return finish(c, r).
end

function finish(c as Context, r as Response) as Response
  let headers as List[Any] be Collections.concat(r.headers, c.out_headers).
  let i as Int be 0.
  while i < len(SECURITY_HEADERS) do
    if header_value(headers, Strings.lower(to_text(SECURITY_HEADERS[i]))) == "" then
      add_header(headers, to_text(SECURITY_HEADERS[i]), to_text(SECURITY_HEADERS[i + 1])).
    end
    set i to i + 2.
  end
  if Strings.starts_with(header_value(headers, "content-type"), "text/html") then
    let csp as Text be to_text(option(c.app.options, "csp", DEFAULT_CSP)).
    if csp != "" and header_value(headers, "content-security-policy") == "" then
      # a development preview may be shown inside an editor's frame
      if c.app.mode != "development" and not Strings.contains(csp, "frame-ancestors") then
        set csp to csp + "; frame-ancestors 'self'".
      end
      add_header(headers, "Content-Security-Policy", csp).
    end
    if c.app.mode == "development" and not c.exporting and Strings.contains(r.body, "</body>") then
      set r.body to Strings.replace(r.body, "</body>", "<script src=\"" + Html.with_base("/_pw/live.js") + "\"></script></body>").
    end
  end
  if header_value(headers, "set-cookie") != "" or c.session != nil or c.csrf_seed != "" then
    if header_value(headers, "cache-control") == "" then
      add_header(headers, "Cache-Control", "no-store").
    end
  end
  return Response { status: r.status, headers: headers, body: r.body, file: r.file }.
end

function strip_base(path as Text) as Text
  let base as Text be Html.base_path().
  if base != "" and (path == base or Strings.starts_with(path, base + "/")) then
    let rest as Text be Strings.slice(path, Strings.length(base), Strings.length(path)).
    if rest == "" then
      return "/".
    end
    return rest.
  end
  return path.
end

function make_context(app as App, id as Int, method as Text, target as Text, remote as Text, headers as Map[Any, Any], body as Text, is_text as Bool, multipart as Bool) as Context
  let path as Text be target.
  let raw_query as Text be "".
  let at as Int be Strings.find(target, "?").
  if at >= 0 then
    set path to Strings.slice(target, 0, at).
    set raw_query to Strings.slice(target, at + 1, Strings.length(target)).
  end
  return Context {
    app: app, id: id, method: method, path: strip_base(path), target: target, remote: remote,
    headers: headers, params: {}, query: parse_pairs(raw_query),
    cookies: parse_cookies(to_text(option(headers, "cookie", ""))),
    body: body, body_is_text: is_text, multipart: multipart, state: {}, out_headers: [],
    session: nil, csrf_seed: "", form_cache: nil, file_cache: [], exporting: false
  }.
end

# Run a request through the whole application without a network: for tests.
# Browser-only checks apply just as they do for a real request.
function request(app as App, method as Text, target as Text, headers as Map[Any, Any], body as Text) as Response
  let lower as Map[Any, Any] be {"host": "localhost"}.
  for k in headers do
    set lower[Strings.lower(to_text(k))] to headers[k].
  end
  return handle(make_context(app, 0, Strings.upper(method), target, "127.0.0.1", lower, body, true, false)).
end
function response_header(r as Response, name as Text) as Text
  return header_value(r.headers, Strings.lower(name)).
end

# ---- WebSockets -----------------------------------------------------------------------------------------

# handlers: open(s as Socket), message(s as Socket, text as Text),
# close(s as Socket); each one is optional. Browser connections are accepted
# only from this site. The session is available through s.context.
function socket(app as App, path as Text, handlers as Map[Any, Any]) as Void
  set app.sockets[path] to SocketRoute {
    path: path, open: option(handlers, "open", nil),
    message: option(handlers, "message", nil), close: option(handlers, "close", nil)
  }.
end
function send(s as Socket, text as Text) as Bool
  return PwNative.pw_ws_send(s.id, text).
end
function send_json(s as Socket, value as Any) as Bool
  return PwNative.pw_ws_send(s.id, JSON.stringify(value)).
end
function disconnect(s as Socket, code as Int) as Void
  PwNative.pw_ws_close(s.id, code).
end
function join(s as Socket, room as Text) as Void
  let rooms as Map[Any, Any] be s.context.app.rooms.
  if not Collections.has(rooms, room) then
    set rooms[room] to [].
  end
  let members as List[Any] be Conversion.expect_list(rooms[room]).
  if not Collections.contains(members, s.id) then
    Collections.push(members, s.id).
    Collections.push(s.rooms, room).
  end
end
function leave(s as Socket, room as Text) as Void
  let rooms as Map[Any, Any] be s.context.app.rooms.
  if Collections.has(rooms, room) then
    let members as List[Any] be Conversion.expect_list(rooms[room]).
    let at as Int be Collections.index_of(members, s.id).
    if at >= 0 then
      Collections.remove_at(members, at).
    end
    if len(members) == 0 then
      Collections.remove(rooms, room).
    end
  end
  let mine as Int be Collections.index_of(s.rooms, room).
  if mine >= 0 then
    Collections.remove_at(s.rooms, mine).
  end
end
# Send to everyone in a room; returns how many sockets it reached.
function broadcast(app as App, room as Text, text as Text) as Int
  let sent as Int be 0.
  if Collections.has(app.rooms, room) then
    for id in Collections.concat(Conversion.expect_list(app.rooms[room]), []) do
      if PwNative.pw_ws_send(Conversion.expect_int(id), text) then
        set sent to sent + 1.
      end
    end
  end
  return sent.
end

let live_sockets as Map[Any, Any] be {}.

function socket_call(s as Socket, handler as Any, args as List[Any]) as Void
  if handler == nil then
    return.
  end
  let f as Func be Conversion.expect_func(handler).
  attempt
    if len(args) == 1 then
      f(s, args[0]).
    else
      f(s).
    end
    # handlers may have written to the session
    if s.context.session != nil then
      let state be session(s.context).
      if state.changed and not state.fresh then
        pw_as_store(s.context.app.sessions).save(PwNative.pw_sha256(state.id), state.data, Time.now() + session_ttl(s.context.app)).
        set state.changed to false.
      end
    end
  rescue e as Error
    log("error in WebSocket " + s.route.path + ": " + e.message).
    PwNative.pw_ws_close(s.id, 1011).
  end
end

function open_socket(c as Context) as Void
  if not Collections.has(c.app.sockets, c.path) then
    send_response(c.id, finish(c, error_response(c, 404, "There is no WebSocket at this address."))).
    return.
  end
  if not same_origin(c) then
    send_response(c.id, finish(c, error_response(c, 403, "Cross-site WebSocket refused"))).
    return.
  end
  # Admission runs through the middleware, so rate limits and guards apply.
  let verdict be Response { status: 500, headers: [], body: "", file: "" }.
  attempt
    set verdict to run_layers(c, c.app.middleware, 0, admit).
  rescue e as Error
    set verdict to failure(c, e).
  end
  if verdict.status != 101 then
    send_response(c.id, finish(c, verdict)).
    return.
  end
  if PwNative.pw_upgrade(c.id) then
    let s be Socket { id: c.id, context: c, route: pw_as_socket_route(c.app.sockets[c.path]), data: {}, rooms: [] }.
    set live_sockets[c.id] to s.
    socket_call(s, s.route.open, []).
  end
end
function admit(c as Context) as Any
  return Response { status: 101, headers: [], body: "", file: "" }.
end

function close_socket(id as Int) as Void
  if Collections.has(live_sockets, id) then
    let s be pw_as_socket(live_sockets[id]).
    Collections.remove(live_sockets, id).
    for room in Collections.concat(s.rooms, []) do
      leave(s, to_text(room)).
    end
    socket_call(s, s.route.close, []).
  end
end

# ---- development live reload ------------------------------------------------------------------------------

fix LIVE_JS as Text be "(function(){var b=null,u=new URL('live',document.currentScript.src).href.replace(/^http/,'ws');function box(t){var d=document.getElementById('pw-error');if(!t){if(d)d.remove();return}if(!d){d=document.createElement('pre');d.id='pw-error';document.body.appendChild(d)}var s=d.style;s.position='fixed';s.inset='0';s.margin='0';s.padding='24px';s.overflow='auto';s.background='#1b1b1f';s.color='#ffb4a9';s.font='14px/1.5 monospace';s.zIndex='99999';s.whiteSpace='pre-wrap';d.textContent=t}function go(){var w=new WebSocket(u);w.onmessage=function(e){var m=JSON.parse(e.data);if(m.boot){if(b&&b!==m.boot)location.reload();b=m.boot}if(m.reload)location.reload();if(m.css)document.querySelectorAll('link[rel=stylesheet]').forEach(function(l){var h=new URL(l.href);h.searchParams.set('dev',Date.now());l.href=h.href});if('error' in m)box(m.error)};w.onclose=function(){setTimeout(go,300)}}go()})();\n".

let dev_boot as Text be "".
let dev_css as Text be "".
let dev_other as Text be "".
let dev_error as Text be "".

function dev_paths(app as App) as List[Any]
  let dirs as List[Any] be ["views", "content"].
  for item in app.mounts do
    let m be pw_as_mount(item).
    Collections.push(dirs, m.dir).
  end
  return dirs.
end
function dev_problem() as Text
  let path as Text be Files.env_or("POORIA_WEB_DEV_ERROR", "").
  if path != "" and Files.exists(path) then
    return Files.read(path).
  end
  return "".
end
function dev_setup(app as App) as Void
  set dev_boot to PwNative.pw_random_token(8).
  set dev_css to PwNative.pw_fingerprint(dev_paths(app), ".css").
  set dev_other to PwNative.pw_fingerprint(dev_paths(app), "").
  on(app, "GET", "/_pw/live.js", function(c as Context) as Any
    return with_header(respond(200, "text/javascript; charset=utf-8", LIVE_JS), "Cache-Control", "no-store").
  end).
  socket(app, "/_pw/live", {"open": function(s as Socket) as Void
    join(s, "_pw_live").
    send_json(s, {"boot": dev_boot}).
    if dev_error != "" then
      send_json(s, {"error": dev_error}).
    end
  end}).
end
function dev_tick(app as App) as Void
  let problem as Text be dev_problem().
  if problem != dev_error then
    set dev_error to problem.
    broadcast(app, "_pw_live", JSON.stringify({"error": problem})).
  end
  let css as Text be PwNative.pw_fingerprint(dev_paths(app), ".css").
  let other as Text be PwNative.pw_fingerprint(dev_paths(app), "").
  if other == dev_other then
    return.
  end
  # The fingerprint is a sum over files: a CSS-only change moves both equally.
  let only_css as Bool be css != dev_css and PwNative.pw_fingerprint_delta(dev_other, other) == PwNative.pw_fingerprint_delta(dev_css, css).
  set dev_css to css.
  set dev_other to other.
  if only_css then
    broadcast(app, "_pw_live", "{\"css\":true}").
  else
    broadcast(app, "_pw_live", "{\"reload\":true}").
  end
end

# ---- serving -----------------------------------------------------------------------------------------------

function send_response(id as Int, r as Response) as Void
  if r.file != "" then
    PwNative.pw_respond_file(id, r.status, r.headers, r.file).
  else
    PwNative.pw_respond(id, r.status, r.headers, r.body).
  end
end

function client_address(app as App, remote as Text, headers as Map[Any, Any]) as Text
  if option(app.options, "trust_proxy", false) == true and Collections.has(headers, "x-forwarded-for") then
    # the last entry is the one our own proxy added
    let hops be Strings.split(to_text(headers["x-forwarded-for"]), ",").
    return Strings.trim(to_text(hops[len(hops) - 1])).
  end
  return remote.
end

function serve_request(app as App, e as Map[Any, Any]) as Void
  let id as Int be Conversion.expect_int(e["id"]).
  attempt
    let headers as Map[Any, Any] be Conversion.expect_map(e["headers"]).
    let c be make_context(app, id, to_text(e["method"]), to_text(e["target"]), client_address(app, to_text(e["remote"]), headers), headers, to_text(e["body"]), e["is_text"] == true, e["multipart"] == true).
    if e["upgrade"] == true then
      open_socket(c).
    else
      send_response(id, handle(c)).
    end
  rescue problem as Error
    # malformed query strings and responses the transport refused
    let status as Int be 500.
    if problem.kind == "input" or Strings.starts_with(problem.message, ABORT) then
      set status to 400.
    else
      log("error: " + problem.message).
    end
    PwNative.pw_respond(id, status, ["Content-Type", "text/plain; charset=utf-8"], status_title(status) + "\n").
  end
end

function limits(app as App) as Map[Any, Any]
  let out as Map[Any, Any] be {}.
  for k in ["max_header", "max_body", "max_message", "request_timeout_ms", "idle_timeout_ms"] do
    if Collections.has(app.options, k) then
      set out[k] to app.options[k].
    end
  end
  return out.
end

let timers as List[Any] be [].
# Call `job` about every `ms` milliseconds while the server is running.
function every(ms as Int, job as Func) as Void
  Collections.push(timers, {"ms": ms, "next": Time.now() + ms, "job": job}).
end
function run_timers() as Int
  let wait as Int be 1000.
  for t in timers do
    let timer as Map[Any, Any] be Conversion.expect_map(t).
    let now as Int be Time.now().
    if Conversion.expect_int(timer["next"]) <= now then
      set timer["next"] to now + Conversion.expect_int(timer["ms"]).
      attempt
        let job as Func be Conversion.expect_func(timer["job"]).
        job().
      rescue e as Error
        log("error in a timer: " + e.message).
      end
    end
    let left as Int be Conversion.expect_int(timer["next"]) - Time.now().
    if left < wait then
      set wait to left.
    end
  end
  if wait < 0 then
    return 0.
  end
  return wait.
end

# Serve until SIGINT or SIGTERM. Under `pooria-web export` and `routes` the
# same call writes the site or prints the route table instead.
function run(app as App) as Void
  if Files.env_or("POORIA_WEB_ROUTES", "") != "" then
    print_routes(app).
    return.
  end
  let target as Text be Files.env_or("POORIA_WEB_EXPORT", "").
  if target != "" then
    export(app, target).
    return.
  end
  let host as Text be to_text(option(app.options, "host", Files.env_or("HOST", "127.0.0.1"))).
  let port as Int be Conversion.expect_int(option(app.options, "port", to_int(Files.env_or("PORT", "8000")))).
  let dev as Bool be app.mode == "development".
  if dev then
    dev_setup(app).
    every(300, function() as Void
      dev_tick(app).
    end).
  end
  let bound as Int be PwNative.pw_serve(host, port, to_int(Files.env_or("POORIA_WEB_FD", "-1")), limits(app)).
  if Files.env_or("POORIA_WEB_QUIET", "") == "" then
    log("listening on http://" + host + ":" + to_text(bound) + " (" + app.mode + ")").
  end
  if option(app.options, "generated_secret", false) == true then
    log("POORIA_WEB_SECRET is not set: using a temporary key, so open forms expire when the server restarts").
  end
  let running as Bool be true.
  while running do
    let wait as Int be run_timers().
    let e as Any be PwNative.pw_poll(wait).
    if e != nil then
      let event as Map[Any, Any] be Conversion.expect_map(e).
      let kind as Text be to_text(event["type"]).
      if kind == "request" then
        serve_request(app, event).
      else if kind == "message" then
        if Collections.has(live_sockets, event["id"]) then
          let s be pw_as_socket(live_sockets[event["id"]]).
          socket_call(s, s.route.message, [event["text"]]).
        end
      else if kind == "close" then
        close_socket(Conversion.expect_int(event["id"])).
      else
        set running to false.
      end
    end
  end
  PwNative.pw_stop().
end

function print_routes(app as App) as Void
  for item in app.routes do
    let r be pw_as_route(item).
    let line as Text be r.method + Strings.repeat(" ", 8 - Strings.length(r.method)) + r.pattern.
    if r.name != "" then
      set line to line + "  (" + r.name + ")".
    end
    print(line).
  end
  for path in app.sockets do
    print("WS      " + to_text(path)).
  end
  for item in app.mounts do
    let m be pw_as_mount(item).
    if m.prefix != "/_pw" then
      print("FILES   " + m.prefix + " -> " + m.dir).
    end
  end
end

# ---- static export --------------------------------------------------------------------------------------------

function export_file(dir as Text, path as Text, media as Text) as Text
  let parts as List[Any] be Router.decode_segments(path).
  let out as Text be dir.
  for part in parts do
    let name as Text be to_text(part).
    if name == ".." or name == "." or Strings.contains(name, "/") or Strings.contains(name, Strings.chr(92)) then
      raise "cannot export the path " + path.
    end
    set out to out + "/" + name.
  end
  if Strings.starts_with(media, "text/html") and not Strings.ends_with(out, ".html") then
    return out + "/index.html".
  end
  if len(parts) == 0 then
    return dir + "/index.html".
  end
  return out.
end

function write_export(dir as Text, path as Text, r as Response) as Text
  let out as Text be export_file(dir, path, header_value(r.headers, "content-type")).
  let parts be Strings.split(out, "/").
  Collections.pop(parts).
  PwNative.pw_mkdirs(Strings.join(parts, "/")).
  if r.file != "" then
    Files.copy(r.file, out).
  else
    Files.write(out, r.body).
  end
  return out.
end

function export_request(app as App, path as Text) as Response
  let c be make_context(app, 0, "GET", path, "export", {"host": "export", "accept": "text/html"}, "", true, false).
  set c.exporting to true.
  let r be Response { status: 500, headers: [], body: "", file: "" }.
  attempt
    set r to run_layers(c, c.app.middleware, 0, route_request).
  rescue e as Error
    if Strings.starts_with(e.message, ABORT) then
      return failure(c, e).
    end
    raise "cannot export " + path + ": " + e.message.
  end
  return r.
end

function copy_tree(source as Text, target as Text) as Int
  PwNative.pw_mkdirs(target).
  let n as Int be 0.
  for item in Files.list(source) do
    let name as Text be to_text(item).
    let src as Text be Files.join(source, name).
    if not Strings.starts_with(name, ".") and not Files.is_symlink(src) then
      if Files.is_dir(src) then
        set n to n + copy_tree(src, Files.join(target, name)).
      else
        Files.copy(src, Files.join(target, name)).
        set n to n + 1.
      end
    end
  end
  return n.
end

# Render every GET route into `dir`, plus static files and 404.html. Routes
# with parameters are rendered for the values given with exports(). Anything
# that needs a server stops the export with an explanation.
function export(app as App, dir as Text) as Void
  let pages as Int be 0.
  let files as Int be 0.
  PwNative.pw_mkdirs(dir).
  for item in app.mounts do
    let m be pw_as_mount(item).
    if Files.is_dir(m.dir) then
      set files to files + copy_tree(m.dir, dir + "/" + Strings.join(Router.split(m.prefix), "/")).
    end
  end
  for item in app.routes do
    let r be pw_as_route(item).
    let dynamic as Bool be Strings.contains(r.pattern, "/:") or Strings.contains(r.pattern, "/*").
    if r.method != "GET" then
      print("skipped  " + r.method + " " + r.pattern + " (needs a server)").
    else if dynamic and len(r.export_params) == 0 then
      print("skipped  GET " + r.pattern + " (no WebApp.exports values)").
    else
      let targets as List[Any] be [r.pattern].
      if dynamic then
        set targets to [].
        for params in r.export_params do
          Collections.push(targets, Router.build(r.pattern, Conversion.expect_map(params))).
        end
      end
      for target in targets do
        let page be export_request(app, to_text(target)).
        if page.status != 200 then
          raise "cannot export " + to_text(target) + ": it answered " + to_text(page.status).
        end
        write_export(dir, to_text(target), page).
        print("page     " + to_text(target)).
        set pages to pages + 1.
      end
    end
  end
  let missing be export_request(app, "/404.html").
  if missing.status == 404 then
    Files.write(dir + "/404.html", missing.body).
  end
  # GitHub Pages would otherwise run Jekyll and drop paths starting with _
  Files.write(dir + "/.nojekyll", "").
  print("exported " + to_text(pages) + " pages and " + to_text(files) + " files to " + dir).
end
