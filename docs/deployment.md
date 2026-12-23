# Deployment

First decide which kind of site you have.

- **Static**: every visitor gets the same files. Export it and use any file host,
  including GitHub Pages.
- **Dynamic**: it has sign-in, form handling, a database, uploads, WebSockets or
  an API. It needs a machine that runs the `pooria-web` program all the time.
  **GitHub Pages cannot do this**, because it does not run programs.

A static site can call a dynamic API elsewhere: allow the site's origin with
`WebApp.cors` on the API, and add the API to `connect-src` if you set a policy.
Browser programs reach other origins with a full `https://` address.

## Static export

```
pooria-web export --base /my-repo
```

This writes `dist/` with a page for every `GET` route, the static files, the
browser program, `404.html` and `.nojekyll`. Use `--base` when the site is below
a path, as in `https://you.github.io/my-repo/`, and leave it out for a domain of
its own. Links that start with `/` get the base added.

List the pages of a route with parameters:

```
WebApp.exports(route, [{"slug": "first"}, {"slug": "second"}]).
```

A page that uses a session or a form token stops the export with an error, since
it could not work. Static hosts send their own headers, so the security headers
and Content-Security-Policy described in the security guide do not apply there
unless the host lets you set them. GitHub Pages does not.

### GitHub Pages

In the repository's settings, under Pages, set the source to **GitHub Actions**.
Then add `.github/workflows/pages.yml`:

```
name: Pages
on:
  push:
    branches: [main]
permissions:
  contents: read
  pages: write
  id-token: write
concurrency: pages
jobs:
  deploy:
    runs-on: ubuntu-latest
    environment: github-pages
    steps:
      - uses: actions/checkout@v7
      - name: Install POORIA Web
        env:
          GH_TOKEN: ${{ github.token }}
        run: |
          gh release download v0.1.0 -R xpoorib/pooria-web -p 'pooria-web-*-linux-x86_64.tar.gz*'
          sha256sum -c pooria-web-*.sha256
          mkdir "$RUNNER_TEMP/pw"
          tar xzf pooria-web-*.tar.gz -C "$RUNNER_TEMP/pw" --strip-components 1
          echo "$RUNNER_TEMP/pw/bin" >> "$GITHUB_PATH"
          rm pooria-web-*
      - run: pooria-web test
      - run: pooria-web export --base "/${GITHUB_REPOSITORY#*/}"
      - uses: actions/upload-pages-artifact@v5
        with:
          path: dist
      - uses: actions/deploy-pages@v5
```

This needs a published POORIA Web release with that version number.

## A server

```
pooria-web build
```

`dist/` then has the compiled application, `public`, `views`, `content`, the
browser program and a copy of `pooria-web` itself. Copy the folder to a machine
with the same operating system and processor, and start it:

```
cd dist && POORIA_WEB_SECRET=... ./pooria-web start .
```

- `POORIA_WEB_SECRET`: 32 or more characters; `pooria-web doctor` prints a new
  one. It signs form and API tokens. Changing it invalidates them.
- `PORT` and `HOST`: `8000` and `127.0.0.1` by default. In a container use
  `HOST=0.0.0.0`.

The working directory is `dist/`, so relative paths such as `board.pdb` are
created in it, and the next `build` replaces the folder. Keep data elsewhere: the
dashboard example reads its location with `Files.env_or("DATA_DIR", ".")`.

SIGTERM stops the server after current responses are written.

### systemd

```
[Unit]
Description=My POORIA site
After=network.target

[Service]
WorkingDirectory=/srv/site
ExecStart=/srv/site/pooria-web start .
EnvironmentFile=/etc/site.env
DynamicUser=yes
StateDirectory=site
Environment=DATA_DIR=/var/lib/site
ProtectSystem=strict
Restart=on-failure

[Install]
WantedBy=multi-user.target
```

### HTTPS

`pooria-web` speaks plain HTTP/1.1, and its cookies are only sent over HTTPS, so
put a proxy with TLS in front. With Caddy this is the whole configuration, and
WebSockets work too:

```
example.org {
  encode zstd gzip
  reverse_proxy 127.0.0.1:8000
}
```

The proxy must pass the `Host` header on unchanged, because it is compared with
`Origin`. For nginx that means `proxy_set_header Host $host;`, plus the usual
`Upgrade` and `Connection` headers for WebSockets. Older nginx versions
send HTTP/1.0 unless you also set `proxy_http_version 1.1;`.

Behind a proxy, set `"trust_proxy": true` so that rate limits see the visitor's
address, and only then: without a proxy that sets `X-Forwarded-For`, visitors
could choose their own.

### Size

Run exactly one process per application. Sessions in memory, rooms, rate limits
and PooriaDB files all belong to that process. Back up the database file while
the application is stopped.
