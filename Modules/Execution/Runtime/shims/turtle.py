"""turtle pour BetterCoding : même API que le module standard, rendu en SVG dans l'aperçu.

Aucune fenêtre Tk n'est ouverte : chaque trait est enregistré puis envoyé en SVG
à la fin du script (ou à done()/mainloop()). Chaque élément porte la ligne du code
qui l'a dessiné (attribut data-bc-line) pour le lien code ↔ aperçu.
Les fonctions d'animation et d'événements (speed, tracer, onkey…) sont acceptées
sans effet. Une fonction non prise en charge lève une erreur explicite.
"""
import html
import math

import bc_protocol as proto

__all__ = []  # complété plus bas

_colormode = 1.0


def _css_color(value):
    if value is None or value == "":
        return "none"
    if isinstance(value, str):
        return value
    if isinstance(value, (tuple, list)) and len(value) == 3:
        scale = 255.0 / _colormode
        r, g, b = (max(0, min(255, int(round(c * scale)))) for c in value)
        return f"rgb({r},{g},{b})"
    raise TypeError(f"couleur invalide : {value!r}")


def _color_args(args):
    """Convertit color('red'), color(1, 0, 0) ou color((1, 0, 0))."""
    if len(args) == 1:
        return args[0]
    if len(args) == 3:
        return tuple(args)
    raise TypeError("couleur attendue : nom, chaîne hexadécimale ou triplet (r, g, b)")


class _Canvas:
    """Accumule les éléments SVG de toutes les tortues."""

    def __init__(self):
        self.reset()

    def reset(self):
        self.elements = []
        self.background = None
        self.min_width = 400
        self.min_height = 400
        self.points = [(0.0, 0.0)]
        self.used = False
        self.turtles = []

    def add(self, element, *points):
        self.elements.append(element)
        self.points.extend(points)
        self.used = True

    def svg(self):
        for t in self.turtles:
            t._flush_path()
        xs = [p[0] for p in self.points]
        ys = [p[1] for p in self.points]
        min_x = min(min(xs), -self.min_width / 2)
        max_x = max(max(xs), self.min_width / 2)
        min_y = min(min(ys), -self.min_height / 2)
        max_y = max(max(ys), self.min_height / 2)
        pad = 20
        x, y = min_x - pad, -max_y - pad
        w, h = (max_x - min_x) + 2 * pad, (max_y - min_y) + 2 * pad
        parts = [f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{x:.1f} {y:.1f} {w:.1f} {h:.1f}" '
                 f'width="{w:.0f}" height="{h:.0f}" class="bc-turtle">']
        if self.background:
            parts.append(f'<rect x="{x:.1f}" y="{y:.1f}" width="{w:.1f}" height="{h:.1f}" fill="{self.background}"/>')
        parts.extend(self.elements)
        for t in self.turtles:
            if t._visible:
                parts.append(t._cursor_svg())
        parts.append("</svg>")
        return "".join(parts)


_canvas = _Canvas()


def _emit():
    if _canvas.used:
        proto.send(type="turtle", svg=_canvas.svg())
        _canvas.used = False  # évite un second envoi identique


proto.on_flush(_emit)


