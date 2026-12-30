"""A stand-in for tern-up on this computer: setups to install, good and hostile, and a place to send drafts to."""
import email, email.policy, hashlib, json, pathlib, re, struct, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

TOKEN = "0123456789abcdef" * 4


def sha(data):
    return hashlib.sha256(data if isinstance(data, bytes) else data.encode()).hexdigest()


def webp(width=1, height=1, extra=b""):
    """A WebP that says how large it is, enough for everything but looking at it."""
    body = b"VP8X" + struct.pack("<I", 10) + b"\0\0\0\0" + struct.pack("<I", width - 1)[:3] + struct.pack("<I", height - 1)[:3] + extra
    return b"RIFF" + struct.pack("<I", len(body) + 4) + b"WEBP" + body


BACKGROUND = webp(640, 400)
SCREENSHOT = pathlib.Path(__file__).with_name("night-ferry.webp").read_bytes()
WALLPAPER = pathlib.Path(__file__).with_name("wallpaper.webp").read_bytes()


class Site:
    def __init__(self):
        self.setups, self.images, self.drafts, self.requests = {}, {}, [], []
        self.draft_answer = None
        site = self

        class Handler(BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"

            def log_message(self, *_):
                pass

            def answer(self, status, body, **headers):
                body = body if isinstance(body, bytes) else (body if isinstance(body, str) else json.dumps(body)).encode()
                self.send_response(status)
                for name, value in {"Content-Length": len(body), **headers}.items():
                    self.send_header(name, str(value))
                self.end_headers()
                try:
                    self.wfile.write(body)
                except ConnectionError:
                    pass  # the plugin stops reading what is too much

            def do_GET(self):
                site.requests.append(self.path)
                path = self.path.split("?")[0]
                if path.startswith("/img/") and path[5:] in site.images:
                    return self.answer(200, site.images[path[5:]])
                found = site.setups.get(path[7:]) if path.startswith("/api/s/") else None
                if callable(found):
                    return found(self)
                return self.answer(200, found) if found else self.answer(404, {"error": "Not here."})

            def do_POST(self):
                body = self.rfile.read(int(self.headers["Content-Length"]))
                if not re.fullmatch(r'multipart/form-data; boundary=[^\s";,]{1,70}', self.headers["Content-Type"]):
                    return self.answer(400, {"error": "Send a multipart form."})
                message = email.message_from_bytes(
                    f"Content-Type: {self.headers['Content-Type']}\r\n\r\n".encode() + body, policy=email.policy.HTTP)
                parts = {p.get_param("name", header="content-disposition"): p.get_payload(decode=True) for p in message.iter_parts()}
                site.drafts.append({"path": self.path, "origin": self.headers["Origin"], "cookie": self.headers["Cookie"], "parts": parts})
                if site.draft_answer:
                    return self.answer(*site.draft_answer)
                self.answer(201, {"url": f"{site.address}/share#{TOKEN}", "expires_at": 0, "left_out": {"settings": [], "theme": []}})

        self.server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.server.handle_error = lambda *_: None  # connections the plugin gave up on
        self.address = f"http://127.0.0.1:{self.server.server_port}"
        threading.Thread(target=self.server.serve_forever, daemon=True).start()

    def setup(self, id, title="Night Ferry", theme=None, settings=None, background=None, plugins=(), screenshot=None, wallpaper=None, **change):
        """Publishes a setup. `theme` is (name, format, source)."""
        raw = {
            "version": 1, "id": id, "revision": 1, "title": title, "author": {"name": "someone", "url": None},
            "url": f"{self.address}/s/{id}", "theme": None, "settings": settings, "background": None, "plugins": list(plugins),
        }
        if theme:
            raw["theme"] = {"name": theme[0], "format": theme[1], "source": theme[2], "sha256": sha(theme[2])}
        if background:
            key = sha(background)[:32] + ".webp"
            self.images[key] = background
            raw["background"] = {"url": f"{self.address}/img/{key}", "type": "image/webp", "size": len(background), "sha256": sha(background)}
            if wallpaper is not None:
                thumb = key.removesuffix(".webp") + "-thumb.webp"
                self.images[thumb] = wallpaper
                raw["background"]["preview_url"] = f"{self.address}/img/{thumb}"
        if screenshot is not None:
            key = sha(screenshot)[:32] + "-thumb.webp"
            self.images[key] = screenshot
            raw["screenshot_url"] = f"{self.address}/img/{key}"
        raw.update(change)
        self.setups[id] = raw
        return id


def slow(seconds):
    def answer(handler):
        time.sleep(seconds)
        handler.answer(200, "{}")
    return answer


def huge(handler):
    handler.answer(200, b"x" * (4 << 20))


def cut_off(handler):
    handler.answer(200, b"{", **{"Content-Length": 5000})
    handler.close_connection = True
