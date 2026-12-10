"""Canal de protocole BetterCoding (descripteur 3), partagé par le runner et les shims."""
import json
import os

_stream = None
_flush_hooks = []


def send(**message):
    """Envoie un message JSON (une ligne). Sans canal (exécution hors app), ne fait rien."""
    global _stream
    if _stream is None:
        try:
            _stream = os.fdopen(3, "w", encoding="utf-8", buffering=1, closefd=False)
        except OSError:
            _stream = False
    if _stream:
        _stream.write(json.dumps(message, ensure_ascii=False) + "\n")
        _stream.flush()


def on_flush(function):
    """Enregistre une fonction appelée à la fin de l'exécution (dessins en attente…)."""
    if function not in _flush_hooks:
        _flush_hooks.append(function)


def flush_all():
    for function in list(_flush_hooks):
        try:
            function()
        except Exception as error:  # un rendu raté ne doit pas masquer le reste
            send(type="warning", message=f"{type(error).__name__}: {error}")


def caller_line(file_name=None):
    """Ligne du code utilisateur qui a appelé la fonction courante (pour le lien code ↔ aperçu)."""
    import sys
    target = file_name or getattr(sys.modules.get("__main__"), "__file__", "main.py")
    frame = sys._getframe(1)
    while frame is not None:
        if frame.f_code.co_filename == target:
            return frame.f_lineno
        frame = frame.f_back
    return None
