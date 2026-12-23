# Dashboard example

A repair shop's job board. It uses sessions, password sign-in, CSRF-protected
forms, SQL migrations, photo uploads, a WebSocket and a browser program.

    pooria-web dev

Open http://127.0.0.1:8000 and create the account; there is no default
password. Data is kept in `board.pdb`, photos in `uploads/`, both in the current
folder or in `DATA_DIR`. Open two windows
to see the board update in both.

This application needs a running server and cannot be exported to GitHub
Pages. See `docs/deployment.md` in the repository root.
