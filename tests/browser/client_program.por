use Browser.
use Html.
use State.
use Conversion.
use Collections.
use Forms.

let items as Signal be State.signal([{"id": 1, "t": "one"}, {"id": 2, "t": "two"}, {"id": 3, "t": "three"}]).
let name as Signal be State.signal("").
let note as Signal be State.signal("ready").
let ticks as Signal be State.signal(0).
fix login be Forms.schema([Forms.text("email", {"email": true, "required": true})]).
let tried as Signal be State.signal(Forms.blank({})).

function row(item as Any) as Any
  let m as Map[Any, Any] be Conversion.expect_map(item).
  return Html.li({"key": m["id"], "id": "item-" + to_text(m["id"])}, [to_text(m["t"])]).
end

Browser.mount("#app", function() as Any
  return [
    Html.h1({"title": "a<b"}, ["Hello ", State.get(name), " <b>&"]),
    Html.field({"id": "name", "value": State.get(name), "on:input": function(e as Map[Any, Any]) as Void
      State.put(name, e["value"]).
    end}),
    Html.ul({}, [Html.each(State.list(items), row)]),
    Html.button({"id": "rev", "on:click": function(e as Map[Any, Any]) as Void
      State.put(items, Collections.reverse(State.list(items))).
    end}, ["Reverse"]),
    Html.button({"id": "bad", "on:click": function(e as Map[Any, Any]) as Void
      raise "handler failed".
    end}, ["Bad"]),
    Html.a({"id": "evil", "href": "javascript:alert(1)"}, ["x"]),
    Html.p({"id": "note"}, [State.get(note)]),
    Html.p({"id": "ticks"}, [State.get(ticks)])
  ].
end).

function show_form(r as Result) as Any
  return Html.form({"id": "login", "novalidate": true, "on:submit": function(e as Map[Any, Any]) as Void
    State.put(tried, Forms.validate(login, Conversion.expect_map(e["form"]))).
  end}, [Forms.fields(login, r), Html.button({}, ["Go"])]).
end
Browser.mount("#form", function() as Any
  let show as Func be show_form.
  return show(State.get(tried)).
end).

Browser.island("counter", function(props as Map[Any, Any]) as Func
  let n be State.signal(props["start"]).
  return function() as Any
    return Html.button({"on:click": function(e as Map[Any, Any]) as Void
      State.put(n, State.int(n) + 1).
    end}, ["Count ", State.get(n)]).
  end.
end).

Browser.set_title("t:" + to_text(Conversion.expect_map(Browser.page_data("seed"))["x"])).
Browser.after(5, function() as Void
  State.put(ticks, State.int(ticks) + 1).
end).
Browser.fetch("/api/hello", function(status as Int, body as Any) as Void
  State.put(note, to_text(status) + ":" + to_text(Conversion.expect_map(body)["hi"])).
end).
Browser.save("k", {"a": 1}).
print("stored " + to_text(Conversion.expect_map(Browser.load("k"))["a"])).
