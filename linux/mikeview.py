#!/usr/bin/python3
"""MikeView for Linux. GTK 3 desktop front end."""
import argparse
import collections
import ctypes
from pathlib import Path
import os
import shutil
import stat
import threading
import urllib.parse

import cairo
import gi
gi.require_version("Gtk", "3.0")
gi.require_version("Gdk", "3.0")
gi.require_version("GdkPixbuf", "2.0")
from gi.repository import Gdk, GdkPixbuf, Gio, GLib, GObject, Gtk, Pango

import engine as E

VERSION = "1.1"
LANG_FILE = Path(GLib.get_user_config_dir()) / "mikeview" / "language"
try:
    RU = LANG_FILE.read_bytes().strip() == b"ru"
except OSError:
    RU = False
TYPES = [("Video", "Видео"), ("Images", "Изображения"), ("Audio", "Аудио"),
         ("Documents", "Документы"), ("Other", "Прочее"), ("Archives", "Архивы"),
         ("Applications", "Программы"), ("Libraries", "Библиотеки"),
         ("Source code", "Исходный код"), ("System files", "Служебные файлы")]
REASONS = [("Permission denied", "Нет доступа"), ("Busy", "Занято"),
           ("Missing or changed", "Удалено или изменено"),
           ("Path too long", "Слишком длинный путь"), ("Depth limit", "Предел вложенности"),
           ("Read error", "Ошибка чтения"), ("Symbolic link", "Символическая ссылка"),
           ("Other mount", "Другая точка монтирования"), ("Special file", "Специальный файл"),
           ("Cloud placeholder", "Облачный файл"), ("Duplicate volume", "Дубликат тома")]


def tr(en, ru):
    return ru if RU else en


def display(raw):
    return raw.decode("utf-8", "backslashreplace")


def uri(raw):
    return "file://" + urllib.parse.quote_from_bytes(raw, safe="/")


def size(value):
    if value < 1024:
        return f"{value} " + tr("B", "Б")
    for unit in tr("KiB MiB GiB TiB PiB EiB", "КиБ МиБ ГиБ ТиБ ПиБ ЭиБ").split():
        value /= 1024
        if value < 1024:
            break
    return f"{value:.2f} {unit}"


def copy(text):
    board = Gtk.Clipboard.get(Gdk.SELECTION_CLIPBOARD)
    board.set_text(text, -1)
    board.store()


def button(label, call):
    b = Gtk.Button.new_with_label(label)
    b.connect("clicked", lambda _: call())
    return b


def table(store, columns):
    tree = Gtk.TreeView(model=store)
    tree.set_headers_clickable(True)
    tree.set_enable_search(True)
    tree.set_search_column(0)
    for i, (title, width) in enumerate(columns):
        cell = Gtk.CellRendererText()
        cell.set_property("ypad", 5)
        cell.set_property("ellipsize", Pango.EllipsizeMode.MIDDLE)
        col = Gtk.TreeViewColumn(title, cell, text=i)
        col.set_sizing(Gtk.TreeViewColumnSizing.FIXED)
        col.set_fixed_width(width)
        col.set_expand(i == 0)
        col.set_resizable(True)
        col.set_sort_column_id(i)
        tree.append_column(col)
    tree.set_fixed_height_mode(True)
    scroller = Gtk.ScrolledWindow()
    scroller.add(tree)
    return scroller, tree


def selected(tree, index):
    model, it = tree.get_selection().get_selected()
    return model.get_value(it, index) if it else None


