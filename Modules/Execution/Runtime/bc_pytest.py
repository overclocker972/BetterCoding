"""Lanceur pytest de BetterCoding (onglet Tests).

Usage : python -u -B bc_pytest.py [chemins…]
Variables : BC_EXTRA_PATHS (dossiers de paquets séparés par « : »).

Les résultats sont écrits sur la sortie d'origine (dupliquée avant que pytest
ne capture stdout), une ligne par événement : « \x1eBCTEST » + JSON.
Le reste de la sortie est le texte habituel de pytest.
"""
import json
import os
import site
import sys

PREFIX = "\x1eBCTEST "
_events = os.fdopen(os.dup(1), "w", encoding="utf-8", buffering=1)


def emit(**event):
    _events.write(PREFIX + json.dumps(event, ensure_ascii=False) + "\n")
    _events.flush()


def _clip(text, limit=6000):
    text = text or ""
    return text if len(text) <= limit else text[:limit] + "\n…"


class BetterCodingPlugin:
    def __init__(self):
        self.root = os.getcwd()

    def pytest_configure(self, config):
        self.root = str(config.rootpath)

    def pytest_collection_finish(self, session):
        emit(e="collected", count=len(session.items))

    def pytest_collectreport(self, report):
        if report.failed:
            path = report.nodeid.split("::")[0] if report.nodeid else ""
            emit(e="result", nodeid=report.nodeid or "<collecte>",
                 file=os.path.join(self.root, path) if path else None, line=None,
                 outcome="error", message=_first_line(report.longreprtext),
                 details=_clip(report.longreprtext), duration=0.0)

    def pytest_runtest_logreport(self, report):
        outcome = None
        message = ""
        if report.when == "call":
            if hasattr(report, "wasxfail"):
                outcome = "xfailed" if report.skipped else "xpassed"
                message = report.wasxfail or ""
            else:
                outcome = report.outcome
        elif report.failed:
            outcome = "error"
        elif report.skipped:
            outcome = "xfailed" if hasattr(report, "wasxfail") else "skipped"
        if outcome is None:
            return
        details = ""
        if report.skipped and isinstance(report.longrepr, tuple) and len(report.longrepr) == 3:
            message = str(report.longrepr[2]).removeprefix("Skipped: ")
        elif report.failed:
            crash = getattr(report.longrepr, "reprcrash", None)
            message = crash.message if crash is not None else _first_line(report.longreprtext)
            details = _clip(report.longreprtext)
        path, line, _ = report.location
        emit(e="result", nodeid=report.nodeid, file=os.path.join(self.root, path),
             line=None if line is None else line + 1, outcome=outcome,
             message=_clip(message, 1000), details=details, duration=round(report.duration, 4))


def _first_line(text):
    for line in (text or "").splitlines():
        if line.strip():
            return line.strip()[:500]
    return ""


def main():
    # Comme « python -m pytest » : le dossier du projet est importable.
    sys.path.insert(0, os.getcwd())
    for folder in filter(None, os.environ.get("BC_EXTRA_PATHS", "").split(":")):
        site.addsitedir(folder)
    try:
        import pytest
    except ImportError:
        emit(e="missing")
        return 3
    code = pytest.main(["-p", "no:cacheprovider", "-q", *sys.argv[1:]],
                       plugins=[BetterCodingPlugin()])
    code = int(code)
    emit(e="done", exit=code)
    return code


if __name__ == "__main__":
    sys.exit(main())
