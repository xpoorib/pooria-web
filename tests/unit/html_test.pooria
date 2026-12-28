use Html.
use Strings.
use Collections.

function raises(body as Func) as Bool
  attempt
    body().
  rescue e as Error
    return true.
  end
  return false.
end

assert(Html.render(Html.p({}, ["<b> & \"q\" 'a'"])) == "<p>&lt;b&gt; &amp; &quot;q&quot; &#39;a&#39;</p>", "text is escaped").
assert(Html.render(Html.p({"title": "\"><script>"}, [])) == "<p title=\"&quot;&gt;&lt;script&gt;\"></p>", "attributes are escaped").
assert(Html.render([nil, true, false, 1, 2.5, ["a", [Html.el("br", {}, [])]]]) == "12.5a<br>", "children of every kind").
assert(Html.render(Html.field({"disabled": true, "checked": false, "value": nil, "key": 1})) == "<input disabled>", "boolean attributes").

for url in ["javascript:alert(1)", " JaVa\tScript:alert(1)", "\njavascript:x", "data:text/html,x", "vbscript:x", "javascript&colon;x:"] do
  assert(Html.safe_url(to_text(url), false) == "about:invalid", "blocked: " + to_text(url)).
end
for url in ["/a?b=c:d", "a/b:c", "#x:y", "https://a.b", "mailto:a@b.c", "?q=javascript:1", "", "page"] do
  assert(Html.safe_url(to_text(url), false) == url, "allowed: " + to_text(url)).
end
assert(Html.safe_url("data:image/png;base64,xx", true) == "data:image/png;base64,xx", "inline images").
assert(Html.safe_url("data:image/svg+xml,x", true) == "about:invalid", "but not SVG").

assert(raises(function() as Any
  return Html.render(Html.p({"onclick": "x()"}, [])).
end), "inline handlers are refused").
assert(raises(function() as Any
  return Html.render(Html.p({"a b": "x"}, [])).
end), "attribute names are checked").
assert(raises(function() as Any
  return Html.render(Html.el("img src=x", {}, [])).
end), "tag names are checked").
assert(raises(function() as Any
  return Html.render(Html.el("script", {}, ["x"])).
end), "script text is refused").
assert(raises(function() as Any
  return Html.render({"a": 1}).
end), "maps are not content").

let data as Text be Html.render(Html.data("d", {"x": "</script><!--"})).
assert(not Strings.contains(Strings.slice(data, 10, Strings.length(data) - 9), "<"), "data cannot close its element").

Html.set_base("/app").
assert(Html.render(Html.a({"href": "/x"}, [])) == "<a href=\"/app/x\"></a>", "rooted URLs get the base").
assert(Html.render(Html.a({"href": "//cdn.example/x"}, [])) == "<a href=\"//cdn.example/x\"></a>", "others do not").
Html.set_base("").
