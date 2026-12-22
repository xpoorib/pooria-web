use Forms.
use Html.
use Strings.
use Collections.
use Conversion.

let s be Forms.schema([
  Forms.text("name", {"required": true, "min": 2, "max": 5}),
  Forms.text("email", {"email": true}),
  Forms.whole("age", {"min": 18, "max": 99}),
  Forms.number("price", {"default": 1}),
  Forms.checkbox("terms", {"required": true}),
  Forms.choice("size", {"options": [["s", "Small"], ["l", "Large"]]}),
  Forms.multiline("note", {}),
  Forms.password("pw", {}),
  Forms.password("again", {"same_as": "pw"})
]).
let good as Map[Any, Any] be {"name": " Zoë ", "email": "a.b+c@example.co", "age": "42", "price": "2.5", "terms": "on", "size": "l", "note": "a\nb", "pw": " x ", "again": " x ", "admin": "1"}.
let r be Forms.validate(s, good).
assert(r.ok, "valid input: " + to_text(r.errors)).
assert(r.values["name"] == "Zoë" and r.values["age"] == 42 and r.values["price"] == 2.5 and r.values["terms"] == true, "values are converted").
assert(r.values["pw"] == " x ", "passwords are not trimmed").
assert(not Collections.has(r.values, "admin"), "undeclared fields are dropped").

function errors(change as Map[Any, Any]) as Map[Any, Any]
  let raw as Map[Any, Any] be {}.
  for k in good do
    set raw[k] to good[k].
  end
  for k in change do
    set raw[k] to change[k].
  end
  return Forms.validate(s, raw).errors.
end
for bad in [
  {"name": ""}, {"name": "x"}, {"name": "abcdef"}, {"name": "a\nb"}, {"name": ["x"]}, {"name": 12},
  {"email": "a@b"}, {"email": "a b@c.d"}, {"email": "@c.d"}, {"email": "a@-c.d"}, {"email": "a@c..d"}, {"email": "a@b@c.d"},
  {"age": "17"}, {"age": "100"}, {"age": "4.5"}, {"age": "0x20"}, {"age": "99999999999999999999999"}, {"age": true},
  {"price": "abc"}, {"price": "1e9"}, {"terms": "no"}, {"size": "m"}, {"again": "y"}
] do
  assert(len(errors(Conversion.expect_map(bad))) == 1, "rejected: " + to_text(bad)).
end
assert(len(errors({"age": 42, "price": 3, "terms": true})) == 0, "JSON types are accepted").

let html as Text be Html.render(Forms.fields(s, Forms.validate(s, {"name": "<", "pw": "secret", "note": "\nx"}))).
assert(Strings.contains(html, "value=\"&lt;\""), "input comes back escaped").
assert(not Strings.contains(html, "secret"), "passwords never come back").
assert(Strings.contains(html, "aria-invalid=\"true\"") and Strings.contains(html, "for=\"f-name\""), "errors and labels are linked").

let both be Forms.also(Forms.schema([Forms.whole("low", {}), Forms.whole("high", {})]), function(v as Map[Any, Any], e as Map[Any, Any]) as Void
  if v["low"] > v["high"] then
    set e["high"] to "Must be above low".
  end
end).
assert(not Forms.validate(both, {"low": 3, "high": 2}).ok, "checks across fields").
