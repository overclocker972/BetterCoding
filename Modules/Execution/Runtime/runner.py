"""BetterCoding — exécuteur Python lancé dans un processus séparé.

Usage : python3 -u -E -B runner.py <fichier_de_code>
        python3 -u -E -B runner.py --warm

En mode --warm (processus « chaud » préparé à l'avance), numpy et matplotlib sont
importés tout de suite, puis le runner attend sur stdin une ligne JSON
{"code_path", "options", "cwd"} avant d'exécuter le code.

Le résultat structuré (erreurs, images, variables…) est envoyé en JSON, une ligne
par message, sur le descripteur 3. stdout et stderr restent ceux du programme.
Options (variable BC_OPTIONS, JSON) : safe_mode, file_name, cpu_seconds, inline_values,
debug ({"breakpoints": [lignes], "stop_on_entry": bool} : mode pas à pas, ordres lus sur stdin),
interactive ("pygame" : images envoyées à l'app, clavier et souris lus sur stdin ;
"tkinter", "qt" : vraie fenêtre posée sur l'aperçu, place du panneau lue sur stdin).
"""
import json
import linecache
import os
import reprlib
import sys
import time
import traceback
import types

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "shims"))
sys.dont_write_bytecode = True

import bc_protocol as proto  # noqa: E402
import bc_inline  # noqa: E402
import bc_plotly  # noqa: E402

bc_plotly.install()

# ---------------------------------------------------------------------------
# Limites et mode sûr
# ---------------------------------------------------------------------------

def install_cpu_limit(seconds):
    """Limite le temps CPU (filet de sécurité en plus du délai côté app).

    La limite porte sur tout le processus : le temps déjà consommé (préchargement
    d'un processus chaud) est ajouté pour laisser `seconds` au code de l'utilisateur.
    """
    if not seconds:
        return
    try:
        import math
        import resource
        usage = resource.getrusage(resource.RUSAGE_SELF)
        limit = int(seconds) + math.ceil(usage.ru_utime + usage.ru_stime)
        resource.setrlimit(resource.RLIMIT_CPU, (limit, limit + 1))
    except (ImportError, ValueError, OSError):
        pass


WRITE_FLAGS = os.O_WRONLY | os.O_RDWR | os.O_CREAT | os.O_TRUNC | os.O_APPEND

# Événements d'audit (PEP 578) bloqués en mode sûr → description lisible.
BLOCKED_EVENTS = {
    "os.remove": "suppression de fichier",
    "os.rmdir": "suppression de dossier",
    "os.rename": "renommage ou déplacement de fichier",
    "os.mkdir": "création de dossier",
    "os.truncate": "modification de fichier",
    "os.chmod": "modification des permissions",
    "os.chown": "modification du propriétaire",
    "os.symlink": "création de lien",
    "os.link": "création de lien",
    "os.utime": "modification de fichier",
    "shutil.rmtree": "suppression de dossier",
    "socket.connect": "accès réseau",
    "socket.bind": "accès réseau",
    "socket.sendto": "accès réseau",
    "subprocess.Popen": "lancement d'un programme",
    "os.system": "lancement d'un programme",
    "os.exec": "lancement d'un programme",
    "os.posix_spawn": "lancement d'un programme",
    "os.spawn": "lancement d'un programme",
    "os.fork": "création de processus",
    "os.forkpty": "création de processus",
    "os.kill": "envoi de signal à un processus",
    "os.killpg": "envoi de signal à un processus",
}
# Événements tolérés quand ils visent le dossier temporaire de l'exécution.
PATH_EVENTS = {"os.remove", "os.rmdir", "os.rename", "os.mkdir", "os.truncate",
               "os.chmod", "os.utime", "shutil.rmtree"}


class SafeModeError(PermissionError):
    """Action refusée par le mode sûr. `action` : description lisible."""

    def __init__(self, message, action):
        super().__init__(message)
        self.action = action


