use Browser.
use State.
use Collections.
use Conversion.
use "components/Catalogue".

Browser.island("catalogue", function(props as Map[Any, Any]) as Func
  let tools as List[Any] be Conversion.expect_list(props["tools"]).
  let search be State.signal("").
  let kind be State.signal("").
  let unpowered be State.signal(false).
  let stored as Any be Browser.load("tool-list").
  if type_of(stored) != "List" then
    set stored to [].
  end
  let kept be State.signal(stored).

  let on be Actions {
    search: function(e as Map[Any, Any]) as Void
      State.put(search, e["value"]).
    end,
    kind: function(e as Map[Any, Any]) as Void
      State.put(kind, e["value"]).
    end,
    unpowered: function(e as Map[Any, Any]) as Void
      State.put(unpowered, e["checked"]).
    end,
    keep: function(e as Map[Any, Any]) as Void
      let slug as Any be Conversion.expect_map(e["data"])["slug"].
      let now as List[Any] be Collections.filter(State.list(kept), function(s as Any) as Bool
        return s != slug.
      end).
      if len(now) == len(State.list(kept)) then
        Collections.push(now, slug).
      end
      State.put(kept, now).
      Browser.save("tool-list", now).
    end
  }.
  return function() as Any
    return Catalogue.view(tools, Filter {
      search: State.text(search), kind: State.text(kind), unpowered: State.bool(unpowered)
    }, State.list(kept), on).
  end.
end).
