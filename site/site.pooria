# The project's own site: README.md and docs/ rendered by the framework, and
# exported to GitHub Pages by .github/workflows/pages.yml.
use WebApp.
use Html.
use Markdown.
use Files.
use Strings.
use Collections.

fix PAGES as List[Any] be [
  ["guide", "Application guide"], ["client", "Browser programs"], ["deployment", "Deployment"],
  ["security", "Security"], ["architecture", "Architecture"]
].
fix REPOSITORY as Text be "https://github.com/xpoorib/pooria-web".

# Links between Markdown files become links between pages.
function with_links(source as Text) as Text
  let out as Text be Strings.replace(source, "](examples/", "](" + REPOSITORY + "/tree/main/examples/").
  for item in PAGES do
    let name as Text be to_text(item[0]).
    set out to Strings.replace(Strings.replace(out, "](docs/" + name + ".md)", "](/" + name + ")"), "](" + name + ".md)", "](/" + name + ")").
  end
  return out.
end

function page(c as Context, title as Text, body as Any) as Node
  let links as List[Any] be [].
  for item in Collections.concat([["", "Overview"]], PAGES) do
    let href as Text be "/" + to_text(item[0]).
    let attrs as Map[Any, Any] be {"href": href}.
    if c.path == href then
      set attrs["aria-current"] to "page".
    end
    Collections.push(links, Html.li({}, [Html.a(attrs, [item[1]])])).
  end
  Collections.push(links, Html.li({}, [Html.a({"href": REPOSITORY}, ["Source"])])).
  return Html.document(title, [Html.stylesheet(WebApp.asset(c.app, "/assets/docs.css"))], [
    Html.nav({"aria-label": "Documentation"}, [Html.ul({}, links)]),
    Html.main({}, [body])
  ]).
end

function build() as App
  let app be WebApp.create({}).
  WebApp.static(app, "/assets", "public").
  WebApp.get(app, "/", function(c as Context) as Any
    return page(c, "POORIA Web", Markdown.render(with_links(Files.read("../README.md")))).
  end).
  for item in PAGES do
    let name as Text be to_text(item[0]).
    let title as Text be to_text(item[1]).
    WebApp.get(app, "/" + name, function(c as Context) as Any
      return page(c, title + " - POORIA Web", Markdown.render(with_links(Files.read("../docs/" + name + ".md")))).
    end).
  end
  WebApp.on_error(app, function(c as Context, status as Int, message as Text) as Any
    return page(c, WebApp.status_title(status), Html.fragment([Html.h1({}, [WebApp.status_title(status)]), Html.p({}, [message])])).
  end).
  return app.
end
