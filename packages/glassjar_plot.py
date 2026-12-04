"""A matplotlib backend for a terminal that draws images: plt.show() prints each figure
as a PNG in iTerm2's inline image sequence, which xterm.js and several terminals understand.
An animation plays in place, each frame drawn over the last, and plt.show() returns when
it ends.

Chosen with MPLBACKEND=module://glassjar_plot.
"""
import base64
import io
import shutil
import sys
import time

from matplotlib._pylab_helpers import Gcf
from matplotlib.backend_bases import FigureManagerBase, TimerBase, _Backend
from matplotlib.backends.backend_agg import FigureCanvasAgg
from PIL import Image

# A terminal's cell is about this much wider than tall.
CELL_ASPECT = 0.42


class Timer(TimerBase):
    """What an animation asks for its next frame with; plt.show() runs the ones started."""

    running = []

    def _timer_start(self):
        self.due = time.monotonic() + self.interval / 1000
        if self not in Timer.running:
            Timer.running.append(self)

    def _timer_stop(self):
        if self in Timer.running:
            Timer.running.remove(self)


class FigureCanvas(FigureCanvasAgg):
    _timer_cls = Timer
    changed = False

    def draw_idle(self, *args, **kwargs):
        # An animation asks for this after each frame; plt.show() then draws and prints it.
        self.changed = True

    def print_inline(self, size="", compress_level=6):
        """Prints the figure as it was last drawn."""
        self.changed = False
        png = io.BytesIO()
        Image.frombuffer("RGBA", self.get_width_height(physical=True), self.buffer_rgba()).save(
            png, "png", compress_level=compress_level
        )
        data = base64.b64encode(png.getvalue()).decode()
        sys.stdout.write(f"\033]1337;File=inline=1;{size}size={png.tell()}:{data}\a")
        sys.stdout.flush()


class FigureManager(FigureManagerBase):
    def show(self):
        self.canvas.draw()
        self.canvas.print_inline()
        sys.stdout.write("\n")


def play(canvases):
    """Runs the started timers until none is left, printing each new frame over the last."""
    columns, lines = shutil.get_terminal_size()
    width, height = canvases[0].get_width_height()
    # The frame has to fit on the screen: one that scrolled it could not be drawn over.
    rows = max(1, min(lines - 1, int(columns * CELL_ASPECT * height / width)))
    # Makes room, then remembers where the frame starts.
    sys.stdout.write("\n" * rows + f"\033[{rows}A\0337")
    while Timer.running:
        timer = min(Timer.running, key=lambda timer: timer.due)
        while (wait := timer.due - time.monotonic()) > 0:
            time.sleep(wait)
        for step, *_ in timer.callbacks:
            # An animation repeats until its window is closed; here it plays once.
            if hasattr(getattr(step, "__self__", None), "_repeat"):
                step.__self__._repeat = False
        timer._on_timer()
        if timer in Timer.running:
            timer.due = time.monotonic() + timer.interval / 1000
        for canvas in canvases:
            if canvas.changed:
                canvas.draw()
                sys.stdout.write("\0338")
                canvas.print_inline(f"height={rows};", compress_level=1)
    sys.stdout.write("\n")


@_Backend.export
class _BackendTerminal(_Backend):
    FigureCanvas = FigureCanvas
    FigureManager = FigureManager

    @classmethod
    def show(cls, *args, **kwargs):
        managers = Gcf.get_all_fig_managers()
        for manager in managers:
            # Drawing a figure starts its animation.
            manager.canvas.draw()
        if Timer.running:
            play([manager.canvas for manager in managers])
        else:
            for manager in managers:
                manager.canvas.print_inline()
                sys.stdout.write("\n")
        # A shown figure is done, as when its window is closed.
        Gcf.destroy_all()
