"""BetterCoding — noyau Python persistant des notebooks.

Usage : python3 -u -E -B bc_kernel.py

Le noyau garde ses variables d'une cellule à l'autre. Il lit sur stdin une
requête JSON par ligne :
    {"type": "execute", "id": "…", "code": "…"}
    {"type": "input", "text": "…"}          (réponse à une demande d'input())
    {"type": "shutdown"}
et répond sur le descripteur 3, un message JSON par ligne :
    {"type": "ready", "python": "3.13.1"}
    {"type": "stream", "id", "name": "stdout"|"stderr", "text"}
    {"type": "display", "id", "data": {mime: texte}}
    {"type": "result", "id", "count", "data": {mime: texte}}
    {"type": "error", "id", "ename", "evalue", "traceback": [lignes]}
    {"type": "input_request", "id", "prompt", "password"}
    {"type": "done", "id", "count", "status": "ok"|"error"|"interrupted"}

Interruption : SIGINT lève KeyboardInterrupt dans la cellule en cours.
Options (variable BC_OPTIONS, JSON) : extra_paths.
"""
import ast
import base64
import builtins
import json
import linecache
import os
import signal
import sys
import threading
import time
import traceback
import types

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "shims"))
sys.dont_write_bytecode = True

# Taille maximale du texte envoyé par cellule (au-delà, la sortie est coupée).
STREAM_LIMIT = 1_000_000
# Taille maximale d'une valeur affichée (repr).
REPR_LIMIT = 200_000

# ---------------------------------------------------------------------------
# Canal de réponse (descripteur 3)
# ---------------------------------------------------------------------------

_lock = threading.RLock()
try:
    os.fstat(3)
    _channel_fd = 3
except OSError:  # lancé à la main : les messages vont sur la vraie sortie
    _channel_fd = 1

# Un Ctrl-C (SIGINT) arrivé pendant l'envoi d'un message est reporté à la fin de
# l'envoi : un message coupé en deux rendrait le flux illisible pour l'app.
_sending = False
_interrupt_pending = False


def _on_sigint(signum, frame):
    global _interrupt_pending
    if _sending:
        _interrupt_pending = True
        return
    raise KeyboardInterrupt


def send(**message):
    global _sending, _interrupt_pending
    data = (json.dumps(message, ensure_ascii=False) + "\n").encode("utf-8", "replace")
    main = threading.current_thread() is threading.main_thread()
    with _lock:
        if main:
            _sending = True
        try:
            view = memoryview(data)
            while view:
                try:
                    written = os.write(_channel_fd, view)
                except OSError:
                    break
                view = view[written:]
        finally:
            if main:
                _sending = False
    if main and _interrupt_pending:
        _interrupt_pending = False
        raise KeyboardInterrupt


# ---------------------------------------------------------------------------
# Sorties de la cellule en cours
# ---------------------------------------------------------------------------

class Cell:
    """Cellule en cours d'exécution (None entre deux cellules)."""
    current = None

    def __init__(self, request_id, count):
        self.id = request_id
        self.count = count
        self.sent = 0
        self.truncated = False


class StreamWriter:
    """Remplace sys.stdout / sys.stderr : regroupe le texte et l'envoie à la cellule.

    Le texte est envoyé par paquets (au plus tous les 50 ms) pour qu'une boucle
    qui affiche des milliers de lignes ne crée pas des milliers de messages.
    """
    encoding = "utf-8"
    errors = "replace"

    def __init__(self, name, fallback):
        self.name = name
        self.fallback = fallback
        self.buffer = []
        self.size = 0
        self.last_flush = time.monotonic()

    def write(self, text):
        if not isinstance(text, str):
            raise TypeError(f"write() argument must be str, not {type(text).__name__}")
        if not text:
            return 0
        if Cell.current is None:
            # Entre deux cellules (fil d'arrière-plan…) : sortie réelle du processus.
            try:
                self.fallback.write(text)
            except (OSError, ValueError):
                pass
            return len(text)
        with _lock:
            self.buffer.append(text)
            self.size += len(text)
            if self.size > 8192 or time.monotonic() - self.last_flush > 0.05:
                self._flush_locked()
        return len(text)

    def _flush_locked(self):
        self.last_flush = time.monotonic()
        if not self.buffer:
            return
        text = "".join(self.buffer)
        self.buffer = []
        self.size = 0
        cell = Cell.current
        if cell is None:
            return
        if cell.truncated:
            return
        room = STREAM_LIMIT - cell.sent
        if len(text) > room:
            text = text[:max(room, 0)] + "\n[… sortie coupée : trop de texte]\n"
            cell.truncated = True
        cell.sent += len(text)
        send(type="stream", id=cell.id, name=self.name, text=text)

    def flush(self):
        with _lock:
            self._flush_locked()

    def writelines(self, lines):
        for line in lines:
            self.write(line)

    def isatty(self):
        return False

    def fileno(self):
        return self.fallback.fileno()

    def readable(self):
        return False

    def writable(self):
        return True

    @property
    def closed(self):
        return False


