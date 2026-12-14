"""Backend matplotlib des notebooks : les figures s'affichent sous la cellule (PNG).

Activé par MPLBACKEND=module://bc_kernel_mpl dans le noyau (bc_kernel.py).
plt.show() envoie les figures ; celles encore ouvertes en fin de cellule aussi.
"""
from matplotlib.backend_bases import FigureManagerBase
from matplotlib.backends.backend_agg import FigureCanvasAgg

FigureCanvas = FigureCanvasAgg
FigureManager = FigureManagerBase


def show(*args, **kwargs):
    import bc_kernel_io  # module créé par bc_kernel.py
    bc_kernel_io.emit_figures()
