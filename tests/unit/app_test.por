# The request pipeline without a network
use WebApp.
use Html.
use Strings.
use Collections.
use Database.
use PooriaDB.
use Files.
use Auth.

let app be WebApp.create({"secret": "0123456789012345678901234567890123456789"}).
let order as List[Any] be [].
WebApp.middleware(app, function(c as Context, next as Func) as Any
  Collections.push(order, "in").
  let r be next().
  Collections.push(order, "out").
  return r.
end).
let page be WebApp.named(WebApp.get(app, "/p/:name", function(c as Context) as Any
  Collections.push(order, "page").
  return Html.p({}, [WebApp.param(c, "name")]).
end), "page").
WebApp.guarded(page, function(c as Context, next as Func) as Any
  Collections.push(order, "guard").
  return next().
end).
WebApp.resource(app, "/api/things", {
  "index": function(c as Context) as Any
    return [1, 2].
  end,
  "remove": function(c as Context) as Any
    return nil.
  end
}).
WebApp.get(app, "/token", function(c as Context) as Any
  return Auth.issue_token(c, {"id": 7}, 60000).
end).
WebApp.get(app, "/stale", function(c as Context) as Any
  return Auth.issue_token(c, {"id": 7}, -1).
end).
WebApp.guarded(WebApp.get(app, "/claims", function(c as Context) as Any
  return c.state["claims"].
end), Auth.token_required()).

function get(path as Text, headers as Map[Any, Any]) as Response
  return WebApp.request(app, "GET", path, headers, "").
end
assert(get("/p/x", {}).body == "<p>x</p>", "handlers can return nodes").
assert(Strings.join(order, " ") == "in guard page out", "middleware wraps the route").
assert(get("/none", {}).status == 404 and len(order) == 6, "middleware sees missing pages").
assert(WebApp.url_for(app, "page", {"name": "a b"}) == "/p/a%20b", "named routes").
assert(get("/api/things", {}).body == "[1,2]", "lists become JSON").
assert(WebApp.request(app, "DELETE", "/api/things/3", {}, "").status == 204, "nil becomes 204").
assert(WebApp.request(app, "POST", "/api/things", {"content-type": "application/json"}, "{}").status == 405, "missing actions are 405").
assert(Strings.contains(get("/none", {"accept": "application/json"}).body, "\"status\":404"), "errors follow Accept").

let token as Text be get("/token", {}).body.
assert(get("/claims", {"authorization": "Bearer " + token}).body == "{\"id\":7}", "signed tokens").
assert(get("/claims", {"authorization": "Bearer x" + token}).status == 401, "changed tokens fail").
assert(get("/claims", {"authorization": "Bearer " + get("/stale", {}).body}).status == 401, "expired tokens fail").
assert(get("/claims", {}).status == 401, "no token").

# CORS: listed origins only, and never with cookies
WebApp.middleware(app, WebApp.cors(["https://ok.example"])).
assert(WebApp.response_header(get("/api/things", {"origin": "https://ok.example"}), "access-control-allow-origin") == "https://ok.example", "listed origin").
assert(WebApp.response_header(get("/api/things", {"origin": "https://no.example"}), "access-control-allow-origin") == "", "other origin").
assert(WebApp.request(app, "OPTIONS", "/api/things", {"origin": "https://ok.example", "access-control-request-method": "GET"}, "").status == 204, "preflight").

# database helpers
let dir as Text be Files.temp_dir().
let steps as List[Any] be [["1", "CREATE TABLE t (id INT PRIMARY KEY, v TEXT)"], ["2", ["INSERT INTO t (id, v) VALUES (5, 'x')"]]].
let db as Int be Database.open(dir + "/a.pdb", steps).
assert(Database.migrate(db, steps) == 0, "migrations run once").
assert(Database.next_id(db, "t") == 6 and Database.scalar(db, "SELECT COUNT(*) FROM t", []) == 1, "lookups").
let failed as Bool be false.
attempt
  Database.migrate(db, [["3", ["INSERT INTO t (id, v) VALUES (9, 'y')", "BROKEN"]]]).
rescue e as Error
  set failed to true.
end
assert(failed and Database.first(db, "SELECT id FROM t WHERE id = ?", [9]) == nil, "a failed migration leaves nothing behind").
Database.insert(db, "t", {"id": 7, "v": "'); DROP TABLE t; --"}).
assert(Database.scalar(db, "SELECT v FROM t WHERE id = ?", [7]) == "'); DROP TABLE t; --", "values are bound").
set failed to false.
attempt
  Database.insert(db, "t", {"id) VALUES (1); --": 1}).
rescue e as Error
  set failed to true.
end
assert(failed, "column names are checked").
PooriaDB.close(db).
Files.remove_all(dir).

# rate limits: a burst gets no second allowance when a window ends inside it
use Time.
let limited be WebApp.create({}).
WebApp.guarded(WebApp.get(limited, "/", function(c as Context) as Any
  return "ok".
end), WebApp.rate_limit(5, 1000)).
function hit() as Int
  return WebApp.request(limited, "GET", "/", {}, "").status.
end
let boundary as Int be (Time.now() / 1000 + 1) * 1000.
if boundary - Time.now() < 200 then
  set boundary to boundary + 1000.
end
while Time.now() < boundary - 60 do
  Time.sleep(5).
end
for i from 1 to 5 do
  assert(hit() == 200, "within the limit").
end
while Time.now() < boundary + 20 do
  Time.sleep(5).
end
let allowed as Int be 0.
for i from 1 to 5 do
  if hit() == 200 then
    set allowed to allowed + 1.
  end
end
assert(allowed <= 1, "after the boundary: " + to_text(allowed)).