STDOUT = StreamWriter("stdout", sys.__stdout__)
STDERR = StreamWriter("stderr", sys.__stderr__)


def flush_streams():
    STDOUT.flush()
    STDERR.flush()


def _flusher():
    # Envoie le texte en attente même si la cellule ne réécrit plus rien (time.sleep…).
    while True:
        time.sleep(0.1)
        try:
            flush_streams()
        except Exception:
            pass


# ---------------------------------------------------------------------------
# Affichage riche (valeurs, figures)
# ---------------------------------------------------------------------------

def _limit(text):
    if len(text) > REPR_LIMIT:
        return text[:REPR_LIMIT] + "…"
    return text


def mime_bundle(value):
    """Représentations d'un objet : text/plain toujours, plus les _repr_*_ connus."""
    data = {}
    for method, mime in (("_repr_png_", "image/png"), ("_repr_jpeg_", "image/jpeg"),
                         ("_repr_svg_", "image/svg+xml"), ("_repr_markdown_", "text/markdown"),
                         ("_repr_html_", "text/html"), ("_repr_latex_", "text/latex")):
        function = getattr(type(value), method, None)
        if function is None:
            continue
        try:
            result = function(value)
        except Exception:
            continue
        if isinstance(result, tuple):  # (données, métadonnées)
            result = result[0]
        if result is None:
            continue
        if isinstance(result, bytes):
            if mime.startswith("image/") and mime != "image/svg+xml":
                result = base64.b64encode(result).decode("ascii")
            else:
                result = result.decode("utf-8", "replace")
        if isinstance(result, str):
            data[mime] = _limit(result) if not mime.startswith("image/") else result
    try:
        data["text/plain"] = _limit(repr(value))
    except Exception as error:
        data["text/plain"] = f"<repr impossible : {type(error).__name__}: {error}>"
    return data


def display(*values, raw=False):
    """Affiche des valeurs sous la cellule, comme `display()` de Jupyter."""
    cell = Cell.current
    if cell is None:
        return
    flush_streams()
    for value in values:
        if raw and isinstance(value, dict):
            data = {str(k): str(v) for k, v in value.items()}
        else:
            data = mime_bundle(value)
        send(type="display", id=cell.id, data=data)


def emit_figures():
    """Envoie les figures matplotlib ouvertes en PNG puis les ferme."""
    if "matplotlib" not in sys.modules:
        return
    cell = Cell.current
    try:
        import io
        from matplotlib._pylab_helpers import Gcf
        managers = Gcf.get_all_fig_managers()
        for manager in managers:
            buffer = io.BytesIO()
            manager.canvas.figure.savefig(buffer, format="png", bbox_inches="tight", dpi=100)
            if cell is not None:
                flush_streams()
                send(type="display", id=cell.id,
                     data={"image/png": base64.b64encode(buffer.getvalue()).decode("ascii"),
                           "text/plain": f"<Figure {manager.num}>"})
        Gcf.destroy_all()
    except Exception as error:
        if cell is not None:
            send(type="stream", id=cell.id, name="stderr",
                 text=f"Figure impossible à afficher : {type(error).__name__}: {error}\n")


# ---------------------------------------------------------------------------
# input()
# ---------------------------------------------------------------------------

class Requests:
    """Lecture des requêtes sur stdin (partagée entre la boucle et input())."""
    stdin = sys.__stdin__

    @classmethod
    def next(cls):
        line = cls.stdin.readline()
        if not line:
            return None
        try:
            return json.loads(line)
        except ValueError:
            return {}


def kernel_input(prompt="", password=False):
    cell = Cell.current
    if cell is None:
        raise EOFError("input() n'est possible que pendant l'exécution d'une cellule")
    flush_streams()
    send(type="input_request", id=cell.id, prompt=str(prompt), password=password)
    while True:
        request = Requests.next()
        if request is None:
            raise EOFError("Le noyau a été fermé")
        if request.get("type") == "input":
            text = str(request.get("text", ""))
            if not password:
                STDOUT.write(str(prompt) + text + "\n")
            return text
        if request.get("type") == "shutdown":
            raise SystemExit(0)
        # Une autre requête pendant input() : ignorée (l'app attend la réponse).


class StdinReader:
    """sys.stdin des cellules : chaque lecture passe par une demande à l'app."""
    encoding = "utf-8"

    def readline(self, size=-1):
        return kernel_input("") + "\n"

    def read(self, size=-1):
        return self.readline()

    def isatty(self):
        return False

    def readable(self):
        return True

    def __iter__(self):
        return self

    def __next__(self):
        return self.readline()


# ---------------------------------------------------------------------------
# Exécution d'une cellule
# ---------------------------------------------------------------------------

NAMESPACE = {
    "__name__": "__main__",
    "__builtins__": builtins,
    "__doc__": None,
    "display": display,
}
MAIN = types.ModuleType("__main__")
MAIN.__dict__.update(NAMESPACE)
NAMESPACE = MAIN.__dict__
sys.modules["__main__"] = MAIN


