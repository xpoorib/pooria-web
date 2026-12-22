# Host primitives provided by the pooria-web runtime (runtime/*.c).
# Framework internals: applications use the modules built on top of these.

# --- http transport ---
native pw_bind(host as Text, port as Int) as List[Any].
native pw_serve(host as Text, port as Int, fd as Int, limits as Map[Any, Any]) as Int.
native pw_poll(timeout_ms as Int) as Any.
native pw_stop() as Void.
native pw_respond(id as Int, status as Int, headers as List[Any], body as Text) as Void.
native pw_respond_file(id as Int, status as Int, headers as List[Any], path as Text) as Void.
native pw_upgrade(id as Int) as Bool.
native pw_ws_send(id as Int, text as Text) as Bool.
native pw_ws_close(id as Int, code as Int) as Bool.
native pw_multipart(id as Int) as List[Any].
native pw_body_text(id as Int, offset as Int, length as Int) as Text.
native pw_body_hex(id as Int, offset as Int, length as Int) as Text.
native pw_body_save(id as Int, offset as Int, length as Int, path as Text) as Void.
native pw_url_decode(text as Text, plus_is_space as Bool) as Text.

# --- cryptography ---
native pw_random_token(size as Int) as Text.
native pw_sha256(text as Text) as Text.
native pw_sha256_file(path as Text) as Text.
native pw_hmac_sha256(key as Text, message as Text) as Text.
native pw_constant_equal(a as Text, b as Text) as Bool.
native pw_scrypt(password as Text, salt_hex as Text, n as Int, r as Int, p as Int) as Text.

# --- processes and files ---
native pw_args() as List[Any].
native pw_version() as Text.
native pw_exe() as Text.
native pw_spawn(argv as List[Any], env as Map[Any, Any], keep_fd as Int, output as Text) as Int.
native pw_exec(argv as List[Any], env as Map[Any, Any], dir as Text) as Void.
native pw_wait(pid as Int, block as Bool) as Any.
native pw_kill(pid as Int, force as Bool) as Bool.
native pw_catch_stop() as Void.
native pw_stop_requested() as Bool.
native pw_fingerprint(paths as List[Any], suffix as Text) as Text.
# modular difference b - a of two fingerprints
native pw_fingerprint_delta(a as Text, b as Text) as Text.
native pw_locate(root as Text, relative as Text) as Any.
native pw_mkdirs(path as Text) as Void.
native pw_make_executable(path as Text) as Void.
native pw_utc(epoch_ms as Int) as Text.

# --- web page (client programs only) ---
native pw_host(op as Text, argument as Text) as Text.
