# A repair shop's job board: accounts, forms, uploads, a database and live
# updates. Every page except sign-in requires an account.
use WebApp.
use Html.
use Forms.
use Auth.
use Uploads.
use Database.
use PooriaDB.
use Conversion.
use Collections.
use Strings.
use Files.
use JSON.
use Time.
use "components/Jobs".

fix MIGRATIONS as List[Any] be [
  ["001_users", "CREATE TABLE users (id INT PRIMARY KEY, name TEXT, password TEXT)"],
  ["002_jobs", "CREATE TABLE jobs (id INT PRIMARY KEY, item TEXT, customer TEXT, fault TEXT, state TEXT, photo TEXT, added_at INT)"]
].

fix PHOTO_TYPES as List[Any] be ["image/jpeg", "image/png", "image/webp"].
fix MAX_PHOTO as Int be 4194304.

fix setup_form be Forms.schema([
  Forms.text("name", {"label": "Your name", "required": true, "min": 2, "max": 40, "pattern": "username", "attrs": {"autocomplete": "username"}}),
  Forms.password("password", {"label": "Password", "required": true, "min": 10, "max": 200, "hint": "At least 10 characters", "attrs": {"autocomplete": "new-password"}}),
  Forms.password("again", {"label": "Password again", "required": true, "same_as": "password", "attrs": {"autocomplete": "new-password"}})
]).
fix login_form be Forms.schema([
  Forms.text("name", {"label": "Your name", "required": true, "max": 40, "attrs": {"autocomplete": "username"}}),
  Forms.password("password", {"label": "Password", "required": true, "max": 200})
]).
fix job_form be Forms.schema([
  Forms.text("item", {"label": "Item", "required": true, "max": 80}),
  Forms.text("customer", {"label": "Customer", "required": true, "max": 80}),
  Forms.multiline("fault", {"label": "What is wrong with it", "max": 2000})
]).
fix state_form be Forms.schema([Forms.choice("state", {"label": "State", "required": true, "options": Jobs.STATES})]).

function page(c as Context, title as Text, body as List[Any]) as Node
  let nav as List[Any] be [].
  if Auth.user_id(c) != nil then
    set nav to [WebApp.form_tag(c, {"action": "/logout"}, [Html.button({"class": "quiet"}, ["Sign out"])])].
  end
  let message as Text be WebApp.take_flash(c).
  return Html.document(title + " - Bench", [Html.stylesheet(WebApp.asset(c.app, "/assets/board.css")), WebApp.client(c.app)], [
    Html.header({"class": "bar"}, [Html.a({"href": "/", "class": "brand"}, ["Bench"]), nav]),
    Html.main({}, [
      Html.when(message != "", Html.p({"class": "flash", "role": "status"}, [message])),
      body
    ])
  ]).
end

function form_page(c as Context, status as Int, title as Text, schema as Schema, r as Result, note as Text, button as Text) as Response
  return WebApp.html(status, page(c, title, [
    Html.section({"class": "card narrow"}, [
      Html.h1({}, [title]),
      Html.when(note != "", Html.p({"class": "field-error", "role": "alert"}, [note])),
      WebApp.form_tag(c, {"action": c.target}, [Forms.fields(schema, r), Html.button({}, [button])])
    ])
  ])).
end

