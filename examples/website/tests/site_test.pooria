use WebApp.
use Strings.
use "../site".
use "../components/Catalogue".

let app be site.build().
function get(path as Text) as Response
  return WebApp.request(app, "GET", path, {}, "").
end
assert(Strings.contains(get("/").body, "10 of 10 tools"), "the catalogue is in the page before any program runs").
assert(Strings.contains(get("/tools/sds-drill").body, "<h1>SDS hammer drill</h1>"), "tool page").
assert(get("/tools/laser").status == 404, "unknown tool").
assert(Strings.contains(get("/visit").body, "<td>09:30 to 13:00</td>"), "the template renders").

let tools as List[Any] be [
  {"slug": "a", "name": "Plane", "kind": "Wood", "days": 1, "power": false, "about": "low angle"},
  {"slug": "b", "name": "Sander", "kind": "Wood", "days": 1, "power": true, "about": "belt"}
].
function count(search as Text, kind as Text, unpowered as Bool) as Int
  return len(Catalogue.matching(tools, Filter { search: search, kind: kind, unpowered: unpowered })).
end
assert(count("", "", false) == 2 and count(" ANGLE ", "", false) == 1, "search ignores case and spaces").
assert(count("", "Wood", true) == 1 and count("", "Garden", false) == 0, "filters combine").
