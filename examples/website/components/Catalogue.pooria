# The tool list. The server renders it into the page, and client.por renders
# the same function again in the browser whenever the filters change.
use Html.
use Strings.
use Collections.
use Conversion.

type Filter { search as Text, kind as Text, unpowered as Bool }

# Handlers, all nil on the server
type Actions { search as Any, kind as Any, unpowered as Any, keep as Any }

function kinds(tools as List[Any]) as List[Any]
  let out as List[Any] be [].
  for item in tools do
    let kind as Text be to_text(Conversion.expect_map(item)["kind"]).
    if not Collections.contains(out, kind) then
      Collections.push(out, kind).
    end
  end
  return Collections.sort(out).
end

function matching(tools as List[Any], f as Filter) as List[Any]
  let needle as Text be Strings.lower(Strings.trim(f.search)).
  return Collections.filter(tools, function(item as Any) as Bool
    let t as Map[Any, Any] be Conversion.expect_map(item).
    let words as Text be Strings.lower(to_text(t["name"]) + " " + to_text(t["about"])).
    return (f.kind == "" or t["kind"] == f.kind) and (not f.unpowered or t["power"] == false) and Strings.contains(words, needle).
  end).
end

function row(t as Map[Any, Any], kept as Bool, keep as Any) as Node
  let toggle as Any be nil.
  if keep != nil then
    set toggle to Html.button({
      "type": "button", "class": "keep", "aria-pressed": to_text(kept), "data-slug": t["slug"], "on:click": keep
    }, [if_text(kept, "On your list", "Add to list")]).
  end
  return Html.li({"key": t["slug"]}, [
    Html.div({}, [
      Html.a({"href": "/tools/" + to_text(t["slug"])}, [t["name"]]),
      Html.span({"class": "meta"}, [t["kind"], ", ", t["days"], " days"])
    ]),
    toggle
  ]).
end

function if_text(cond as Bool, yes as Text, no as Text) as Text
  if cond then
    return yes.
  end
  return no.
end

function view(tools as List[Any], f as Filter, kept as List[Any], on as Actions) as Node
  let found as List[Any] be matching(tools, f).
  let options as List[Any] be [Html.el("option", {"value": "", "selected": f.kind == ""}, ["Every kind"])].
  for kind in kinds(tools) do
    Collections.push(options, Html.el("option", {"value": kind, "selected": f.kind == kind}, [kind])).
  end
  let rows as List[Any] be [].
  for item in found do
    let t as Map[Any, Any] be Conversion.expect_map(item).
    Collections.push(rows, row(t, Collections.contains(kept, t["slug"]), on.keep)).
  end
  # the filters need the browser program, so they are inactive until it runs
  let idle as Bool be on.search == nil.
  return Html.div({}, [
    Html.div({"class": "filters", "role": "search"}, [
      Html.div({"class": "pair search"}, [
        Html.label({"for": "q"}, ["Search"]),
        Html.field({"id": "q", "type": "search", "value": f.search, "disabled": idle, "on:input": on.search})
      ]),
      Html.div({"class": "pair"}, [
        Html.label({"for": "kind"}, ["Kind"]),
        Html.el("select", {"id": "kind", "disabled": idle, "on:change": on.kind}, options)
      ]),
      Html.label({"class": "check"}, [
        Html.field({"type": "checkbox", "checked": f.unpowered, "disabled": idle, "on:change": on.unpowered}), "Hand tools only"
      ])
    ]),
    Html.p({"class": "count", "aria-live": "polite"}, [
      len(found), " of ", len(tools), " tools", Html.when(len(kept) > 0, " · " + to_text(len(kept)) + " on your list")
    ]),
    Html.when(len(found) == 0, Html.p({}, ["No tool matches. Try a shorter word, or ask at the desk: we may know someone who has one."])),
    Html.ul({"class": "tools"}, rows)
  ]).
end