function build(path as Text) as App
  let app be WebApp.create({"max_body": MAX_PHOTO + 65536}).
  let db as Int be Database.open(path, MIGRATIONS).
  WebApp.use_sessions(app, Database.sessions(db)).
  WebApp.static(app, "/assets", "public").
  let uploads as Text be Files.env_or("DATA_DIR", ".") + "/uploads".
  let signed_in be Auth.required("/login").

  let all_jobs be function() as List[Any]
    return PooriaDB.query(db, "SELECT id, item, customer, state FROM jobs ORDER BY id DESC LIMIT 200", []).
  end.
  let announce be function() as Void
    WebApp.broadcast(app, "board", JSON.stringify(all_jobs())).
  end.
  let no_users be function() as Bool
    return Database.first(db, "SELECT id FROM users LIMIT 1", []) == nil.
  end.

  # ---- accounts: the first visitor creates the only account --------------
  WebApp.get(app, "/setup", function(c as Context) as Any
    if no_users() == false then
      WebApp.abort(404, "There is nothing at this address.").
    end
    return form_page(c, 200, "Set up your account", setup_form, Forms.blank({}), "", "Create account").
  end).
  WebApp.post(app, "/setup", function(c as Context) as Any
    if no_users() == false then
      WebApp.abort(404, "There is nothing at this address.").
    end
    let r be Forms.validate(setup_form, WebApp.form(c)).
    if not r.ok then
      return form_page(c, 422, "Set up your account", setup_form, r, "", "Create account").
    end
    Database.insert(db, "users", {"id": 1, "name": Strings.lower(to_text(r.values["name"])), "password": Auth.hash_password(to_text(r.values["password"]))}).
    Auth.login(c, 1).
    return WebApp.redirect("/").
  end).

  WebApp.get(app, "/login", function(c as Context) as Any
    if no_users() == true then
      return WebApp.redirect("/setup").
    end
    return form_page(c, 200, "Sign in", login_form, Forms.blank({}), "", "Sign in").
  end).
  let login be WebApp.post(app, "/login", function(c as Context) as Any
    let r be Forms.validate(login_form, WebApp.form(c)).
    if r.ok then
      let user as Any be Database.first(db, "SELECT id, password FROM users WHERE name = ?", [Strings.lower(to_text(r.values["name"]))]).
      let hash as Any be nil.
      if user != nil then
        set hash to Conversion.expect_map(user)["password"].
      end
      if Auth.check_password(to_text(r.values["password"]), hash) then
        Auth.login(c, Conversion.expect_map(user)["id"]).
        return WebApp.redirect(Auth.next_path(c, "/")).
      end
      return form_page(c, 422, "Sign in", login_form, r, "That name and password do not match.", "Sign in").
    end
    return form_page(c, 422, "Sign in", login_form, r, "", "Sign in").
  end).
  WebApp.guarded(login, WebApp.rate_limit(10, 60000)).
  WebApp.post(app, "/logout", function(c as Context) as Any
    Auth.logout(c).
    return WebApp.redirect("/login").
  end).

  # ---- the board ------------------------------------------------------------
  let home be function(c as Context, status as Int, r as Result) as Any
    let jobs as List[Any] be Conversion.expect_list(all_jobs()).
    return WebApp.html(status, page(c, "Jobs", [
      Html.div({"class": "columns"}, [
        Html.section({}, [Html.h1({}, ["Jobs"]), Html.island("board", {"jobs": jobs}, Jobs.board(jobs, "", nil))]),
        Html.section({"class": "card"}, [
          Html.h2({}, ["Take in a job"]),
          WebApp.form_tag(c, {"action": "/jobs"}, [Forms.fields(job_form, r), Html.button({}, ["Add job"])])
        ])
      ])
    ])).
  end.
  WebApp.guarded(WebApp.get(app, "/", function(c as Context) as Any
    return home(c, 200, Forms.blank({})).
  end), signed_in).
  WebApp.guarded(WebApp.post(app, "/jobs", function(c as Context) as Any
    let r be Forms.validate(job_form, WebApp.form(c)).
    if not r.ok then
      return home(c, 422, r).
    end
    let id as Int be Database.next_id(db, "jobs").
    set r.values["id"] to id.
    set r.values["state"] to "waiting".
    set r.values["added_at"] to Time.now().
    Database.insert(db, "jobs", r.values).
    announce().
    WebApp.flash(c, "Job #" + to_text(id) + " added.").
    return WebApp.redirect("/").
  end), signed_in).

  let find_job be function(c as Context) as Any
    return Database.first_or_404(db, "SELECT id, item, customer, fault, state, photo FROM jobs WHERE id = ?", [WebApp.param_int(c, "id")]).
  end.
  WebApp.guarded(WebApp.get(app, "/jobs/:id<int>", function(c as Context) as Any
    let job as Map[Any, Any] be Conversion.expect_map(find_job(c)).
    let here as Text be "/jobs/" + to_text(job["id"]).
    let fault as Any be job["fault"].
    if fault == nil then
      set fault to "No fault described.".
    end
    let photo as Any be Html.p({"class": "empty"}, ["No photo yet."]).
    if job["photo"] != nil then
      set photo to Html.img({"src": here + "/photo", "alt": "Photo of " + to_text(job["item"]), "class": "photo"}).
    end
    return page(c, to_text(job["item"]), [
      Html.p({}, [Html.a({"href": "/"}, ["All jobs"])]),
      Html.div({"class": "columns"}, [
        Html.section({}, [
          Html.h1({}, [to_text(job["item"])]),
          Html.p({}, ["Ticket #" + to_text(job["id"]) + " for " + to_text(job["customer"])]),
          Html.p({"class": "fault"}, [to_text(fault)]),
          photo
        ]),
        Html.section({"class": "card"}, [
          WebApp.form_tag(c, {"action": here + "/state"}, [Forms.fields(state_form, Forms.blank(job)), Html.button({}, ["Save state"])]),
          WebApp.form_tag(c, {"action": here + "/photo", "enctype": "multipart/form-data"}, [
            Html.div({"class": "field"}, [
              Html.label({"for": "photo"}, ["Photo (JPEG, PNG or WebP, up to 4 MB)"]),
              Html.field({"id": "photo", "name": "photo", "type": "file", "accept": Strings.join(PHOTO_TYPES, ","), "required": true})
            ]),
            Html.button({}, ["Upload photo"])
          ])
        ])
      ])
    ]).
  end), signed_in).
  WebApp.guarded(WebApp.post(app, "/jobs/:id<int>/state", function(c as Context) as Any
    let job as Map[Any, Any] be Conversion.expect_map(find_job(c)).
    let r be Forms.validate(state_form, WebApp.form(c)).
    if not r.ok then
      WebApp.abort(422, "Choose one of the listed states.").
    end
    PooriaDB.execute(db, "UPDATE jobs SET state = ? WHERE id = ?", [r.values["state"], job["id"]]).
    announce().
    WebApp.flash(c, "Saved.").
    return WebApp.redirect("/jobs/" + to_text(job["id"])).
  end), signed_in).

  # Photos are stored outside public/ and served only to signed-in visitors.
  WebApp.guarded(WebApp.post(app, "/jobs/:id<int>/photo", function(c as Context) as Any
    let job as Map[Any, Any] be Conversion.expect_map(find_job(c)).
    let stored be Uploads.save(c, "photo", uploads, MAX_PHOTO, PHOTO_TYPES).
    PooriaDB.execute(db, "UPDATE jobs SET photo = ? WHERE id = ?", [stored.name, job["id"]]).
    if job["photo"] != nil and Files.exists(Files.join(uploads, to_text(job["photo"]))) then
      Files.remove(Files.join(uploads, to_text(job["photo"]))).
    end
    return WebApp.redirect("/jobs/" + to_text(job["id"])).
  end), signed_in).
  WebApp.guarded(WebApp.get(app, "/jobs/:id<int>/photo", function(c as Context) as Any
    let job as Map[Any, Any] be Conversion.expect_map(find_job(c)).
    if job["photo"] == nil then
      WebApp.abort(404, "This job has no photo.").
    end
    return WebApp.file(Files.join(uploads, to_text(job["photo"]))).
  end), signed_in).

  WebApp.socket(app, "/live", {
    "open": function(s as Socket) as Void
      if Auth.user_id(s.context) == nil then
        WebApp.disconnect(s, 4401).
        return.
      end
      WebApp.join(s, "board").
      WebApp.send(s, JSON.stringify(all_jobs())).
    end
  }).
  return app.
end
