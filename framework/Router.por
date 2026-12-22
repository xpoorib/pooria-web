# Router: pure path matching, no I/O. Patterns are made of literal segments,
# `:name` (one segment), `:name<int>` (digits only) and a final `*name` (the
# rest). Literals beat parameters and parameters beat wildcards whatever the
# registration order; among equals the first registration wins.

use Strings.
use Collections.
use Conversion.
use PwNative.

type Route {
  method as Text,
  pattern as Text,
  segments as List[Any],
  handler as Func,
  middleware as List[Any],
  name as Text,
  export_params as List[Any]
}
type Match { route as Any, params as Map[Text, Text], allow as List[Any] }

function split(path as Text) as List[Any]
  let out as List[Any] be [].
  for part in Strings.split(path, "/") do
    if part != "" then
      Collections.push(out, part).
    end
  end
  return out.
end

function route(method as Text, pattern as Text, handler as Func, middleware as List[Any]) as Route
  if not Strings.starts_with(pattern, "/") then
    raise "Router: pattern '" + pattern + "' must start with /".
  end
  let segments be split(pattern).
  let i as Int be 0.
  while i < len(segments) do
    let s as Text be Conversion.expect_text(segments[i]).
    if Strings.starts_with(s, "*") and i != len(segments) - 1 then
      raise "Router: '" + s + "' must be the last segment of " + pattern.
    end
    if Strings.contains(s, "<") and not Strings.ends_with(s, "<int>") then
      raise "Router: unknown parameter type in " + pattern + " (only <int>)".
    end
    set i to i + 1.
  end
  return Route { method: method, pattern: pattern, segments: segments, handler: handler, middleware: middleware, name: "", export_params: [] }.
end

function param_name(segment as Text) as Text
  return Strings.replace(Strings.slice(segment, 1, Strings.length(segment)), "<int>", "").
end

function digits(t as Text) as Bool
  for ch in t do
    if ch < "0" or ch > "9" then
      return false.
    end
  end
  return t != "" and Strings.length(t) <= 18.
end

# "" on mismatch, else a score string: compared as text, higher is better.
function score(r as Route, parts as List[Any], params as Map[Text, Text]) as Text
  let out as Text be "s".
  let i as Int be 0.
  while i < len(r.segments) do
    let s as Text be Conversion.expect_text(r.segments[i]).
    if Strings.starts_with(s, "*") then
      let rest as List[Any] be [].
      while i < len(parts) do
        Collections.push(rest, parts[i]).
        set i to i + 1.
      end
      set params[param_name(s)] to Strings.join(rest, "/").
      return out + "0".
    end
    if i >= len(parts) then
      return "".
    end
    let part as Text be Conversion.expect_text(parts[i]).
    if Strings.starts_with(s, ":") then
      if Strings.ends_with(s, "<int>") then
        if not digits(part) then
          return "".
        end
        set out to out + "2".
      else
        set out to out + "1".
      end
      set params[param_name(s)] to part.
    else if s == part then
      set out to out + "3".
    else
      return "".
    end
    set i to i + 1.
  end
  if len(parts) != len(r.segments) then
    return "".
  end
  return out + "9".
end

# Split first, decode second: an encoded slash stays inside its segment.
function decode_segments(raw_path as Text) as List[Any]
  let out as List[Any] be [].
  for part in split(raw_path) do
    Collections.push(out, PwNative.pw_url_decode(Conversion.expect_text(part), false)).
  end
  return out.
end

# Find the best route. `route` is nil when nothing matched; `allow` then lists
# the methods the path does support (405 instead of 404).
function find(routes as List[Any], method as Text, raw_path as Text) as Match
  let parts be decode_segments(raw_path).
  let best as Any be nil.
  let best_score as Text be "".
  let best_params as Map[Text, Text] be {}.
  let allow as List[Any] be [].
  let score_of as Func be score.
  let method_of as Func be route_method.
  for r in routes do
    let params as Map[Text, Text] be {}.
    let s as Text be Conversion.expect_text(score_of(r, parts, params)).
    if s != "" then
      let m as Text be Conversion.expect_text(method_of(r)).
      if m == method or (method == "HEAD" and m == "GET") then
        if best_score == "" or s > best_score then
          set best to r.
          set best_score to s.
          set best_params to params.
        end
      end
      if not Collections.contains(allow, m) then
        Collections.push(allow, m).
        if m == "GET" then
          Collections.push(allow, "HEAD").
        end
      end
    end
  end
  return Match { route: best, params: best_params, allow: allow }.
end
function route_method(r as Route) as Text
  return r.method.
end

fix HEX as Text be "0123456789ABCDEF".

# Percent-encode one path segment or query component.
function encode(t as Text) as Text
  let out as List[Any] be [].
  for ch in t do
    let c as Int be Strings.ord(ch).
    let plain as Bool be (c >= 48 and c <= 57) or (c >= 65 and c <= 90) or (c >= 97 and c <= 122) or c == 45 or c == 46 or c == 95 or c == 126.
    if plain then
      Collections.push(out, ch).
    else
      for b in utf8(c) do
        let n as Int be Conversion.expect_int(b).
        Collections.push(out, "%" + Strings.slice(HEX, n / 16, n / 16 + 1) + Strings.slice(HEX, n % 16, n % 16 + 1)).
      end
    end
  end
  return Strings.join(out, "").
end
function utf8(c as Int) as List[Any]
  if c < 128 then
    return [c].
  end
  if c < 2048 then
    return [192 + c / 64, 128 + c % 64].
  end
  if c < 65536 then
    return [224 + c / 4096, 128 + c / 64 % 64, 128 + c % 64].
  end
  return [240 + c / 262144, 128 + c / 4096 % 64, 128 + c / 64 % 64, 128 + c % 64].
end

# Fill a pattern: build("/posts/:slug", {"slug": "a b"}) is "/posts/a%20b".
function build(pattern as Text, params as Map[Any, Any]) as Text
  let out as Text be "".
  for s in split(pattern) do
    let part as Text be Conversion.expect_text(s).
    if Strings.starts_with(part, ":") or Strings.starts_with(part, "*") then
      let name as Text be param_name(part).
      if not Collections.has(params, name) then
        raise "Router: missing parameter '" + name + "' for " + pattern.
      end
      if Strings.starts_with(part, "*") then
        for piece in split(to_text(params[name])) do
          set out to out + "/" + encode(Conversion.expect_text(piece)).
        end
      else
        set out to out + "/" + encode(to_text(params[name])).
      end
    else
      set out to out + "/" + part.
    end
  end
  if out == "" then
    return "/".
  end
  return out.
end
