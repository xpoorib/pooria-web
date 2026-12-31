# Security

## What happens by default

- **Output**: text and attributes are escaped in `Html`, `Views` and `Markdown`.
  Addresses with a scheme that runs code are replaced. Inline event handlers and
  script text are refused. A template interpolation used as an *unquoted*
  attribute value (`href={{x}}`) is refused at parse time, since escaping
  cannot make a value safe there.
- **Headers**: a Content-Security-Policy that allows only your own origin,
  `X-Content-Type-Options`, frame protection and a referrer policy. Control
  characters in a header value are an error, so responses cannot be split.
- **Cookies**: `HttpOnly`, `Secure`, `SameSite=Lax`; session and form cookies use
  the `__Host-` prefix. Under `pooria-web dev` they are not `Secure`, so that
  plain HTTP works locally.
- **Cross-site requests**: a request that can change something is refused when
  the browser says that it comes from another site. A form post also needs a
  token tied to the visitor. JSON requests, and requests with an `Authorization`
  header, do not need the token, since another site cannot send them without
  permission.
- **Sessions**: ids are random, stored as hashes, and replaced at sign-in. An
  id a visitor arrives with is honoured only if the server issued it and it is
  still stored; a planted id is never adopted.
- **Passwords**: scrypt with N=32768, r=8, p=3 and a random salt. A malformed
  stored hash (corrupt parameters or fields) fails the check instead of
  raising, so it cannot crash the sign-in route.
- **Limits**: 16 KiB of headers, 1 MiB of body, 15 seconds to send a request, 512
  connections, 64 KiB per WebSocket message.
- **Parsing**: ambiguous request framing is refused rather than guessed. Request
  bodies with `Transfer-Encoding` get 501. Bodies are bounded by `max_body`
  (1 MiB by default), header blocks by `max_header` (16 KiB), and JSON nesting
  by the upstream parser's limit (65 levels, then 400).
- **Files**: static files cannot be reached outside their folder, through links
  or through dotfiles.
- **Errors**: visitors see a general message in production; details go to the log.

## What remains yours

- Check that the signed-in user may touch the record that is asked for. The
  framework knows who someone is, not what they own.
- Limit the rate of sign-in, sign-up and other costly routes with
  `WebApp.rate_limit`.
- Pass values to SQL as parameters.
- Never pass visitors' content to `Html.unsafe_html`.
- Use HTTPS, and set `POORIA_WEB_SECRET` from a file that is not in the
  repository.
- Set `allowed_hosts` if you use the `Host` header to build addresses.
- Serve private uploads through a route that checks the user, not with
  `WebApp.static`.

## Not provided

There is no built-in two-factor sign-in, OAuth, account lockout, audit log or
virus scan. The code has tests, including runs under sanitizers, but it has had no
independent security review.

## Reporting

Please do not put the details of a vulnerability in a public issue. Open an issue
that only asks the maintainer for a private contact.
