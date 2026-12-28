use State.
use Collections.

let log as List[Any] be [].
let a be State.signal(1).
let b be State.signal(10).
let pick be State.signal(true).
let sum be State.computed(function() as Any
  Collections.push(log, "sum").
  return State.int(a) + State.int(b).
end).
assert(len(log) == 0, "computed values are lazy").
assert(State.int(sum) == 11 and State.int(sum) == 11 and len(log) == 1, "and cached").

let seen as List[Any] be [].
let watcher be State.effect(function() as Void
  if State.bool(pick) then
    Collections.push(seen, State.get(sum)).
  else
    Collections.push(seen, State.get(b)).
  end
end).
State.put(a, 2).
assert(len(seen) == 2 and seen[1] == 12, "effects follow computed values").
State.put(a, 2).
assert(len(seen) == 2, "equal values do not notify").
State.batch(function() as Void
  State.put(a, 5).
  State.put(b, 5).
end).
assert(len(seen) == 3 and seen[2] == 10, "a batch runs effects once").
State.put(pick, false).
State.put(a, 100).
assert(len(seen) == 4, "dependencies are recollected on every run").

let items be State.signal([1]).
let sizes as List[Any] be [].
State.effect(function() as Void
  Collections.push(sizes, len(State.list(items))).
end).
State.update(items, function(xs as List[Any]) as Any
  return Collections.push(xs, 2).
end).
assert(len(sizes) == 2 and sizes[1] == 2, "lists changed in place still notify").

State.stop(watcher).
State.put(b, 77).
assert(len(seen) == 4, "stopped effects stay stopped").

let n be State.signal(0).
let failed as Bool be false.
attempt
  State.effect(function() as Void
    State.put(n, State.int(n) + 1).
  end).
rescue e as Error
  set failed to true.
end
assert(failed, "endless effects are reported").

let odd be State.signal(1).
let runs as Int be 0.
State.effect(function() as Void
  set runs to runs + 1.
  if State.int(odd) == 2 then
    raise "no".
  end
end).
attempt
  State.put(odd, 2).
rescue e as Error
  assert(e.message == "no", "errors reach the caller").
end
State.put(odd, 3).
assert(runs == 3, "and the effect keeps working").
