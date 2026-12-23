use Router.
use Conversion.

native pw_as_route(v as Any) as Route.

let nop be function() as Any
  return nil.
end.
let routes as List[Any] be [
  Router.route("GET", "/", nop, []),
  Router.route("GET", "/p/*rest", nop, []),
  Router.route("GET", "/p/:slug", nop, []),
  Router.route("GET", "/p/:id<int>", nop, []),
  Router.route("GET", "/p/new", nop, []),
  Router.route("POST", "/p/:slug/tags/:tag", nop, [])
].
function hit(path as Text) as Text
  let m be Router.find(routes, "GET", path).
  if m.route == nil then
    return "none".
  end
  return pw_as_route(m.route).pattern.
end
assert(hit("/") == "/", "root").
assert(hit("/p/new") == "/p/new", "literals first").
assert(hit("/p/12") == "/p/:id<int>", "then typed parameters").
assert(hit("/p/x") == "/p/:slug", "then parameters").
assert(hit("/p/x/y") == "/p/*rest", "then the rest").
assert(hit("/p/x/") == "/p/:slug", "a trailing slash is ignored").
assert(hit("/q") == "none", "no match").
assert(hit("/p/999999999999999999999") == "/p/:slug", "integers must fit").
let m be Router.find(routes, "POST", "/p/a%20b/tags/x%2Fy").
assert(m.params["slug"] == "a b" and m.params["tag"] == "x/y", "decoded after splitting").
assert(len(Router.find(routes, "PUT", "/p/new").allow) == 2, "allowed methods are listed once").
assert(Router.build("/p/:slug/tags/:tag", {"slug": "a/b", "tag": "ü?"}) == "/p/a%2Fb/tags/%C3%BC%3F", "building encodes").
assert(Router.build("/p/*rest", {"rest": "a/b c"}) == "/p/a/b%20c", "a rest keeps its slashes").
