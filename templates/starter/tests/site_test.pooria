# pooria-web test
use WebApp.
use Strings.
use "../site".

let app be site.build().

let hello be WebApp.request(app, "GET", "/hello/%3Cb%3E", {}, "").
assert(hello.status == 200, "the page answers").
assert(Strings.contains(hello.body, "Hello, &lt;b&gt;"), "the name is escaped").
assert(WebApp.request(app, "GET", "/nothing", {}, "").status == 404, "unknown pages are 404").
