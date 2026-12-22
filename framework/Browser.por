# Browser: client programs written in POORIA. The program runs in the browser
# on the POORIA VM compiled to WebAssembly; the page updates when the signals
# a view reads change.
#
#   use Browser.
#   use Html.
#   use State.
#   let count be State.signal(0).
#   Browser.mount("#app", function() as Any
#     return Html.button({"on:click": function(e as Map[Any, Any]) as Void
#       State.put(count, State.int(count) + 1).
#     end}, ["Clicked ", State.get(count), " times"]).
#   end).
#
# Handlers receive a map: type, value, checked, key, name, data (data-*
# attributes) and, for forms, form (field name to value). A submit handler or
# a click handler on a link replaces the browser's own action.

use Strings.
use Collections.
use Conversion.
use JSON.
use Html.
use State.
use PwNative.

native pw_as_node(v as Any) as Node.
native pw_as_signal(v as Any) as Signal.

let handlers as Map[Any, Any] be {}.
let next_id as Int be 1.
let pending as Map[Any, Any] be {}.

let place as Any be nil.

# The path prefix the site is served below, so that rooted links stay in it
Html.set_base(PwNative.pw_host("base", "")).

function fresh_id() as Int
  set next_id to next_id + 1.
  return next_id.
end

# ---- rendering ------------------------------------------------------------------

function tree(out as List[Any], v as Any, ids as List[Any]) as Void
  let kind as Text be type_of(v).
  if kind == "Text" or kind == "Int" or kind == "Num" then
    Collections.push(out, to_text(v)).
  else if kind == "List" then
    for item in Conversion.expect_list(v) do
      tree(out, item, ids).
    end
  else if kind == "Node" then
    element(out, v, ids).
  else if kind != "Nil" and kind != "Bool" then
    raise "Browser: cannot render a value of type " + kind.
  end
end

function element(out as List[Any], v as Any, ids as List[Any]) as Void
  let node be pw_as_node(v).
  if node.tag == "" and node.raw == "" then
    tree(out, node.kids, ids).
    return.
  end
  let tag as Text be Strings.lower(node.tag).
  if tag == "" then
    # trusted markup without an element of its own needs one here
    set tag to "span".
  end
  if not Html.name_ok(tag) or tag == "script" then
    raise "Browser: cannot create a <" + tag + "> element".
  end
  let attrs as Map[Any, Any] be {}.
  let on as Map[Any, Any] be {}.
  let key as Text be "".
  for k in node.attrs do
    let name as Text be Conversion.expect_text(k).
    let value as Any be node.attrs[k].
    if name == "key" then
      set key to to_text(value).
    else if Strings.starts_with(name, "on:") then
      if value != nil then
        let id as Int be fresh_id().
        set handlers[id] to Conversion.expect_func(value).
        Collections.push(ids, id).
        set on[Strings.slice(name, 3, Strings.length(name))] to id.
      end
    else if value != nil and value != false then
      if not Html.name_ok(name) or Strings.starts_with(Strings.lower(name), "on") then
        raise "Browser: attribute '" + name + "' is not allowed (event handlers are written on:click)".
      end
      if value == true then
        set attrs[name] to "".
      else if Collections.has(Html.URL_ATTRS, Strings.lower(name)) then
        set attrs[name] to Html.with_base(Html.safe_url(to_text(value), name == "src")).
      else
        set attrs[name] to to_text(value).
      end
    end
  end
  let kids as List[Any] be [].
  tree(kids, node.kids, ids).
  Collections.push(out, [tag, attrs, on, kids, key, node.raw]).
end

# Show what `view` returns inside the element matching `selector`, and keep it
# current. Markup rendered by the server is adopted, not rebuilt.
function mount(selector as Text, view as Func) as Effect
  let ids as List[Any] be [].
  return State.effect(function() as Void
    let made as List[Any] be [].
    let out as List[Any] be [].
    tree(out, view(), made).
    PwNative.pw_host("render", JSON.stringify({"at": selector, "tree": out})).
    for id in ids do
      Collections.remove(handlers, id).
    end
    set ids to made.
  end).
end

# Provide the behaviour for Html.island(name, props, ...) markup. `setup` runs
# once per island on the page: create signals there, return the view.
#   Browser.island("counter", function(props as Map[Any, Any]) as Func ...)
function island(name as Text, setup as Func) as Void
  for item in Conversion.expect_list(JSON.parse(PwNative.pw_host("islands", ""))) do
    let found as Map[Any, Any] be Conversion.expect_map(item).
    if found["name"] == name then
      mount(to_text(found["at"]), Conversion.expect_func(setup(found["props"]))).
    end
  end
end

# ---- the page ---------------------------------------------------------------------

# Data the server placed with Html.data(id, value); nil when absent.
function page_data(id as Text) as Any
  return JSON.parse(PwNative.pw_host("page_data", id)).
end
function set_title(title as Text) as Void
  PwNative.pw_host("title", title).
end
function focus(selector as Text) as Void
  PwNative.pw_host("focus", selector).
end
function value_of(selector as Text) as Text
  return PwNative.pw_host("value", selector).
end

