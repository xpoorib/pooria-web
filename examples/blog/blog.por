# A blog: Markdown files in content/, server-rendered or exported as static
# files, with an Atom feed.
use WebApp.
use Html.
use Markdown.
use Files.
use Collections.
use Conversion.
use Strings.

type Post { slug as Text, title as Text, date as Text, summary as Text, body as Text }
native pw_as_post(v as Any) as Post.

function load_post(file as Text) as Post
  let doc be Markdown.load("content/" + file).
  for key in ["title", "date", "summary"] do
    if not Collections.has(doc.meta, key) then
      raise "content/" + file + " has no '" + to_text(key) + "' in its front matter".
    end
  end
  return Post {
    slug: Strings.replace(file, ".md", ""), title: to_text(doc.meta["title"]),
    date: to_text(doc.meta["date"]), summary: to_text(doc.meta["summary"]), body: doc.body
  }.
end

# Newest first. Files are read on each request, so edits show immediately.
function posts() as List[Any]
  let by_date as Map[Any, Any] be {}.
  for item in Files.list("content") do
    let file as Text be to_text(item).
    if Strings.ends_with(file, ".md") then
      let p be load_post(file).
      set by_date[p.date + " " + p.slug] to p.
    end
  end
  let out as List[Any] be [].
  for key in Collections.reverse(Collections.sort(Collections.keys(by_date))) do
    Collections.push(out, by_date[key]).
  end
  return out.
end

function layout(app as App, title as Text, body as List[Any]) as Node
  return Html.document(title, [
    Html.stylesheet(WebApp.asset(app, "/assets/blog.css")),
    Html.el("link", {"rel": "alternate", "type": "application/atom+xml", "href": "/feed.xml", "title": "Field Notes"}, [])
  ], [
    Html.header({"class": "masthead"}, [Html.a({"href": "/"}, ["Field Notes"])]),
    Html.main({}, body),
    Html.footer({}, ["Written in Markdown, rendered by POORIA. ", Html.a({"href": "/feed.xml"}, ["Atom feed"])])
  ]).
end

function entry(item as Any) as Any
  let p be pw_as_post(item).
  return Html.article({"class": "entry"}, [
    Html.el("time", {"datetime": p.date}, [p.date]),
    Html.h2({}, [Html.a({"href": "/posts/" + p.slug}, [p.title])]),
    Html.p({}, [p.summary])
  ]).
end

function feed(site as Text) as Text
  let items as List[Any] be [].
  let updated as Text be "1970-01-01".
  for item in posts() do
    let p be pw_as_post(item).
    if p.date > updated then
      set updated to p.date.
    end
    let url as Text be site + Html.with_base("/posts/" + p.slug).
    Collections.push(items, Html.el("entry", {}, [
      Html.el("title", {}, [p.title]), Html.el("id", {}, [url]),
      Html.el("updated", {}, [p.date + "T00:00:00Z"]), Html.el("summary", {}, [p.summary]),
      # `link` has no closing tag in HTML, so it is written out for XML
      Html.unsafe_html("", {}, "<link href=\"" + Html.escape(url) + "\"/>")
    ])).
  end
  return "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n" + Html.render(Html.el("feed", {"xmlns": "http://www.w3.org/2005/Atom"}, [
    Html.el("title", {}, ["Field Notes"]), Html.el("id", {}, [site + Html.with_base("/")]),
    Html.el("updated", {}, [updated + "T00:00:00Z"]), Html.el("author", {}, [Html.el("name", {}, ["Field Notes"])]), items
  ])).
end

function build() as App
  let app be WebApp.create({}).
  WebApp.static(app, "/assets", "public").

  WebApp.get(app, "/", function(c as Context) as Any
    return layout(app, "Field Notes", [Html.each(posts(), entry)]).
  end).

  let slugs as List[Any] be [].
  for item in posts() do
    Collections.push(slugs, {"slug": pw_as_post(item).slug}).
  end
  WebApp.exports(WebApp.get(app, "/posts/:slug", function(c as Context) as Any
    for item in posts() do
      let p be pw_as_post(item).
      if p.slug == WebApp.param(c, "slug") then
        return layout(app, p.title + " - Field Notes", [
          Html.article({"class": "post"}, [
            Html.el("time", {"datetime": p.date}, [p.date]), Html.h1({}, [p.title]), Markdown.render(p.body)
          ])
        ]).
      end
    end
    WebApp.abort(404, "There is no such post.").
    return nil.
  end), slugs).

  # Feeds need absolute URLs: SITE_URL=https://example.org
  WebApp.get(app, "/feed.xml", function(c as Context) as Any
    return WebApp.respond(200, "application/atom+xml; charset=utf-8", feed(Files.env_or("SITE_URL", "http://127.0.0.1:8000"))).
  end).

  WebApp.on_error(app, function(c as Context, status as Int, message as Text) as Any
    return layout(app, WebApp.status_title(status), [Html.h1({}, [WebApp.status_title(status)]), Html.p({}, [message])]).
  end).
  return app.
end
