"""Fenêtres tkinter posées sur l'aperçu de BetterCoding.

La fenêtre principale (`tkinter.Tk()`) reste une vraie fenêtre Tk, mais sans
barre de titre et toujours au premier plan : l'app la place exactement sur le
panneau d'aperçu et la cache quand le panneau n'est plus visible. Le clavier
et la souris marchent donc comme dans n'importe quelle fenêtre.

L'app envoie sur stdin des lignes JSON :
  {"type": "place", "x": .., "y": .., "w": .., "h": ..}  rectangle du panneau
      (en points, depuis le coin haut-gauche de l'écran principal) ;
  {"type": "visibility", "visible": true|false} ;
  {"type": "quit"}.
Les fenêtres `Toplevel` et les boîtes de dialogue restent des fenêtres normales.
"""
import json
import os
import queue
import sys
import threading

_tkinter = None
_messages = queue.Queue()
_roots = []              # fenêtres Tk() ouvertes
_panel = None            # (x, y, w, h) du panneau d'aperçu
_visible = False
_objc = None             # fonctions Objective-C chargées à l'avance


def install(events_stream):
    """Prépare tkinter et démarre la lecture des messages de l'app."""
    global _tkinter
    try:
        import tkinter
    except ImportError:
        return False
    _tkinter = tkinter
    _load_objc()

    original_init = tkinter.Tk.__init__
    original_geometry = tkinter.Wm.wm_geometry

    def init(self, *args, **kwargs):
        original_init(self, *args, **kwargs)
        try:
            _adopt(self)
        except Exception:
            pass  # la fenêtre reste une fenêtre normale

    def geometry(self, newGeometry=None):
        if isinstance(self, tkinter.Tk) and self in _roots and newGeometry:
            # La taille demandée est gardée ; la position, c'est l'app qui la choisit.
            size = str(newGeometry).split("+")[0].split("-")[0]
            if "x" in size:
                try:
                    width, height = (int(value) for value in size.split("x", 1))
                    self._bc_size = (max(1, width), max(1, height))
                except ValueError:
                    pass
            _layout(self)
            return ""
        return original_geometry(self, newGeometry)

    tkinter.Tk.__init__ = init
    tkinter.Wm.wm_geometry = geometry
    tkinter.Wm.geometry = geometry

    thread = threading.Thread(target=_read_events, args=(events_stream,), daemon=True)
    thread.start()
    return True


# MARK: - Fenêtre principale

def _adopt(root):
    """Fenêtre sans bordure, retirée tant que l'app n'a pas donné sa place.
    (Ni l'alpha de Tk ni une position hors de l'écran ne sont fiables sur macOS
    pour une fenêtre sans bordure : on la retire et on la remet.)"""
    root._bc_size = None
    root._bc_applied = None
    root._bc_shown = False
    _roots.append(root)
    root.withdraw()
    root.overrideredirect(True)
    root.attributes("-topmost", True)
    root.update_idletasks()
    _give_focus_back()
    root.after(20, _poll, root)


def _layout(root):
    """Taille naturelle (ou demandée), centrée et limitée au panneau."""
    if root not in _roots:
        return
    if _panel is None or not _visible:
        if root._bc_shown:
            root._bc_shown = False
            root.withdraw()
        return
    x, y, w, h = _panel
    try:
        width, height = root._bc_size or (root.winfo_reqwidth(), root.winfo_reqheight())
    except Exception:
        return
    width = max(1, min(int(width), int(w)))
    height = max(1, min(int(height), int(h)))
    left = int(round(x + (w - width) / 2))
    top = int(round(y + (h - height) / 2))
    spec = "%dx%d%+d%+d" % (width, height, left, top)
    if spec != root._bc_applied:
        root._bc_applied = spec
        root.tk.call("wm", "geometry", root._w, spec)
    if not root._bc_shown:
        root._bc_shown = True
        root.deiconify()
        _give_focus_back()


