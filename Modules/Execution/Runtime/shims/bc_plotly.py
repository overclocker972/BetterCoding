"""Graphiques plotly dans l'aperçu de BetterCoding.

install() pose un crochet d'import : plotly n'est pas chargé tant que le
script ne l'importe pas. Dès que plotly.io._renderers est chargé, on ajoute
le moteur de rendu « bettercoding » et on le met par défaut. fig.show()
envoie alors la figure (JSON) à l'application, qui la dessine avec plotly.js.
"""
import importlib.abc
import importlib.util
import os
import sys

import bc_protocol as proto

_TARGET = "plotly.io._renderers"


def _script_path():
    import plotly
    return os.path.join(os.path.dirname(plotly.__file__), "package_data", "plotly.min.js")


def _register(module):
    from plotly.io._base_renderers import ExternalRenderer

    class BetterCodingRenderer(ExternalRenderer):
        def render(self, fig_dict):
            from plotly.io.json import to_json_plotly
            proto.send(type="image", format="plotly", data=to_json_plotly(fig_dict),
                       source=_script_path())

    module.renderers["bettercoding"] = BetterCodingRenderer()
    module.renderers.default = "bettercoding"


class _Loader(importlib.abc.Loader):
    def __init__(self, inner):
        self._inner = inner

    def create_module(self, spec):
        return self._inner.create_module(spec)

    def exec_module(self, module):
        self._inner.exec_module(module)
        try:
            _register(module)
        except Exception:  # plotly d'une autre version : on garde son rendu
            pass


class _Finder(importlib.abc.MetaPathFinder):
    def find_spec(self, name, path, target=None):
        if name != _TARGET:
            return None
        sys.meta_path.remove(self)
        try:
            spec = importlib.util.find_spec(name)
        finally:
            sys.meta_path.insert(0, self)
        if spec is None or spec.loader is None:
            return None
        spec.loader = _Loader(spec.loader)
        return spec


def install():
    if not any(isinstance(finder, _Finder) for finder in sys.meta_path):
        sys.meta_path.insert(0, _Finder())
