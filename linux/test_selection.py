"""Integration test for the packaged app, only on an isolated X11 test display."""
import ctypes as c
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import urllib.parse
import gi

gi.require_version("Gtk", "3.0")
gi.require_version("Gdk", "3.0")
gi.require_version("GdkX11", "3.0")
from gi.repository import Gdk, GdkX11, Gtk, Gio, GLib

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
    for line in windows():
        if needle.lower() in line.lower():
            xid = int(line.split()[0], 16)
            win = GdkX11.X11Window.foreign_new_for_display(Gdk.Display.get_default(), xid)
            if win and win.is_visible() and win.get_width() > 200:
                return win
    return None


def focus(win):
    x.XSetInputFocus(display, c.c_ulong(win.get_xid()), 2, 0)
    x.XSync(display, 0)


def press(key, down):
    code = x.XKeysymToKeycode(display, key)
    xt.XTestFakeKeyEvent(display, code, int(down), 0)


with tempfile.TemporaryDirectory(prefix="MikeView test ") as root:
    directory = Path(root) / "Файлы # 50%"
    directory.mkdir()
    target = directory / "Фото 7, #100% (тест).txt"
    target.write_text("test")
    (directory / "A-empty.txt").touch()
    (directory / "Z-empty.txt").touch()
    process = subprocess.Popen([app, str(directory)])
    try:
        main = until(lambda: window('"MikeView 1.0"'))
        time.sleep(.9)
        focus(main)
        _, x0, y0 = main.get_origin()
        xt.XTestFakeMotionEvent(display, -1, x0 + 360, y0 + 320, 0)
        x.XSync(display, 0)
        time.sleep(.3)
        xt.XTestFakeButtonEvent(display, 1, True, 0)
        xt.XTestFakeButtonEvent(display, 1, False, 0)
        x.XSync(display, 0)
        print("Clicked once on MikeView map", flush=True)
        other = until(lambda: window(manager))
        time.sleep(1)
        focus(other)
        def selection():
            press(Gdk.KEY_Control_L, True)
            press(Gdk.KEY_c, True)
            press(Gdk.KEY_c, False)
            press(Gdk.KEY_Control_L, False)
            x.XSync(display, 0)
            time.sleep(.25)
            return clipboard.wait_for_uris()
        uris = until(selection, 8)
        actual = [urllib.parse.unquote(urllib.parse.urlsplit(u).path) for u in uris]
        assert actual == [str(target)], actual
        assert process.poll() is None
        print("PASS: one click selected exactly", target.name, "in", manager)
    except Exception:
        print("\n".join(windows()[:14]))
        raise
    finally:
        process.terminate()
        process.wait(timeout=5)
