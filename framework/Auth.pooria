# Auth: password hashing, sign-in on top of WebApp sessions, and signed
# tokens for APIs. Users themselves live in your database.

use Strings.
use Collections.
use Conversion.
use Encoding.
use Binary.
use JSON.
use Time.
use WebApp.
use PwNative.

fix N as Int be 32768.
fix R as Int be 8.
fix P as Int be 3.
fix DUMMY as Text be "scrypt$32768$8$3$00000000000000000000000000000000$0000000000000000000000000000000000000000000000000000000000000000".

# scrypt with a random salt; the result carries its own parameters.
function hash_password(password as Text) as Text
  if password == "" or Strings.length(password) > 1000 then
    raise "Auth: a password must have 1 to 1000 characters".
  end
  let salt as Text be PwNative.pw_random_token(16).
  return "scrypt$" + to_text(N) + "$" + to_text(R) + "$" + to_text(P) + "$" + salt + "$" + PwNative.pw_scrypt(password, salt, N, R, P).
end

function verify_password(password as Text, hash as Text) as Bool
  let parts be Strings.split(hash, "$").
  if len(parts) != 6 or parts[0] != "scrypt" or Strings.length(password) > 1000 then
    return false.
  end
  let key as Text be PwNative.pw_scrypt(password, to_text(parts[4]), to_int(to_text(parts[1])), to_int(to_text(parts[2])), to_int(to_text(parts[3]))).
  return PwNative.pw_constant_equal(key, to_text(parts[5])).
end

# Check a password for a user that may not exist (hash nil): takes the same
# time either way, so response times do not reveal which accounts exist.
function check_password(password as Text, hash as Any) as Bool
  if hash == nil then
    verify_password(password, DUMMY).
    return false.
  end
  return verify_password(password, to_text(hash)).
end

# Remember the user in the session, under a new session id.
function login(c as Context, user_id as Any) as Void
  WebApp.session_rotate(c).
  WebApp.session_put(c, "_user", user_id).
end
function logout(c as Context) as Void
  WebApp.session_end(c).
end

# The signed-in user's id, or nil.
function user_id(c as Context) as Any
  return WebApp.session_get(c, "_user").
end

# Middleware for signed-in pages: others are sent to `login_path` with
# ?next=..., or get 401 when they asked for JSON.
function required(login_path as Text) as Func
  return function(c as Context, next as Func) as Any
    if user_id(c) != nil then
      WebApp.set_header(c, "Cache-Control", "no-store").
      return next().
    end
    if WebApp.wants_json(c) or c.method != "GET" then
      WebApp.abort(401, "Sign in first").
    end
    return WebApp.redirect(login_path + "?next=" + encode_component(c.path)).
  end.
end
function encode_component(t as Text) as Text
  return Strings.replace(Strings.replace(Strings.replace(Strings.replace(t, "%", "%25"), "&", "%26"), "#", "%23"), "+", "%2B").
end

# Where to go after signing in; only paths on this site are honoured.
function next_path(c as Context, fallback as Text) as Text
  let wanted as Text be WebApp.query(c, "next", "").
  if WebApp.local_path(wanted) then
    return wanted.
  end
  return fallback.
end

# Compare a secret someone sent with the real one, without leaking through
# timing how much of it was right.
function same_secret(given as Text, expected as Text) as Bool
  return PwNative.pw_constant_equal(PwNative.pw_sha256(given), PwNative.pw_sha256(expected)).
end

# ---- API tokens -----------------------------------------------------------------------

# A signed, expiring token carrying `claims` (readable by its holder).
function issue_token(c as Context, claims as Map[Any, Any], ttl_ms as Int) as Text
  let body as Text be Strings.replace(Strings.replace(Encoding.base64_encode(Binary.str_bytes(JSON.stringify({"exp": Time.now() + ttl_ms, "claims": claims}))), "+", "-"), "/", "_").
  return body + "." + PwNative.pw_hmac_sha256(c.app.secret, "token:" + body).
end

# The claims of a valid `Authorization: Bearer` token, or nil.
function token_claims(c as Context) as Any
  let h as Text be WebApp.header(c, "authorization").
  if not Strings.starts_with(Strings.lower(h), "bearer ") then
    return nil.
  end
  let parts be Strings.split(Strings.trim(Strings.slice(h, 7, Strings.length(h))), ".").
  if len(parts) != 2 then
    return nil.
  end
  let body as Text be to_text(parts[0]).
  if not PwNative.pw_constant_equal(PwNative.pw_hmac_sha256(c.app.secret, "token:" + body), to_text(parts[1])) then
    return nil.
  end
  let data as Map[Any, Any] be Conversion.expect_map(JSON.parse(Binary.bytes_str(Encoding.base64_decode(Strings.replace(Strings.replace(body, "-", "+"), "_", "/"))))).
  if Conversion.expect_int(data["exp"]) < Time.now() then
    return nil.
  end
  return data["claims"].
end

# Middleware for API routes; handlers read c.state["claims"].
function token_required() as Func
  return function(c as Context, next as Func) as Any
    let claims as Any be token_claims(c).
    if claims == nil then
      WebApp.set_header(c, "WWW-Authenticate", "Bearer").
      WebApp.abort(401, "A valid bearer token is required").
    end
    set c.state["claims"] to claims.
    return next().
  end.
end