def install_safe_mode(scratch, writable=()):
    """Bloque écriture de fichiers, réseau et sous-processus (hors dossier temporaire).

    Protection contre les accidents pendant la frappe, pas contre un code
    malveillant : c'est le rôle du bac à sable du système (SystemSandbox.swift),
    appliqué par le noyau en dessous de cette barrière.
    """
    # Dossiers où l'écriture reste permise : temporaire de l'exécution et caches (matplotlib…).
    allowed = [os.path.realpath(d) for d in (scratch, *writable) if d]

    def inside_scratch(path):
        if isinstance(path, int):
            return True
        try:
            real = os.path.realpath(os.fsdecode(path))
        except (TypeError, ValueError):
            return False
        return any(real == d or real.startswith(d + os.sep) for d in allowed)

    def deny(action, detail):
        # Rien n'est signalé ici : une bibliothèque peut intercepter l'erreur et s'en passer
        # (matplotlib sonde des programmes au démarrage). Seule une erreur qui remonte
        # jusqu'au code de l'utilisateur est rapportée (voir report_exception).
        raise SafeModeError(
            f"Mode sûr de BetterCoding : action bloquée pendant l'exécution automatique ({action}). "
            "Utilise ⌘R (Exécuter) pour l'autoriser.",
            action,
        )

    def hook(event, args):
        if event == "open":
            path, mode, flags = args
            writing = (mode is not None and any(c in str(mode) for c in "wax+")) or \
                      (isinstance(flags, int) and flags & WRITE_FLAGS)
            if writing and not inside_scratch(path):
                deny("écriture de fichier", path)
        elif event in BLOCKED_EVENTS:
            if event in PATH_EVENTS and args and inside_scratch(args[0]):
                return
            deny(BLOCKED_EVENTS[event], event)

    sys.addaudithook(hook)

# ---------------------------------------------------------------------------
# Rapport
# ---------------------------------------------------------------------------

_repr = reprlib.Repr()
_repr.maxstring = 160
_repr.maxother = 160
_repr.maxlist = _repr.maxtuple = _repr.maxset = _repr.maxdict = 25
_repr.maxlevel = 3


def safe_repr(value):
    try:
        return _repr.repr(value)
    except Exception as error:  # un __repr__ défaillant ne doit rien casser
        return f"<repr impossible : {type(error).__name__}>"


MAX_TABLE_COLUMNS = 50
MAX_CELL = 80


def _cell(value):
    if value is None:
        return ""
    try:
        text = value if isinstance(value, str) else str(value)
    except Exception:
        text = "?"
    return text if len(text) <= MAX_CELL else text[: MAX_CELL - 1] + "…"


def _kind_of(values):
    """Genre d'une colonne Python : number, bool, date ou text."""
    seen = None
    for value in values:
        if value is None:
            continue
        if isinstance(value, bool):
            kind = "bool"
        elif isinstance(value, (int, float)):
            kind = "number"
        elif type(value).__name__ in ("datetime", "date", "Timestamp"):
            kind = "date"
        else:
            return "text"
        if seen is None:
            seen = kind
        elif seen != kind:
            return "text"
    return seen or "text"


def _table(columns, rows, index, total_rows, total_columns, kinds=None):
    if kinds is None:
        kinds = [_kind_of(row[i] for row in rows) for i in range(len(columns))]
    return {
        "columns": [_cell(c) for c in columns],
        "kinds": kinds,
        "index": [_cell(i) for i in index] if index is not None else None,
        "rows": [[_cell(v) for v in row] for row in rows],
        "total_rows": total_rows,
        "total_columns": total_columns,
    }


def _pandas_table(frame, max_rows):
    part = frame.iloc[:max_rows, :MAX_TABLE_COLUMNS]
    kinds = []
    for dtype in part.dtypes:
        code = getattr(dtype, "kind", "O")
        kinds.append({"i": "number", "u": "number", "f": "number", "b": "bool", "M": "date"}.get(code, "text"))
    rows = [list(row) for row in part.itertuples(index=False, name=None)]
    rows = [[None if _is_missing(v) else v for v in row] for row in rows]
    return _table(list(part.columns), rows, list(part.index), int(frame.shape[0]), int(frame.shape[1]), kinds)


def _is_missing(value):
    try:
        return value is None or value != value  # NaN, NaT
    except Exception:
        return False


MAX_TABLE_CELLS = 20000


