# Html: an element tree with escaping by default. The same tree is rendered to
# text on the server (SSR, static export) and to DOM nodes by the Browser
# module, so a component is one POORIA function for both.
#
#   Html.div({"class": "card"}, [Html.h2({}, [title]), Html.p({}, [body])])
#
# Children may be Node, Text (escaped), Int, Num, nested lists, or nil/Bool
# (rendered as nothing, handy with Html.when).

use Strings.
use Collections.
use Conversion.
use JSON.

type Node {
  tag as Text,
  attrs as Map[Any, Any],
  kids as List[Any],
  raw as Text
}

fix VOID_TAGS as Map[Any, Any] be {"area": 1, "base": 1, "br": 1, "col": 1, "embed": 1, "hr": 1, "img": 1, "input": 1, "link": 1, "meta": 1, "source": 1, "track": 1, "wbr": 1}.
fix URL_ATTRS as Map[Any, Any] be {"href": 1, "src": 1, "action": 1, "formaction": 1, "poster": 1, "cite": 1, "xlink:href": 1}.
let checked_names as Map[Any, Any] be {}.
let base as Text be "".

# Path prefix for sites served below a sub-path, such as GitHub project pages.
# Rooted URLs in href, src, action ... get it when they are rendered.
function set_base(path as Text) as Void
  if path != "" and (not Strings.starts_with(path, "/") or Strings.ends_with(path, "/") or Strings.starts_with(path, "//")) then
    raise "Html: the base path must look like /project".
  end
  set base to path.
end
function base_path() as Text
  return base.
end
function with_base(url as Text) as Text
  if base == "" or not Strings.starts_with(url, "/") or Strings.starts_with(url, "//") then
    return url.
  end
  return base + url.
end

# ---- escaping ------------------------------------------------------------

# Safe in element content and in quoted attribute values.
function escape(t as Text) as Text
  let s as Text be Strings.replace(t, "&", "&amp;").
  set s to Strings.replace(s, "<", "&lt;").
  set s to Strings.replace(s, ">", "&gt;").
  set s to Strings.replace(s, "\"", "&quot;").
  return Strings.replace(s, "'", "&#39;").
end

# JSON that can sit inside a <script> element or an HTML comment.
function script_json(value as Any) as Text
  let s as Text be Strings.replace(JSON.stringify(value), "<", "\\u003c").
  set s to Strings.replace(s, ">", "\\u003e").
  set s to Strings.replace(s, "&", "\\u0026").
  set s to Strings.replace(s, Strings.chr(8232), "\\u2028").
  return Strings.replace(s, Strings.chr(8233), "\\u2029").
end

# Allow relative URLs and http/https/mailto/tel; block javascript:, data: and
# anything else with a scheme (data:image/* is allowed for `src`).
function safe_url(url as Text, for_src as Bool) as Text
  let clean as Text be "".
  for ch in Strings.slice(url, 0, 64) do
    if Strings.ord(ch) > 32 then
      set clean to clean + ch.
    end
  end
  set clean to Strings.lower(clean).
  let colon as Int be Strings.find(clean, ":").
  if colon < 0 then
    return url.
  end
  let head as Text be Strings.slice(clean, 0, colon).
  if Strings.contains(head, "/") or Strings.contains(head, "?") or Strings.contains(head, "#") then
    return url.
  end
  if head == "http" or head == "https" or head == "mailto" or head == "tel" then
    return url.
  end
  if for_src and Strings.starts_with(clean, "data:image/") and not Strings.starts_with(clean, "data:image/svg") then
    return url.
  end
  return "about:invalid".
end

function name_ok(name as Text) as Bool
  if Collections.has(checked_names, name) then
    return true.
  end
  let first as Bool be true.
  for ch in name do
    let c as Int be Strings.ord(ch).
    let letter as Bool be (c >= 97 and c <= 122) or (c >= 65 and c <= 90) or c == 95.
    let rest as Bool be (c >= 48 and c <= 58) or c == 45 or c == 46.
    if not letter and (first or not rest) then
      return false.
    end
    set first to false.
  end
  if first then
    return false.
  end
  if len(checked_names) < 2000 then
    set checked_names[name] to true.
  end
  return true.
end

# ---- building ------------------------------------------------------------

function el(tag as Text, attrs as Map[Any, Any], kids as List[Any]) as Node
  return Node { tag: tag, attrs: attrs, kids: kids, raw: "" }.
end

# An element whose content is trusted markup. Never pass user input here
# unless it went through Markdown.render or another sanitizer.
function unsafe_html(tag as Text, attrs as Map[Any, Any], html as Text) as Node
  return Node { tag: tag, attrs: attrs, kids: [], raw: html }.
end

# Several siblings without a wrapper element.
function fragment(kids as List[Any]) as Node
  return Node { tag: "", attrs: {}, kids: kids, raw: "" }.
end

function when(cond as Bool, node as Any) as Any
  if cond then
    return node.
  end
  return nil.
end

function each(items as List[Any], view as Func) as List[Any]
  let out as List[Any] be [].
  for item in items do
    Collections.push(out, view(item)).
  end
  return out.
end

# Data for client code, e.g. Browser.page_data("id").
function data(id as Text, value as Any) as Node
  return unsafe_html("script", {"type": "application/json", "id": id}, script_json(value)).
end

# Mark server-rendered markup as an interactive component. The client program
# registers the same name with Browser.island and takes over the element.
function island(name as Text, props as Map[Any, Any], view as Any) as Node
  return el("div", {"data-pw-island": name, "data-pw-props": JSON.stringify(props)}, [view]).
end

