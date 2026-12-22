# Live board: filtering and updates pushed over a WebSocket.
use Browser.
use State.
use JSON.
use Conversion.
use "components/Jobs".

Browser.island("board", function(props as Map[Any, Any]) as Func
  let jobs be State.signal(props["jobs"]).
  let search be State.signal("").

  let connect as Func be function() as Void
    return.
  end.
  set connect to function() as Void
    Browser.socket("/live", {
      "message": function(text as Text) as Void
        State.put(jobs, JSON.parse(text)).
      end,
      "close": function() as Void
        Browser.after(2000, connect).
      end
    }).
  end.
  connect().

  return function() as Any
    return Jobs.board(State.list(jobs), State.text(search), function(e as Map[Any, Any]) as Void
      State.put(search, e["value"]).
    end).
  end.
end).
