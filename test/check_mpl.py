import io, struct
import matplotlib
matplotlib.use("agg")
import matplotlib.pyplot as plt
import numpy as np

x = np.linspace(0, 2 * np.pi, 200)
figure, axes = plt.subplots()
axes.plot(x, np.sin(x), label="sin")
axes.contour(np.outer(np.sin(x[:50]), np.cos(x[:50])))
axes.set_title("glassjar"); axes.legend()
png = io.BytesIO(); figure.savefig(png, format="png")
data = png.getvalue()
print(matplotlib.__version__, data[:8], struct.unpack(">II", data[16:24]), len(data) > 10_000)

# The same figure read back with pillow: mostly white, with something drawn on it.
from PIL import Image
image = Image.open(io.BytesIO(data)); pixels = np.asarray(image)[..., :3]
print(image.size, image.mode, bool((pixels < 250).any()), bool((pixels == 255).all(axis=-1).mean() > 0.5))

# A C++ exception, thrown and caught inside an extension module, becomes a Python one.
import contourpy
try:
    contourpy.contour_generator(z=np.zeros((3, 4)), x=np.zeros((2, 2)), y=np.zeros((3, 4)))
except TypeError as error:
    print("TypeError:", error)
import kiwisolver
v = kiwisolver.Variable("v"); solver = kiwisolver.Solver()
solver.addConstraint(v >= 3); solver.addConstraint(v <= 5); solver.updateVariables()
try:
    solver.addConstraint(v >= 9)
except kiwisolver.UnsatisfiableConstraint:
    print("kiwisolver", 3 <= v.value() <= 5, "UnsatisfiableConstraint")

# The terminal backend: plt.show() prints the figure as an inline image.
import contextlib
plt.close("all"); plt.switch_backend("module://glassjar_plot")
plt.plot([1, 2, 3])
shown = io.StringIO()
with contextlib.redirect_stdout(shown):
    plt.show()
shown = shown.getvalue()
print(shown[:26].encode(), shown.endswith("\a\n"), len(shown) > 5_000, plt.get_fignums())
