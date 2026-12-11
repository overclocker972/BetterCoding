"""Valeurs inline de BetterCoding.

Après chaque instruction d'affectation (x = …, x += …, for i in …, with … as f…),
on note la valeur des noms affectés ; une expression seule (`x * 2`) affiche son résultat.
Le tout est renvoyé à l'éditeur sous forme d'un message `inline_values`, une entrée par ligne :
la dernière valeur et le nombre de passages.

Mécanique : `sys.settrace`, limité aux cadres du fichier de l'utilisateur, avec un budget
d'événements pour que les grosses boucles ne soient pas ralenties indéfiniment.
"""

import ast
import builtins
import reprlib
import sys

MAX_EVENTS = 200_000
MAX_LINES = 2_000
MAX_TEXT = 120

_short = reprlib.Repr()
_short.maxstring = 48
_short.maxother = 48
_short.maxlist = _short.maxtuple = _short.maxset = _short.maxdict = 8
_short.maxlevel = 2


def short_repr(value):
    try:
        text = _short.repr(value)
    except Exception as error:  # un __repr__ défaillant ne doit rien casser
        text = f"<{type(error).__name__}>"
    return " ".join(text.split())  # pas de retour à la ligne dans l'éditeur


def _root_names(target, names):
    """Noms affichables d'une cible d'affectation (x, a, b, t[0] → t ; pas obj.attr)."""
    if isinstance(target, ast.Name):
        if target.id not in names:
            names.append(target.id)
    elif isinstance(target, (ast.Tuple, ast.List)):
        for element in target.elts:
            _root_names(element, names)
    elif isinstance(target, ast.Starred):
        _root_names(target.value, names)
    elif isinstance(target, ast.Subscript):
        value = target.value
        while isinstance(value, ast.Subscript):
            value = value.value
        if isinstance(value, ast.Name) and value.id not in names:
            names.append(value.id)


class _Statement:
    __slots__ = ("names", "line", "body")

    def __init__(self, line, body=None):
        self.names = []
        self.line = line
        if body is not None and body[0] <= line:
            body = None  # tout sur une ligne : for i in r: x = i
        # for / with : (première, dernière) ligne du corps. La variable n'est notée qu'en
        # entrant dans le corps (pas lors du dernier passage sur l'en-tête, à la sortie).
        self.body = body


def _walrus_names(node, names):
    for child in ast.walk(node):
        if isinstance(child, ast.NamedExpr):
            _root_names(child.target, names)


def analyze(tree):
    """Associe chaque ligne de code à l'instruction qui l'occupe (seulement celles qui affectent)."""
    by_line = {}

    def claim(first, last, statement):
        for line in range(first, last + 1):
            existing = by_line.get(line)
            if existing is None:
                by_line[line] = statement
            elif existing is not statement:  # deux instructions sur une ligne : a = 1; b = 2
                for name in statement.names:
                    if name not in existing.names:
                        existing.names.append(name)

    def visit(body):
        for node in body:
            if isinstance(node, (ast.Assign, ast.AugAssign, ast.AnnAssign)):
                statement = _Statement(node.end_lineno)
                targets = node.targets if isinstance(node, ast.Assign) else [node.target]
                if isinstance(node, ast.AnnAssign) and node.value is None:
                    continue
                for target in targets:
                    _root_names(target, statement.names)
                _walrus_names(node.value, statement.names)
                if statement.names:
                    claim(node.lineno, node.end_lineno, statement)
            elif isinstance(node, (ast.For, ast.AsyncFor)):
                statement = _Statement(node.lineno, (node.body[0].lineno, node.body[-1].end_lineno))
                _root_names(node.target, statement.names)
                if statement.names:
                    claim(node.lineno, node.iter.end_lineno, statement)
                visit(node.body)
                visit(node.orelse)
            elif isinstance(node, (ast.With, ast.AsyncWith)):
                statement = _Statement(node.lineno, (node.body[0].lineno, node.body[-1].end_lineno))
                for item in node.items:
                    if item.optional_vars is not None:
                        _root_names(item.optional_vars, statement.names)
                if statement.names:
                    claim(node.lineno, node.items[-1].context_expr.end_lineno, statement)
                visit(node.body)
            elif isinstance(node, (ast.If, ast.While)):
                statement = _Statement(node.lineno)
                _walrus_names(node.test, statement.names)
                if statement.names:
                    claim(node.lineno, node.test.end_lineno, statement)
                visit(node.body)
                visit(node.orelse)
            elif isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)):
                visit(node.body)
            elif isinstance(node, ast.Try) or type(node).__name__ == "TryStar":
                visit(node.body)
                for handler in node.handlers:
                    visit(handler.body)
                visit(node.orelse)
                visit(node.finalbody)
            elif isinstance(node, ast.Match):
                for case in node.cases:
                    visit(case.body)
            elif isinstance(node, ast.Expr):
                statement = _Statement(node.end_lineno)
                _walrus_names(node.value, statement.names)
                if statement.names:
                    claim(node.lineno, node.end_lineno, statement)

    visit(tree.body)
    return by_line


