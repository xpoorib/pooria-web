# Views: HTML template files, for people who prefer markup to Html functions.
#
#   {{name}}  {{user.email}}         escaped value
#   {{&body}}                        a Node (rendered) - Text is still escaped
#   {{#each posts}} .. {{/each}}     {{this}}, {{index}} and the item's keys
#   {{#if draft}} .. {{else}} .. {{/if}}
#   {{> partials/nav}}               another template
#   {{! comment }}
#
# Values belong in element content or quoted attributes. Templates refuse
# values inside <script> and <style>; use Html.data for those.

use Strings.
use Collections.
use Conversion.
use Files.
use Html.

type Part { kind as Text, value as Text, body as List[Any], other as List[Any] }
native pw_as_part(v as Any) as Part.
native pw_as_node(v as Any) as Node.

let cache as Map[Any, Any] be {}.

function part(kind as Text, value as Text) as Part
  return Part { kind: kind, value: value, body: [], other: [] }.
end

function url_attribute(before as Text) as Bool
  let t as Text be Strings.lower(before).
  for name in ["href", "src", "action", "formaction", "poster"] do
    if Strings.ends_with(t, " " + to_text(name) + "=\"") or Strings.ends_with(t, " " + to_text(name) + "='") then
      return true.
    end
  end
  return false.
end

function raw_context(before as Text) as Bool
  let t as Text be Strings.lower(before).
  return Strings.count(t, "<script") > Strings.count(t, "</script") or Strings.count(t, "<style") > Strings.count(t, "</style").
end

function parse(source as Text, name as Text) as List[Any]
  let root as Part be part("root", "").
  let stack as List[Any] be [root].
  let in_else as List[Any] be [false].
  let before as Text be "".
  let chunks be Strings.split(source, "{{").
  let i as Int be 0.
  while i < len(chunks) do
    let chunk as Text be to_text(chunks[i]).
    let literal as Text be chunk.
    if i > 0 then
      let close as Int be Strings.find(chunk, "}}").
      if close < 0 then
        raise "template " + name + ": '{{' without '}}'".
      end
      let tag as Text be Strings.trim(Strings.slice(chunk, 0, close)).
      set literal to Strings.slice(chunk, close + 2, Strings.length(chunk)).
      let top be pw_as_part(stack[len(stack) - 1]).
      let target as List[Any] be top.body.
      if in_else[len(in_else) - 1] == true then
        set target to top.other.
      end
      if Strings.starts_with(tag, "#if ") or Strings.starts_with(tag, "#each ") then
        let space as Int be Strings.find(tag, " ").
        let block be part(Strings.slice(tag, 1, space), Strings.trim(Strings.slice(tag, space, Strings.length(tag)))).
        Collections.push(target, block).
        Collections.push(stack, block).
        Collections.push(in_else, false).
      else if tag == "else" then
        if top.kind != "if" or in_else[len(in_else) - 1] == true then
          raise "template " + name + ": unexpected {{else}}".
        end
        set in_else[len(in_else) - 1] to true.
      else if Strings.starts_with(tag, "/") then
        if top.kind != Strings.slice(tag, 1, Strings.length(tag)) then
          raise "template " + name + ": unexpected {{" + tag + "}}".
        end
        Collections.pop(stack).
        Collections.pop(in_else).
      else if Strings.starts_with(tag, ">") then
        Collections.push(target, part("include", Strings.trim(Strings.slice(tag, 1, Strings.length(tag))))).
      else if Strings.starts_with(tag, "&") then
        Collections.push(target, part("node", Strings.trim(Strings.slice(tag, 1, Strings.length(tag))))).
      else if not Strings.starts_with(tag, "!") then
        if raw_context(before) then
          raise "template " + name + ": {{" + tag + "}} is inside <script> or <style>; use Html.data".
        end
        if url_attribute(before) then
          Collections.push(target, part("url", tag)).
        else
          Collections.push(target, part("value", tag)).
        end
      end
    end
    if literal != "" then
      let top be pw_as_part(stack[len(stack) - 1]).
      if in_else[len(in_else) - 1] == true then
        Collections.push(top.other, part("text", literal)).
      else
        Collections.push(top.body, part("text", literal)).
      end
      set before to before + literal.
    end
    set i to i + 1.
  end
  if len(stack) != 1 then
    raise "template " + name + ": {{#" + pw_as_part(stack[len(stack) - 1]).kind + "}} is never closed".
  end
  return root.body.
