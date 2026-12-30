"""A Tern of its own to test in: own home, settings, session daemon and, on Windows, its own clipboard.

It runs the installed Tern, never a copy: a packaged Tern keeps an existing registration of `tern:` pointing at itself.
"""
import json, os, pathlib, re, shutil, socket, subprocess, sys, tempfile, time

WINDOWS, MAC = sys.platform == "win32", sys.platform == "darwin"
ROOT = pathlib.Path(__file__).resolve().parent.parent
DEFAULT = {"win32": os.path.join(os.environ.get("LOCALAPPDATA", ""), "Programs", "Tern", "tern.exe"),
           "darwin": "/Applications/Tern.app/Contents/MacOS/tern"}
TERN = pathlib.Path(os.environ.get("TERN_EXE") or DEFAULT.get(sys.platform) or shutil.which("tern") or "tern")
CONSOLE = TERN.with_suffix(".com") if WINDOWS else TERN

if WINDOWS:
    import ctypes, ctypes.wintypes as W
    u32, k32 = ctypes.WinDLL("user32", use_last_error=True), ctypes.WinDLL("kernel32", use_last_error=True)
    u32.CreateWindowStationW.restype = u32.CreateDesktopW.restype = u32.GetProcessWindowStation.restype = W.HANDLE
    k32.OpenProcess.restype = W.HANDLE
    u32.CreateWindowStationW.argtypes = [W.LPCWSTR, W.DWORD, W.DWORD, ctypes.c_void_p]
    u32.CreateDesktopW.argtypes = [W.LPCWSTR, W.LPCWSTR, ctypes.c_void_p, W.DWORD, W.DWORD, ctypes.c_void_p]
    u32.SetProcessWindowStation.argtypes = [W.HANDLE]
    u32.GetUserObjectInformationW.argtypes = [W.HANDLE, ctypes.c_int, ctypes.c_void_p, W.DWORD, ctypes.c_void_p]


def private_desktop():
    """A new desktop on a new window station. The clipboard belongs to the station, and taking a picture writes to it."""
    ours = u32.GetProcessWindowStation()
    station = u32.CreateWindowStationW(None, 0, 0x37F, None)
    if not station:
        raise ctypes.WinError(ctypes.get_last_error())
    name = ctypes.create_unicode_buffer(256)
    u32.GetUserObjectInformationW(station, 2, name, 512, None)
    if name.value.lower() == "winsta0":
        raise RuntimeError("this is the person's own window station")
    u32.SetProcessWindowStation(station)
    desktop = u32.CreateDesktopW("tests", None, None, 0, 0x10000000, None)
    error = ctypes.get_last_error()
    u32.SetProcessWindowStation(ours)
    if not desktop:
        raise ctypes.WinError(error)
    return f"{name.value}\\tests"

# Compiled by the first Tern and lent to the next, which then start in seconds.
SHADERS = pathlib.Path(tempfile.gettempdir()) / "tern-up-tests-shaders"


def crash_report(pid):
    """Where Tern crashed, from the report that macOS writes some seconds later."""
    for _ in range(30):
        for folder in (pathlib.Path.home(), pathlib.Path("/")):
            for file in (folder / "Library/Logs/DiagnosticReports").glob("*.ips"):
                try:
                    report = json.loads(file.read_text(encoding="utf8").split("\n", 1)[1])
                except (OSError, ValueError, IndexError):
                    continue
                if report.get("pid") == pid:
                    images = report["usedImages"]
                    frames = report["threads"][report["faultingThread"]]["frames"][:25]
                    return json.dumps([report.get("exception"), report.get("termination"), report.get("asi")]) + "".join(
                        f"\n  {images[f['imageIndex']].get('name')} {f.get('symbol') or hex(f['imageOffset'])}" for f in frames)
        time.sleep(1)
    return "no crash report"


class Process:
    """A Windows process by its id, with the part of Popen that is needed here."""
    def __init__(self, pid):
        self.pid = pid

    def ask(self, question):
        handle = k32.OpenProcess(0x100001, False, self.pid)
        try:
            return question(W.HANDLE(handle)) if handle else 0
        finally:
            k32.CloseHandle(W.HANDLE(handle))

    def poll(self):
        return None if self.ask(lambda p: k32.WaitForSingleObject(p, 0)) == 0x102 else 0

    def wait(self, seconds):
        if self.ask(lambda p: k32.WaitForSingleObject(p, int(seconds * 1000))) == 0x102:
            raise subprocess.TimeoutExpired("tern", seconds)

    def kill(self):
        self.ask(lambda p: k32.TerminateProcess(p, 1))


