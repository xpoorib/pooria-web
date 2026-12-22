# The pooria-web command line, embedded in the binary at build time.
use Strings.
use Collections.
use Conversion.
use Files.
use Html.
use Time.
use PwNative.
use PwStarter.
use IO.

fix HELP as Text be "pooria-web - the full-stack web framework for POORIA\n
Usage: pooria-web COMMAND [options]\n
  new NAME              create a project
  dev [app.por]         development server with live reload
  build [app.por]       production build in dist/  (--out DIR)
  start [DIR]           run a production build (default dist/)
  export [app.por]      static site in dist/  (--out DIR, --base /PATH)
  routes [app.por]      list routes, sockets and file mounts
  doctor                check the installation, print a fresh secret
  version, help\n
Options for dev and start:
  --port N              default 8000 (or PORT)
  --host ADDRESS        default 127.0.0.1 (or HOST)\n
All other commands (run, check, test, fmt, build FILE.por -o FILE.pbc ...)
are the POORIA language's own; see pooria-web run --help.
".

let words as List[Any] be [].
let flags as Map[Any, Any] be {}.

function fail(message as Text) as Void
  print("pooria-web: " + message).
  IO.exit(1).
end

function parse() as Void
  let args be PwNative.pw_args().
  let i as Int be 0.
  while i < len(args) do
    let a as Text be to_text(args[i]).
    if Strings.starts_with(a, "--") and a != "--help" and a != "--version" then
      let name as Text be Strings.slice(a, 2, Strings.length(a)).
      if not Collections.contains(["port", "host", "out", "base"], name) then
        fail("unknown option " + a).
      end
      if i + 1 >= len(args) then
        fail(a + " needs a value").
      end
      set flags[name] to to_text(args[i + 1]).
      set i to i + 2.
    else
      Collections.push(words, a).
      set i to i + 1.
    end
  end
end

function flag(name as Text, fallback as Text) as Text
  if Collections.has(flags, name) then
    return to_text(flags[name]).
  end
  return fallback.
end
function word(at as Int, fallback as Text) as Text
  if at < len(words) then
    return to_text(words[at]).
  end
  return fallback.
end

fix WORK as Text be ".pooria-web".

function self() as Text
  return PwNative.pw_exe().
end
# Run this binary again and wait; the exit code. Output goes to `log` if set.
function again(args as List[Any], env as Map[Any, Any], log as Text) as Int
  let pid as Int be PwNative.pw_spawn(Collections.concat([self()], args), env, -1, log).
  return Conversion.expect_int(PwNative.pw_wait(pid, true)).
end

function app_file() as Text
  let path as Text be word(1, "app.por").
  if not Files.exists(path) then
    fail("no " + path + " here. Create a project with: pooria-web new NAME").
  end
  return path.
end

# Where pooria-web.js and pooria-web.wasm live, or "".
function browser_files() as Text
  let bin as Text be self().
  let parts be Strings.split(bin, "/").
  Collections.pop(parts).
  let here as Text be Strings.join(parts, "/").
  for dir in [Files.env_or("POORIA_WEB_HOME", "."), here + "/../share/pooria-web", here + "/../browser/dist"] do
    if Files.exists(to_text(dir) + "/pooria-web.wasm") then
      return to_text(dir).
    end
  end
  return "".
end

# Compile client.por, if the project has one. Returns "" or the errors.
function build_client() as Text
  if not Files.exists("client.por") then
    return "".
  end
  let files as Text be browser_files().
  if files == "" then
    return "client.por needs the browser runtime (pooria-web.wasm), which is missing from this installation. Run `make wasm` or install a release archive.".
  end
  let dir as Text be WORK + "/client".
  PwNative.pw_mkdirs(dir).
  let log as Text be WORK + "/client.log".
  if again(["build", "client.por", "-o", dir + "/client.pbc.new"], {}, log) != 0 then
    return Files.read(log).
  end
  Files.move(dir + "/client.pbc.new", dir + "/client.pbc").
  for name in ["pooria-web.js", "pooria-web.wasm"] do
    Files.copy(files + "/" + to_text(name), dir + "/" + to_text(name)).
  end
  return "".
end

function check_app(path as Text) as Text
  PwNative.pw_mkdirs(WORK).
  let log as Text be WORK + "/check.log".
  if again(["check", path], {}, log) != 0 then
    return Files.read(log).
  end
  return "".
