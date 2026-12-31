#!/usr/bin/env python3
"""End-to-end tests: real processes, real sockets, no third-party packages."""
import base64
import faulthandler
import hashlib
import hmac
import http.client
import json
import os
import pathlib
import re
import resource
import shutil
import signal
import socket
import struct
import subprocess
import sys
import tempfile
import time
import unittest
import urllib.parse

ROOT = pathlib.Path(__file__).resolve().parent.parent
CLI = os.environ.get("POORIA_WEB", str(ROOT / "bin/pooria-web"))
CLEAN = {k: v for k, v in os.environ.items() if not k.startswith("POORIA_WEB_") and k not in ("PORT", "HOST")}


def program(source, **env):
    with tempfile.TemporaryDirectory() as d:
        path = pathlib.Path(d, "t.pooria")
        path.write_text(source, "utf-8")
        r = subprocess.run([CLI, "run", str(path)], capture_output=True, text=True, cwd=d, env={**CLEAN, **env}, timeout=120)
        if r.returncode:
            raise AssertionError(r.stdout + r.stderr)
        return r.stdout


def lit(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n") + '"'


class Server:
    """One running application; the port is chosen by the kernel."""

    def __init__(self, args, cwd, **env):
        self.log = tempfile.TemporaryFile("w+")
        self.p = subprocess.Popen([CLI, *args], cwd=cwd, env={**CLEAN, "PORT": "0", **env}, stdout=self.log, stderr=subprocess.STDOUT)
        end = time.time() + 20
        while time.time() < end:
            m = re.search(r"http://[\d.]+:(\d+)", self.output())
            if m:
                self.pooriat = int(m.group(1))
                return
            if self.p.poll() is not None:
                break
            time.sleep(0.02)
        self.stop()
        raise AssertionError("server did not start: " + self.output())

    def output(self):
        self.log.seek(0)
        return self.log.read()

    def stop(self):
        if self.p.poll() is None:
            self.p.send_signal(signal.SIGTERM)
        return self.p.wait(15)

    def raw(self, data, wait=5):
        with socket.create_connection(("127.0.0.1", self.pooriat), timeout=wait) as s:
            s.sendall(data)
            out = b""
            try:
                while chunk := s.recv(65536):
                    out += chunk
            except socket.timeout:
                pass
            return out


class Client:
    """A tiny browser: cookies and form tokens."""

    def __init__(self, server):
        self.s, self.jar = server, {}

    def request(self, method, path, body=None, headers=None):
        c = http.client.HTTPConnection("127.0.0.1", self.s.pooriat, timeout=30)
        h = {"Cookie": "; ".join(f"{k}={v}" for k, v in self.jar.items())} if self.jar else {}
        c.request(method, path, body, {**h, **(headers or {})})
        r = c.getresponse()
        r.body = r.read()
        r.text = r.body.decode("utf-8", "replace")
        for line in r.headers.get_all("Set-Cookie") or []:
            name, value = line.split(";")[0].split("=", 1)
            if "Max-Age=0" in line:
                self.jar.pop(name, None)
            else:
                self.jar[name] = value
        c.close()
        return r

    def get(self, path, **h):
        return self.request("GET", path, headers=h)

    def token(self, path):
        return re.search(r'value="([0-9a-f]{64})"[^>]*name="_csrf"|name="_csrf"[^>]*value="([0-9a-f]{64})"', self.get(path).text)

    def post(self, page, action, fields):
        m = self.token(page)
        data = urllib.parse.urlencode({**fields, "_csrf": m.group(1) or m.group(2)})
        return self.request("POST", action, data, {"Content-Type": "application/x-www-form-urlencoded"})


class WebSocket:
    def __init__(self, server, path, headers=()):
        self.s = socket.create_connection(("127.0.0.1", server.pooriat), timeout=5)
        key = base64.b64encode(os.urandom(16)).decode()
        self.s.sendall("\r\n".join([f"GET {path} HTTP/1.1", f"Host: 127.0.0.1:{server.pooriat}", "Upgrade: websocket", "Connection: Upgrade",
                                    "Sec-WebSocket-Version: 13", f"Sec-WebSocket-Key: {key}", *headers, "", ""]).encode())
        self.buf = b""
        while b"\r\n\r\n" not in self.buf:
            chunk = self.s.recv(4096)
            if not chunk:
                break
            self.buf += chunk
        head, _, self.buf = self.buf.partition(b"\r\n\r\n")
        self.status = int(head.split()[1])
        if self.status == 101:
            want = base64.b64encode(hashlib.sha1((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest())
            assert want in head

    def frame(self, op, data, fin=True, mask=True):
        n = len(data)
        size = bytes([n]) if n < 126 else b"\x7e" + struct.pack(">H", n) if n < 65536 else b"\x7f" + struct.pack(">Q", n)
        key = os.urandom(4) if mask else b""
        self.s.sendall(bytes([(0x80 if fin else 0) | op, size[0] | (0x80 if mask else 0)]) + size[1:] + key +
                       (bytes(b ^ key[i % 4] for i, b in enumerate(data)) if mask else data))

    def need(self, n):
        while len(self.buf) < n:
            chunk = self.s.recv(65536)
            if not chunk:
                raise EOFError
            self.buf += chunk
        out, self.buf = self.buf[:n], self.buf[n:]
        return out

    def recv(self):
        b0, n = self.need(2)
        if n == 126:
            n = struct.unpack(">H", self.need(2))[0]
        elif n == 127:
            n = struct.unpack(">Q", self.need(8))[0]
        return b0 & 15, self.need(n)


class Crypto(unittest.TestCase):
    def test_matches_reference_implementations(self):
        texts = ["", "abc", "Zoë 🙂", "x" * 55, "x" * 56, "x" * 64, "y" * 1000]
        lines, want = ["use PwNative."], []
        for t in texts:
            lines.append(f"print(PwNative.pw_sha256({lit(t)})).")
            want.append(hashlib.sha256(t.encode()).hexdigest())
            for key in ["k", "k" * 64, "k" * 65]:
                lines.append(f"print(PwNative.pw_hmac_sha256({lit(key)}, {lit(t)})).")
                want.append(hmac.new(key.encode(), t.encode(), "sha256").hexdigest())
        for pw, salt, n, r, p in [("pleaseletmein", b"SodiumChloride", 16384, 8, 1), ("Zoë", b"\0\xff" * 8, 1024, 8, 3), ("", b"x", 16, 1, 1)]:
            lines.append(f"print(PwNative.pw_scrypt({lit(pw)}, {lit(salt.hex())}, {n}, {r}, {p})).")
            want.append(hashlib.scrypt(pw.encode(), salt=salt, n=n, r=r, p=p, dklen=32, maxmem=1 << 28).hex())
        self.assertEqual(program("\n".join(lines)).split("\n")[:-1], want)
        # RFC 7914 section 12, third vector (first 32 bytes)
        self.assertIn("7023bdcb3afd7348461c06cd81fd38ebfda8fbba904f8e3ea9b543f6545da1f2", want)

    def test_tokens_and_comparison(self):
        out = program('use PwNative.\nprint(PwNative.pw_random_token(32)).\nprint(PwNative.pw_random_token(32)).\n'
                      'print(PwNative.pw_constant_equal("ab", "ab")).\nprint(PwNative.pw_constant_equal("ab", "abc")).').split()
        self.assertRegex(out[0], r"^[0-9a-f]{64}$")
        self.assertNotEqual(out[0], out[1])
        self.assertEqual(out[2:], ["true", "false"])

    def test_passwords(self):
        out = program('use Auth.\nlet h be Auth.hash_password("correct horse").\nprint(h).\nprint(Auth.verify_password("correct horse", h)).\n'
                      'print(Auth.verify_password("wrong", h)).\nprint(Auth.check_password("x", nil)).').split()
        self.assertTrue(out[0].startswith("scrypt$32768$8$3$"))
        self.assertEqual(out[1:], ["true", "false", "false"])


APP = """
use WebApp.
use Html.
use Uploads.
use Conversion.
let app be WebApp.create({"max_body": 100000, "request_timeout_ms": 1500, "max_message": 1000}).
WebApp.static(app, "/files", "pub").
WebApp.get(app, "/", function(c as Context) as Any
  return Html.document("t", [], [WebApp.form_tag(c, {"action": "/echo"}, [])]).
end).
WebApp.get(app, "/q", function(c as Context) as Any
  return c.query.
end).
WebApp.get(app, "/split", function(c as Context) as Any
  return WebApp.with_header(WebApp.text(200, "x"), "X-Test", WebApp.query(c, "v", "")).
end).
WebApp.get(app, "/two", function(c as Context) as Any
  WebApp.set_cookie(c, "a", "1", -1).
  WebApp.set_cookie(c, "b", "2", 60).
  return "caf\u00e9".
end).
WebApp.get(app, "/go", function(c as Context) as Any
  return WebApp.redirect(WebApp.query(c, "to", "/")).
end).
WebApp.get(app, "/boom", function(c as Context) as Any
  raise "private detail".
end).
WebApp.post(app, "/echo", function(c as Context) as Any
  return WebApp.form(c).
end).
WebApp.post(app, "/json", function(c as Context) as Any
  return WebApp.read_json(c).
end).
WebApp.post(app, "/up", function(c as Context) as Any
  return [Uploads.save(c, "f", "up", 50000, ["image/png", "text/plain"]), WebApp.form(c)].
end).
WebApp.get(app, "/me", function(c as Context) as Any
  return c.remote.
end).
WebApp.socket(app, "/ws", {
  "open": function(s as Socket) as Void
    WebApp.join(s, "all").
  end,
  "message": function(s as Socket, t as Text) as Void
    if t == "boom" then
      raise "handler failed".
    end
    WebApp.broadcast(app, "all", t).
  end
}).
WebApp.run(app).
""".replace("\\u00e9", "é")


class Http(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.dir = tempfile.TemporaryDirectory()
        d = pathlib.Path(cls.dir.name)
        (d / "pub/sub").mkdir(parents=True)
        (d / "app.pooria").write_text(APP, "utf-8")
        (d / "pub/a.css").write_text("a{}")
        (d / "pub/.env").write_text("secret")
        (d / "pub/big.bin").write_bytes(os.urandom(3_000_000))
        (d / "outside.txt").write_text("outside")
        (d / "pub/link.txt").symlink_to(d / "outside.txt")
        cls.d, cls.s = d, Server(["run", "app.pooria"], d)

    @classmethod
    def tearDownClass(cls):
        code = cls.s.stop()
        cls.dir.cleanup()
        assert code == 0, code

    def status(self, raw):
        out = self.s.raw(raw)
        return int(out.split()[1]) if out else 0

    def test_lengths_are_bytes(self):
        r = Client(self.s).get("/two")
        self.assertEqual((r.text, r.headers["Content-Length"]), ("café", "5"))
        self.assertEqual(len(r.headers.get_all("Set-Cookie")), 2)

    def test_secure_defaults(self):
        r = Client(self.s).get("/")
        self.assertIn("default-src 'self'", r.headers["Content-Security-Policy"])
        self.assertEqual(r.headers["X-Content-Type-Options"], "nosniff")
        cookie = r.headers["Set-Cookie"]
        for part in ["__Host-pw_csrf=", "HttpOnly", "Secure", "SameSite=Lax", "Path=/"]:
            self.assertIn(part, cookie)
        r = Client(self.s).get("/boom")
        self.assertEqual(r.status, 500)
        self.assertNotIn("private detail", r.text)
        self.assertIn("private detail", self.s.output())

    def test_request_smuggling_shapes_are_rejected(self):
        for name, raw, want in [
            ("bare LF", b"GET / HTTP/1.1\nHost: a\n\n", (400, 408)),
            ("no host", b"GET / HTTP/1.1\r\n\r\n", 400),
            ("two hosts", b"GET / HTTP/1.1\r\nHost: a\r\nHost: b\r\n\r\n", 400),
            ("two lengths", b"POST /json HTTP/1.1\r\nHost: a\r\nContent-Length: 1\r\nContent-Length: 2\r\n\r\nxx", 400),
            ("signed length", b"POST /json HTTP/1.1\r\nHost: a\r\nContent-Length: +1\r\n\r\nx", 400),
            ("chunked", b"POST /json HTTP/1.1\r\nHost: a\r\nTransfer-Encoding: chunked\r\n\r\n0\r\n\r\n", 501),
            ("both framings", b"POST /json HTTP/1.1\r\nHost: a\r\nContent-Length: 5\r\nTransfer-Encoding: chunked\r\n\r\n0\r\n\r\n", (400, 501)),
            ("space before colon", b"GET / HTTP/1.1\r\nHost : a\r\n\r\n", 400),
            ("folded header", b"GET / HTTP/1.1\r\nHost: a\r\nX: 1\r\n 2\r\n\r\n", 400),
            ("NUL", b"GET / HTTP/1.1\r\nHost: a\r\nX: a\0b\r\n\r\n", 400),
            ("large header", b"GET / HTTP/1.1\r\nHost: a\r\nX: " + b"a" * 20000 + b"\r\n\r\n", 431),
            ("large body", b"POST /json HTTP/1.1\r\nHost: a\r\nContent-Length: 100001\r\n\r\n", 413),
            ("huge length", b"POST /json HTTP/1.1\r\nHost: a\r\nContent-Length: 99999999999999999999999\r\n\r\n", (400, 413)),
            ("length wraps at 2^64", b"POST /json HTTP/1.1\r\nHost: a\r\nContent-Length: 18446744073709551616\r\n\r\n[]", 413),
            ("not http", b"\x16\x03\x01\x02\x00\x01\x00\x01\xfc\r\n\r\n", 400),
        ]:
            with self.subTest(name):
                got = self.status(raw)
                self.assertIn(got, want if isinstance(want, tuple) else (want,))

    def test_slow_request_times_out(self):
        start = time.time()
        out = self.s.raw(b"GET / HTTP/1.1\r\nHost: a\r\n", wait=6)
        self.assertLess(time.time() - start, 5)
        self.assertIn(out[:12], (b"", b"HTTP/1.1 408"))

    def test_keep_alive_and_pipelining(self):
        one = b"GET /q?n=%d HTTP/1.1\r\nHost: a\r\n%s\r\n"
        out = self.s.raw(one % (1, b"") + one % (2, b"") + one % (3, b"Connection: close\r\n"))
        self.assertEqual(re.findall(rb'\{"n":"(\d)"\}', out), [b"1", b"2", b"3"])

    def test_expect_100_continue(self):
        with socket.create_connection(("127.0.0.1", self.s.pooriat), timeout=10) as s:
            head = (b"POST /json HTTP/1.1\r\nHost: a\r\nContent-Type: application/json\r\n"
                    b"Content-Length: 3\r\nExpect: 100-continue\r\n\r\n")
            s.sendall(head)
            interim = b""
            while b"\r\n\r\n" not in interim:
                interim += s.recv(4096)
            self.assertTrue(interim.startswith(b"HTTP/1.1 100 Continue"), interim[:40])
            s.sendall(b"[1]")
            out = b""
            s.settimeout(10)
            while b"\r\n\r\n" not in out or len(out) < interim.find(b"\r\n\r\n") + 4 + 3:
                chunk = s.recv(4096)
                if not chunk:
                    break
                out += chunk
            self.assertIn(b"200 OK", out)
            self.assertTrue(out.rstrip().endswith(b"[1]"), out[-40:])

    def test_http10_keep_alive(self):
        one = b"GET /q?n=%d HTTP/1.0\r\nHost: a\r\n%s\r\n"
        out = self.s.raw(one % (1, b"Connection: keep-alive\r\n") + one % (2, b""))
        self.assertEqual(re.findall(rb'\{"n":"(\d)"\}', out), [b"1", b"2"])
        self.assertIn(b"Connection: keep-alive", out)

    def test_head_options_and_unknown_methods(self):
        c = Client(self.s)
        full = c.get("/q?n=1")
        head = c.request("HEAD", "/q?n=1")
        self.assertEqual(head.status, 200)
        self.assertEqual(head.body, b"")
        self.assertEqual(head.headers["Content-Length"], full.headers["Content-Length"])
        options = c.request("OPTIONS", "/q")
        self.assertEqual((options.status, options.headers["Allow"]), (204, "GET, HEAD"))
        weird = c.request("FOO", "/q")
        self.assertEqual((weird.status, weird.headers["Allow"]), (405, "GET, HEAD"))
        self.assertEqual(c.request("FOO", "/missing").status, 404)

    def test_transport_rejects_carry_security_headers(self):
        out = self.s.raw(b"GET / HTTP/1.1\r\n\r\n")
        self.assertIn(b"400 Bad Request", out)
        self.assertIn(b"X-Content-Type-Options: nosniff", out)

    def test_multipart_question_mark_boundary(self):
        # a one-character boundary of "?" used to collide with the transport's
        # internal "missing boundary" sentinel and was refused as malformed
        c = Client(self.s)
        m = c.token("/")
        body = (b'--?\r\nContent-Disposition: form-data; name="_csrf"\r\n\r\n' + (m.group(1) or m.group(2)).encode() +
                b'\r\n--?\r\nContent-Disposition: form-data; name="note"\r\n\r\nhello\r\n--?--\r\n')
        r = c.request("POST", "/echo", body, {"Content-Type": "multipart/form-data; boundary=?"})
        self.assertEqual(r.status, 200)
        self.assertEqual(json.loads(r.text)["note"], "hello")

    def test_websocket_binary_and_rsv_frames_are_refused(self):
        with self.subTest("binary frame"):
            w = WebSocket(self.s, "/ws")
            w.frame(2, b"x")
            op, data = w.recv()
            self.assertEqual((op, struct.unpack(">H", data[:2])[0]), (8, 1003))
        with self.subTest("reserved bits set"):
            w = WebSocket(self.s, "/ws")
            key = os.urandom(4)
            w.s.sendall(bytes([0xC1, 0x81]) + key + bytes([ord("x") ^ key[0]]))
            op, data = w.recv()
            self.assertEqual((op, struct.unpack(">H", data[:2])[0]), (8, 1002))

    def test_websocket_wrong_version_is_not_an_upgrade(self):
        out = self.s.raw(b"GET /ws HTTP/1.1\r\nHost: a\r\nUpgrade: websocket\r\nConnection: Upgrade, close\r\n"
                         b"Sec-WebSocket-Version: 12\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n")
        self.assertTrue(out.startswith(b"HTTP/1.1 404"), out[:40])

    def test_response_splitting(self):
        r = Client(self.s).get("/split?v=a%0d%0aSet-Cookie:%20x=y")
        self.assertEqual((r.status, r.headers["Set-Cookie"]), (500, None))

    def test_malformed_escapes(self):
        for path in ["/q?a=%zz", "/q?a=%ff", "/%ff"]:
            self.assertEqual(Client(self.s).get(path).status, 400, path)

    def test_open_redirects(self):
        c = Client(self.s)
        self.assertEqual(c.get("/go?to=/q").headers["Location"], "/q")
        for bad in ["//evil.example", "https://evil.example", "/%5Cevil.example", "/%09/evil.example"]:
            self.assertEqual(c.get("/go?to=" + bad).status, 500, bad)

    def test_static_files(self):
        c = Client(self.s)
        r = c.get("/files/a.css")
        self.assertEqual((r.text, r.headers["Content-Type"]), ("a{}", "text/css; charset=utf-8"))
        self.assertEqual(c.get("/files/a.css", **{"If-None-Match": r.headers["ETag"]}).status, 304)
        self.assertIn("immutable", c.get("/files/a.css?v=1").headers["Cache-Control"])
        self.assertEqual(c.get("/files/big.bin").body, (self.d / "pub/big.bin").read_bytes())
        r = c.request("HEAD", "/files/big.bin")
        self.assertEqual((r.headers["Content-Length"], r.body), ("3000000", b""))
        for bad in ["/files/.env", "/files/../app.pooria", "/files/%2e%2e/app.pooria", "/files/..%2fapp.pooria", "/files/link.txt", "/files/sub", "/files/"]:
            self.assertEqual(self.status(f"GET {bad} HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n".encode()), 404, bad)

    def test_methods(self):
        r = Client(self.s).request("DELETE", "/q")
        self.assertEqual((r.status, r.headers["Allow"]), (405, "GET, HEAD"))

    def test_csrf(self):
        c = Client(self.s)
        self.assertEqual(json.loads(c.post("/", "/echo", {"a": "é&b"}).text)["a"], "é&b")
        form = {"Content-Type": "application/x-www-form-urlencoded"}
        self.assertEqual(c.request("POST", "/echo", "a=1", form).status, 403)
        self.assertEqual(c.request("POST", "/echo", "a=1&_csrf=" + "0" * 64, form).status, 403)
        self.assertEqual(c.request("POST", "/json", "{}", {"Content-Type": "text/plain"}).status, 403)
        as_json = {"Content-Type": "application/json"}
        self.assertEqual(c.request("POST", "/json", "[1]", as_json).text, "[1]")
        self.assertEqual(c.request("POST", "/json", "[1]", {**as_json, "Origin": "https://evil.example"}).status, 403)
        self.assertEqual(c.request("POST", "/json", "[1]", {**as_json, "Sec-Fetch-Site": "cross-site"}).status, 403)
        # a token from one browser does not work in another
        m = c.token("/")
        other = Client(self.s)
        other.get("/")
        self.assertEqual(other.request("POST", "/echo", "_csrf=" + (m.group(1) or m.group(2)), form).status, 403)

    def multipart(self, parts):
        out = b""
        for disposition, kind, data in parts:
            out += b"--XX\r\nContent-Disposition: form-data; " + disposition.encode() + b"\r\n"
            out += (f"Content-Type: {kind}\r\n" if kind else "").encode() + b"\r\n" + data + b"\r\n"
        return out + b"--XX--\r\n"

    def upload(self, data, name="../../x.png", kind="image/png"):
        c = Client(self.s)
        m = c.token("/")
        body = self.multipart([('name="_csrf"', None, (m.group(1) or m.group(2)).encode()), ('name="note"', None, "naïve".encode()),
                               (f'name="f"; filename="{name}"', kind, data)])
        return c.request("POST", "/up", body, {"Content-Type": "multipart/form-data; boundary=XX"})

    def test_uploads(self):
        png = b"\x89PNG\r\n\x1a\n" + bytes(range(256)) * 4 + b"\r\n--X\r\n"
        r = self.upload(png)
        saved, form = json.loads(r.text)
        self.assertEqual((saved["media"], saved["original"], form["note"]), ("image/png", "../../x.png", "naïve"))
        self.assertRegex(saved["path"], r"^up/[0-9a-f]{32}\.png$")
        self.assertEqual((self.d / saved["path"]).read_bytes(), png)
        self.assertEqual(self.upload(b"<script>\0</script>").status, 415)
        self.assertEqual(self.upload(b"").status, 422)
        self.assertEqual(self.upload(png + b"0" * 60000).status, 413)
        self.assertEqual(json.loads(self.upload(b"<b>hi</b>").text)[0]["media"], "text/plain")

    def test_malformed_multipart(self):
        for body in [b"", b"--XX", b"--XX\r\n\r\n", b"--XX\r\nContent-Disposition: form-data\r\n\r\nx\r\n--XX--", b"--XX\r\nContent-Disposition: form-data; name=\"a\"\r\n\r\nnever closed"]:
            r = Client(self.s).request("POST", "/echo", body, {"Content-Type": "multipart/form-data; boundary=XX"})
            self.assertIn(r.status, (400, 403), body)

    def test_websocket(self):
        a, b = WebSocket(self.s, "/ws"), WebSocket(self.s, "/ws")
        a.frame(1, "héllo".encode())
        self.assertEqual((a.recv(), b.recv()), ((1, "héllo".encode()),) * 2)
        a.frame(1, b"one ", fin=False)
        a.frame(9, b"ping")
        a.frame(0, b"two")
        self.assertEqual([a.recv(), a.recv()], [(10, b"ping"), (1, b"one two")])
        self.assertEqual(b.recv(), (1, b"one two"))
        b.frame(8, struct.pack(">H", 1000))
        self.assertEqual(b.recv()[0], 8)
        a.frame(1, b"alone")
        self.assertEqual(a.recv(), (1, b"alone"))

    def test_websocket_refusals(self):
        self.assertEqual(WebSocket(self.s, "/ws", ["Origin: https://evil.example"]).status, 403)
        self.assertEqual(WebSocket(self.s, "/nothing").status, 404)
        for name, send, code in [
            ("unmasked", lambda w: w.frame(1, b"x", mask=False), 1002),
            ("bad utf-8", lambda w: w.frame(1, b"\xff"), 1007),
            ("too large", lambda w: w.frame(1, b"x" * 1001), 1009),
            ("handler error", lambda w: w.frame(1, b"boom"), 1011),
        ]:
            with self.subTest(name):
                w = WebSocket(self.s, "/ws")
                send(w)
                op, data = w.recv()
                self.assertEqual((op, struct.unpack(">H", data[:2])[0]), (8, code))
        self.assertEqual(Client(self.s).get("/q").status, 200)

    def test_many_connections(self):
        # beyond the connection limit the server must survive and recover
        open_ = [socket.create_connection(("127.0.0.1", self.s.pooriat)) for _ in range(600)]
        for s in open_:
            s.close()
        self.assertEqual(Client(self.s).get("/q").status, 200)



HARDENING_APP = """
use WebApp.

let app be WebApp.create({"secret": "0123456789012345678901234567890123456789", "allowed_hosts": ["Example.Test"]}).
WebApp.get(app, "/", function(c as Context) as Any
  return "ok".
end).
WebApp.get(app, "/set", function(c as Context) as Any
  WebApp.session_put(c, "who", "ines").
  return "ok".
end).
WebApp.get(app, "/whoami", function(c as Context) as Any
  let who as Any be WebApp.session_get(c, "who").
  if who == nil then
    return "anon".
  end
  return to_text(who).
end).
WebApp.get(app, "/bad-abort", function(c as Context) as Any
  raise "pw-abort:xyz".
  return nil.
end).
WebApp.get(app, "/bad-status", function(c as Context) as Any
  WebApp.abort(999, "oops").
  return nil.
end).
WebApp.post(app, "/json", function(c as Context) as Any
  return WebApp.read_json(c).
end).
WebApp.run(app).
"""


class Hardening(unittest.TestCase):
    """Real-HTTP checks for the framework hardening (allowed_hosts, the
    abort/failure path, session-id adoption, JSON depth)."""

    @classmethod
    def setUpClass(cls):
        cls.dir = tempfile.TemporaryDirectory()
        d = pathlib.Path(cls.dir.name)
        (d / "app.pooria").write_text(HARDENING_APP, "utf-8")
        cls.s = Server(["run", "app.pooria"], d)

    @classmethod
    def tearDownClass(cls):
        code = cls.s.stop()
        cls.dir.cleanup()
        assert code == 0, code

    def req(self, method, path, host="example.test", cookie=None, body=None, headers=None):
        c = http.client.HTTPConnection("127.0.0.1", self.s.pooriat, timeout=30)
        h = {"Host": host, **(headers or {})}
        if cookie:
            h["Cookie"] = cookie
        c.request(method, path, body, h)
        r = c.getresponse()
        r.body = r.read()
        r.text = r.body.decode("utf-8", "replace")
        c.close()
        return r

    def test_allowed_hosts_ignore_case(self):
        self.assertEqual(self.req("GET", "/").status, 200)
        self.assertEqual(self.req("GET", "/", host="EXAMPLE.TEST").status, 200)
        r = self.req("GET", "/", host="other.test")
        self.assertEqual(r.status, 400)
        self.assertIn("Unknown host", r.text)

    def test_bad_aborts_are_generic_500s_and_the_server_survives(self):
        r = self.req("GET", "/bad-abort")
        self.assertEqual(r.status, 500)
        self.assertNotIn("xyz", r.text)
        self.assertNotIn("pw-abort", r.text)
        self.assertIn("default-src 'self'", r.headers["Content-Security-Policy"])
        r = self.req("GET", "/bad-status")
        self.assertEqual(r.status, 500)
        self.assertNotIn("oops", r.text)
        self.assertEqual(self.req("GET", "/").status, 200)

    def test_deeply_nested_json_is_400_not_a_crash(self):
        deep = "[" * 200 + "]" * 200
        body = self.req("POST", "/json", body=deep, headers={"Content-Type": "application/json"})
        self.assertEqual(body.status, 400)
        ok = self.req("POST", "/json", body="[[1]]", headers={"Content-Type": "application/json"})
        self.assertEqual(ok.text, "[[1]]")

    def test_a_planted_session_id_is_not_adopted(self):
        planted = "a" * 64
        r = self.req("GET", "/set", cookie=f"__Host-pw_session={planted}")
        self.assertEqual(r.status, 200)
        issued = r.headers["Set-Cookie"].split(";")[0].split("=", 1)[1]
        self.assertNotEqual(issued, planted)
        self.assertEqual(self.req("GET", "/whoami", cookie=f"__Host-pw_session={issued}").text, "ines")
        self.assertEqual(self.req("GET", "/whoami", cookie=f"__Host-pw_session={planted}").text, "anon")

class Dashboard(unittest.TestCase):
    def test_the_whole_application(self):
        with tempfile.TemporaryDirectory() as d:
            app = pathlib.Path(d, "dashboard")
            shutil.copytree(ROOT / "examples/dashboard", app, ignore=shutil.ignore_patterns("*.pdb*", "uploads", ".pooria-web", "dist"))
            env = {"POORIA_WEB_SECRET": "s" * 40}
            s = Server(["run", "app.pooria"], app, **env)
            try:
                c = Client(s)
                self.assertEqual(c.get("/").headers["Location"], "/login?next=/")
                bad = c.post("/setup", "/setup", {"name": "ines", "password": "short", "again": "short"})
                self.assertEqual(bad.status, 422)
                self.assertNotIn('value="short"', bad.text)
                good = {"name": "Ines", "password": "a long password", "again": "a long password"}
                self.assertEqual(c.post("/setup", "/setup", good).status, 303)
                self.assertEqual(c.get("/setup").status, 404)
                before = c.jar["__Host-pw_session"]
                c.post("/", "/logout", {})
                self.assertEqual(c.get("/").status, 303)
                # the old session id is dead on the server, not only forgotten here
                stolen = Client(s)
                stolen.jar["__Host-pw_session"] = before
                self.assertEqual(stolen.get("/").status, 303)
                self.assertEqual(c.post("/login", "/login", {"name": "ines", "password": "wrong"}).status, 422)
                self.assertEqual(c.post("/login?next=/jobs/1", "/login?next=//evil.example", {"name": "ines", "password": "a long password"}).headers["Location"], "/")

                cookie = "Cookie: __Host-pw_session=" + c.jar["__Host-pw_session"]
                stranger = WebSocket(s, "/live")
                self.assertEqual(stranger.recv()[0], 8)
                live = WebSocket(s, "/live", [cookie])
                self.assertEqual(live.recv(), (1, b"[]"))
                c.post("/", "/jobs", {"item": "<b>Radio</b>", "customer": "O'Neil", "fault": "hum"})
                self.assertEqual(json.loads(live.recv()[1])[0]["item"], "<b>Radio</b>")
                page = c.get("/").text
                self.assertIn("&lt;b&gt;Radio&lt;/b&gt;", page)
                self.assertNotIn("<b>Radio", page)
                self.assertIn("Job #1 added.", page)
                self.assertNotIn("Job #1 added.", c.get("/").text)
                self.assertEqual(c.post("/jobs/1", "/jobs/1/state", {"state": "bench"}).status, 303)
                self.assertEqual(json.loads(live.recv()[1])[0]["state"], "bench")
                self.assertEqual(c.post("/jobs/1", "/jobs/1/state", {"state": "x"}).status, 422)

                m = c.token("/jobs/1")
                png = b"\x89PNG\r\n\x1a\n1234"
                body = (b'--Q\r\nContent-Disposition: form-data; name="_csrf"\r\n\r\n' + (m.group(1) or m.group(2)).encode() +
                        b'\r\n--Q\r\nContent-Disposition: form-data; name="photo"; filename="p"\r\n\r\n' + png + b"\r\n--Q--\r\n")
                self.assertEqual(c.request("POST", "/jobs/1/photo", body, {"Content-Type": "multipart/form-data; boundary=Q"}).status, 303)
                r = c.get("/jobs/1/photo")
                self.assertEqual((r.body, r.headers["Content-Type"]), (png, "image/png"))
                self.assertEqual(Client(s).get("/jobs/1/photo").status, 303)
            finally:
                self.assertEqual(s.stop(), 0)
            # data and sessions survive a restart
            s = Server(["run", "app.pooria"], app, **env)
            try:
                c.s = s
                self.assertIn("O&#39;Neil", c.get("/").text)
                m = [c.post("/", "/logout", {}).status] + [c.post("/login", "/login", {"name": "x", "password": "y"}).status for _ in range(12)]
                self.assertEqual((m[1], m[-1]), (422, 429))
            finally:
                s.stop()


class Tooling(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.cli("new", "site", cwd=self.tmp.name)
        self.d = pathlib.Path(self.tmp.name, "site")
        self.has_wasm = (ROOT / "browser/dist/pooria-web.wasm").exists()
        if not self.has_wasm:
            (self.d / "client.pooria").unlink()

    def cli(self, *args, cwd=None, ok=True, **env):
        r = subprocess.run([CLI, *args], cwd=cwd or self.d, env={**CLEAN, **env}, capture_output=True, text=True, timeout=60)
        if ok:
            self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        else:
            self.assertNotEqual(r.returncode, 0)
        return r.stdout + r.stderr

    def test_starter_passes_its_tests_and_format(self):
        self.assertIn("1 passed, 0 failed", self.cli("test"))

    def test_build_is_self_contained(self):
        self.cli("build")
        out = pathlib.Path(self.tmp.name, "moved")
        shutil.move(self.d / "dist", out)
        shutil.rmtree(self.d)
        s = Server(["start", str(out)], self.tmp.name)
        try:
            r = Client(s).get("/")
            self.assertIn("It works", r.text)
            self.assertIn("(production)", s.output())
            for url in re.findall(r'(?:src|href|data-[a-z]+)="(/(?:_pw|assets)/[^"]+)"', r.text):
                self.assertEqual(Client(s).get(url).status, 200, url)
        finally:
            self.assertEqual(s.stop(), 0)

    def test_export(self):
        self.cli("export", "--base", "/project")
        page = (self.d / "dist/index.html").read_text()
        for url in re.findall(r'(?:src|href|data-program|data-wasm)="([^"]+)"', page):
            self.assertTrue(url.startswith("/project/"), url)
            path = self.d / "dist" / url.split("?")[0][len("/project/"):]
            self.assertTrue(path.is_file() or (path / "index.html").is_file(), url)
        for name in [".nojekyll", "404.html", "hello/you/index.html"]:
            self.assertTrue((self.d / "dist" / name).exists(), name)
        before = {p: p.read_bytes() for p in (self.d / "dist").rglob("*") if p.is_file()}
        self.cli("export", "--base", "/project")
        self.assertEqual(before, {p: p.read_bytes() for p in (self.d / "dist").rglob("*") if p.is_file()}, "exports are reproducible")

    def test_export_refuses_what_needs_a_server(self):
        site = self.d / "site.pooria"
        site.write_text(site.read_text().replace("  return app.\nend\n", """  WebApp.get(app, "/private", function(c as Context) as Any
    return to_text(WebApp.session_get(c, "x")).
  end).
  return app.
end
"""))
        self.assertIn("sessions need a running server", self.cli("export", ok=False))

    def test_output_directories_are_not_overwritten(self):
        (self.d / "keep").mkdir()
        (self.d / "keep/file").write_text("mine")
        self.cli("build", "--out", "keep", ok=False)
        self.cli("export", "--out", "../x", ok=False)
        self.assertEqual((self.d / "keep/file").read_text(), "mine")

    def test_dev_server(self):
        s = Server(["dev"], self.d)
        try:
            c = Client(s)

            def until(check, what):
                end = time.time() + 15
                while time.time() < end:
                    if check():
                        return
                    time.sleep(0.03)
                self.fail(what + "\n" + s.output())

            until(lambda: "It works" in c.get("/").text, "first page")
            self.assertIn("/_pw/live.js", c.get("/").text)
            w = WebSocket(s, "/_pw/live")
            boot = json.loads(w.recv()[1])["boot"]
            css = self.d / "public/app.css"
            css.write_text(css.read_text() + "p{}")
            self.assertEqual(json.loads(w.recv()[1]), {"css": True})
            site = self.d / "site.pooria"
            good = site.read_text()
            site.write_text(good + "\nbroken broken\n")
            self.assertIn("site.pooria", json.loads(w.recv()[1])["error"])
            self.assertIn("It works", c.get("/").text)
            site.write_text(good.replace("It works", "It changed"))
            until(lambda: "It changed" in c.get("/").text, "reload")
            self.assertNotEqual(json.loads(WebSocket(s, "/_pw/live").recv()[1])["boot"], boot)
        finally:
            self.assertEqual(s.stop(), 0)
        self.assertNotEqual(socket.socket().connect_ex(("127.0.0.1", s.pooriat)), 0, "no server is left behind")

    def test_dev_server_shows_the_first_error(self):
        (self.d / "app.pooria").write_text("nonsense here\n")
        s = Server(["dev"], self.d)
        try:
            time.sleep(0.5)
            r = Client(s).get("/")
            self.assertEqual(r.status, 500)
            self.assertIn("app.pooria:1", r.text)
        finally:
            s.stop()

    def test_language_commands_pass_through(self):
        (self.d / "x.pooria").write_text('print("hi").\n')
        self.cli("build", "x.pooria", "-o", "x.pbc")
        self.assertEqual(self.cli("run", "x.pbc"), "hi\n")


class Documentation(unittest.TestCase):
    def test_programs_compile_and_start(self):
        """Every ```pooria block is a complete program."""
        count = 0
        for doc in [ROOT / "README.md", *sorted((ROOT / "docs").glob("*.md"))]:
            for block in re.findall(r"^```pooria\n(.*?)^```", doc.read_text("utf-8"), re.S | re.M):
                count += 1
                with self.subTest(doc.name, block=count), tempfile.TemporaryDirectory() as d:
                    pathlib.Path(d, "app.pooria").write_text(block, "utf-8")
                    command = "check" if "use Browser." in block else "run"
                    r = subprocess.run([CLI, command, "app.pooria"], cwd=d, env={**CLEAN, "POORIA_WEB_ROUTES": "1"}, capture_output=True, text=True, timeout=30)
                    self.assertEqual(r.returncode, 0, block + r.stdout + r.stderr)
        self.assertGreater(count, 10)

    def test_links_between_pages(self):
        for doc in [ROOT / "README.md", *(ROOT / "docs").glob("*.md"), *(ROOT / "examples").glob("*/README.md")]:
            for link in re.findall(r"\]\(([^)]+)\)", doc.read_text("utf-8")):
                if not link.startswith("http"):
                    self.assertTrue((doc.parent / link).exists(), f"{doc}: {link}")


class Examples(unittest.TestCase):
    def test_each_example(self):
        for d in sorted((ROOT / "examples").iterdir()):
            if (d / "app.pooria").exists():
                with self.subTest(d.name):
                    r = subprocess.run([CLI, "test"], cwd=d, env=CLEAN, capture_output=True, text=True, timeout=60)
                    self.assertEqual(r.returncode, 0, r.stdout + r.stderr)


class Reporter(unittest.TextTestResult):
    """Also shows failures as annotations on GitHub."""

    def note(self, test, err):
        if os.environ.get("GITHUB_ACTIONS"):
            text = f"{test}: {err[0].__name__}: {err[1]}"[-3000:]
            print("::error::" + text.replace("%", "%25").replace("\r", "").replace("\n", "%0A"), flush=True)

    def addFailure(self, test, err):
        super().addFailure(test, err)
        self.note(test, err)

    def addError(self, test, err):
        super().addError(test, err)
        self.note(test, err)

    def addSubTest(self, test, subtest, err):
        super().addSubTest(test, subtest, err)
        if err:
            self.note(subtest, err)


if __name__ == "__main__":
    # macOS allows 256 open files by default; one test opens 600 connections
    soft, hard = resource.getrlimit(resource.RLIMIT_NOFILE)
    if soft < 2048:
        resource.setrlimit(resource.RLIMIT_NOFILE, (min(2048, hard) if hard > 0 else 2048, hard))
    faulthandler.dump_traceback_later(600, exit=True)
    unittest.main(warnings="ignore", argv=sys.argv, testRunner=unittest.TextTestRunner(resultclass=Reporter, warnings="ignore"))