def _width_hint(value):
    shape = getattr(value, "shape", None)
    if isinstance(shape, tuple) and len(shape) == 2:
        return int(shape[1])
    if isinstance(value, (list, tuple)) and value and isinstance(value[0], (list, tuple, dict)):
        return len(value[0])
    return 0


def describe_table(value, max_rows=500):
    """Décrit `value` comme un tableau (DataFrame, Series, ndarray, liste de lignes) ou renvoie None.

    N'importe jamais pandas ni numpy : seuls les modules déjà chargés par le programme sont regardés.
    """
    try:
        width = _width_hint(value)
        if width:
            max_rows = max(1, min(max_rows, MAX_TABLE_CELLS // min(width, MAX_TABLE_COLUMNS)))
        pandas = sys.modules.get("pandas")
        if pandas is not None:
            if isinstance(value, pandas.Series):
                return _pandas_table(value.to_frame(name=value.name if value.name is not None else "valeur"), max_rows)
            if isinstance(value, pandas.DataFrame):
                return _pandas_table(value, max_rows)
        numpy = sys.modules.get("numpy")
        if numpy is not None and isinstance(value, numpy.ndarray) and value.ndim in (1, 2) and value.size > 0:
            matrix = value.reshape(-1, 1) if value.ndim == 1 else value
            part = matrix[:max_rows, :MAX_TABLE_COLUMNS]
            code = value.dtype.kind
            kind = {"i": "number", "u": "number", "f": "number", "b": "bool", "M": "date"}.get(code, "text")
            columns = [str(i) for i in range(part.shape[1])]
            return _table(columns, part.tolist(), list(range(part.shape[0])),
                          int(matrix.shape[0]), int(matrix.shape[1]), [kind] * len(columns))
        if isinstance(value, (list, tuple)) and value:
            head = list(value[:max_rows])
            if all(isinstance(row, dict) for row in head):
                columns = []
                for row in head:
                    for key in row:
                        if key not in columns:
                            columns.append(key)
                total_columns = len(columns)
                columns = columns[:MAX_TABLE_COLUMNS]
                rows = [[row.get(c) for c in columns] for row in head]
                return _table(columns, rows, None, len(value), total_columns)
            if all(isinstance(row, (list, tuple)) for row in head):
                width = max(len(row) for row in head)
                if width == 0:
                    return None
                shown = min(width, MAX_TABLE_COLUMNS)
                rows = [list(row[:shown]) + [None] * (shown - len(row[:shown])) for row in head]
                return _table([str(i) for i in range(shown)], rows, None, len(value), width)
    except Exception:
        return None
    return None


def snapshot_variables(namespace, max_rows=500):
    items = []
    for name, value in namespace.items():
        if name.startswith("_") or isinstance(value, types.ModuleType):
            continue
        if isinstance(value, (types.FunctionType, type, types.BuiltinFunctionType)) \
                and getattr(value, "__module__", None) != "__main__":
            continue  # noms importés (from turtle import *…)
        item = {"name": name, "type": type(value).__name__, "repr": safe_repr(value)}
        table = describe_table(value, max_rows)
        if table is not None:
            item["table"] = table
        items.append(item)
        if len(items) >= 200:
            break
    return items


def safe_mode_cause(error):
    """Renvoie l'erreur du mode sûr à l'origine de `error` (directement ou en chaîne)."""
    seen = set()
    while error is not None and id(error) not in seen:
        if isinstance(error, SafeModeError):
            return error
        seen.add(id(error))
        error = error.__cause__ or error.__context__
    return None


def report_exception(error, file_name):
    blocked = safe_mode_cause(error)
    if blocked is not None:
        proto.send(type="blocked", action=blocked.action, detail=str(blocked))
    tb = error.__traceback__
    hidden = {__file__}
    bdb_module = sys.modules.get("bdb")
    if bdb_module is not None:
        hidden.add(bdb_module.__file__)
    while tb is not None and tb.tb_frame.f_code.co_filename in hidden:
        tb = tb.tb_next  # masque les cadres du runner (et du débogueur)
    line = None
    for frame in traceback.extract_tb(tb):
        if frame.filename == file_name:
            line = frame.lineno
    text = "".join(traceback.format_exception(type(error), error, tb))
    proto.send(type="exception", name=type(error).__name__, message=str(error), line=line, traceback=text)

# ---------------------------------------------------------------------------
# Débogueur pas à pas
# ---------------------------------------------------------------------------

def make_debugger(file_name, settings, commands):
    """Débogueur bdb limité au fichier de l'utilisateur.

    À chaque arrêt, envoie {"type": "paused", ...} puis attend un ordre JSON
    sur `commands` : {"cmd": "continue|step|next|return|stop", "breakpoints": [...]}.
    """
    import bdb

    class Debugger(bdb.Bdb):
        def __init__(self):
            super().__init__()
            self.first = True
            self.module_globals = None
            self.set_breakpoints(settings.get("breakpoints") or [])

        def canonic(self, filename):
            # Le code est dans linecache sous son nom simple : pas de chemin absolu.
            if filename == file_name:
                return filename
            return super().canonic(filename)

        def set_breakpoints(self, lines):
            self.clear_all_breaks()
            for line in lines:
                try:
                    self.set_break(file_name, int(line))
                except (TypeError, ValueError):
                    pass

        def stop_here(self, frame):
            if frame.f_code.co_filename != file_name:
                return False  # bibliothèques : on ne s'y arrête jamais
            return super().stop_here(frame)

        def user_line(self, frame):
            if frame.f_code.co_filename != file_name:
                return
            if self.first:
                self.first = False
                self.module_globals = frame.f_globals
                if not settings.get("stop_on_entry") and not self.break_here(frame):
                    self.set_continue()
                    return
            self.pause(frame)

        def pause(self, frame):
            try:
                sys.stdout.flush()
                sys.stderr.flush()
            except Exception:
                pass
            proto.flush_all()
            stack = []
            current = frame
            while current is not None:
                if current.f_code.co_filename == file_name:
                    name = current.f_code.co_name
                    stack.append({"name": "<module>" if name == "<module>" else name, "line": current.f_lineno})
                current = current.f_back
            is_module = frame.f_globals is frame.f_locals
            proto.send(
                type="paused",
                line=frame.f_lineno,
                function=frame.f_code.co_name,
                stack=stack,
                locals=snapshot_variables(frame.f_locals, 100),
                globals=[] if is_module else snapshot_variables(frame.f_globals, 100),
            )
            line = commands.readline()
            if not line.strip():
                self.set_quit()
                return
            try:
                order = json.loads(line)
            except ValueError:
                order = {}
            if "breakpoints" in order:
                self.set_breakpoints(order.get("breakpoints") or [])
            command = order.get("cmd")
            if command == "step":
                self.set_step()
            elif command == "next":
                self.set_next(frame)
            elif command == "return":
                self.set_return(frame)
            elif command == "continue":
                self.set_continue()
            else:
                self.set_quit()

    return Debugger()


# ---------------------------------------------------------------------------
# Exécution
# ---------------------------------------------------------------------------

def add_package_paths(paths):
    """Ajoute les paquets installés avec pip (venv du projet, puis ceux de l'app)
    à la fin de sys.path : les paquets fournis avec l'app restent prioritaires."""
    import site
    for path in paths or []:
        if isinstance(path, str) and os.path.isdir(path) and path not in sys.path:
            site.addsitedir(path)


def main(code_path, options):
    file_name = options.get("file_name") or "main.py"
    with open(code_path, encoding="utf-8") as handle:
        source = handle.read()
    linecache.cache[file_name] = (len(source), None, source.splitlines(True), file_name)

    try:
        code = compile(source, file_name, "exec")
    except SyntaxError as error:
        proto.send(type="syntax_error", line=error.lineno, column=error.offset, message=error.msg)
        return 2

    debug = options.get("debug")
    debugger = None
    if debug is not None:
        # Les ordres du débogueur arrivent sur stdin ; le code de l'utilisateur,
        # lui, lit /dev/null (input() reçoit une fin de fichier).
        commands = os.fdopen(os.dup(0), "r", encoding="utf-8")
        null = os.open(os.devnull, os.O_RDONLY)
        os.dup2(null, 0)
        os.close(null)
        debugger = make_debugger(file_name, debug, commands)

    interactive = options.get("interactive")
    if interactive in ("pygame", "tkinter", "qt") and debugger is None:
        # Messages de l'app sur stdin (lignes JSON) : clavier et souris pour
        # pygame, place du panneau d'aperçu pour tkinter et Qt.
        events = os.fdopen(os.dup(0), "rb")
        null = os.open(os.devnull, os.O_RDONLY)
        os.dup2(null, 0)
        os.close(null)
        if interactive == "pygame":
            import bc_pygame
            bc_pygame.install(events)
        elif interactive == "tkinter":
            import bc_tkinter
            bc_tkinter.install(events)
        else:
            import bc_qt
            bc_qt.install(events)

    recorder = None
    if debugger is None and interactive is None and options.get("inline_values", True):
        recorder = bc_inline.InlineRecorder(file_name)
        instrumented = recorder.prepare(source)
        if instrumented is None:
            recorder = None
        else:
            code = instrumented

    if debugger is None:
        install_cpu_limit(options.get("cpu_seconds"))
    if options.get("safe_mode"):
        install_safe_mode(os.environ.get("BC_SCRATCH"), [os.environ.get("BC_CACHE")])

    module = types.ModuleType("__main__")
    module.__file__ = file_name
    sys.modules["__main__"] = module
    sys.argv = [file_name]
    if os.getcwd() not in sys.path:
        sys.path.insert(1, os.getcwd())
    add_package_paths(options.get("extra_paths"))

    started = time.perf_counter()
    status = 0
    try:
        if recorder is not None:
            recorder.start()
        if debugger is not None:
            debugger.run(code, module.__dict__)
        else:
            exec(code, module.__dict__)
    except SystemExit as error:
        status = error.code if isinstance(error.code, int) else 0
    except BaseException as error:  # noqa: BLE001 — on rapporte tout, y compris KeyboardInterrupt
        report_exception(error, file_name)
        status = 1
    finally:
        if recorder is not None:
            recorder.stop()
        try:
            sys.stdout.flush()
            sys.stderr.flush()
        except Exception:
            pass
        proto.flush_all()
        if recorder is not None:
            proto.send(**recorder.message())
        proto.send(type="variables", items=snapshot_variables(module.__dict__))
        proto.send(type="done", duration_ms=round((time.perf_counter() - started) * 1000, 2))
    return status


# ---------------------------------------------------------------------------
# Processus chaud
# ---------------------------------------------------------------------------

PRELOADED = ("numpy", "matplotlib", "matplotlib.pyplot")


def preload():
    """Importe les bibliothèques lourdes, sorties coupées : rien ne doit fuiter
    dans la sortie de la future exécution (ex. construction du cache de polices)."""
    saved = os.dup(1), os.dup(2)
    null = os.open(os.devnull, os.O_WRONLY)
    os.dup2(null, 1)
    os.dup2(null, 2)
    try:
        import warnings
        with warnings.catch_warnings():
            warnings.simplefilter("ignore")
            for name in PRELOADED:
                try:
                    __import__(name)
                except Exception:
                    break
    finally:
        os.dup2(saved[0], 1)
        os.dup2(saved[1], 2)
        for fd in (null, *saved):
            os.close(fd)


def wait_for_work():
    """Attend l'ordre de l'app. Fin de stdin (app fermée) : on s'arrête sans rien faire."""
    line = sys.stdin.buffer.readline()
    if not line.strip():
        sys.exit(0)
    order = json.loads(line)
    # Le code ne doit jamais pouvoir lire stdin (pas d'input() bloquant en Live).
    null = os.open(os.devnull, os.O_RDONLY)
    os.dup2(null, 0)
    os.close(null)
    os.chdir(order["cwd"])
    return order["code_path"], order.get("options") or {}


if __name__ == "__main__":
    if sys.argv[1:] == ["--warm"]:
        preload()
        sys.exit(main(*wait_for_work()))
    sys.exit(main(sys.argv[1], json.loads(os.environ.get("BC_OPTIONS") or "{}")))