end

# ---- dev -------------------------------------------------------------------------

function stop_child(pid as Int) as Void
  if pid != 0 then
    PwNative.pw_kill(pid, false).
    PwNative.pw_wait(pid, true).
  end
end

# Internal: answers on the development port while there is no working build,
# so the browser shows the errors instead of a refused or hanging connection.
function dev_error() as Void
  PwNative.pw_serve("127.0.0.1", 0, to_int(Files.env("POORIA_WEB_FD")), {}).
  while true do
    let e as Any be PwNative.pw_poll(1000).
    if e != nil then
      let event as Map[Any, Any] be Conversion.expect_map(e).
      if event["type"] == "shutdown" then
        PwNative.pw_stop().
        return.
      end
      if event["type"] == "request" then
        let message as Text be Files.read(Files.env("POORIA_WEB_DEV_ERROR")).
        if message == "" then
          set message to "The application stopped. The terminal shows why.".
        end
        PwNative.pw_respond(Conversion.expect_int(event["id"]), 500, ["Content-Type", "text/html; charset=utf-8", "Cache-Control", "no-store"],
          "<!doctype html><meta charset=\"utf-8\"><meta http-equiv=\"refresh\" content=\"1\"><title>Build error</title><pre style=\"font:14px/1.5 monospace;white-space:pre-wrap;padding:24px\">" + Html.escape(message) + "</pre>").
      end
    end
  end
end

function dev() as Void
  let path as Text be app_file().
  let host as Text be flag("host", Files.env_or("HOST", "127.0.0.1")).
  let bound be PwNative.pw_bind(host, to_int(flag("port", Files.env_or("PORT", "8000")))).
  let fd as Int be Conversion.expect_int(bound[0]).
  PwNative.pw_mkdirs(WORK).
  let error_file as Text be Files.join(Files.cwd(), WORK + "/error.txt").
  Files.write(error_file, "").
  let env as Map[Any, Any] be {
    "POORIA_WEB_ENV": "development", "POORIA_WEB_FD": to_text(fd), "POORIA_WEB_QUIET": "1",
    "HOST": host, "PORT": to_text(bound[1]), "POORIA_WEB_DEV_ERROR": error_file,
    "POORIA_WEB_SECRET": Files.env_or("POORIA_WEB_SECRET", PwNative.pw_random_token(32))
  }.
  PwNative.pw_catch_stop().
  print("development server on http://" + host + ":" + to_text(bound[1]) + "  (Ctrl-C stops it)").
  let child as Int be 0.
  let working as Bool be false.
  let seen as Text be "".
  while not PwNative.pw_stop_requested() do
    let now as Text be PwNative.pw_fingerprint(["."], ".por").
    if now != seen then
      # wait for the editor to finish writing
      Time.sleep(60).
      set seen to PwNative.pw_fingerprint(["."], ".por").
      let started as Int be Time.now().
      let problem as Text be check_app(path).
      if problem == "" then
        set problem to build_client().
      end
      Files.write(error_file, problem).
      if problem != "" then
        print(problem).
        if working then
          print("still serving the last working version").
        else if child == 0 then
          set child to PwNative.pw_spawn([self(), "dev-error"], env, fd, "").
        end
      else
        stop_child(child).
        set child to PwNative.pw_spawn([self(), "run", path], env, fd, "").
        set working to true.
        print("ready in " + to_text(Time.now() - started) + " ms").
      end
    end
    if child != 0 then
      let code as Any be PwNative.pw_wait(child, false).
      if code != nil then
        print("the application stopped (exit code " + to_text(code) + "); waiting for a change").
        set working to false.
        set child to PwNative.pw_spawn([self(), "dev-error"], env, fd, "").
      end
    end
    Time.sleep(150).
  end
  stop_child(child).
end

# ---- output directories ------------------------------------------------------------

fix MARK as Text be ".pooria-web-output".

# Start with an empty directory, but never delete one we did not make.
function fresh_dir(dir as Text) as Void
  if dir == "" or dir == "." or dir == "/" or Strings.contains(dir, "..") then
    fail("choose another output directory than '" + dir + "'").
  end
  if Files.exists(dir) then
    if not Files.is_dir(dir) or (not Files.exists(dir + "/" + MARK) and len(Files.list(dir)) > 0) then
      fail(dir + " already exists and was not made by pooria-web; remove it or use --out").
    end
    Files.remove_all(dir).
  end
  PwNative.pw_mkdirs(dir).
  Files.write(dir + "/" + MARK, "").
