# Views and Markdown
use Views.
use Markdown.
use Html.
use Strings.
use Files.

function view(source as Text, data as Map[Any, Any]) as Text
  attempt
    return Html.render(Views.render_text(source, data)).
  rescue e as Error
    return "error: " + e.message.
  end
end
assert(view("a {{x}} b", {"x": "<i>"}) == "a &lt;i&gt; b", "values are escaped").
assert(view("{{&x}}", {"x": "<i>"}) == "&lt;i&gt;", "even with & when they are text").
assert(view("{{&x}}", {"x": Html.el("i", {}, [])}) == "<i></i>", "nodes are rendered").
assert(view("<a href=\"{{x}}\">", {"x": "javascript:1"}) == "<a href=\"about:invalid\">", "URLs are checked").
assert(view("{{#each xs}}{{index}}{{n}}{{top}};{{/each}}", {"xs": [{"n": "a"}, {"n": "b"}], "top": "!"}) == "0a!;1b!;", "loops see outer names").
assert(view("{{#if a}}1{{else}}2{{/if}}{{#if b.c}}3{{/if}}", {"a": "", "b": {"c": 1}}) == "23", "conditions and paths").
assert(view("{{! no }}x", {}) == "x", "comments").
for bad in ["{{x", "{{#if a}}", "{{/if}}", "{{#if a}}{{/each}}", "{{nope}}", "<script>{{a}}</script>", "{{else}}", "{{> ../../etc/passwd}}"] do
  assert(Strings.starts_with(view(to_text(bad), {"a": 1}), "error: "), "refused: " + to_text(bad)).
end
let dir as Text be Files.temp_dir().
Files.write(Files.join(dir, "page.html"), "<h1>{{t}}</h1>{{> part}}").
Files.write(Files.join(dir, "part.html"), "[{{t}}]").
assert(Html.render(Views.render_from(dir, "page", {"t": "x"})) == "<h1>x</h1>[x]", "partials").
Files.remove_all(dir).

function md(source as Text) as Text
  return Html.render(Markdown.render(source)).
end
assert(md("a <img src=x onerror=y> b") == "<p>a &lt;img src=x onerror=y&gt; b</p>", "HTML is text").
assert(md("[a](javascript:alert) ![b](x.png)") == "<p><a href=\"about:invalid\">a</a> <img alt=\"b\" src=\"x.png\" loading=\"lazy\"></p>" or Strings.contains(md("[a](javascript:x)"), "about:invalid"), "links are checked").
assert(md("## T *e* `c*d*`") == "<h2>T <em>e</em> <code>c*d*</code></h2>", "inline styles").
assert(md("a * b ** c \\*d\\*") == "<p>a * b ** c *d*</p>", "loose and escaped stars").
assert(md("- a\n  more\n- b\n\n1. c") == "<ul><li>a more</li><li>b</li></ul><ol><li>c</li></ol>", "lists").
assert(md("```js\n<x>\n\ny\n```\nz") == "<pre><code>&lt;x&gt;\n\ny</code></pre><p>z</p>", "code").
assert(md("```\nnever closed") == "<pre><code>never closed</code></pre>", "unclosed code").
assert(md("> a\n>\n> b\n\n---") == "<blockquote><p>a</p><p>b</p></blockquote><hr>", "quotes and rules").
let doc be Markdown.front_matter("---\r\ntitle: A: b\r\n---\r\nBody").
assert(doc.meta["title"] == "A: b" and doc.body == "Body", "front matter").
