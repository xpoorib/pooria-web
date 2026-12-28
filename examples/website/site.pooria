# A small public website: shared components, a template, and a catalogue that
# filters in the browser. Every page can be exported as a static file.
use WebApp.
use Html.
use Views.
use Files.
use JSON.
use Collections.
use Conversion.
use "components/Catalogue".

function link(c as Context, href as Text, label as Text) as Node
  let attrs as Map[Any, Any] be {"href": href}.
  if c.path == href then
    set attrs["aria-current"] to "page".
  end
  return Html.a(attrs, [label]).
end

function page(c as Context, title as Text, body as List[Any]) as Node
  return Html.document(title + " - Canal Street Tool Library", [
    Html.stylesheet(WebApp.asset(c.app, "/assets/site.css")), WebApp.client(c.app)
  ], [
    Html.header({}, [
      Html.a({"href": "/", "class": "name"}, ["Canal Street Tool Library"]),
      Html.nav({"aria-label": "Main"}, [link(c, "/", "Tools"), link(c, "/visit", "Visit")])
    ]),
    Html.main({}, body)
  ]).
end

function build() as App
  let app be WebApp.create({}).
  let tools as List[Any] be Conversion.expect_list(JSON.parse(Files.read("content/tools.json"))).
  WebApp.static(app, "/assets", "public").

  WebApp.get(app, "/", function(c as Context) as Any
    let first as Node be Catalogue.view(tools, Filter { search: "", kind: "", unpowered: false }, [], Actions { search: nil, kind: nil, unpowered: nil, keep: nil }).
    return page(c, "Tools", [
      Html.h1({}, ["Borrow the drill. Keep the shelf."]),
      Html.p({"class": "lead"}, ["Members can borrow any tool here, for three days to two weeks. Make a list before you come in; it stays in this browser."]),
      Html.island("catalogue", {"tools": tools}, first)
    ]).
  end).

  let slugs as List[Any] be [].
  for item in tools do
    Collections.push(slugs, {"slug": Conversion.expect_map(item)["slug"]}).
  end
  WebApp.exports(WebApp.get(app, "/tools/:slug", function(c as Context) as Any
    for item in tools do
      let t as Map[Any, Any] be Conversion.expect_map(item).
      if t["slug"] == WebApp.param(c, "slug") then
        return page(c, to_text(t["name"]), [
          Html.h1({}, [t["name"]]),
          Html.p({"class": "lead"}, [t["about"]]),
          Html.el("dl", {}, [
            Html.el("dt", {}, ["Loan"]), Html.el("dd", {}, [t["days"], " days"]),
            Html.el("dt", {}, ["Bring"]), Html.el("dd", {}, [t["bring"]])
          ]),
          Html.p({}, [Html.a({"href": "/"}, ["All tools"])])
        ]).
      end
    end
    WebApp.abort(404, "We have no tool by that name.").
    return nil.
  end), slugs).

  WebApp.get(app, "/visit", function(c as Context) as Any
    return page(c, "Visit", [Views.render("visit", {
      "address": "14 Canal Street, behind the old print works", "fee": 24, "limit": 4,
      "hours": [
        {"day": "Tuesday", "open": "17:00 to 20:00"},
        {"day": "Thursday", "open": "17:00 to 20:00"},
        {"day": "Saturday", "open": "09:30 to 13:00"}
      ]
    })]).
  end).

  WebApp.on_error(app, function(c as Context, status as Int, message as Text) as Any
    return page(c, WebApp.status_title(status), [
      Html.h1({}, [WebApp.status_title(status)]), Html.p({}, [message]), Html.p({}, [Html.a({"href": "/"}, ["All tools"])])
    ]).
  end).
  return app.
end