end

function copy_dir(source as Text, target as Text) as Void
  PwNative.pw_mkdirs(target).
  for item in Files.list(source) do
    let name as Text be to_text(item).
    let path as Text be source + "/" + name.
    if not Files.is_symlink(path) then
      if Files.is_dir(path) then
        copy_dir(path, target + "/" + name).
      else
        Files.copy(path, target + "/" + name).
      end
    end
  end
end

function prepare(path as Text) as Void
  let problem as Text be check_app(path).
  if problem == "" then
    set problem to build_client().
  end
  if problem != "" then
    print(problem).
    IO.exit(1).
  end
end

function build() as Void
  let path as Text be app_file().
  let out as Text be flag("out", "dist").
  prepare(path).
  fresh_dir(out).
  if again(["build", path, "-o", out + "/app.pbc"], {}, WORK + "/build.log") != 0 then
    print(Files.read(WORK + "/build.log")).
    IO.exit(1).
  end
  for name in ["public", "views", "content"] do
    if Files.is_dir(to_text(name)) then
      copy_dir(to_text(name), out + "/" + to_text(name)).
    end
  end
  if Files.exists("client.por") then
    copy_dir(WORK + "/client", out + "/" + WORK + "/client").
  end
  Files.copy(self(), out + "/pooria-web").
  PwNative.pw_make_executable(out + "/pooria-web").
  print("built " + out + "/. Start it with: pooria-web start " + out).
  print("or, on a machine without pooria-web: cd " + out + " && ./pooria-web start .").
end

function start() as Void
  let dir as Text be word(1, "dist").
  if not Files.exists(dir + "/app.pbc") then
    fail("no build in " + dir + "/. Run: pooria-web build").
  end
  let env as Map[Any, Any] be {"POORIA_WEB_ENV": "production"}.
  if Collections.has(flags, "port") then
    set env["PORT"] to flags["port"].
  end
  if Collections.has(flags, "host") then
    set env["HOST"] to flags["host"].
  end
  PwNative.pw_exec([self(), "run", "app.pbc"], env, dir).
end

function export() as Void
  let path as Text be app_file().
  let out as Text be flag("out", "dist").
  prepare(path).
  fresh_dir(out).
  let code as Int be again(["run", path], {"POORIA_WEB_ENV": "production", "POORIA_WEB_EXPORT": out, "POORIA_WEB_BASE": flag("base", "")}, "").
  if code != 0 then
    IO.exit(1).
  end
end

# ---- the rest --------------------------------------------------------------------------

function create() as Void
  let name as Text be word(1, "").
  if name == "" then
    fail("usage: pooria-web new NAME").
  end
  if Files.exists(name) then
    fail(name + " already exists").
  end
  let files be PwStarter.files().
  for rel in Collections.sort(Collections.keys(files)) do
    let path as Text be name + "/" + to_text(rel).
    let parts be Strings.split(path, "/").
    Collections.pop(parts).
    PwNative.pw_mkdirs(Strings.join(parts, "/")).
    Files.write(path, to_text(files[rel])).
  end
  print("created " + name + "/. Next:").
  print("  cd " + name).
  print("  pooria-web dev").
end

function doctor() as Void
  print("pooria-web " + PwNative.pw_version()).
  print("binary     " + self()).
  let files as Text be browser_files().
  if files == "" then
    print("browser    missing: client.por programs cannot be built").
  else
    print("browser    " + files).
  end
  print("new secret " + PwNative.pw_random_token(32)).
end

parse().
let command as Text be word(0, "help").
if command == "new" then
  create().
else if command == "dev" then
  dev().
else if command == "build" then
  build().
else if command == "start" then
  start().
else if command == "export" then
  export().
else if command == "dev-error" then
  dev_error().
else if command == "routes" then
  let code as Int be again(["run", app_file()], {"POORIA_WEB_ROUTES": "1"}, "").
  IO.exit(code).
else if command == "doctor" then
  doctor().
else if command == "version" or command == "--version" then
  print("pooria-web " + PwNative.pw_version()).
else
  print(HELP).
end