def cell_filename(count):
    return f"<cellule [{count}]>"


def compile_cell(code, filename):
    """Compile la cellule ; renvoie (corps, dernière expression ou None)."""
    tree = ast.parse(code, filename=filename, mode="exec")
    last = None
    if tree.body and isinstance(tree.body[-1], ast.Expr):
        expression = ast.Expression(tree.body.pop().value)
        last = compile(expression, filename, "eval")
    flags = getattr(ast, "PyCF_ALLOW_TOP_LEVEL_AWAIT", 0)
    body = compile(tree, filename, "exec", flags=flags)
    return body, last


def run_code(code_object):
    if code_object.co_flags & 0x80:  # CO_COROUTINE : `await` au niveau de la cellule
        import asyncio
        result = eval(code_object, NAMESPACE)
        return asyncio.run(_await(result))
    return eval(code_object, NAMESPACE)


async def _await(awaitable):
    return await awaitable


def report_error(cell, error):
    """Envoie l'exception avec une trace limitée au code de l'utilisateur."""
    flush_streams()
    frames = traceback.extract_tb(error.__traceback__)
    kept = [frame for frame in frames if not frame.filename.endswith("bc_kernel.py")]
    lines = ["Traceback (most recent call last):\n"] if kept else []
    lines += traceback.format_list(kept)
    if isinstance(error, SyntaxError):
        lines = traceback.format_exception_only(type(error), error)
    else:
        lines += traceback.format_exception_only(type(error), error)
    send(type="error", id=cell.id, ename=type(error).__name__, evalue=str(error),
         traceback=[line.rstrip("\n") for line in lines])


def execute(request_id, code, count):
    cell = Cell(request_id, count)
    filename = cell_filename(count)
    # Les lignes de la cellule apparaissent dans les traces.
    linecache.cache[filename] = (len(code), None, code.splitlines(True), filename)
    status = "ok"
    Cell.current = cell
    try:
        try:
            body, last = compile_cell(code, filename)
            run_code(body)
            value = run_code(last) if last is not None else None
            flush_streams()
            emit_figures()
            if value is not None:
                NAMESPACE["_"] = value
                NAMESPACE[f"_{count}"] = value
                send(type="result", id=request_id, count=count, data=mime_bundle(value))
        except KeyboardInterrupt as error:
            status = "interrupted"
            report_error(cell, error)
        except SystemExit as error:
            # sys.exit() dans une cellule : on garde le noyau en vie, comme Jupyter.
            status = "error"
            flush_streams()
            send(type="error", id=request_id, ename="SystemExit", evalue=str(error.code),
                 traceback=[f"SystemExit: {error.code}"])
        except BaseException as error:  # noqa: BLE001 — tout est rapporté à l'utilisateur
            status = "error"
            report_error(cell, error)
        finally:
            flush_streams()
            if status != "ok":
                try:
                    from matplotlib._pylab_helpers import Gcf  # figures d'une cellule ratée
                    if "matplotlib" in sys.modules:
                        Gcf.destroy_all()
                except Exception:
                    pass
    except KeyboardInterrupt:
        # Interruption arrivée pendant le rapport lui-même.
        status = "interrupted"
    finally:
        Cell.current = None
    send(type="done", id=request_id, count=count, status=status)


# ---------------------------------------------------------------------------
# Boucle principale
# ---------------------------------------------------------------------------

def main():
    options = {}
    try:
        options = json.loads(os.environ.get("BC_OPTIONS", "{}"))
    except ValueError:
        pass
    for path in options.get("extra_paths", []):
        if path not in sys.path:
            sys.path.append(path)
    if os.getcwd() not in sys.path:
        sys.path.insert(1, os.getcwd())

    # Le backend matplotlib du noyau (shims/bc_kernel_mpl.py) appelle emit_figures.
    io_module = types.ModuleType("bc_kernel_io")
    io_module.emit_figures = emit_figures
    io_module.display = display
    sys.modules["bc_kernel_io"] = io_module

    sys.stdout = STDOUT
    sys.stderr = STDERR
    sys.stdin = StdinReader()
    builtins.input = kernel_input
    try:
        import getpass
        getpass.getpass = lambda prompt="Password: ", stream=None: kernel_input(prompt, password=True)
    except ImportError:
        pass
    # Ctrl-C n'arrête que la cellule en cours.
    signal.signal(signal.SIGINT, _on_sigint)
    threading.Thread(target=_flusher, daemon=True, name="bc-flush").start()

    send(type="ready", python=sys.version.split()[0], pid=os.getpid())
    count = 0
    while True:
        try:
            request = Requests.next()
        except KeyboardInterrupt:
            continue  # interruption entre deux cellules : rien à arrêter
        if request is None or request.get("type") == "shutdown":
            break
        if request.get("type") != "execute":
            continue
        count += 1
        try:
            execute(str(request.get("id", "")), str(request.get("code", "")), count)
        except KeyboardInterrupt:
            send(type="done", id=str(request.get("id", "")), count=count, status="interrupted")
    flush_streams()


if __name__ == "__main__":
    main()