# A signal holding {path, query, hash}, for client-side pages. The path is
# relative to the site's base, as in routes.
function location() as Signal
  if place == nil then
    set place to State.signal(JSON.parse(PwNative.pw_host("location", ""))).
  end
  return pw_as_signal(place).
end
# Change the address without loading a page; location() updates.
function go(path as Text) as Void
  PwNative.pw_host("go", Html.with_base(path)).
  State.put(location(), JSON.parse(PwNative.pw_host("location", ""))).
end
# Load another page.
function visit(url as Text) as Void
  PwNative.pw_host("visit", Html.with_base(Html.safe_url(url, false))).
end

# localStorage, JSON encoded. load returns nil when absent or unavailable.
function save(key as Text, value as Any) as Bool
  return PwNative.pw_host("store_set", JSON.stringify([key, JSON.stringify(value)])) == "true".
end
function load(key as Text) as Any
  let raw as Any be JSON.parse(PwNative.pw_host("store_get", key)).
  if raw == nil then
    return nil.
  end
  attempt
    return JSON.parse(to_text(raw)).
  rescue e as Error
    return nil.
  end
end

# ---- time -------------------------------------------------------------------------------

function wait(ms as Int, repeat as Bool, job as Func) as Int
  let id as Int be fresh_id().
  set pending[id] to [job, repeat].
  PwNative.pw_host("timer", JSON.stringify({"id": id, "ms": ms, "repeat": repeat})).
  return id.
end
function after(ms as Int, job as Func) as Int
  return wait(ms, false, job).
end
function every(ms as Int, job as Func) as Int
  return wait(ms, true, job).
end
function cancel(timer as Int) as Void
  Collections.remove(pending, timer).
  PwNative.pw_host("timer_stop", to_text(timer)).
end

# ---- talking to the server -------------------------------------------------------------------

# done(status as Int, body as Any): body is parsed JSON when the reply is JSON
# and Text otherwise; status 0 means the network failed.
function send(method as Text, url as Text, body as Any, headers as Map[Any, Any], done as Func) as Void
  let id as Int be fresh_id().
  let payload as Any be nil.
  set headers["Accept"] to "application/json".
  if body != nil then
    set payload to JSON.stringify(body).
    set headers["Content-Type"] to "application/json".
  end
  set pending[id] to [done, false].
  PwNative.pw_host("fetch", JSON.stringify({"id": id, "url": Html.with_base(url), "method": method, "headers": headers, "body": payload})).
end
function fetch(url as Text, done as Func) as Void
  send("GET", url, nil, {}, done).
end
function post(url as Text, body as Any, done as Func) as Void
  send("POST", url, body, {}, done).
end
function delete(url as Text, done as Func) as Void
  send("DELETE", url, nil, {}, done).
end

# handlers: open(), message(text as Text), close(); each optional.
function socket(url as Text, events as Map[Any, Any]) as Int
  let id as Int be fresh_id().
  set pending[id] to [events, true].
  PwNative.pw_host("socket", JSON.stringify({"id": id, "url": Html.with_base(url)})).
  return id.
end
function socket_send(id as Int, text as Text) as Bool
  return PwNative.pw_host("socket_send", JSON.stringify([id, text])) == "true".
end
function socket_close(id as Int) as Void
  PwNative.pw_host("socket_close", to_text(id)).
end

# ---- event loop (called by the browser runtime) -------------------------------------------------

function parsed(body as Text) as Any
  attempt
    return JSON.parse(body).
  rescue e as Error
    return body.
  end
end

function dispatch(e as Map[Any, Any]) as Void
  let kind as Text be to_text(e["kind"]).
  if kind == "dom" then
    if Collections.has(handlers, e["handler"]) then
      let f as Func be Conversion.expect_func(handlers[e["handler"]]).
      f(e["event"]).
    end
    return.
  end
  if kind == "location" then
    State.put(location(), JSON.parse(PwNative.pw_host("location", ""))).
    return.
  end
  if not Collections.has(pending, e["id"]) then
    return.
  end
  let entry as List[Any] be Conversion.expect_list(pending[e["id"]]).
  if kind == "socket" then
    let what as Text be to_text(e["what"]).
    let events as Map[Any, Any] be Conversion.expect_map(entry[0]).
    if what == "close" then
      Collections.remove(pending, e["id"]).
    end
    if Collections.has(events, what) then
      let f as Func be Conversion.expect_func(events[what]).
      if what == "message" then
        f(e["text"]).
      else
        f().
      end
    end
    return.
  end
  if entry[1] == false then
    Collections.remove(pending, e["id"]).
  end
  let f as Func be Conversion.expect_func(entry[0]).
  if kind == "timer" then
    f().
  else
    f(e["status"], parsed(to_text(e["body"]))).
  end
end

function pw_browser_pump() as Void
  let raw as Text be PwNative.pw_host("event", "").
  while raw != "" do
    attempt
      let event as Map[Any, Any] be Conversion.expect_map(JSON.parse(raw)).
      State.batch(function() as Void
        dispatch(event).
      end).
    rescue e as Error
      PwNative.pw_host("error", e.message).
    end
    set raw to PwNative.pw_host("event", "").
  end
end
