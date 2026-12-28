# State: reactive values. A computed or effect records which signals it reads
# and reruns when they change. Used by the Browser module for re-rendering and
# usable in plain POORIA programs.
#
#   let count be State.signal(0).
#   let double be State.computed(function() as Any ... State.int(count) * 2 ...).
#   State.effect(function() as Void print(State.get(double)). end).
#   State.put(count, 5).

use Collections.
use Conversion.

type Signal {
  value as Any,
  watchers as List[Any],
  compute as Any,
  dirty as Bool,
  sources as List[Any]
}
type Effect {
  run as Func,
  sources as List[Any],
  queued as Bool,
  active as Bool
}

fix MAX_RUNS as Int be 10000.
let tracking as List[Any] be [].
let queue as List[Any] be [].
let batch_depth as Int be 0.
let flushing as Bool be false.

function signal(value as Any) as Signal
  return Signal { value: value, watchers: [], compute: nil, dirty: false, sources: [] }.
end

# A cached derived value, recomputed lazily when something it read changes.
function computed(compute as Func) as Signal
  return Signal { value: nil, watchers: [], compute: compute, dirty: true, sources: [] }.
end

function same(a as Any, b as Any) as Bool
  return a == b.
end

function drop_watcher(source as Signal, watcher as Any) as Void
  let i as Int be len(source.watchers) - 1.
  while i >= 0 do
    if same(source.watchers[i], watcher) then
      Collections.remove_at(source.watchers, i).
    end
    set i to i - 1.
  end
end

function unlink(sources as List[Any], watcher as Any) as Void
  let drop as Func be drop_watcher.
  for s in sources do
    drop(s, watcher).
  end
  while len(sources) > 0 do
    Collections.pop(sources).
  end
end

function add_source(watcher as Any, source as Signal) as Void
  for w in source.watchers do
    if same(w, watcher) then
      return.
    end
  end
  Collections.push(source.watchers, watcher).
  let link as Func be link_signal.
  if type_of(watcher) == "Effect" then
    set link to link_effect.
  end
  link(watcher, source).
end
function link_signal(watcher as Signal, source as Signal) as Void
  Collections.push(watcher.sources, source).
end
function link_effect(watcher as Effect, source as Signal) as Void
  Collections.push(watcher.sources, source).
end

# Run `body` while recording reads for `watcher`; always restores tracking.
function track(watcher as Any, body as Func) as Any
  Collections.push(tracking, watcher).
  attempt
    let out as Any be body().
    Collections.pop(tracking).
    return out.
  rescue e as Error
    Collections.pop(tracking).
    raise e.
  end
end

function refresh(s as Signal) as Void
  if s.dirty and type_of(s.compute) == "Func" then
    unlink(s.sources, s).
    set s.dirty to false.
    attempt
      set s.value to track(s, Conversion.expect_func(s.compute)).
    rescue e as Error
      set s.dirty to true.
      raise e.
    end
  end
end

function get(s as Signal) as Any
  if len(tracking) > 0 then
    let top as Any be tracking[len(tracking) - 1].
    if same(top, s) then
      raise "State: a computed value cannot depend on itself".
    end
    add_source(top, s).
  end
  refresh(s).
  return s.value.
end

# Read without subscribing.
function peek(s as Signal) as Any
  refresh(s).
  return s.value.
end

# Typed reads: POORIA never turns Any into a concrete type implicitly.
function int(s as Signal) as Int
  return Conversion.expect_int(get(s)).
end
function text(s as Signal) as Text
  return Conversion.expect_text(get(s)).
end
function bool(s as Signal) as Bool
  return Conversion.expect_bool(get(s)).
end
function list(s as Signal) as List[Any]
  return Conversion.expect_list(get(s)).
end
function map(s as Signal) as Map[Any, Any]
  return Conversion.expect_map(get(s)).
end

function invalidate_effect(e as Effect) as Void
  if e.active and not e.queued then
    set e.queued to true.
    Collections.push(queue, e).
  end
end
function invalidate_signal(s as Signal) as Void
  if not s.dirty then
    set s.dirty to true.
    notify(s).
  end
end
function notify(s as Signal) as Void
  let mark_effect as Func be invalidate_effect.
  let mark_signal as Func be invalidate_signal.
  for w in Collections.concat(s.watchers, []) do
    if type_of(w) == "Effect" then
      mark_effect(w).
    else
      mark_signal(w).
    end
  end
end

function is_scalar(v as Any) as Bool
  let k as Text be type_of(v).
  return k == "Int" or k == "Num" or k == "Text" or k == "Bool" or k == "Nil".
end

# Assign. Equal scalars are ignored; lists, maps and records always notify,
# because they may have been changed in place.
function put(s as Signal, value as Any) as Void
  if type_of(s.compute) == "Func" then
    raise "State: a computed value cannot be assigned".
  end
  if is_scalar(value) and type_of(value) == type_of(s.value) and value == s.value then
    return.
  end
  set s.value to value.
  notify(s).
  if batch_depth == 0 then
    flush().
  end
end

function update(s as Signal, change as Func) as Void
  put(s, change(s.value)).
end

function run_effect(e as Effect) as Void
  if not e.active then
    return.
  end
  set e.queued to false.
  unlink(e.sources, e).
  track(e, e.run).
end

function flush() as Void
  if flushing then
    return.
  end
  set flushing to true.
  let runs as Int be 0.
  let run_one as Func be run_effect.
  attempt
    while len(queue) > 0 do
      set runs to runs + 1.
      if runs > MAX_RUNS then
        raise "State: effects keep triggering each other".
      end
      run_one(Collections.remove_at(queue, 0)).
    end
    set flushing to false.
  rescue e as Error
    # leave a clean slate so one failing effect does not wedge the rest
    let clear as Func be unqueue.
    while len(queue) > 0 do
      clear(Collections.pop(queue)).
    end
    set flushing to false.
    raise e.
  end
end
function unqueue(e as Effect) as Void
  set e.queued to false.
end

# Run now, and again whenever a signal it read changes.
function effect(run as Func) as Effect
  let e be Effect { run: run, sources: [], queued: false, active: true }.
  run_effect(e).
  return e.
end

function stop(e as Effect) as Void
  set e.active to false.
  unlink(e.sources, e).
end

# Several puts, one round of effects.
function batch(body as Func) as Void
  set batch_depth to batch_depth + 1.
  attempt
    body().
    set batch_depth to batch_depth - 1.
  rescue e as Error
    set batch_depth to batch_depth - 1.
    if batch_depth == 0 then
      flush().
    end
    raise e.
  end
  if batch_depth == 0 then
    flush().
  end
end