def until(read, what, seconds=30):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        value = read()
        if value:
            return value
        time.sleep(0.1)
    raise AssertionError(f"waited {seconds} s for {what}")


class Tern:
    def __init__(self, site=None, settings=None, env=None):
        if not WINDOWS and not os.environ.get("CI"):
            raise SystemExit("Outside Windows these tests use this desktop and its clipboard. Set CI=1 to allow that.")
        # The socket's path must be short on macOS.
        self.home = pathlib.Path(tempfile.mkdtemp(prefix="tup-", dir=None if WINDOWS else "/tmp")).resolve()
        self.config, self.work = self.home / "config", self.home / "work"
        for folder in ("config/themes", "config/omp", "local", "Desktop", "work"):
            (self.home / folder).mkdir(parents=True)
        (self.config / "omp/state.json").write_text('{"offered":true}\n')
        # Past its first start, when Tern offers to sign in and, on macOS, explains permissions, over everything else.
        for marker in ("welcomed", "permissions-offered"):
            (self.config / marker).touch()
        self.opened = self.home / "opened.txt"
        self.desktop = private_desktop() if WINDOWS else None
        self.process = None
        drop = ("TERN", "OMP", "PI_", "CLAUDE", "ANTHROPIC", "GIT_", "XDG_CONFIG", "XDG_STATE", "XDG_DATA_HOME", "STENCIL")
        self.env = {k: v for k, v in os.environ.items() if not k.upper().startswith(drop) or k.startswith("STENCIL_GPU")}
        self.env.update({
            "HOME": self.home, "USERPROFILE": self.home, "APPDATA": self.config, "LOCALAPPDATA": self.home / "local",
            "USERNAME": "demo", "COMPUTERNAME": "DEMO", "TERN_CONFIG_DIR": self.config,
            "TERN_DAEMON_SOCKET": rf"\\.\pipe\tern-up-tests-{self.home.name}" if WINDOWS else self.home / "d.sock",
            "TERN_AUTH_URL": "http://127.0.0.1:1", "TERN_BUILD_URL": "http://127.0.0.1:1", "STENCIL_LOG": "info",
            # Programs the plugin would run get this instead, so that no browser opens and no registry changes.
            "TERN_UP_TEST_PROGRAM": sys.executable, "TERN_UP_TEST_SCRIPT": ROOT / "tests/stand_in.py",
            "TERN_UP_TEST_LOG": self.opened, **({"TERN_UP_TEST_SITE": site.address} if site else {}), **(env or {})})
        self.env = {k: str(v) for k, v in self.env.items()}
        self.write_settings({"auto_update": False, "update_tools": False, "whats_new": False, "crash_reports": False,
                             "clawdi": False, "tray_icon": False, "shell": "cmd.exe" if WINDOWS else "/bin/sh",
                             "theme": "Dark", **(settings or {})})
        if SHADERS.exists():
            shutil.copytree(SHADERS, self.home / "local/Tern/shaders")
        # A copy, as Tern reloads a plugin when anything in its folder changes.
        copy = self.home / "tern-up-plugin"
        shutil.copytree(ROOT, copy, ignore=shutil.ignore_patterns(".git", "proof", "__pycache__"))
        self.cli("plugin", "link", copy)

    def __enter__(self):
        return self

    def __exit__(self, kind, *_):
        if kind:
            print(self.log()[-1500:])
            if self.process and self.process.poll() is not None:
                print("Tern ended by itself, with", self.process.poll())
                if MAC:
                    print(crash_report(self.process.pid))
            try:
                self.picture(f"failed-{self.home.name}")
            except Exception as error:
                print("no picture:", error)
        self.stop()
        self.cli("daemon", "stop")
        for made in self.home.rglob("shaders"):
            if not SHADERS.exists() and made.is_dir():
                shutil.copytree(made, SHADERS, dirs_exist_ok=True)
        if WINDOWS:
            # Tern keeps a folder there, named after its socket.
            shutil.rmtree(pathlib.Path(tempfile.gettempdir()) / f"tern-up-tests-{self.home.name}.prompt", ignore_errors=True)
        for _ in range(20):
            shutil.rmtree(self.home, ignore_errors=True)
            if not self.home.exists():
                return
            time.sleep(0.5)
        print("LEFT BEHIND", self.home)

    ## Files and settings

    def write_settings(self, value):
        (self.config / "settings.json").write_text(json.dumps(value, indent="\t"), encoding="utf8")

    def settings(self):
        """As Tern saved them, once it has."""
        time.sleep(0.7)
        return json.loads((self.config / "settings.json").read_text(encoding="utf8"))

    def look(self):
        """Everything an install may change."""
        files = {p.relative_to(self.home).as_posix(): p.read_bytes()
                 for folder in (self.config / "themes", self.home / ".tern-up", self.home / ".omp")
                 for p in sorted(folder.rglob("*")) if p.is_file()}
        return files, self.settings()

    def store(self):
        """The plugin's own store."""
        found = list(self.home.rglob("plugin-data/tern-up/kv.json"))
        return json.loads(found[0].read_text(encoding="utf8")) if found else {}

    def log(self):
        return "".join(p.read_text(encoding="utf8", errors="replace") for name in ("tern.log", "crash.log")
                       for p in self.home.rglob(name))

    def programs(self):
        return [json.loads(line) for line in self.opened.read_text(encoding="utf8").splitlines()] if self.opened.exists() else []

    ## The window

    def cli(self, *args):
        r = subprocess.run([str(CONSOLE), *map(str, args)], env=self.env, cwd=self.home, capture_output=True, text=True,
                           encoding="utf8", timeout=600)
        self.exit_code = r.returncode
        return r.stdout + r.stderr

    def start(self, *args):
        with socket.socket() as s:
            s.bind(("127.0.0.1", 0))
            self.port = s.getsockname()[1]
        command = [str(TERN), "--control", str(self.port), "--out", str(self.home / "out"), "--dir", str(self.work), *args]
        if WINDOWS:
            self.process = self.on_private_desktop(command)
        else:
            quiet = subprocess.DEVNULL
            self.process = subprocess.Popen(command, env=self.env, cwd=self.work, stdout=quiet, stderr=quiet)

        def drawn():
            if self.process.poll() is not None:
                raise AssertionError("Tern ended: " + self.log()[-2000:])
            try:
                return self.ctl("stats").get("frames", 0) > 0
            except (OSError, ValueError):
                return False
        until(drawn, "the first frame", 180)
        until(lambda: self.store().get("welcomed"), "the plugin to start")
        self.ctl("size 1100 800")
        return self

    def on_private_desktop(self, command):
        class Startup(ctypes.Structure):
            _fields_ = [("cb", W.DWORD), ("r", W.LPWSTR), ("desktop", W.LPWSTR), ("t", W.LPWSTR)] + [
                (n, W.DWORD) for n in ("x", "y", "xs", "ys", "xc", "yc", "fa", "fl")] + [
                ("sw", W.WORD), ("c2", W.WORD), ("r2", ctypes.c_void_p), ("i", W.HANDLE), ("o", W.HANDLE), ("e", W.HANDLE)]

        class Started(ctypes.Structure):
            _fields_ = [("p", W.HANDLE), ("t", W.HANDLE), ("pid", W.DWORD), ("tid", W.DWORD)]

        block = "\0".join(f"{k}={v}" for k, v in sorted(self.env.items(), key=lambda x: x[0].upper())) + "\0\0"
        startup, process = Startup(), Started()
        known = len(re.findall(r'role="tern" pid=', self.log()))
        startup.cb, startup.desktop = ctypes.sizeof(Startup), self.desktop
        if not k32.CreateProcessW(None, ctypes.create_unicode_buffer(subprocess.list2cmdline(command)), None, None, False,
                                  0x400 | 0x08000000, ctypes.create_unicode_buffer(block), str(self.work),
                                  ctypes.byref(startup), ctypes.byref(process)):
            raise ctypes.WinError(ctypes.get_last_error())
        for handle in (process.p, process.t):
            k32.CloseHandle(W.HANDLE(handle))
        # What was started hands over to another process and ends. That one writes its id into the log.
        def named():
            ids = re.findall(r'role="tern" pid=(\d+)', self.log())
            return len(ids) > known and int(ids[-1])
        return Process(until(named, "Tern to start"))

    def stop(self):
        if self.process and self.process.poll() is None:
            try:
                self.ctl("quit")
                self.process.wait(15)
            except (OSError, ValueError, AssertionError, subprocess.TimeoutExpired):
                self.process.kill()
                self.process.wait(15)
        self.process = None

    def restart(self):
        self.stop()
        return self.start()

    def ctl(self, line):
        with socket.create_connection(("127.0.0.1", self.port), timeout=60) as s:
            s.sendall(line.encode() + b"\n")
            reply = b""
            while not reply.endswith(b"\n"):
                part = s.recv(1 << 16)
                if not part:
                    raise ConnectionError(line)
                reply += part
        return json.loads(reply)

    def close_main(self):
        """Closes the first window of several. The control channel goes with it: from then on only files can be looked at."""
        self.do("target main")
        try:
            self.do("plugins run close_pane")  # its only tab
        except ConnectionError:
            pass  # Tern 1.0.6 closes the window with it, before it answers
        else:
            with socket.create_connection(("127.0.0.1", self.port), timeout=60) as s:
                s.sendall(b"plugins run close_pane\n")
        time.sleep(2)
        assert self.process.poll() is None, "the other window must stay"

    def do(self, line):
        reply = self.ctl(line)
        assert reply.get("ok"), f"{line}: {reply}"
        return reply

    def run(self, command):
        self.do(f"plugins run plugin.tern-up.{command}")

    def follow(self, link):
        """Hands Tern a link as the system does."""
        self.do(f"open-url {json.dumps(link)}")

    ## The panel

    def panel(self):
        """The text of the panel, "" without one."""
        # Part by part: Tern cuts long texts.
        nodes = self.ctl("tree .tu-test, .tu-title, .tu-by, .tu-text, .tu-slider, .tu-heading, .tu-change, .tu-box li, .tu-box button").get("nodes", [])
        return " ".join(n.get("text", "") for n in nodes)

    def panels(self):
        return self.ctl("tree .tu-box").get("count", 0)

    def sees(self, text, seconds=30):
        try:
            return until(lambda: (p := self.panel()) and text in p and p, repr(text), seconds)
        except AssertionError as error:
            raise AssertionError(f"{error}; the panel says {self.panel()!r}") from None

    def gone(self):
        until(lambda: self.panels() == 0, "the panel to close")

    def press(self, label, scrolled=False):
        """Clicks the button that says `label`."""
        def on():
            return [b for b in self.do("tree .tu-box button:not([disabled]):not([aria-disabled=true])")["nodes"] if b.get("text", "").strip().endswith(label)]
        found = until(on, f"the button {label!r}; the panel says {self.panel()!r}", 5)
        assert len(found) == 1, f"{label!r}: {found}"
        x, y, w, h = found[0]["rect"]
        in_foot = any(b["rect"] == found[0]["rect"] for b in self.do("tree .tu-foot button")["nodes"])
        bx, by, bw, bh = self.do("tree .tu-body")["nodes"][0]["rect"]
        if not in_foot and not by <= y <= y + h <= by + bh:
            assert not scrolled, f"{label!r} can't be scrolled to"
            self.do(f"move {bx + bw / 2} {by + bh / 2}")
            self.do(f"wheel 0 {y + h / 2 - by - bh / 2}")
            time.sleep(0.5)
            return self.press(label, scrolled=True)
        there = str(self.ctl(f"pick {x + w / 2} {y + h / 2}"))
        assert "tu-" in there, f"something covers {label!r}: {there[:600]}"
        self.do(f"click {x + w / 2} {y + h / 2}")

    def picture(self, name):
        """What the window shows, for people to look at: only with TERN_UP_PICTURES set to a folder."""
        folder = os.environ.get("TERN_UP_PICTURES")
        if folder:
            try:
                path = pathlib.Path(self.do(f"shot {name}")["png"])
            except TimeoutError:
                # Drawing one can take a machine without a graphics card more than a minute. No check depends on it.
                return print("    too slow for the picture", name)
            pathlib.Path(folder).mkdir(parents=True, exist_ok=True)
            shutil.copy(path if path.is_absolute() else self.work / path, pathlib.Path(folder) / f"{name}.png")
