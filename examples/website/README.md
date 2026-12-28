# Website example

A tool library's public site: shared page layout, an HTML template
(`views/visit.html`), pages generated from `content/tools.json`, and a
catalogue that filters in the browser. `components/Catalogue.pooria` is one file
used by both the server and the browser program.

    pooria-web dev
    pooria-web export --base /your-repo

Without JavaScript or WebAssembly the full list and every page still work; only
the filters and the personal list need the browser program.
