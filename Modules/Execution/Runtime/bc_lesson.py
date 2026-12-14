"""Correcteur des exercices de BetterCoding (mode Leçons).

Usage : python -u -B bc_lesson.py <code.py> <checks.json>

<checks.json> contient une liste d'expressions Python. Chacune est évaluée
après l'exécution du code de l'élève, avec ses variables, plus :
  output      tout le texte affiché par le programme ;
  __source__  le code source de l'élève.

Les résultats sont écrits sur la sortie d'origine, une ligne par événement :
« \x1eBCLESSON » + JSON. Le texte affiché par l'élève est capturé et renvoyé
dans l'événement « done ».
"""
import builtins
import io
import json
import os
import sys

PREFIX = "\x1eBCLESSON "
_events = os.fdopen(os.dup(1), "w", encoding="utf-8", buffering=1)
OUTPUT_LIMIT = 20000


def emit(**event):
    _events.write(PREFIX + json.dumps(event, ensure_ascii=False) + "\n")
    _events.flush()


def _describe(error):
    text = str(error)
    name = type(error).__name__
    return f"{name}: {text}" if text else name


def _student_line(error, path):
    """Dernière ligne du code de l'élève dans la trace."""
    if isinstance(error, SyntaxError) and error.filename == path:
        return error.lineno
    line = None
    tb = error.__traceback__
    while tb is not None:
        if tb.tb_frame.f_code.co_filename == path:
            line = tb.tb_lineno
        tb = tb.tb_next
    return line


def _no_input(prompt=""):
    raise EOFError("input() n'est pas disponible pendant la vérification")


def main():
    path, checks_path = sys.argv[1], sys.argv[2]
    with open(path, encoding="utf-8") as handle:
        source = handle.read()
    with open(checks_path, encoding="utf-8") as handle:
        checks = json.load(handle)

    captured = io.StringIO()
    sys.stdout = captured
    sys.stdin = io.StringIO("")
    builtins.input = _no_input
    namespace = {"__name__": "__main__", "__file__": path, "__builtins__": builtins}

    failure = None
    try:
        code = compile(source, path, "exec")
        exec(code, namespace)
    except SystemExit:
        pass
    except BaseException as error:  # noqa: BLE001 - tout ce que l'élève lève est rapporté
        failure = error

    output = captured.getvalue()
    if failure is not None:
        emit(e="error", message=_describe(failure), line=_student_line(failure, path))
        emit(e="done", output=output[-OUTPUT_LIMIT:])
        return

    namespace["output"] = output
    namespace["__source__"] = source
    for index, expression in enumerate(checks):
        sys.stdout = io.StringIO()  # ce que les fonctions affichent pendant les vérifications est ignoré
        try:
            passed = bool(eval(expression, namespace))
            emit(e="check", index=index, passed=passed)
        except SystemExit:
            emit(e="check", index=index, passed=False, error="SystemExit")
        except BaseException as error:  # noqa: BLE001
            emit(e="check", index=index, passed=False, error=_describe(error))
    emit(e="done", output=output[-OUTPUT_LIMIT:])


if __name__ == "__main__":
    main()
