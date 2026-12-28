# Markdown: a deliberately small subset rendered to a Node. Raw HTML in the
# source is shown as text, never passed through, so user content is safe.
#
# Blocks: # headings, paragraphs, - and 1. lists, > quotes, ``` code, ---
# Inline: **bold**, *italic*, `code`, [text](url), ![alt](url)

use Strings.
use Collections.
use Conversion.
use Files.
use Html.

type Document { meta as Map[Any, Any], body as Text }

# Split "---\nkey: value\n---\n" front matter from the text.
function front_matter(source as Text) as Document
  let clean as Text be Strings.replace(source, "\r\n", "\n").
  if not Strings.starts_with(clean, "---\n") then
    return Document { meta: {}, body: clean }.
  end
  let rest as Text be Strings.slice(clean, 4, Strings.length(clean)).
  let stop as Int be Strings.find(rest, "\n---\n").
  if stop < 0 then
    raise "Markdown: the front matter is never closed".
  end
  let meta as Map[Any, Any] be {}.
  for line in Strings.split(Strings.slice(rest, 0, stop), "\n") do
    let t as Text be to_text(line).
    let at as Int be Strings.find(t, ":").
    if at > 0 then
      set meta[Strings.trim(Strings.slice(t, 0, at))] to Strings.trim(Strings.slice(t, at + 1, Strings.length(t))).
    end
  end
  return Document { meta: meta, body: Strings.slice(rest, stop + 5, Strings.length(rest)) }.
end
function load(path as Text) as Document
  return front_matter(Files.read(path)).
end

function find_from(t as Text, needle as Text, start as Int) as Int
  let at as Int be Strings.find(Strings.slice(t, start, Strings.length(t)), needle).
  if at < 0 then
    return -1.
  end
  return at + start.
end

function inline(t as Text) as List[Any]
  let out as List[Any] be [].
  let plain as List[Any] be [].
  let n as Int be Strings.length(t).
  let i as Int be 0.
  while i < n do
    let node as Any be nil.
    let next as Int be i.
    let ch as Text be Strings.slice(t, i, i + 1).
    if ch == "\\" and i + 1 < n then
      set node to Strings.slice(t, i + 1, i + 2).
      set next to i + 2.
    else if ch == "`" then
      let stop as Int be find_from(t, "`", i + 1).
      if stop > i + 1 then
        set node to Html.code({}, [Strings.slice(t, i + 1, stop)]).
        set next to stop + 1.
      end
    else if ch == "*" then
      let mark as Text be "*".
      if Strings.slice(t, i, i + 2) == "**" then
        set mark to "**".
      end
      let w as Int be Strings.length(mark).
      let stop as Int be find_from(t, mark, i + w).
      if stop > i + w and Strings.slice(t, i + w, i + w + 1) != " " then
        let inner be inline(Strings.slice(t, i + w, stop)).
        if w == 2 then
          set node to Html.strong({}, inner).
        else
          set node to Html.el("em", {}, inner).
        end
        set next to stop + w.
      end
    else if ch == "[" or Strings.slice(t, i, i + 2) == "![" then
      let start as Int be Strings.find("[", ch) + i + 1.
      if ch == "!" then
        set start to i + 2.
      end
      let mid as Int be find_from(t, "](", start).
      if mid >= 0 then
        let stop as Int be find_from(t, ")", mid).
        if stop > 0 then
          let label as Text be Strings.slice(t, start, mid).
          let url as Text be Strings.trim(Strings.slice(t, mid + 2, stop)).
          if ch == "!" then
            set node to Html.img({"src": url, "alt": label, "loading": "lazy"}).
          else
            set node to Html.a({"href": url}, inline(label)).
          end
          set next to stop + 1.
        end
      end
    end
    if node == nil then
      Collections.push(plain, ch).
      set next to i + 1.
    end
    if node != nil and len(plain) > 0 then
      Collections.push(out, Strings.join(plain, "")).
      set plain to [].
    end
    if node != nil then
      Collections.push(out, node).
    end
    set i to next.
  end
  if len(plain) > 0 then
    Collections.push(out, Strings.join(plain, "")).
  end
  return out.
