import numpy as np
a = np.arange(250_000, dtype=np.float64).reshape(500, 500)
b = a @ a.T
values, _ = np.linalg.eigh(b[:60, :60])
print(float(b[1, 1]), np.sort(np.array([3, 1, 2])).tolist(), round(float(values[-1]) / 1e9, 3))
print(np.fft.fft(np.ones(8)).real.tolist()[:2], np.random.default_rng(1).integers(0, 10, 3).tolist(), np.float128 if hasattr(np, 'float128') else 'no float128', np.finfo(np.longdouble).bits)
print(np.linalg.solve(np.array([[2., 1.], [1., 3.]]), np.array([3., 5.])).tolist(), str(np.array([1.5, 2.25])), np.sin(np.pi / 2))