class _ShowExpressions(ast.NodeTransformer):
    """`expr` seule → `__bc_show__(ligne, expr)` pour afficher son résultat."""

    def visit_Expr(self, node):
        value = node.value
        if isinstance(value, (ast.Constant, ast.Await, ast.Yield, ast.YieldFrom, ast.NamedExpr)):
            return node
        call = ast.Call(
            func=ast.Name(id="__bc_show__", ctx=ast.Load()),
            args=[ast.Constant(node.end_lineno), value],
            keywords=[],
        )
        node.value = ast.copy_location(call, value)
        return node


class InlineRecorder:
    def __init__(self, file_name):
        self.file_name = file_name
        self.by_line = {}
        self.values = {}  # ligne → [texte, passages]
        self.events = 0
        self.truncated = False
        self.active = False

    # -- préparation -------------------------------------------------------

    def prepare(self, source):
        """Renvoie le code à exécuter (expressions instrumentées) ou None si impossible."""
        try:
            tree = ast.parse(source, self.file_name)
            self.by_line = analyze(tree)
            tree = ast.fix_missing_locations(_ShowExpressions().visit(tree))
            code = compile(tree, self.file_name, "exec")
        except Exception:
            return None
        builtins.__bc_show__ = self.show
        return code

    def show(self, line, value):
        if value is not None and self.active:
            self.store(line, short_repr(value))
        return value

    def store(self, line, text):
        entry = self.values.get(line)
        if entry is None:
            if len(self.values) >= MAX_LINES:
                return
            self.values[line] = [text[:MAX_TEXT], 1]
        else:
            entry[0] = text[:MAX_TEXT]
            entry[1] += 1

    # -- traçage -----------------------------------------------------------

    def start(self):
        self.active = True
        sys.settrace(self._global_trace)

    def stop(self):
        sys.settrace(None)
        self.active = False

    def _global_trace(self, frame, event, arg):
        if not self.active or frame.f_code.co_filename != self.file_name:
            return None
        name = frame.f_code.co_name
        if name.startswith("<") and name != "<module>":
            return None  # lambdas, expressions génératrices…
        return self._local_tracer()

    def _local_tracer(self):
        by_line = self.by_line
        pending = None

        def record(frame, statement):
            names = frame.f_locals
            parts = []
            for name in statement.names:
                if name in names:
                    parts.append(f"{name} = {short_repr(names[name])}")
            if parts:
                self.store(statement.line, ", ".join(parts))

        def trace(frame, event, arg):
            nonlocal pending
            if not self.active:
                return None
            self.events += 1
            if self.events > MAX_EVENTS:
                self.truncated = True
                self.stop()
                return None
            if event == "line":
                statement = by_line.get(frame.f_lineno)
                if statement is pending:
                    return trace
                if pending is not None:
                    body = pending.body
                    if body is None or body[0] <= frame.f_lineno <= body[1]:
                        record(frame, pending)
                pending = statement
            elif event == "return":
                if pending is not None and pending.body is None:
                    record(frame, pending)
                    pending = None
            elif event == "exception":
                pending = None  # l'affectation n'a pas eu lieu
            return trace

        return trace

    def message(self):
        items = [
            {"line": line, "text": text, "hits": hits}
            for line, (text, hits) in sorted(self.values.items())
        ]
        return {"type": "inline_values", "items": items, "truncated": self.truncated}