end

function heading_level(line as Text) as Int
  let n as Int be 0.
  while n < 7 and Strings.slice(line, n, n + 1) == "#" do
    set n to n + 1.
  end
  if n >= 1 and n <= 6 and Strings.slice(line, n, n + 1) == " " then
    return n.
  end
  return 0.
end

# The text of a list item, or nil. kind is "ul" or "ol".
function item_text(line as Text, kind as Text) as Any
  if kind == "ul" then
    if Strings.starts_with(line, "- ") or Strings.starts_with(line, "* ") then
      return Strings.slice(line, 2, Strings.length(line)).
    end
    return nil.
  end
  let dot as Int be Strings.find(line, ". ").
  if dot < 1 or dot > 4 then
    return nil.
  end
  for ch in Strings.slice(line, 0, dot) do
    if ch < "0" or ch > "9" then
      return nil.
    end
  end
  return Strings.slice(line, dot + 2, Strings.length(line)).
end

function starts_block(line as Text) as Bool
  return line == "" or heading_level(line) > 0 or Strings.starts_with(line, "```") or Strings.starts_with(line, "> ") or line == "---" or item_text(line, "ul") != nil or item_text(line, "ol") != nil.
end

function blocks(lines as List[Any], depth as Int) as List[Any]
  let out as List[Any] be [].
  let i as Int be 0.
  while i < len(lines) do
    let line as Text be to_text(lines[i]).
    let level as Int be heading_level(line).
    if Strings.starts_with(line, "```") then
      let code as List[Any] be [].
      set i to i + 1.
      while i < len(lines) and not Strings.starts_with(to_text(lines[i]), "```") do
        Collections.push(code, lines[i]).
        set i to i + 1.
      end
      set i to i + 1.
      Collections.push(out, Html.el("pre", {}, [Html.code({}, [Strings.join(code, "\n")])])).
    else if level > 0 then
      Collections.push(out, Html.el("h" + to_text(level), {}, inline(Strings.trim(Strings.slice(line, level, Strings.length(line)))))).
      set i to i + 1.
    else if line == "---" then
      Collections.push(out, Html.el("hr", {}, [])).
      set i to i + 1.
    else if Strings.starts_with(line, "> ") and depth < 8 then
      let quoted as List[Any] be [].
      while i < len(lines) and Strings.starts_with(to_text(lines[i]), ">") do
        Collections.push(quoted, Strings.trim(Strings.slice(to_text(lines[i]), 1, Strings.length(to_text(lines[i]))))).
        set i to i + 1.
      end
      Collections.push(out, Html.el("blockquote", {}, blocks(quoted, depth + 1))).
    else if item_text(line, "ul") != nil or item_text(line, "ol") != nil then
      let kind as Text be "ol".
      if item_text(line, "ul") != nil then
        set kind to "ul".
      end
      let items as List[Any] be [].
      while i < len(lines) and item_text(to_text(lines[i]), kind) != nil do
        let words as Text be to_text(item_text(to_text(lines[i]), kind)).
        set i to i + 1.
        while i < len(lines) and Strings.starts_with(to_text(lines[i]), "  ") do
          set words to words + " " + Strings.trim(to_text(lines[i])).
          set i to i + 1.
        end
        Collections.push(items, Html.li({}, inline(words))).
      end
      Collections.push(out, Html.el(kind, {}, items)).
    else if Strings.trim(line) == "" then
      set i to i + 1.
    else
      let para as List[Any] be [Strings.trim(line)].
      set i to i + 1.
      while i < len(lines) and not starts_block(to_text(lines[i])) and Strings.trim(to_text(lines[i])) != "" do
        Collections.push(para, Strings.trim(to_text(lines[i]))).
        set i to i + 1.
      end
      Collections.push(out, Html.p({}, inline(Strings.join(para, " ")))).
    end
  end
  return out.
end

function render(source as Text) as Node
  return Html.fragment(blocks(Strings.split(Strings.replace(source, "\r\n", "\n"), "\n"), 0)).
end
