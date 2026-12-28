use WebApp.
use Html.
use "components/Counter".

function page(app as App, title as Text, body as List[Any]) as Node
  return Html.document(title, [Html.stylesheet(WebApp.asset(app, "/assets/app.css")), WebApp.client(app)], [
    Html.main({}, body)
  ]).
end

function build() as App
  let app be WebApp.create({}).
  WebApp.static(app, "/assets", "public").

  WebApp.get(app, "/", function(c as Context) as Any
    return page(app, "New POORIA site", [
      Html.h1({}, ["It works"]),
      Html.p({}, ["This page was rendered on the server by ", Html.code({}, ["site.por"]), "."]),
      Html.p({}, ["The button below runs ", Html.code({}, ["components/Counter.por"]), " in your browser:"]),
      Html.island("counter", {"start": 0}, Counter.view(0, nil)),
      Html.p({}, [Html.a({"href": "/hello/you"}, ["A page with a parameter"])])
    ]).
  end).

  let hello be WebApp.get(app, "/hello/:name", function(c as Context) as Any
    return page(app, "Hello", [Html.h1({}, ["Hello, " + WebApp.param(c, "name")]), Html.a({"href": "/"}, ["Back"])]).
  end).
  WebApp.exports(hello, [{"name": "you"}]).

  return app.
end