class Window(Gtk.Window):
    def __init__(self, path):
        super().__init__(title="MikeView " + VERSION)
        self.set_default_size(1100, 735)
        self.set_position(Gtk.WindowPosition.CENTER)
        self.set_icon_from_file(str(E.HERE / "mikeview.png"))
        self.connect("delete-event", self.close_request)
        self.connect("destroy", lambda *_: Gtk.main_quit() if Gtk.main_level() else None)
        self.connect("key-press-event", self.key)
        self.drag_dest_set(Gtk.DestDefaults.ALL, [], Gdk.DragAction.COPY)
        self.drag_dest_add_uri_targets()
        self.connect("drag-data-received", self.drop)
        self.engine = self.pending = self.folder = self.hover = None
        self.listing = self.closing = self.cancelled = False
        self.version = self.generation = 0
        self.relief, self.filter, self.colors, self.labels = 2, -1, True, True
        self.cache, self.tags, self.queued = None, [], None
        self.box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        self.add(self.box)
        self.header = Gtk.Box(spacing=16)
        self.box.pack_start(self.header, False, False, 0)
        self.volume = Gtk.Label(xalign=0)
        self.volume.set_max_width_chars(20)
        self.volume.set_ellipsize(Pango.EllipsizeMode.MIDDLE)
        self.space = Gtk.Label(xalign=0)
        self.path_label = Gtk.Label(xalign=0)
        self.path_label.set_ellipsize(Pango.EllipsizeMode.MIDDLE)
        self.path_label.get_style_context().add_class("dim-label")
        self.header.pack_start(self.volume, False, False, 0)
        self.header.pack_start(self.space, False, False, 0)
        self.header.pack_start(self.path_label, True, True, 8)
        self.usage = None
        self.mount = b""
        self.bar = None
        self.menus()
        self.stack = Gtk.Stack()
        self.box.pack_start(self.stack, True, True, 0)
        self.canvas = Gtk.EventBox()
        self.canvas.set_can_focus(True)
        self.layer = Gtk.Overlay()
        self.canvas.add(self.layer)
        self.layer.add(Gtk.DrawingArea())
        self.image = Gtk.Image()
        self.layer.add_overlay(self.image)
        self.layer.set_overlay_pass_through(self.image, True)
        self.tip = Gtk.Label(xalign=0)
        self.tip.set_name("filetip")
        self.tip.set_line_wrap(True)
        self.tip.set_line_wrap_mode(Pango.WrapMode.WORD_CHAR)
        self.tip.set_no_show_all(True)
        self.layer.add_overlay(self.tip)
        self.layer.set_overlay_pass_through(self.tip, True)
        self.layer.connect("get-child-position", self.position)
        self.cursor = (0, 0)
        css = Gtk.CssProvider()
        css.load_from_data(b"""
            #filetip { color: #f5f8ff; background: rgba(12,21,35,.97);
                border: 1px solid #6b819d; border-radius: 6px; padding: 8px 12px; }
            #scan { background: #101c30; color: #f5f8ff; }
            #map { background: #091426; }
        """)
        Gtk.StyleContext.add_provider_for_screen(self.get_screen(), css, 600)
        self.canvas.set_name("map")
        self.canvas.add_events(Gdk.EventMask.POINTER_MOTION_MASK |
                               Gdk.EventMask.BUTTON_PRESS_MASK | Gdk.EventMask.LEAVE_NOTIFY_MASK)
        self.canvas.connect("size-allocate", self.resized)
        self.canvas.connect("motion-notify-event", self.motion)
        self.canvas.connect("leave-notify-event", lambda *_: self.clear_hover())
        self.canvas.connect("button-press-event", self.click)
        self.stack.add_named(self.canvas, "map")
        self.rows = Gtk.ListStore(str, str, str, GObject.TYPE_UINT64, GObject.TYPE_UINT64)
        panel, self.tree = table(self.rows, [("", 290), ("", 150), ("", 170)])
        self.tree.get_column(1).set_sort_column_id(4)
        self.tree.get_selection().set_mode(Gtk.SelectionMode.SINGLE)
        self.tree.connect("row-activated", self.activate)
        self.stack.add_named(panel, "list")
        screen = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=16)
        screen.set_name("scan")
        center = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=16)
        center.set_valign(Gtk.Align.CENTER)
        center.set_halign(Gtk.Align.CENTER)
        screen.pack_start(center, True, True, 0)
        self.spinner = Gtk.Spinner()
        self.spinner.set_size_request(36, 36)
        self.progress = Gtk.Label()
        self.progress.set_ellipsize(Pango.EllipsizeMode.MIDDLE)
        self.progress.set_max_width_chars(55)
        self.stop_button = button("", self.cancel)
        self.stop_button.set_halign(Gtk.Align.CENTER)
        for widget in (self.spinner, self.progress, self.stop_button):
            center.pack_start(widget, False, False, 0)
        self.stack.add_named(screen, "progress")
        self.show_all()
        self.start(path)

    def menus(self):
        if self.bar:
            self.bar.destroy()
        self.bar = Gtk.MenuBar()
        self.header.pack_start(self.bar, False, False, 0)
        self.header.reorder_child(self.bar, 0)

        def submenu(parent, text):
            item = Gtk.MenuItem.new_with_label(text)
            menu = Gtk.Menu()
            item.set_submenu(menu)
            parent.append(item)
            return menu

        def add(menu, name, call, check=None):
            if check is None:
                item = Gtk.MenuItem.new_with_label(name)
            else:
                item = Gtk.CheckMenuItem.new_with_label(name)
                item.set_active(check)
            item.connect("activate", lambda _: call())
            menu.append(item)
            return item

        f = submenu(self.bar, tr("File", "Файл"))
        add(f, tr("Open Folder…    Ctrl+O", "Открыть папку…    Ctrl+O"), self.choose)
        add(f, tr("System volume    /", "Системный раздел    /"), lambda: self.start(b"/"))
        add(f, tr("Home folder", "Домашняя папка"), lambda: self.start(os.fsencode(os.path.expanduser("~"))))
        add(f, tr("Refresh    F5", "Обновить    F5"), self.refresh)
        add(f, tr("Stop    Esc", "Остановить    Esc"), self.cancel)
        f.append(Gtk.SeparatorMenuItem())
        add(f, tr("Drive Information", "Сведения о диске"), self.info)
        add(f, tr("Skipped", "Пропущено"), self.report)
        add(f, tr("Copy Path    Ctrl+C", "Копировать путь    Ctrl+C"), self.copy_path)
        f.append(Gtk.SeparatorMenuItem())
        add(f, tr("Quit    Ctrl+Q", "Выйти    Ctrl+Q"), self.close)
        v = submenu(self.bar, tr("View", "Вид"))
        add(v, tr("Map / List    Tab", "Карта / Список    Tab"), self.toggle)
        add(v, tr("Up one level    Backspace", "На уровень вверх    Backspace"), self.up)
        add(v, tr("Full map", "Вся карта"), lambda: self.zoom(E.root(self.engine)) if self.engine else None)
        v.append(Gtk.SeparatorMenuItem())
        add(v, tr("Folder labels", "Подписи папок"), lambda: self.option("labels", not self.labels), self.labels)
        add(v, tr("File colors", "Цвета файлов"), lambda: self.option("colors", not self.colors), self.colors)
        mode = submenu(v, tr("Shading", "Рельеф"))
        for i, title in enumerate(tr(["Flat", "Soft", "Normal", "Strong"], ["Плоский", "Мягкий", "Обычный", "Сильный"])):
            add(mode, title, lambda i=i: self.option("relief", i), self.relief == i)
        types = submenu(v, tr("Highlight by Type", "Выделить по типу"))
        add(types, tr("All files", "Все файлы"), lambda: self.option("filter", -1), self.filter == -1)
        for i, title in enumerate(TYPES):
            item = add(types, "", lambda i=i: self.option("filter", i), self.filter == i)
            item.get_child().set_markup(f'<span foreground="#{E.color(i):06x}">■</span>  ' + tr(*title))
        lang = submenu(v, tr("Language", "Язык"))
        add(lang, "English", lambda: self.language(False), not RU)
        add(lang, "Русский", lambda: self.language(True), RU)
        h = submenu(self.bar, tr("Help", "Справка"))
        add(h, tr("Using MikeView    F1", "Как пользоваться    F1"), self.help)
        add(h, tr("About MikeView", "О программе"), self.about)
        self.bar.show_all()

    def option(self, key, value):
        setattr(self, key, value)
        if key == "filter" and value >= 0:
            self.colors = True
        self.menus()
        self.cache = None
        self.render()

    def language(self, flag):
        global RU
        RU = flag
        try:
            LANG_FILE.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
            GLib.file_set_contents(str(LANG_FILE), b"ru" if RU else b"en")
        except (OSError, GLib.Error):
            pass  # The language can still be changed for the current session.
        self.menus()
        self.stop_button.set_label(tr("Stop", "Остановить"))
        self.update_header()
        self.show_folder()

    def key(self, widget, event):
        k = Gdk.keyval_to_lower(event.keyval)
        actions = {Gdk.KEY_o: self.choose, Gdk.KEY_c: self.copy_path, Gdk.KEY_q: self.close} if (
            event.state & Gdk.ModifierType.CONTROL_MASK) else {
                Gdk.KEY_Tab: self.toggle, Gdk.KEY_BackSpace: self.up, Gdk.KEY_F5: self.refresh,
                Gdk.KEY_Escape: self.cancel, Gdk.KEY_F1: self.help}
        if k in actions:
            actions[k]()
            return True
        return False

    def close_request(self, *_):
        self.closing = True
        if self.pending:
            self.cancel()
            self.hide()
            return True
        self.dispose_data()
        return False

    def dispose_data(self):
        self.version += 1
        self.generation += 1
        self.clear_hover()
        self.rows.clear()
        if self.engine:
            E.free(self.engine)
        self.engine = self.folder = self.cache = None
        self.tags = []

    def choose(self):
        dialog = Gtk.FileChooserDialog(title=tr("Open Folder", "Открыть папку"),
                                       transient_for=self, action=Gtk.FileChooserAction.SELECT_FOLDER)
        dialog.set_local_only(True)
        dialog.add_buttons(tr("Cancel", "Отмена"), Gtk.ResponseType.CANCEL,
                           tr("Open", "Открыть"), Gtk.ResponseType.OK)
        if dialog.run() == Gtk.ResponseType.OK:
            self.start(os.fsencode(dialog.get_filename()))
        dialog.destroy()

    def drop(self, widget, context, x, y, data, info, time):
        items = data.get_uris()
        local = Gio.File.new_for_uri(items[0]).get_path() if items else None
        valid = bool(local and os.path.isdir(local))
        if valid:
            self.start(os.fsencode(local))
        Gtk.drag_finish(context, valid, False, time)

    def refresh(self):
        self.start(self.location)

    def start(self, raw):
        if self.pending:
            self.cancel()
            self.queued = raw
            return
        self.location = os.path.realpath(os.path.abspath(raw))
        self.dispose_data()
        self.usage = None
        self.mount = b""
        self.update_header()
        self.pending = E.new()
        if not self.pending:
            self.message(tr("Not enough memory", "Недостаточно памяти"))
            return
        self.cancelled = False
        self.stack.set_visible_child_name("progress")
        self.spinner.start()
        self.stop_button.set_label(tr("Stop", "Остановить"))
        self.stop_button.show()
        session, path = self.pending, self.location

        def work():
            error = E.scan(session, path)
            mount, usage = path, None
            if not error:
                try:
                    usage = shutil.disk_usage(path)
                    while not os.path.ismount(mount) and mount != os.path.dirname(mount):
                        mount = os.path.dirname(mount)
                except OSError:
                    pass
            GLib.idle_add(self.finish, session, error, mount, usage)

        threading.Thread(target=work, daemon=True).start()
        self.update_progress(session)
        GLib.timeout_add(130, self.update_progress, session)

    def update_progress(self, session):
        if self.pending != session:
            return False
        self.progress.set_text(tr("Scanning ", "Сканирование ") + display(self.location)
                               + "\n\n" + tr("Files", "Файлов") + f"  {E.files(session):,}    ·    "
                               + size(E.total(session)))
        return True

    def cancel(self):
        self.queued = None
        if self.pending:
            self.cancelled = True
            E.stop(self.pending)

    def finish(self, session, error, mount, usage):
        self.pending = None
        self.spinner.stop()
        self.stop_button.hide()
        if self.cancelled or error or self.closing:
            E.free(session)
            if self.closing:
                self.destroy()
            elif self.queued is not None:
                raw, self.queued = self.queued, None
                self.start(raw)
            else:
                reason = os.strerror(error) if error else tr("Scan stopped", "Сканирование остановлено")
                self.progress.set_text(display(self.location) + "\n\n" + reason +
                                       tr("\nOpen another folder with Ctrl+O.", "\nВыберите папку через Ctrl+O."))
            return False
        self.mount, self.usage = mount, usage
        self.engine = session
        self.folder = E.root(session)
        self.show_folder()
        return False

    def zoom(self, node):
        if node:
            self.folder = node
            self.show_folder()

    def up(self):
        if self.folder:
            self.zoom(E.parent(self.folder))

    def toggle(self):
        if self.folder:
            self.listing = not self.listing
            self.show_folder()

    def update_header(self):
        path = E.path(self.folder) if self.folder else self.location
        self.volume.set_markup("<b>" + GLib.markup_escape_text(display(self.mount)) + "</b>")
        self.volume.set_tooltip_text(display(self.mount))
        self.path_label.set_text(display(path) if path != self.mount else "")
        self.path_label.set_tooltip_text(display(path))
        if self.mount:
            used = size(self.usage.used) if self.usage else "—"
            free = size(self.usage.free) if self.usage else "—"
            self.space.set_text(tr("Used: ", "Занято: ") + used + tr("     Free: ", "     Свободно: ") + free)
        else:
            self.space.set_text("")

    def show_folder(self, focus=None):
        if not self.folder:
            return
        self.update_header()
        self.generation += 1
        self.rows.clear()
        self.clear_hover()
        self.cache = None
        self.tags = []
        self.stack.set_visible_child_name("list" if self.listing else "map")
        if not self.listing:
            self.canvas.grab_focus()
            self.render()
            return
        titles = tr(["Name", "Size", "Type"], ["Имя", "Размер", "Тип"])
        for col, title in zip(self.tree.get_columns(), titles):
            col.set_title(title)
        self.tree.grab_focus()
        self.rows.set_sort_column_id(Gtk.TREE_SORTABLE_UNSORTED_SORT_COLUMN_ID, Gtk.SortType.ASCENDING)
        count = E.count(self.folder)
        version = self.generation
        index = 0

        def fill():
            nonlocal index
            if version != self.generation:
                return False
            for _ in range(min(350, count - index)):
                n = E.child(self.folder, index)
                index += 1
                kind = E.kind(n)
                label = tr("Folder", "Папка") if kind < 0 else tr(*TYPES[kind])
                item = self.rows.append([display(E.name(n)), size(E.size(n)), label, n, E.size(n)])
                if n == focus:
                    path = self.rows.get_path(item)
                    self.tree.set_cursor(path)
                    self.tree.scroll_to_cell(path, None, True, 0.5, 0)
            return index < count

        if fill():
            GLib.idle_add(fill)

    def activate(self, tree, path, column):
        node = self.rows[path][3]
        if E.kind(node) < 0:
            self.zoom(node)
        else:
            self.reveal(node)

    def clear_hover(self):
        self.hover = None
        self.tip.hide()
        return False

    def resized(self, widget, allocation):
        if self.folder and not self.listing and self.cache != (allocation.width, allocation.height):
            self.clear_hover()
            self.render()

    def render(self):
        if not self.folder or self.listing:
            return
        w, h = self.canvas.get_allocated_width(), self.canvas.get_allocated_height()
        if min(w, h) <= 1 or self.cache == (w, h):
            return
        self.clear_hover()
        self.tags = []
        buf = E.render(self.engine, self.folder, w, h, self.relief, self.filter, self.colors)
        if not buf:
            self.image.clear()
            self.listing = True
            self.show_folder()
            return
        self.cache = (w, h)
        data = (ctypes.c_ubyte * (4*w*h)).from_address(buf)
        surface = cairo.ImageSurface.create_for_data(data, cairo.FORMAT_RGB24, w, h, 4*w)
        ctx = cairo.Context(surface)
        ctx.select_font_face("Sans", cairo.FONT_SLANT_NORMAL, cairo.FONT_WEIGHT_BOLD)
        ctx.set_font_size(13)
        if not E.size(self.folder):
            ctx.set_source_rgb(0.94, 0.96, 1)
            ctx.move_to(24, 40)
            ctx.show_text(tr("No non-empty files. Press Tab for List view.",
                             "Нет непустых файлов. Нажмите Tab, чтобы открыть список."))
        elif self.labels:
            for node, (x, y, width, height) in E.areas(self.engine):
                label = display(E.name(node)).replace("\n", " ")[:60]
                while len(label) > 2 and ctx.text_extents(label)[4] + 24 > width:
                    label = label[:-2] + "…"
                length = int(ctx.text_extents(label)[4]) + 18
                x, y = x+4, y+4
                self.tags.append((x, y, length, node))
                ctx.set_source_rgba(0.02, 0.06, 0.12, 0.85)
                ctx.rectangle(x, y, length, 24)
                ctx.fill()
                ctx.set_source_rgb(1, 1, 1)
                ctx.move_to(x+9, y+17)
                ctx.show_text(label)
        surface.flush()
        surface.finish()
        del ctx, surface, data
        E.rgba(self.engine)
        pixels = GLib.Bytes.new(ctypes.string_at(buf, w*h*4))
        pix = GdkPixbuf.Pixbuf.new_from_bytes(pixels, GdkPixbuf.Colorspace.RGB, True, 8, w, h, w*4)
        self.image.set_from_pixbuf(pix)

    def at(self, x, y):
        if not self.cache or self.listing or not self.engine:
            return None
        for tx, ty, width, node in self.tags:
            if tx <= x < tx+width and ty <= y < ty+24:
                return node
        return E.hit(self.engine, int(x), int(y))

    def position(self, overlay, child, rect):
        if child != self.tip:
            return False
        x, y = self.cursor
        w, h = overlay.get_allocated_width(), overlay.get_allocated_height()
        rect.width = min(w, 560, self.tip.get_preferred_width()[1])
        rect.height = min(h, self.tip.get_preferred_height_for_width(rect.width)[1])
        rect.x = max(0, min(w-rect.width, x+16))
        rect.y = y+22 if y+22+rect.height <= h else max(0, y-rect.height-12)
        return True

    def motion(self, _, event):
        node = self.at(event.x, event.y)
        if not node:
            return self.clear_hover()
        self.cursor = (int(event.x), int(event.y))
        if self.hover != node:
            self.hover = node
            raw = GLib.markup_escape_text(display(E.path(node)))
            self.tip.set_markup(raw + "\n<b>" + size(E.size(node)) + "</b>")
            self.tip.show()
        self.layer.queue_allocate()
        return True

    def click(self, _, event):
        if event.type != Gdk.EventType.BUTTON_PRESS:
            return False
        node = self.at(event.x, event.y)
        if not node:
            return False
        self.clear_hover()
        folder = E.kind(node) < 0
        if event.button == 1:
            if folder:
                self.zoom(node)
            elif event.state & Gdk.ModifierType.CONTROL_MASK:
                self.zoom(E.parent(node))
            else:
                self.reveal(node)
        elif event.button == 3:
            menu = Gtk.Menu()
            version = self.version
            for title, action in [
                    (tr("Show in File Manager", "Показать в файловом менеджере"), lambda: self.reveal(node)),
                    (tr("Zoom to Folder", "Открыть папку на карте"), lambda: self.zoom(node if folder else E.parent(node))),
                    (tr("Copy Path", "Копировать путь"), lambda: copy(display(E.path(node))))]:
                item = Gtk.MenuItem.new_with_label(title)
                item.connect("activate", lambda _, act=action: act() if self.version == version else None)
                menu.append(item)
            self.context = menu
            menu.show_all()
            menu.popup_at_pointer(event)
        return True

    def copy_path(self):
        if self.folder:
            node = selected(self.tree, 3) if self.listing else self.hover
            copy(display(E.path(node or self.folder)))

    def reveal(self, node):
        raw = E.path(node)
        version = self.version
        try:
            actual = os.lstat(raw)
            if stat.S_ISLNK(actual.st_mode) or not (stat.S_ISDIR(actual.st_mode) or stat.S_ISREG(actual.st_mode)):
                raise OSError(tr("The item has changed.", "Объект изменился."))
        except OSError as err:
            self.message(tr("Refresh the scan with F5", "Обновите карту клавишей F5"),
                         display(raw) + "\n" + str(err.strerror or err))
            return

        def failed():
            if version != self.version or self.closing:
                return
            self.folder = E.parent(node) or self.folder
            self.listing = True
            self.show_folder(node)
            self.message(tr("File selection is unavailable", "Не удалось выделить файл"),
                         tr("Your file manager did not accept ShowItems. The item is selected in MikeView. "
                            "Press Ctrl+C to copy its path.",
                            "Файловый менеджер не выполнил запрос ShowItems. Объект выделен в MikeView. "
                            "Нажмите Ctrl+C, чтобы скопировать путь.") + "\n\n" + display(raw))

        def done(bus, result):
            try:
                bus.call_finish(result)
            except GLib.Error:
                failed()

        def connected(unused, result):
            if version != self.version or self.closing:
                return
            try:
                bus = Gio.bus_get_finish(result)
                bus.call("org.freedesktop.FileManager1", "/org/freedesktop/FileManager1",
                         "org.freedesktop.FileManager1", "ShowItems",
                         GLib.Variant("(ass)", ([uri(raw)], "")), GLib.VariantType.new("()"),
                         Gio.DBusCallFlags.NONE, 10000, None, done)
            except GLib.Error:
                failed()

        Gio.bus_get(Gio.BusType.SESSION, None, connected)

    def message(self, title, detail=""):
        d = Gtk.MessageDialog(transient_for=self, modal=True, buttons=Gtk.ButtonsType.OK, text=title)
        if detail:
            d.format_secondary_text(detail)
        d.run()
        d.destroy()

    def info(self):
        if not self.engine:
            return
        e = self.engine
        entries = [(tr("Files", "Файлов"), f"{E.files(e):,}"),
                   (tr("Folders", "Папок"), f"{E.dirs(e):,}"),
                   (tr("Total file size", "Размер файлов"), size(E.total(e)))]
        if self.usage:
            entries += [(tr("Capacity", "Ёмкость диска"), size(self.usage.total)),
                        (tr("Used", "Занято"), size(self.usage.used)),
                        (tr("Free", "Свободно"), size(self.usage.free))]
        d = Gtk.MessageDialog(transient_for=self, modal=True, text=display(self.location))
        d.format_secondary_text("\n".join(f"{key}    {value}" for key, value in entries))
        d.add_button(tr("Skipped", "Пропущено") + f"  {E.skips(e):,}", 1)
        d.add_button("OK", Gtk.ResponseType.OK)
        action = d.run()
        d.destroy()
        if action == 1:
            self.report()

    def report(self):
        if not self.engine:
            return
        skipped = list(E.skipped(self.engine))
        counts = collections.Counter(reason for _, reason, _ in skipped)
        d = Gtk.Dialog(title=tr("Skipped", "Пропущено"), transient_for=self, modal=True)
        d.set_default_size(890, 500)
        d.add_button(tr("Close", "Закрыть"), Gtk.ResponseType.CLOSE)
        area = d.get_content_area()
        area.set_border_width(12)
        area.set_spacing(10)
        head = Gtk.Box(spacing=8)
        combo = Gtk.ComboBoxText()
        combo.append("-1", tr("All reasons", "Все причины") + f"  ·  {len(skipped):,}")
        for reason, count in counts.most_common():
            combo.append(str(reason), tr(*REASONS[reason]) + f"  ·  {count:,}")
        rows = Gtk.ListStore(str, str)
        panel, tree = table(rows, [(tr("Full path", "Полный путь"), 360), (tr("Reason", "Причина"), 300)])
        tree.set_tooltip_column(0)
        tree.get_selection().set_mode(Gtk.SelectionMode.SINGLE)
        detail = Gtk.Label(xalign=0, selectable=True, wrap=True, wrap_mode=Pango.WrapMode.WORD_CHAR)
        detail.set_max_width_chars(90)
        tree.get_selection().connect("changed", lambda _: detail.set_text(selected(tree, 0) or ""))
        tree.connect("row-activated", lambda _, path, col: copy(rows[path][0]))

        def populate(_):
            which = int(combo.get_active_id())
            rows.clear()
            for raw, reason, error in skipped:
                if which < 0 or which == reason:
                    label = tr(*REASONS[reason])
                    if error:
                        label += " · " + os.strerror(error)
                    rows.append((display(raw), label))

        combo.connect("changed", populate)
        combo.set_active(0)
        head.pack_start(combo, True, True, 0)
        head.add(button(tr("Copy Path", "Копировать путь"), lambda: copy(selected(tree, 0)) if selected(tree, 0) else None))
        head.add(button(tr("Copy List", "Копировать список"), lambda: copy("\n".join(
            row[0] + "\t" + row[1] for row in rows)) if len(rows) else None))
        area.pack_start(head, False, False, 0)
        area.pack_start(panel, True, True, 0)
        area.pack_start(detail, False, False, 0)
        d.show_all()
        d.run()
        d.destroy()

    def help(self):
        self.message("MikeView " + VERSION, tr(
            "Hover over a tile for its full path and size. Click once to select the file in your file manager. "
            "Click a folder label or Ctrl-click a tile to zoom in. Backspace goes up a level. "
            "Tab switches between Map and List. Use File → Skipped to inspect omissions. "
            "Other mounted volumes can be opened separately with Ctrl+O.",
            "Наведите курсор на прямоугольник, чтобы увидеть путь и размер. Один щелчок выделит файл "
            "в файловом менеджере. Для увеличения папки нажмите её подпись или щёлкните по файлу с Ctrl. "
            "Backspace возвращает на уровень выше, Tab переключает карту и список. "
            "В меню «Файл → Пропущено» указаны причины пропусков. Другой раздел можно открыть через Ctrl+O."))

    def about(self):
        d = Gtk.AboutDialog(transient_for=self, modal=True)
        d.set_program_name("MikeView")
        d.set_version(VERSION)
        d.set_logo(self.get_icon().scale_simple(104, 104, GdkPixbuf.InterpType.BILINEAR))
        d.set_copyright("© 2026 Mikhail Nesterenko")
        d.set_comments(tr("Disk space analyzer · Freeware", "Анализатор дискового пространства · Freeware"))
        d.set_website("https://github.com/nesterenkomikhail/MikeView")
        d.run()
        d.destroy()


def main():
    parser = argparse.ArgumentParser(description="MikeView disk space analyzer")
    parser.add_argument("--version", action="version", version="MikeView " + VERSION)
    parser.add_argument("folder", nargs="?", default="/")
    args = parser.parse_args()
    GLib.set_prgname("mikeview")
    GLib.set_application_name("MikeView")
    Gdk.set_program_class("MikeView")
    if not Gtk.init_check()[0]:
        parser.error("MikeView requires a graphical desktop session")
    window = Window(os.fsencode(args.folder))
    Gtk.main()


if __name__ == "__main__":
    main()
