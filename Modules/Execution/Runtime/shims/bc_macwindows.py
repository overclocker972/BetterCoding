"""Fenêtres natives (tkinter, Qt) posées sur l'aperçu : outils macOS communs.

Le programme python ouvre une vraie fenêtre, mais l'éditeur de BetterCoding doit
garder le clavier et la fenêtre ne doit pas disparaître quand python n'est plus
l'app active. Rien ne se passe hors de macOS.
"""
import os
import sys

_objc = None             # fonctions Objective-C chargées à l'avance


def load_objc():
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


def give_focus_back():
    """Tk passe python au premier plan en démarrant : on rend la main à l'app,
    pour que le clavier reste dans l'éditeur. Pas d'icône dans le Dock."""
    if _objc is None:
        return
    try:
        cls, sel = _objc["class"], _objc["sel"]
        app = _objc["id"](cls(b"NSApplication"), sel(b"sharedApplication"))
        if app:
            keep_windows_visible(app)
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


def keep_windows_visible(app=None):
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
