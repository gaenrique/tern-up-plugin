"""Follows real `tern:` links through the system: the plugin answers them on every system. Only for throwaway machines: it registers Tern and stops every Tern."""
import os, subprocess, sys, time

if os.environ.get("GITHUB_ACTIONS") != "true":
    sys.exit("This changes what the system does with links. It only runs on GitHub's machines.")

import fake_site
from rig import CONSOLE, MAC, ROOT, TERN, WINDOWS, until

FIRST, SECOND = "aaaaaaaaa1", "aaaaaaaaa2"
site = fake_site.Site()
os.environ["TERN_UP_TEST_SITE"] = site.address
if MAC:
    # What `open` starts gets its environment from launchd.
    subprocess.run(["launchctl", "setenv", "TERN_UP_TEST_SITE", site.address], check=True)


def follow(id):
    link = f"tern://tern-up/install?v=1&id={id}"
    if WINDOWS:
        os.startfile(link)
    else:
        # What xdg-open runs on GNOME. Without a desktop it reads Tern's entry itself, and trips over the quotes there.
        subprocess.Popen(["open", link] if MAC else ["gio", "open", link])


def arrived(id, what):
    until(lambda: any(f"/api/s/{id}" in str(r) for r in list(site.requests)), what, 180)
    print("ok   ", what, flush=True)


def start():
    subprocess.Popen(["open", "-a", "Tern"] if MAC else [str(TERN)], stdin=subprocess.DEVNULL,
                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    time.sleep(45)  # the first window compiles its shaders


def stop():
    subprocess.run(["taskkill", "/F", "/IM", "tern.exe"] if WINDOWS else ["pkill", "-x", "tern"], capture_output=True)
    time.sleep(5)


for id in (FIRST, SECOND):
    site.setup(id, settings={"font_size": 15})
subprocess.run([str(CONSOLE), "plugin", "link", str(ROOT)], check=True)
if WINDOWS:
    subprocess.run([str(TERN), "register"], check=True)  # off until someone chooses it in Tern
else:
    start()  # Tern registers the scheme when it starts
    stop()

follow(FIRST)
arrived(FIRST, "a link starts Tern and reaches the plugin")
stop()
start()
follow(SECOND)
arrived(SECOND, "a link reaches the plugin in a running Tern")
stop()