end

function lookup(path as Text, scopes as List[Any]) as Any
  let names be Strings.split(path, ".").
  let i as Int be len(scopes) - 1.
  while i >= 0 do
    let scope as Map[Any, Any] be Conversion.expect_map(scopes[i]).
    if Collections.has(scope, names[0]) then
      let v as Any be scope[names[0]].
      let k as Int be 1.
      while k < len(names) do
        if type_of(v) != "Map" or not Collections.has(Conversion.expect_map(v), names[k]) then
          return nil.
        end
        set v to Conversion.expect_map(v)[names[k]].
        set k to k + 1.
      end
      return v.
    end
    set i to i - 1.
  end
  raise "no value named '" + path + "'".
end

function truthy(v as Any) as Bool
  let kind as Text be type_of(v).
  if kind == "List" or kind == "Map" then
    return len(v) > 0.
  end
  return not (v == nil or v == false or v == "" or v == 0).
end

function write(out as List[Any], parts as List[Any], scopes as List[Any], dir as Text, depth as Int) as Void
  if depth > 32 then
    raise "templates include each other too deeply".
  end
  for item in parts do
    let p be pw_as_part(item).
    if p.kind == "text" then
      Collections.push(out, p.value).
    else if p.kind == "value" then
      let v as Any be lookup(p.value, scopes).
      if v != nil then
        Collections.push(out, Html.escape(to_text(v))).
      end
    else if p.kind == "url" then
      let v as Any be lookup(p.value, scopes).
      if v != nil then
        Collections.push(out, Html.escape(Html.with_base(Html.safe_url(to_text(v), false)))).
      end
    else if p.kind == "node" then
      Collections.push(out, Html.render(lookup(p.value, scopes))).
    else if p.kind == "include" then
      write(out, load(dir, p.value), scopes, dir, depth + 1).
    else if p.kind == "if" then
      if truthy(lookup(p.value, scopes)) then
        write(out, p.body, scopes, dir, depth).
      else
        write(out, p.other, scopes, dir, depth).
      end
    else
      let i as Int be 0.
      for entry in Conversion.expect_list(lookup(p.value, scopes)) do
        let inner as List[Any] be Collections.concat(scopes, [{"this": entry, "index": i}]).
        if type_of(entry) == "Map" then
          Collections.push(inner, entry).
        end
        write(out, p.body, inner, dir, depth).
        set i to i + 1.
      end
    end
  end
end

# Templates come from code, not from requests, but names are checked anyway.
function load(dir as Text, name as Text) as List[Any]
  if Strings.contains(name, "..") or Strings.starts_with(name, "/") then
    raise "invalid template name '" + name + "'".
  end
  let path as Text be Files.join(dir, name + ".html").
  if not Files.exists(path) then
    raise "no template at " + path.
  end
  let stamp as Int be Files.mtime(path).
  if Collections.has(cache, path) then
    let hit as List[Any] be Conversion.expect_list(cache[path]).
    if hit[0] == stamp then
      return Conversion.expect_list(hit[1]).
    end
  end
  let parts be parse(Files.read(path), name).
  set cache[path] to [stamp, parts].
  return parts.
end

# As render, from another directory.
function render_from(dir as Text, name as Text, data as Map[Any, Any]) as Node
  let out as List[Any] be [].
  attempt
    write(out, load(dir, name), [data], dir, 0).
  rescue e as Error
    raise "template " + name + ": " + e.message.
  end
  return Node { tag: "", attrs: {}, kids: [], raw: Strings.join(out, "") }.
end
# Render views/<name>.html. The result is a Node: return it from a handler or
# place it inside another tree.
function render(name as Text, data as Map[Any, Any]) as Node
  return render_from("views", name, data).
end
# The same for a template held in a Text.
function render_text(source as Text, data as Map[Any, Any]) as Node
  let out as List[Any] be [].
  write(out, parse(source, "text"), [data], "views", 0).
  return Node { tag: "", attrs: {}, kids: [], raw: Strings.join(out, "") }.
end
