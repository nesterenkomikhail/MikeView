"""Run against the staged program, using a disposable display and session bus."""
import os
import sys
import time
import tempfile
from pathlib import Path
from types import SimpleNamespace
import urllib.parse
settings = tempfile.TemporaryDirectory()
os.environ["XDG_CONFIG_HOME"] = settings.name
import mikeview as app
from mikeview import GLib, Gtk, Gdk, E

def fail(*exc):
    sys.__excepthook__(*exc)
    os._exit(1)

sys.excepthook = fail
context = GLib.MainContext.default()


def until(test, seconds=6):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        context.iteration(False)
        if test():
            return
        time.sleep(0.003)
    raise AssertionError(str(test))


def settle():
    end = time.monotonic() + .2
    until(lambda: time.monotonic() > end)


with tempfile.TemporaryDirectory(prefix="MikeView # ") as tmp:
    folder = Path(tmp)
    sub = folder / "Фото & Video"
    sub.mkdir()
    target = sub / "7, #100% (тест).jpg"
    target.write_bytes(b"x" * 7200)
    (sub / "A-empty").touch()
    (sub / "Z-empty").touch()
    (folder / "swap.img").write_bytes(b"xx")
    (folder / "libdemo.so.4.2").write_bytes(b"a")
    (folder / "cycle").symlink_to(folder)
    os.mkfifo(folder / "fifo")
    w = app.Window(os.fsencode(folder))
    until(lambda: w.cache)
    assert not app.RU and w.get_title() == "MikeView 1.1"
    drive = w.space.get_text()
    assert drive == f"Used: {app.size(w.usage.used)}     Free: {app.size(w.usage.free)}"
    assert w.mount and w.volume.get_text() == app.display(w.mount)
    assert E.files(w.engine) == 5 and E.total(w.engine) == 7203
    assert {s[1] for s in E.skipped(w.engine)} == {6, 8}
    assert E.kind(E.child(w.folder, 1)) == 9 and E.kind(E.child(w.folder, 2)) == 7
    assert w.tags
    node = w.at(360, 320)
    raw = os.fsencode(target)
    assert E.path(node) == raw and E.kind(node) == 1
    assert urllib.parse.unquote_to_bytes(urllib.parse.urlsplit(app.uri(raw)).path) == raw
    ev = SimpleNamespace(x=360, y=320, type=Gdk.EventType.BUTTON_PRESS, button=1, state=0)
    w.motion(None, ev)
    settle()
    assert w.tip.get_visible() and str(target) in w.tip.get_text() and "7.03" in w.tip.get_text()
    x, y = w.tip.translate_coordinates(w.canvas, 0, 0)
    print("Tooltip", x, y, w.tip.get_allocation().width)
    assert x >= 360 and y >= 320
    w.clear_hover()
    w.zoom(E.parent(node))
    assert w.space.get_text() == drive and w.path_label.get_text() == str(sub)
    w.toggle()
    assert len(w.rows) == 3 and w.rows[0][3] == node
    w.toggle()
    w.up()
    w.language(True)
    assert "Занято:" in w.space.get_text() and "Свободно:" in w.space.get_text()
    assert app.LANG_FILE.read_bytes() == b"ru"
    w.language(False)
    assert w.space.get_text() == drive and app.LANG_FILE.read_bytes() == b"en"
    w.language(True)
    w.option("filter", 1)
    w.option("relief", 1)
    settle()
    assert E.path(w.at(360, 320)) == raw
    def close_report():
        dialog = next(x for x in Gtk.Window.list_toplevels() if isinstance(x, Gtk.Dialog) and x.get_visible())
        controls = dialog.get_content_area().get_children()
        combo = controls[0].get_children()[0]
        tree = controls[1].get_child()
        assert len(tree.get_model()) == 2
        combo.set_active(1)
        assert len(tree.get_model()) == 1 and tree.get_model()[0][0].startswith(tmp + "/")
        dialog.response(Gtk.ResponseType.CLOSE)
        return False

    GLib.timeout_add(100, close_report)
    w.report()
    w.start(os.fsencode(sub))
    w.start(os.fsencode(sub))
    until(lambda: w.cache and w.location == os.fsencode(sub))
    settle()
    ev.x, ev.y = w.cache[0]-5, w.cache[1]-5
    w.motion(None, ev)
    settle()
    r = w.tip.get_allocation()
    x, y = w.tip.translate_coordinates(w.canvas, 0, 0)
    assert x+r.width <= w.cache[0] and y+r.height <= w.cache[1]
    errors = []
    w.message = lambda *args: errors.append(args)
    if "--manager" in sys.argv:
        w.click(None, ev)
        settle()
        assert not errors, errors
    else:
        w.click(None, ev)
        until(lambda: errors)
        assert w.listing and E.path(app.selected(w.tree, 3)) == raw
    target.unlink()
    w.reveal(E.child(w.folder, 0))
    assert "F5" in errors[-1][0]
    w.dispose_data()
    w.destroy()
    print("PASS: native scan, Linux colors, Unicode, tooltip, zoom, list, filters, skip report, rescan, selection and stale path")
