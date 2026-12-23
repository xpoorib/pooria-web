# Run from the dashboard directory: pooria-web test
use WebApp.
use Files.
use Strings.
use "../board".
use "../components/Jobs".

let dir as Text be Files.temp_dir().
let app be board.build(Files.join(dir, "test.pdb")).

let home be WebApp.request(app, "GET", "/", {}, "").
assert(home.status == 303 and WebApp.response_header(home, "location") == "/login?next=/", "pages require an account").
assert(WebApp.response_header(WebApp.request(app, "GET", "/login", {}, ""), "location") == "/setup", "the first visit sets up the account").
assert(WebApp.request(app, "POST", "/jobs", {"content-type": "application/x-www-form-urlencoded"}, "item=x").status == 403, "forms need a CSRF token").
assert(Jobs.matches({"id": 4, "item": "Radio", "customer": "Ines"}, " ine "), "search ignores case and spaces").
Files.remove_all(dir).