class Turtle:
    def __init__(self, shape="classic", undobuffersize=1000, visible=True):
        self._x = 0.0
        self._y = 0.0
        self._heading = 0.0
        self._down = True
        self._pencolor = "black"
        self._fillcolor = "black"
        self._width = 1.0
        self._visible = visible
        self._path = []
        self._path_line = None
        self._fill_points = None
        self._fill_index = None
        self._fill_line = None
        _canvas.turtles.append(self)

    # --- tracés --------------------------------------------------------------

    def _flush_path(self):
        if len(self._path) >= 2:
            points = " ".join(f"{x:.2f},{-y:.2f}" for x, y in self._path)
            _canvas.add(
                f'<polyline points="{points}" fill="none" stroke="{_css_color(self._pencolor)}" '
                f'stroke-width="{self._width:g}" stroke-linecap="round" stroke-linejoin="round" '
                f'data-bc-line="{self._path_line or 0}"/>',
                *self._path,
            )
        self._path = []
        self._path_line = None

    def _move_to(self, x, y):
        line = proto.caller_line()
        if self._down:
            if not self._path:
                self._path = [(self._x, self._y)]
                self._path_line = line
            self._path.append((x, y))
        _canvas.points.append((x, y))
        _canvas.used = True
        if self._fill_points is not None:
            self._fill_points.append((x, y))
        self._x, self._y = float(x), float(y)

    # --- mouvement -----------------------------------------------------------

    def forward(self, distance):
        angle = math.radians(self._heading)
        self._move_to(self._x + distance * math.cos(angle), self._y + distance * math.sin(angle))

    def backward(self, distance):
        self.forward(-distance)

    def left(self, angle):
        self._heading = (self._heading + angle) % 360

    def right(self, angle):
        self.left(-angle)

    def goto(self, x, y=None):
        if y is None:
            x, y = x
        self._move_to(x, y)

    def setx(self, x):
        self._move_to(x, self._y)

    def sety(self, y):
        self._move_to(self._x, y)

    def setheading(self, angle):
        self._heading = angle % 360

    def home(self):
        self.goto(0, 0)
        self.setheading(0)

    def circle(self, radius, extent=None, steps=None):
        # Même algorithme que le module standard (polygone régulier).
        if extent is None:
            extent = 360
        if steps is None:
            frac = abs(extent) / 360
            steps = 1 + int(min(11 + abs(radius) / 6.0, 59.0) * frac)
        w = extent / steps
        w2 = 0.5 * w
        length = 2.0 * radius * math.sin(math.radians(w2))
        if radius < 0:
            length, w, w2 = -length, -w, -w2
        self.left(w2)
        for _ in range(steps):
            self.forward(length)
            self.left(w)
        self.left(-w2)

    def dot(self, size=None, *color):
        size = size or max(self._width + 4, self._width * 2)
        fill = _css_color(_color_args(color)) if color else _css_color(self._pencolor)
        _canvas.add(f'<circle cx="{self._x:.2f}" cy="{-self._y:.2f}" r="{size / 2:g}" fill="{fill}" '
                    f'data-bc-line="{proto.caller_line() or 0}"/>', (self._x, self._y))

    def write(self, arg, move=False, align="left", font=("Arial", 8, "normal")):
        anchor = {"left": "start", "center": "middle", "right": "end"}.get(align, "start")
        family, size = font[0], font[1] if len(font) > 1 else 8
        style = font[2] if len(font) > 2 else "normal"
        weight = "bold" if "bold" in str(style) else "normal"
        italic = "italic" if "italic" in str(style) else "normal"
        _canvas.add(f'<text x="{self._x:.2f}" y="{-self._y:.2f}" text-anchor="{anchor}" font-family="{html.escape(str(family))}" '
                    f'font-size="{size * 1.33:.1f}" font-weight="{weight}" font-style="{italic}" '
                    f'fill="{_css_color(self._pencolor)}" data-bc-line="{proto.caller_line() or 0}">'
                    f'{html.escape(str(arg))}</text>', (self._x, self._y))

    # --- stylo -----------------------------------------------------------------

    def penup(self):
        self._flush_path()
        self._down = False

    def pendown(self):
        self._down = True

    def isdown(self):
        return self._down

    def pensize(self, width=None):
        if width is None:
            return self._width
        self._flush_path()
        self._width = width

    def pencolor(self, *args):
        if not args:
            return self._pencolor
        self._flush_path()
        self._pencolor = _color_args(args)

    def fillcolor(self, *args):
        if not args:
            return self._fillcolor
        self._fillcolor = _color_args(args)

    def color(self, *args):
        if not args:
            return self._pencolor, self._fillcolor
        if len(args) == 2:
            self.pencolor(args[0])
            self.fillcolor(args[1])
        else:
            value = _color_args(args)
            self.pencolor(value)
            self.fillcolor(value)

    def begin_fill(self):
        self._flush_path()
        self._fill_points = [(self._x, self._y)]
        self._fill_index = len(_canvas.elements)
        self._fill_line = proto.caller_line()

    def end_fill(self):
        self._flush_path()
        if self._fill_points and len(self._fill_points) >= 3:
            points = " ".join(f"{x:.2f},{-y:.2f}" for x, y in self._fill_points)
            polygon = (f'<polygon points="{points}" fill="{_css_color(self._fillcolor)}" stroke="none" '
                       f'data-bc-line="{self._fill_line or 0}"/>')
            # Le remplissage passe sous les traits dessinés pendant begin_fill/end_fill.
            _canvas.elements.insert(self._fill_index, polygon)
            _canvas.used = True
        self._fill_points = None

    def filling(self):
        return self._fill_points is not None

    # --- état --------------------------------------------------------------------

    def position(self):
        return (round(self._x, 10), round(self._y, 10))

    def xcor(self):
        return self._x

    def ycor(self):
        return self._y

    def heading(self):
        return self._heading

    def towards(self, x, y=None):
        if y is None:
            x, y = x
        return math.degrees(math.atan2(y - self._y, x - self._x)) % 360

    def distance(self, x, y=None):
        if y is None:
            x, y = x
        return math.hypot(x - self._x, y - self._y)

    def hideturtle(self):
        self._visible = False

    def showturtle(self):
        self._visible = True

    def isvisible(self):
        return self._visible

    def clear(self):
        self._flush_path()
        _canvas.elements = []

    def reset(self):
        self.clear()
        self.__init__()
        _canvas.turtles.remove(self)

    # Fonctions acceptées sans effet dans un rendu statique.
    def speed(self, speed=None):
        return 0

    def shape(self, name=None):
        return "classic"

    def shapesize(self, *args, **kwargs):
        pass

    def stamp(self):
        return 0

    def _cursor_svg(self):
        angle = math.radians(self._heading)
        def rotated(dx, dy):
            return (self._x + dx * math.cos(angle) - dy * math.sin(angle),
                    self._y + dx * math.sin(angle) + dy * math.cos(angle))
        tip, left, right = rotated(9, 0), rotated(-5, 5), rotated(-5, -5)
        points = " ".join(f"{x:.2f},{-y:.2f}" for x, y in (tip, left, right))
        return f'<polygon points="{points}" fill="{_css_color(self._pencolor)}" opacity="0.85"/>'

    # Alias du module standard.
    fd = forward
    bk = back = backward
    lt = left
    rt = right
    pu = up = penup
    pd = down = pendown
    width = pensize
    seth = setheading
    setpos = setposition = goto
    pos = position
    ht = hideturtle
    st = showturtle

    def __getattr__(self, name):
        raise AttributeError(
            f"turtle.{name} n'est pas encore pris en charge par l'aperçu de BetterCoding"
        )


