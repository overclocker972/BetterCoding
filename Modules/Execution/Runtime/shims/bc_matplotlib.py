"""Backend matplotlib de BetterCoding : les figures s'affichent dans l'aperçu (SVG).

Activé par MPLBACKEND=module://bc_matplotlib. plt.show() envoie les figures ;
les figures encore ouvertes à la fin du script sont aussi envoyées.
"""
import io

from matplotlib.backend_bases import FigureManagerBase
from matplotlib.backends.backend_agg import FigureCanvasAgg

import bc_protocol as proto

FigureCanvas = FigureCanvasAgg
FigureManager = FigureManagerBase


def _emit_all():
    from matplotlib._pylab_helpers import Gcf
    for manager in Gcf.get_all_fig_managers():
        buffer = io.StringIO()
        manager.canvas.figure.savefig(buffer, format="svg", bbox_inches="tight")
        proto.send(type="image", format="svg", data=buffer.getvalue(), source="matplotlib")
    Gcf.destroy_all()


def show(*args, **kwargs):
    _emit_all()


proto.on_flush(_emit_all)
