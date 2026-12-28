use WebApp.
use Strings.
use "../site".

let app be site.build().
for path in ["/", "/guide", "/client", "/deployment", "/security", "/architecture"] do
  let r be WebApp.request(app, "GET", to_text(path), {}, "").
  assert(r.status == 200, to_text(path) + " renders").
  assert(not Strings.contains(r.body, ".md\""), to_text(path) + " links to pages, not to files").
end
