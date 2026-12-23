# A POORIA Web project

    pooria-web dev       # http://127.0.0.1:8000, reloads on save
    pooria-web test      # runs tests/*_test.por
    pooria-web build     # production build in dist/
    pooria-web start     # runs it
    pooria-web export    # static files in dist/, for GitHub Pages and the like

- `site.por` holds the routes and pages, `app.por` starts them.
- `client.por` runs in the browser; `components/` is shared by both.
- `public/` is served at `/assets`.

In production set `POORIA_WEB_SECRET` (print one with `pooria-web doctor`) and
put an HTTPS proxy in front of the server.
