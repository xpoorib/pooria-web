# Browser programs

If a project has a `client.pooria`, `dev`, `build` and `export` compile it with the
ordinary POORIA compiler. The page then loads the POORIA virtual machine,
compiled to WebAssembly, and runs the program there. Nothing is translated to
JavaScript.

## Islands

An island is a part of a page that the server renders and the browser then takes
over. Put the view in a component both sides use:

```
# components/Counter.pooria
use Html.

function view(count as Int, on_click as Any) as Node
  return Html.button({"type": "button", "on:click": on_click}, ["Clicked ", count, " times"]).
end
```

On the server, add `WebApp.client(app)` to the document's head, and place it:

```
Html.island("counter", {"start": 0}, Counter.view(0, nil))
```

In `client.pooria`, give the island its behaviour. The function gets the properties
and returns a view, which runs again whenever a signal it reads changes:

```
use Browser.
use State.
use "components/Counter".

Browser.island("counter", function(props as Map[Any, Any]) as Func
  let count be State.signal(props["start"]).
  return function() as Any
    return Counter.view(State.int(count), function(e as Map[Any, Any]) as Void
      State.put(count, State.int(count) + 1).
    end).
  end.
end).
```

Properties are part of the page's HTML: do not put secrets in them. The server's
version stays in place if the browser cannot run the program, so make it useful
on its own.

`Browser.mount("#app", view)` renders into an existing element instead.

## Events

Attributes that start with `on:` take a function: `on:click`, `on:input`,
`on:change`, `on:submit`, `on:keydown` and so on. It receives a map with `type`,
`value`, `checked`, `key`, `name`, `data` (the element's `data-` attributes) and,
for a form, `form`. A submit handler, or a click handler on a link, replaces what
the browser would do.

Give list items a `key` attribute so that they keep their element, and with it
the focus and scroll position, when the list is reordered.

`Forms.validate` works here too, but repeat it on the server: anyone can send a
request without your page.

## What a program can do

- `Browser.fetch(url, done)`, `post`, `delete`, `send`: requests to your server;
  `done` receives the status and the parsed body
- `Browser.socket(url, handlers)`, `socket_send`, `socket_close`
- `Browser.after(ms, job)`, `every(ms, job)`, `cancel(timer)`
- `Browser.save(key, value)`, `load(key)`: local storage
- `Browser.location()`, `go(path)`, `visit(url)`, `set_title`, `focus`,
  `value_of`, `page_data`

```pooria
use Browser.
use Html.
use State.

let status be State.signal("Connecting").
let feed as Int be Browser.socket("/live", {
  "message": function(text as Text) as Void
    State.put(status, text).
  end,
  "close": function() as Void
    State.put(status, "Offline").
  end
}).
Browser.mount("#status", function() as Any
  return Html.p({"role": "status"}, [State.get(status)]).
end).
```

## Limits

- The runtime is about 220 KB, 80 KB compressed, and is loaded once for all
  pages. Use it where a page needs interaction, not everywhere. `pooria-web`
  itself does not compress responses; a proxy or static host can.
- There is no access to arbitrary JavaScript, canvas, or file contents, and there
  are no threads. Files, network sockets and packages from the standard library
  raise an error in the browser.
- Memory is limited to 128 MB, and a long calculation blocks the page.
- The page needs `'wasm-unsafe-eval'` in its Content-Security-Policy. The default
  policy has it; it allows WebAssembly, not JavaScript `eval`.
- Browsers need WebAssembly and JavaScript modules, which all current ones have.