Pen = RawTurtle = Turtle


class _Screen:
    def bgcolor(self, *args):
        if not args:
            return _canvas.background
        _canvas.background = _css_color(_color_args(args))
        _canvas.used = True

    def setup(self, width=800, height=600, startx=None, starty=None):
        _canvas.min_width = width if isinstance(width, (int, float)) and width > 1 else 800
        _canvas.min_height = height if isinstance(height, (int, float)) and height > 1 else 600

    def screensize(self, canvwidth=None, canvheight=None, bg=None):
        if canvwidth:
            self.setup(canvwidth, canvheight or canvwidth)
        if bg:
            self.bgcolor(bg)

    def colormode(self, mode=None):
        global _colormode
        if mode is None:
            return _colormode
        _colormode = float(mode)

    def clear(self):
        _canvas.reset()

    def turtles(self):
        return list(_canvas.turtles)

    # Sans effet dans un rendu statique.
    def title(self, *args): pass
    def tracer(self, *args, **kwargs): pass
    def update(self): pass
    def delay(self, *args): pass
    def listen(self, *args): pass
    def onkey(self, *args): pass
    def onkeypress(self, *args): pass
    def onclick(self, *args, **kwargs): pass
    def onscreenclick(self, *args, **kwargs): pass
    def ontimer(self, *args, **kwargs): pass

    def mainloop(self):
        _emit()

    done = mainloop

    def exitonclick(self):
        _emit()

    def bye(self):
        _emit()


_screen = _Screen()
_default = None


def Screen():
    return _screen


def getscreen():
    return _screen


def _pen():
    global _default
    if _default is None:
        _default = Turtle()
    return _default


def getturtle():
    return _pen()


getpen = getturtle


def colormode(mode=None):
    return _screen.colormode(mode)


# Fonctions de module : déléguées à la tortue par défaut ou à l'écran.
_TURTLE_METHODS = [
    "forward", "fd", "backward", "bk", "back", "left", "lt", "right", "rt", "goto", "setpos",
    "setposition", "setx", "sety", "setheading", "seth", "home", "circle", "dot", "write",
    "penup", "pu", "up", "pendown", "pd", "down", "isdown", "pensize", "width", "pencolor",
    "fillcolor", "color", "begin_fill", "end_fill", "filling", "position", "pos", "xcor", "ycor",
    "heading", "towards", "distance", "hideturtle", "ht", "showturtle", "st", "isvisible",
    "clear", "reset", "speed", "shape", "shapesize", "stamp",
]
_SCREEN_METHODS = [
    "bgcolor", "setup", "screensize", "title", "tracer", "update", "delay", "listen", "onkey",
    "onkeypress", "onclick", "onscreenclick", "ontimer", "mainloop", "done", "exitonclick", "bye",
]


def _make_turtle_function(name):
    def function(*args, **kwargs):
        return getattr(_pen(), name)(*args, **kwargs)
    function.__name__ = name
    return function


def _make_screen_function(name):
    def function(*args, **kwargs):
        return getattr(_screen, name)(*args, **kwargs)
    function.__name__ = name
    return function


for _name in _TURTLE_METHODS:
    globals()[_name] = _make_turtle_function(_name)
for _name in _SCREEN_METHODS:
    globals()[_name] = _make_screen_function(_name)

__all__ = ["Turtle", "Pen", "RawTurtle", "Screen", "getscreen", "getturtle", "getpen", "colormode"] \
    + _TURTLE_METHODS + _SCREEN_METHODS


def __getattr__(name):
    raise AttributeError(f"turtle.{name} n'est pas encore pris en charge par l'aperçu de BetterCoding")
