"""Pygame jouable dans l'aperçu de BetterCoding.

Pygame tourne sans fenêtre (pilote vidéo « dummy »). Chaque `display.flip()` ou
`display.update()` envoie l'image de l'écran à l'app (JPEG, 30 images/s au plus).
L'app renvoie le clavier et la souris sous forme de lignes JSON sur stdin ;
un fil de lecture les transforme en vrais événements pygame.
"""
import base64
import io
import json
import os
import threading
import time

import bc_protocol as proto

MAX_FPS = 30
_pygame = None
_pending = None          # dernière image non envoyée (limite d'images/s)
_last_sent = 0.0
_pressed = set()         # codes des touches enfoncées
_mods = 0
_mouse_pos = (0, 0)
_mouse_buttons = [False, False, False, False, False]
_lock = threading.Lock()


def install(events_stream):
    """Prépare pygame et démarre la lecture des événements de l'app."""
    global _pygame
    os.environ["SDL_VIDEODRIVER"] = "dummy"
    os.environ["SDL_AUDIODRIVER"] = "dummy"
    os.environ.setdefault("PYGAME_HIDE_SUPPORT_PROMPT", "1")
    try:
        import pygame
    except ImportError:
        return False
    _pygame = pygame

    original_flip = pygame.display.flip
    original_update = pygame.display.update

    def flip():
        result = original_flip()
        _capture()
        return result

    def update(*args, **kwargs):
        result = original_update(*args, **kwargs)
        _capture()
        return result

    pygame.display.flip = flip
    pygame.display.update = update
    pygame.key.get_pressed = _get_pressed
    pygame.key.get_mods = lambda: _mods
    pygame.mouse.get_pos = lambda: _mouse_pos
    pygame.mouse.get_pressed = _get_mouse_pressed
    proto.on_flush(_flush)

    thread = threading.Thread(target=_read_events, args=(events_stream,), daemon=True)
    thread.start()
    return True


# MARK: - Images

def _capture():
    global _pending, _last_sent
    surface = _pygame.display.get_surface()
    if surface is None:
        return
    now = time.monotonic()
    if now - _last_sent < 1.0 / MAX_FPS:
        _pending = surface.copy()
        return
    _pending = None
    _last_sent = now
    _send(surface)


def _send(surface):
    buffer = io.BytesIO()
    _pygame.image.save(surface, buffer, "frame.jpg")
    width, height = surface.get_size()
    proto.send(
        type="frame",
        format="jpeg",
        data=base64.b64encode(buffer.getvalue()).decode("ascii"),
        width=width,
        height=height,
    )


def _flush():
    """Fin du programme : la dernière image dessinée reste affichée."""
    global _pending
    if _pygame is None:
        return
    surface = _pending
    if surface is None:
        try:
            surface = _pygame.display.get_surface()
        except Exception:
            surface = None
    _pending = None
    if surface is not None:
        try:
            _send(surface)
        except Exception:
            pass


# MARK: - État du clavier et de la souris

class _Pressed:
    """Remplace le tableau de `pygame.key.get_pressed()` (les codes SDL 2 sont grands)."""

    def __init__(self, codes):
        self._codes = codes

    def __getitem__(self, code):
        return code in self._codes

    def __len__(self):
        return 512

    def __iter__(self):
        return (index in self._codes for index in range(512))


def _get_pressed():
    with _lock:
        return _Pressed(frozenset(_pressed))


def _get_mouse_pressed(num_buttons=3):
    with _lock:
        return tuple(_mouse_buttons[:5 if num_buttons == 5 else 3])


# MARK: - Événements venus de l'app

_MOD_BITS = {"shift": 0x0001, "ctrl": 0x0040, "alt": 0x0100, "meta": 0x0400}


def _key_code(name):
    pygame = _pygame
    try:
        return pygame.key.key_code(name)
    except Exception:
        return ord(name[0].lower()) if name else 0


def _post(event_type, **attributes):
    try:
        _pygame.event.post(_pygame.event.Event(event_type, **attributes))
    except Exception:
        pass  # pygame pas encore initialisé : l'événement est perdu, sans gravité


def _handle(message):
    global _mods, _mouse_pos
    pygame = _pygame
    kind = message.get("type")
    if kind in ("keydown", "keyup"):
        name = message.get("key") or ""
        code = _key_code(name)
        mods = 0
        for modifier in message.get("mods") or []:
            mods |= _MOD_BITS.get(modifier, 0)
        text = message.get("text") or ""
        with _lock:
            _mods = mods
            if kind == "keydown":
                _pressed.add(code)
            else:
                _pressed.discard(code)
        event_type = pygame.KEYDOWN if kind == "keydown" else pygame.KEYUP
        _post(event_type, key=code, mod=mods, unicode=text if kind == "keydown" else "", scancode=0)
        if kind == "keydown" and text and text.isprintable():
            _post(pygame.TEXTINPUT, text=text)
    elif kind == "mousemove":
        position = (int(message.get("x", 0)), int(message.get("y", 0)))
        with _lock:
            relative = (position[0] - _mouse_pos[0], position[1] - _mouse_pos[1])
            _mouse_pos = position
            buttons = tuple(int(value) for value in _mouse_buttons[:3])
        _post(pygame.MOUSEMOTION, pos=position, rel=relative, buttons=buttons)
    elif kind in ("mousedown", "mouseup"):
        position = (int(message.get("x", 0)), int(message.get("y", 0)))
        button = int(message.get("button", 1))
        with _lock:
            _mouse_pos = position
            if 1 <= button <= 5:
                _mouse_buttons[button - 1] = kind == "mousedown"
        event_type = pygame.MOUSEBUTTONDOWN if kind == "mousedown" else pygame.MOUSEBUTTONUP
        _post(event_type, pos=position, button=button)
    elif kind == "wheel":
        _post(pygame.MOUSEWHEEL, x=int(message.get("dx", 0)), y=int(message.get("dy", 0)), flipped=False)
    elif kind == "quit":
        _post(pygame.QUIT)


def _read_events(stream):
    for line in stream:
        try:
            message = json.loads(line)
        except ValueError:
            continue
        if isinstance(message, dict):
            _handle(message)
    # L'app a fermé le canal : on demande au jeu de se fermer proprement.
    if _pygame is not None:
        _post(_pygame.QUIT)