def _poll(root):
    """Applique les messages de l'app, dans le fil de Tk."""
    global _panel, _visible
    if root not in _roots:
        return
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
            for each in list(_roots):
                each._bc_applied = None
            _keep_windows_visible()
        elif kind == "visibility":
            _visible = bool(message.get("visible"))
        elif kind == "quit":
            _destroy_all()
            return
    for each in list(_roots):
        try:
            _layout(each)
        except Exception:
            pass
    try:
        root.after(20, _poll, root)
    except Exception:
        _forget(root)


def _forget(root):
    if root in _roots:
        _roots.remove(root)


def _destroy_all():
    for root in list(_roots):
        _forget(root)
        try:
            root.destroy()
        except Exception:
            pass


# MARK: - Premier plan

def _load_objc():
    """Charge objc_msgSend tout de suite : le mode sûr s'installe juste après."""
    global _objc
    if sys.platform != "darwin":
        return
    try:
        import ctypes
        import ctypes.util
        library = ctypes.cdll.LoadLibrary(ctypes.util.find_library("objc"))
        library.objc_getClass.restype = ctypes.c_void_p
        library.objc_getClass.argtypes = [ctypes.c_char_p]
        library.sel_registerName.restype = ctypes.c_void_p
        library.sel_registerName.argtypes = [ctypes.c_char_p]
        address = ctypes.cast(library.objc_msgSend, ctypes.c_void_p).value

        def message(restype, *argtypes):
            return ctypes.CFUNCTYPE(restype, ctypes.c_void_p, ctypes.c_void_p, *argtypes)(address)

        _objc = {
            "class": library.objc_getClass,
            "sel": library.sel_registerName,
            "id": message(ctypes.c_void_p),
            "id_int": message(ctypes.c_void_p, ctypes.c_int),
            "bool_long": message(ctypes.c_bool, ctypes.c_long),
            "bool_ulong": message(ctypes.c_bool, ctypes.c_ulong),
            "ulong": message(ctypes.c_ulong),
            "id_ulong": message(ctypes.c_void_p, ctypes.c_ulong),
        }
    except Exception:
        _objc = None


def _give_focus_back():
    """Tk passe python au premier plan en démarrant : on rend la main à l'app,
    pour que le clavier reste dans l'éditeur. Pas d'icône dans le Dock."""
    if _objc is None:
        return
    try:
        cls, sel = _objc["class"], _objc["sel"]
        app = _objc["id"](cls(b"NSApplication"), sel(b"sharedApplication"))
        if app:
            _keep_windows_visible(app)
            _objc["bool_long"](app, sel(b"setActivationPolicy:"), 1)  # accessoire
        host = _objc["id_int"](
            cls(b"NSRunningApplication"),
            sel(b"runningApplicationWithProcessIdentifier:"),
            os.getppid(),
        )
        if host:
            _objc["bool_ulong"](host, sel(b"activateWithOptions:"), 0)
    except Exception:
        pass


def _keep_windows_visible(app=None):
    """Une app « accessoire » cache ses fenêtres dès qu'elle n'est plus active :
    on l'interdit, sinon la fenêtre disparaît quand l'éditeur reprend la main."""
    if _objc is None:
        return
    try:
        sel = _objc["sel"]
        if app is None:
            app = _objc["id"](_objc["class"](b"NSApplication"), sel(b"sharedApplication"))
        windows = _objc["id"](app, sel(b"windows")) if app else None
        if not windows:
            return
        for index in range(_objc["ulong"](windows, sel(b"count"))):
            window = _objc["id_ulong"](windows, sel(b"objectAtIndex:"), index)
            if window:
                _objc["bool_long"](window, sel(b"setHidesOnDeactivate:"), 0)
                _objc["bool_long"](window, sel(b"setCanHide:"), 0)
        _objc["bool_long"](app, sel(b"unhideWithoutActivation"), 0)
    except Exception:
        pass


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
