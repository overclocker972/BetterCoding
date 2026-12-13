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
import queue
import threading

import bc_macwindows

_tkinter = None
_messages = queue.Queue()
_roots = []              # fenêtres Tk() ouvertes
_panel = None            # (x, y, w, h) du panneau d'aperçu
_visible = False


def install(events_stream):
    """Prépare tkinter et démarre la lecture des messages de l'app."""
    global _tkinter
    try:
        import tkinter
    except ImportError:
        return False
    _tkinter = tkinter
    bc_macwindows.load_objc()  # avant le mode sûr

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
    bc_macwindows.give_focus_back()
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
        bc_macwindows.give_focus_back()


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
            bc_macwindows.keep_windows_visible()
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
