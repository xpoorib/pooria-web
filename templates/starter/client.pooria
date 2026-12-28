# Runs in the browser. See docs/client.md in the POORIA Web repository.
use Browser.
use State.
use Conversion.
use "components/Counter".

Browser.island("counter", function(props as Map[Any, Any]) as Func
  let count be State.signal(props["start"]).
  return function() as Any
    return Counter.view(State.int(count), function(e as Map[Any, Any]) as Void
      State.put(count, State.int(count) + 1).
    end).
  end.
end).
