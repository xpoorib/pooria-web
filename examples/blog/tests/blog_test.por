# Run from the blog directory: pooria-web test
use WebApp.
use Strings.
use "../blog".

let app be blog.build().
let home be WebApp.request(app, "GET", "/", {}, "").
assert(home.status == 200, "home answers").
assert(Strings.find(home.body, "Mending a kite") < Strings.find(home.body, "Reading a tide table"), "newest first").
let post be WebApp.request(app, "GET", "/posts/tide-tables", {}, "").
assert(Strings.contains(post.body, "<strong>times and heights</strong>"), "Markdown is rendered").
let missing be WebApp.request(app, "GET", "/posts/../app", {}, "").
assert(missing.status == 404, "unknown posts are 404").
assert(Strings.contains(WebApp.request(app, "GET", "/feed.xml", {}, "").body, "<entry>"), "the feed lists posts").