# ---- rendering to text ------------------------------------------------------

function write_attrs(out as List[Any], node as Node) as Void
  for k in node.attrs do
    let name as Text be Conversion.expect_text(k).
    let v as Any be node.attrs[k].
    let skip as Bool be name == "key" or Strings.starts_with(name, "on:") or v == nil or v == false.
    if not skip then
      if not name_ok(name) or Strings.starts_with(Strings.lower(name), "on") then
        raise "Html: attribute '" + name + "' is not allowed (event handlers are written on:click)".
      end
      if v == true then
        Collections.push(out, " " + name).
      else
        let t as Text be to_text(v).
        if Collections.has(URL_ATTRS, Strings.lower(name)) then
          set t to with_base(safe_url(t, name == "src")).
        end
        Collections.push(out, " " + name + "=\"" + escape(t) + "\"").
      end
    end
  end
end

function write_node(out as List[Any], node as Node) as Void
  if node.tag == "" then
    if node.raw != "" then
      Collections.push(out, node.raw).
    end
    write(out, node.kids).
    return.
  end
  if not name_ok(node.tag) then
    raise "Html: invalid tag name '" + node.tag + "'".
  end
  if node.tag == "html" then
    Collections.push(out, "<!doctype html>\n").
  end
  Collections.push(out, "<" + node.tag).
  write_attrs(out, node).
  Collections.push(out, ">").
  if Collections.has(VOID_TAGS, node.tag) then
    return.
  end
  if node.raw != "" then
    Collections.push(out, node.raw).
  else if (node.tag == "script" or node.tag == "style") and len(node.kids) > 0 then
    raise "Html: <" + node.tag + "> content cannot be escaped; use Html.data or an external file".
  else
    write(out, node.kids).
  end
  Collections.push(out, "</" + node.tag + ">").
end

function write(out as List[Any], v as Any) as Void
  let kind as Text be type_of(v).
  if kind == "Text" then
    Collections.push(out, escape(to_text(v))).
  else if kind == "Node" then
    let node_writer as Func be write_node.
    node_writer(out, v).
  else if kind == "List" then
    for item in Conversion.expect_list(v) do
      write(out, item).
    end
  else if kind == "Int" or kind == "Num" then
    Collections.push(out, to_text(v)).
  else if kind != "Nil" and kind != "Bool" then
    raise "Html: cannot render a value of type " + kind.
  end
end

function render(v as Any) as Text
  let out as List[Any] be [].
  write(out, v).
  return Strings.join(out, "").
end

# A complete page. `head` holds extra <head> nodes, `body` the visible content.
function document(title as Text, head as List[Any], body as List[Any]) as Node
  return el("html", {"lang": "en"}, [
    el("head", {}, [
      el("meta", {"charset": "utf-8"}, []),
      el("meta", {"name": "viewport", "content": "width=device-width, initial-scale=1"}, []),
      el("title", {}, [title]),
      head
    ]),
    el("body", {}, body)
  ]).
end

function stylesheet(url as Text) as Node
  return el("link", {"rel": "stylesheet", "href": url}, []).
end

# ---- element shorthands --------------------------------------------------------

function a(attrs as Map[Any, Any], kids as List[Any]) as Node
  return el("a", attrs, kids).
end
function article(attrs as Map[Any, Any], kids as List[Any]) as Node
  return el("article", attrs, kids).
end
function button(attrs as Map[Any, Any], kids as List[Any]) as Node
  return el("button", attrs, kids).
end
function code(attrs as Map[Any, Any], kids as List[Any]) as Node
  return el("code", attrs, kids).
end
function div(attrs as Map[Any, Any], kids as List[Any]) as Node
  return el("div", attrs, kids).
end
function footer(attrs as Map[Any, Any], kids as List[Any]) as Node
  return el("footer", attrs, kids).
end
function form(attrs as Map[Any, Any], kids as List[Any]) as Node
  return el("form", attrs, kids).
end
function h1(attrs as Map[Any, Any], kids as List[Any]) as Node
  return el("h1", attrs, kids).
end
function h2(attrs as Map[Any, Any], kids as List[Any]) as Node
  return el("h2", attrs, kids).
end
function h3(attrs as Map[Any, Any], kids as List[Any]) as Node
  return el("h3", attrs, kids).
end
function header(attrs as Map[Any, Any], kids as List[Any]) as Node
  return el("header", attrs, kids).
end
function img(attrs as Map[Any, Any]) as Node
  return el("img", attrs, []).
end
function field(attrs as Map[Any, Any]) as Node
  return el("input", attrs, []).
end
function label(attrs as Map[Any, Any], kids as List[Any]) as Node
  return el("label", attrs, kids).
end
function li(attrs as Map[Any, Any], kids as List[Any]) as Node
  return el("li", attrs, kids).
end
function main(attrs as Map[Any, Any], kids as List[Any]) as Node
  return el("main", attrs, kids).
end
function nav(attrs as Map[Any, Any], kids as List[Any]) as Node
  return el("nav", attrs, kids).
end
function p(attrs as Map[Any, Any], kids as List[Any]) as Node
  return el("p", attrs, kids).
end
function section(attrs as Map[Any, Any], kids as List[Any]) as Node
  return el("section", attrs, kids).
end
function span(attrs as Map[Any, Any], kids as List[Any]) as Node
  return el("span", attrs, kids).
end
function strong(attrs as Map[Any, Any], kids as List[Any]) as Node
  return el("strong", attrs, kids).
end
function ul(attrs as Map[Any, Any], kids as List[Any]) as Node
  return el("ul", attrs, kids).
end
