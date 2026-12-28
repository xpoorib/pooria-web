# A JSON REST API: resource routes, validation, bearer tokens, pagination,
# CORS and rate limiting, stored in PooriaDB.
use WebApp.
use Auth.
use Forms.
use Database.
use PooriaDB.
use Conversion.
use Collections.
use Strings.
use Files.
use Time.

fix MIGRATIONS as List[Any] be [
  ["001_books", "CREATE TABLE books (id INT PRIMARY KEY, title TEXT, author TEXT, pages INT, added_at INT)"]
].

fix book be Forms.schema([
  Forms.text("title", {"required": true, "max": 200}),
  Forms.text("author", {"required": true, "max": 120}),
  Forms.whole("pages", {"min": 1, "max": 20000})
]).

fix COLUMNS as Text be "id, title, author, pages, added_at".

function invalid(errors as Map[Any, Any]) as Any
  return WebApp.json(422, {"error": {"status": 422, "message": "Some fields are not valid", "fields": errors}}).
end

function build(path as Text) as App
  let app be WebApp.create({"max_body": 65536}).
  let db as Int be Database.open(path, MIGRATIONS).

  WebApp.middleware(app, WebApp.request_log()).
  WebApp.middleware(app, WebApp.rate_limit(300, 60000)).
  # Browsers on these origins may call the API (with tokens, never cookies).
  WebApp.middleware(app, WebApp.cors(["http://localhost:5173"])).

  WebApp.get(app, "/", function(c as Context) as Any
    return {"name": "books", "books": "/api/books", "token": "POST /api/token"}.
  end).

  # Exchange the shared API key for a one-hour token. The key comes from the
  # environment; without it nobody can write.
  let sign_in be WebApp.post(app, "/api/token", function(c as Context) as Any
    let given as Map[Any, Any] be WebApp.read_json_map(c).
    let key as Text be Files.env_or("API_KEY", "").
    if key == "" or not Auth.same_secret(to_text(WebApp.option(given, "key", "")), key) then
      WebApp.abort(401, "Unknown API key").
    end
    return {"token": Auth.issue_token(c, {"role": "editor"}, 3600000), "expires_in": 3600}.
  end).
  WebApp.guarded(sign_in, WebApp.rate_limit(10, 60000)).

  WebApp.get(app, "/api/books", function(c as Context) as Any
    let size as Int be WebApp.query_int(c, "per_page", 20).
    if size < 1 or size > 100 then
      WebApp.abort(400, "per_page must be between 1 and 100").
    end
    let page as Int be WebApp.query_int(c, "page", 1).
    if page < 1 or page > 100000 then
      WebApp.abort(400, "page must be between 1 and 100000").
    end
    let total as Any be Database.scalar(db, "SELECT COUNT(*) FROM books", []).
    let rows be PooriaDB.query(db, "SELECT " + COLUMNS + " FROM books ORDER BY id LIMIT " + to_text(size) + " OFFSET " + to_text((page - 1) * size), []).
    return {"books": rows, "page": page, "total": total}.
  end).

  WebApp.get(app, "/api/books/:id<int>", function(c as Context) as Any
    return Database.first_or_404(db, "SELECT " + COLUMNS + " FROM books WHERE id = ?", [WebApp.param_int(c, "id")]).
  end).

  let create be WebApp.post(app, "/api/books", function(c as Context) as Any
    let r be Forms.validate(book, WebApp.read_json_map(c)).
    if not r.ok then
      return invalid(r.errors).
    end
    let id as Int be Database.next_id(db, "books").
    set r.values["id"] to id.
    set r.values["added_at"] to Time.now().
    Database.insert(db, "books", r.values).
    return WebApp.with_header(WebApp.json(201, r.values), "Location", "/api/books/" + to_text(id)).
  end).

  let update be WebApp.put(app, "/api/books/:id<int>", function(c as Context) as Any
    let id as Int be WebApp.param_int(c, "id").
    Database.first_or_404(db, "SELECT id FROM books WHERE id = ?", [id]).
    let r be Forms.validate(book, WebApp.read_json_map(c)).
    if not r.ok then
      return invalid(r.errors).
    end
    PooriaDB.execute(db, "UPDATE books SET title = ?, author = ?, pages = ? WHERE id = ?", [r.values["title"], r.values["author"], r.values["pages"], id]).
    return Database.first_or_404(db, "SELECT " + COLUMNS + " FROM books WHERE id = ?", [id]).
  end).

  let remove be WebApp.delete(app, "/api/books/:id<int>", function(c as Context) as Any
    let id as Int be WebApp.param_int(c, "id").
    Database.first_or_404(db, "SELECT id FROM books WHERE id = ?", [id]).
    PooriaDB.execute(db, "DELETE FROM books WHERE id = ?", [id]).
    return nil.
  end).

  WebApp.guarded(create, Auth.token_required()).
  WebApp.guarded(update, Auth.token_required()).
  WebApp.guarded(remove, Auth.token_required()).
  return app.
end
