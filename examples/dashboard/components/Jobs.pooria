# Rendered by the server for the first view and by the browser for every
# change after it.
use Html.
use Strings.
use Collections.
use Conversion.

fix STATES as List[Any] be [["waiting", "Waiting"], ["bench", "On the bench"], ["ready", "Ready to collect"]].

function state_label(state as Text) as Text
  for pair in STATES do
    if Conversion.expect_list(pair)[0] == state then
      return to_text(Conversion.expect_list(pair)[1]).
    end
  end
  return state.
end

function row(item as Any) as Any
  let job as Map[Any, Any] be Conversion.expect_map(item).
  let id as Text be to_text(job["id"]).
  let state as Text be to_text(job["state"]).
  return Html.el("tr", {"key": id}, [
    Html.el("td", {"class": "ticket"}, ["#" + id]),
    Html.el("td", {}, [Html.a({"href": "/jobs/" + id}, [to_text(job["item"])]), Html.span({"class": "customer"}, [to_text(job["customer"])])]),
    Html.el("td", {}, [Html.span({"class": "state state-" + state}, [state_label(state)])])
  ]).
end

function matches(job as Map[Any, Any], search as Text) as Bool
  let q as Text be Strings.lower(Strings.trim(search)).
  return q == "" or Strings.contains(Strings.lower(to_text(job["item"]) + " " + to_text(job["customer"]) + " #" + to_text(job["id"])), q).
end

# on_search is nil on the server: the box appears once it can do something.
function board(jobs as List[Any], search as Text, on_search as Any) as Node
  let shown as List[Any] be [].
  for item in jobs do
    if matches(Conversion.expect_map(item), search) then
      Collections.push(shown, item).
    end
  end
  let counts as List[Any] be [].
  for pair in STATES do
    let p as List[Any] be Conversion.expect_list(pair).
    let n as Int be 0.
    for item in jobs do
      if Conversion.expect_map(item)["state"] == p[0] then
        set n to n + 1.
      end
    end
    Collections.push(counts, Html.li({"class": "count-" + to_text(p[0])}, [Html.strong({}, [n]), " ", to_text(p[1])])).
  end
  let table as Any be Html.p({"class": "empty"}, ["No jobs match."]).
  if len(shown) > 0 then
    set table to Html.el("table", {}, [
      Html.el("thead", {}, [Html.el("tr", {}, [Html.el("th", {}, ["Ticket"]), Html.el("th", {}, ["Item"]), Html.el("th", {}, ["State"])])]),
      Html.el("tbody", {}, [Html.each(shown, row)])
    ]).
  else if len(jobs) == 0 then
    set table to Html.p({"class": "empty"}, ["Nothing on the board. Add the first job with the form."]).
  end
  return Html.div({"class": "board"}, [
    Html.ul({"class": "counts"}, counts),
    Html.when(on_search != nil, Html.div({"class": "field"}, [
      Html.label({"for": "search"}, ["Find a job"]),
      Html.field({"id": "search", "type": "search", "value": search, "on:input": on_search})
    ])),
    table
  ]).
end
