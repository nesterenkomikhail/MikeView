"""Integration test for the packaged app, only on an isolated X11 test display."""
import ctypes as c
import os
import re
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import urllib.parse
import gi

gi.require_version("Gtk", "3.0")
gi.require_version("Gdk", "3.0")
from gi.repository import Gdk, Gtk, GLib

if os.environ.get("MIKEVIEW_TEST_DISPLAY") != "isolated":
    sys.exit("Use a disposable session and display to run this test.")
xt = c.CDLL("libXtst.so.6")
x = c.CDLL("libX11.so.6")
x.XOpenDisplay.restype = c.c_void_p
display = c.c_void_p(x.XOpenDisplay(None))
assert display
app = sys.argv[1]
manager = sys.argv[2]
clipboard = Gtk.Clipboard.get(Gdk.SELECTION_CLIPBOARD)
ctx = GLib.MainContext.default()


def until(test, seconds=15):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        while ctx.pending():
            ctx.iteration(False)
        result = test()
        if result:
            return result
        time.sleep(.08)
    raise RuntimeError("Timed out waiting for " + test.__name__)


def windows():
    data = subprocess.check_output(["xwininfo", "-root", "-tree"]).decode("utf-8", "replace")
    return [line.strip() for line in data.splitlines() if "0x" in line]


def window(needle):
    # A foreign GDK window can retain its initial unmapped state. Read
    # current X11 geometry on each poll, including the actual map state.
    for line in windows():
        if needle.lower() not in line.lower():
            continue
        xid = line.split()[0]
        if not re.fullmatch(r"0x[0-9a-fA-F]+", xid):
            continue
        info = subprocess.run(["xwininfo", "-id", xid, "-stats"],
                              stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                              env=dict(os.environ, LC_ALL="C"), text=True,
                              errors="replace")
        if info.returncode or "Map State: IsViewable" not in info.stdout:
            continue
        attrs = dict(re.findall(r"^\s*(Absolute upper-left [XY]|Width|Height):\s*(-?\d+)",
                                info.stdout, re.MULTILINE))
        if int(attrs["Width"]) > 200 and int(attrs["Height"]) > 150:
            return (int(xid, 16), int(attrs["Absolute upper-left X"]),
                    int(attrs["Absolute upper-left Y"]))
    return None


def focus(win):
    x.XSetInputFocus(display, c.c_ulong(win[0]), 2, 0)
    x.XSync(display, 0)


def press(key, down):
    code = x.XKeysymToKeycode(display, key)
    xt.XTestFakeKeyEvent(display, code, int(down), 0)


def selected_in_files(directory, target):
    """Read the selected file from the isolated desktop accessibility tree."""
    if not any(directory.name in line and manager.lower() in line.lower() for line in windows()):
        return False
    try:
        gi.require_version("Atspi", "2.0")
        from gi.repository import Atspi
        Atspi.init()
        desktop = Atspi.get_desktop(0)
        chosen = []
        reports = []

        def inspect(item, depth):
            if item is None or depth > 32:
                return
            name = item.get_name() or ""
            if target.name in name and "selected" in name.lower():
                reports.append(name)
            state = item.get_state_set()
            if state and state.contains(Atspi.StateType.SELECTED):
                labels = [name]

                def read_labels(part, level):
                    if level > 6:
                        return
                    for i in range(part.get_child_count()):
                        child = part.get_child_at_index(i)
                        if child:
                            labels.append(child.get_name() or "")
                            read_labels(child, level + 1)

                read_labels(item, 0)
                chosen.extend(f.name for f in directory.iterdir() if any(f.name in n for n in labels))
            for i in range(item.get_child_count()):
                inspect(item.get_child_at_index(i), depth + 1)

        for i in range(desktop.get_child_count()):
            process = desktop.get_child_at_index(i)
            name = (process.get_name() or "").lower()
            if "nautilus" in name or name == "files":
                inspect(process, 0)
        print("Files selection:", chosen, reports, flush=True)
        return set(chosen) == {target.name} or (not chosen and bool(reports))
    except (GLib.Error, ImportError, ValueError, AttributeError) as err:
        print("Accessibility unavailable:", err, flush=True)
        return False


with tempfile.TemporaryDirectory(prefix="MikeView test ") as root:
    directory = Path(root) / "Файлы # 50%"
    directory.mkdir()
    target = directory / "Фото 7, #100% (тест).txt"
    target.write_text("test")
    (directory / "A-empty.txt").touch()
    (directory / "Z-empty.txt").touch()
    process = subprocess.Popen([app, str(directory)])
    try:
        main = until(lambda: window('"MikeView 1.1"'))
        time.sleep(.9)
        focus(main)
        _, x0, y0 = main
        xt.XTestFakeMotionEvent(display, -1, x0 + 360, y0 + 320, 0)
        x.XSync(display, 0)
        time.sleep(.3)
        xt.XTestFakeButtonEvent(display, 1, True, 0)
        xt.XTestFakeButtonEvent(display, 1, False, 0)
        x.XSync(display, 0)
        print("Clicked once on MikeView map", flush=True)
        other = until(lambda: window(manager), 25)
        time.sleep(1)
        focus(other)
        time.sleep(.5)

        def selection():
            press(Gdk.KEY_Control_L, True)
            press(Gdk.KEY_c, True)
            press(Gdk.KEY_c, False)
            press(Gdk.KEY_Control_L, False)
            x.XSync(display, 0)
            time.sleep(.25)
            uris = clipboard.wait_for_uris()
            if uris:
                return uris
            # GNOME Files also has a native file-copy clipboard format.
            data = clipboard.wait_for_contents(Gdk.Atom.intern("x-special/gnome-copied-files", False))
            if data and data.get_data():
                lines = data.get_data().decode().strip("\0").splitlines()
                if lines and lines[0] == "copy":
                    return lines[1:]
            text = clipboard.wait_for_text()
            if text and (text.startswith("/") or text.startswith("file:///")):
                return text.splitlines()
            return None

        if not selected_in_files(directory, target):
            uris = until(selection, 7)
            actual = [u if u.startswith("/") else urllib.parse.unquote(urllib.parse.urlsplit(u).path)
                      for u in uris]
            assert actual == [str(target)], actual
        assert process.poll() is None
        print("PASS: one click selected exactly", target.name, "in", manager)
    except Exception:
        print("\n".join(windows()[:14]))
        print("Clipboard formats:", [a.name() for a in (clipboard.wait_for_targets()[1] or [])])
        if os.environ.get("GITHUB_ACTIONS") == "true":
            screen = Gdk.get_default_root_window()
            picture = Gdk.pixbuf_get_from_window(screen, 0, 0, screen.get_width(), screen.get_height())
            picture.savev("test-desktop.png", "png", [], [])
        raise
    finally:
        process.terminate()
        process.wait(timeout=5)
