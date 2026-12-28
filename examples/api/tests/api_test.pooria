use WebApp.
use Files.
use JSON.
use Conversion.
use "../api".

fix KEY as Text be "test-key-test-key-test-key".
Files.set_env("API_KEY", KEY).
let dir as Text be Files.temp_dir().
let app be api.build(Files.join(dir, "test.pdb")).

let json as Map[Any, Any] be {"content-type": "application/json"}.
function parsed(r as Response) as Map[Any, Any]
  return Conversion.expect_map(JSON.parse(r.body)).
end

assert(WebApp.request(app, "POST", "/api/books", json, "{}").status == 401, "writing needs a token").
assert(WebApp.request(app, "POST", "/api/token", json, "{\"key\":\"wrong\"}").status == 401, "a wrong key is refused").
let granted be parsed(WebApp.request(app, "POST", "/api/token", json, JSON.stringify({"key": KEY}))).
let auth as Map[Any, Any] be {"content-type": "application/json", "authorization": "Bearer " + to_text(granted["token"])}.

let bad be WebApp.request(app, "POST", "/api/books", auth, "{\"title\":\"\",\"pages\":0}").
assert(bad.status == 422, "invalid input is 422").
let fields as Map[Any, Any] be Conversion.expect_map(Conversion.expect_map(parsed(bad)["error"])["fields"]).
assert(len(fields) == 3, "every invalid field is reported").

let made be WebApp.request(app, "POST", "/api/books", auth, "{\"title\":\"Shahnameh\",\"author\":\"Ferdowsi\",\"pages\":990,\"id\":77}").
assert(made.status == 201, "a valid book is created").
assert(WebApp.response_header(made, "location") == "/api/books/1", "ids are chosen by the server").
assert(parsed(WebApp.request(app, "GET", "/api/books/1", {}, ""))["title"] == "Shahnameh", "it can be read back").
assert(WebApp.request(app, "PUT", "/api/books/1", auth, "{\"title\":\"Shahnameh\",\"author\":\"F.\",\"pages\":1}").status == 200, "it can be replaced").
assert(parsed(WebApp.request(app, "GET", "/api/books", {}, ""))["total"] == 1, "the list counts it").
assert(WebApp.request(app, "DELETE", "/api/books/1", auth, "").status == 204, "it can be deleted").
assert(WebApp.request(app, "GET", "/api/books/1", {}, "").status == 404, "and is gone").
assert(WebApp.request(app, "GET", "/api/books/x", {}, "").status == 404, "ids are numbers").
assert(WebApp.request(app, "POST", "/api/books", auth, "{oops").status == 400, "broken JSON is 400").
Files.remove_all(dir).
