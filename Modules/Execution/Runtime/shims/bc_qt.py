"""Fenêtres Qt (PyQt5/6, PySide2/6) posées sur l'aperçu de BetterCoding.

Comme pour tkinter : la fenêtre principale reste une vraie fenêtre Qt, sans
cadre et toujours au premier plan. L'app la place exactement sur le panneau
d'aperçu et la cache quand le panneau n'est plus visible.

Qt n'est pas fourni avec l'app : le module est préparé seulement au moment où
le programme l'importe (paquet installé par l'utilisateur avec pip).

L'app envoie sur stdin des lignes JSON :
  {"type": "place", "x": .., "y": .., "w": .., "h": ..}  rectangle du panneau ;
  {"type": "visibility", "visible": true|false} ;
  {"type": "quit"}.
Les boîtes de dialogue et les fenêtres qui ont un parent restent normales.
"""
import importlib.machinery
import json
import queue
import sys
import threading

import bc_macwindows

_BINDINGS = ("PySide6", "PyQt6", "PySide2", "PyQt5")
_messages = queue.Queue()
_windows = []            # fenêtres principales posées sur l'aperçu
_panel = None            # (x, y, w, h) du panneau d'aperçu
_visible = False
_timer = None
_qt = None               # (QtCore, QtWidgets) de la bibliothèque importée


def install(events_stream):
    """Prépare Qt (quand il sera importé) et lit les messages de l'app."""
    bc_macwindows.load_objc()  # avant le mode sûr
    sys.meta_path.insert(0, _Finder())
    thread = threading.Thread(target=_read_events, args=(events_stream,), daemon=True)
    thread.start()
    return True


# MARK: - Préparation de QtWidgets

class _Finder:
    """Repère l'import de `<binding>.QtWidgets` pour l'adapter juste après."""

    def find_spec(self, name, path=None, target=None):
        package, _, module = name.partition(".")
        if module != "QtWidgets" or package not in _BINDINGS or _qt is not None:
            return None
        spec = importlib.machinery.PathFinder.find_spec(name, path)
        if spec is not None and spec.loader is not None:
            spec.loader = _Loader(spec.loader, package)
        return spec


class _Loader:
    def __init__(self, loader, package):
        self.loader = loader
        self.package = package

    def create_module(self, spec):
        return self.loader.create_module(spec)

    def exec_module(self, module):
        self.loader.exec_module(module)
        try:
            _patch(sys.modules[self.package + ".QtCore"], module)
        except Exception:
            pass  # les fenêtres restent des fenêtres normales


def _patch(QtCore, QtWidgets):
    global _qt
    _qt = (QtCore, QtWidgets)
    QWidget = QtWidgets.QWidget
    original_show = QWidget.show

    def show(self):
        if self in _windows:
            _layout(self)
            return
        if _is_main_window(self):
            try:
                _adopt(self)
                return
            except Exception:
                pass
        original_show(self)

    def resize(self, *args):
        original_resize(self, *args)
        if self in _windows:
            size = self.size()
            self._bc_size = (size.width(), size.height())
            self._bc_applied = None
            _layout(self)

    original_resize = QWidget.resize
    QWidget._bc_original_show = original_show
    QWidget.show = show
    QWidget.resize = resize
    for name in ("showNormal", "showMaximized", "showFullScreen"):
        setattr(QWidget, name, show)


def _flag(name):
    QtCore = _qt[0]
    holder = getattr(QtCore.Qt, "WindowType", QtCore.Qt)
    return getattr(holder, name)


def _attribute(name):
    QtCore = _qt[0]
    holder = getattr(QtCore.Qt, "WidgetAttribute", QtCore.Qt)
    return getattr(holder, name)


def _is_main_window(widget):
    """Fenêtre de premier niveau sans parent, qui n'est pas une boîte de dialogue."""
    if widget.parentWidget() is not None:
        return False
    return widget.windowType() in (_flag("Window"), _flag("Widget"))


# MARK: - Fenêtre principale

def _adopt(widget):
    """Fenêtre sans cadre, cachée tant que l'app n'a pas donné sa place."""
    global _timer
    QtCore = _qt[0]
    size = widget.size()
    widget._bc_size = (size.width(), size.height()) if widget.testAttribute(_attribute("WA_Resized")) else None
    widget._bc_applied = None
    widget._bc_shown = False
    widget.setWindowFlags(widget.windowFlags() | _flag("FramelessWindowHint") | _flag("WindowStaysOnTopHint"))
    _windows.append(widget)
    widget.destroyed.connect(lambda *_: _forget(widget))
    if _timer is None:
        _timer = QtCore.QTimer()
        _timer.timeout.connect(_poll)
        _timer.start(20)
    _layout(widget)


def _layout(widget):
    """Taille naturelle (ou demandée), centrée et limitée au panneau."""
    if widget not in _windows:
        return
    if _panel is None or not _visible:
        if widget._bc_shown:
            widget._bc_shown = False
            widget.hide()
        return
    x, y, w, h = _panel
    if widget._bc_size is not None:
        width, height = widget._bc_size
    else:
        hint = widget.sizeHint()
        width, height = (hint.width(), hint.height()) if hint.isValid() else (400, 300)
    width = max(1, min(int(width), int(w)))
    height = max(1, min(int(height), int(h)))
    left = int(round(x + (w - width) / 2))
    top = int(round(y + (h - height) / 2))
    spec = (left, top, width, height)
    if spec != widget._bc_applied:
        widget._bc_applied = spec
        widget.setGeometry(left, top, width, height)
    if not widget._bc_shown:
        widget._bc_shown = True
        widget._bc_original_show()
        bc_macwindows.keep_windows_visible()
        bc_macwindows.give_focus_back()


def _poll():
    """Applique les messages de l'app, dans le fil de Qt."""
    global _panel, _visible
    while True:
        try:
            message = _messages.get_nowait()
        except queue.Empty:
            break
        kind = message.get("type")
        if kind == "place":
            try:
                _panel = tuple(float(message[key]) for key in ("x", "y", "w", "h"))
            except (KeyError, TypeError, ValueError):
                continue
            for each in list(_windows):
                each._bc_applied = None
            bc_macwindows.keep_windows_visible()
        elif kind == "visibility":
            _visible = bool(message.get("visible"))
        elif kind == "quit":
            _quit()
            return
    for each in list(_windows):
        try:
            _layout(each)
        except Exception:
            _forget(each)


def _forget(widget):
    if widget in _windows:
        _windows.remove(widget)


def _quit():
    QtWidgets = _qt[1]
    for widget in list(_windows):
        _forget(widget)
        try:
            widget.close()
        except Exception:
            pass
    application = QtWidgets.QApplication.instance()
    if application is not None:
        application.quit()


# MARK: - Messages venus de l'app

def _read_events(stream):
    for line in stream:
        try:
            message = json.loads(line)
        except ValueError:
            continue
        if isinstance(message, dict):
            _messages.put(message)
    # L'app a fermé le canal : la fenêtre se ferme.
    _messages.put({"type": "quit"})
