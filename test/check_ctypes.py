import ctypes, sys
from ctypes import CDLL, CFUNCTYPE, POINTER, Structure, byref, c_char_p, c_double, c_int, c_longlong, c_size_t, c_void_p, create_string_buffer, sizeof

libc = CDLL(None)
libc.strlen.restype = c_size_t; libc.strlen.argtypes = [c_char_p]
print("strlen", libc.strlen(b"glassjar"))
libc.atof.restype = c_double; libc.atof.argtypes = [c_char_p]
print("atof", libc.atof(b"2.5"))
libc.llabs.restype = c_longlong; libc.llabs.argtypes = [c_longlong]
print("llabs", libc.llabs(-(1 << 40)))

buffer = create_string_buffer(64)
libc.snprintf.argtypes = [ctypes.c_char_p, c_size_t, c_char_p]
print("snprintf", libc.snprintf(buffer, 64, b"%d %s %.2f", c_int(7), b"seven", c_double(7.25)), buffer.value)

# A Python function called back from C: qsort with a comparison written in Python.
compare = CFUNCTYPE(c_int, POINTER(c_int), POINTER(c_int))(lambda a, b: a[0] - b[0])
numbers = (c_int * 6)(5, 3, 9, 1, 4, 1)
libc.qsort.argtypes = [c_void_p, c_size_t, c_size_t, c_void_p]; libc.qsort.restype = None
libc.qsort(numbers, 6, sizeof(c_int), compare)
print("qsort", list(numbers))

class Div(Structure):
    _fields_ = [("quot", c_int), ("rem", c_int)]
libc.div.restype = Div; libc.div.argtypes = [c_int, c_int]
d = libc.div(17, 5); print("div", d.quot, d.rem)

# The C API of the interpreter itself.
api = ctypes.pythonapi
api.PyLong_FromLong.restype = ctypes.py_object; api.PyLong_FromLong.argtypes = [ctypes.c_long]
print("pythonapi", api.PyLong_FromLong(41) + 1, ctypes.sizeof(ctypes.c_void_p), sys.platform)
x = c_int(5); ctypes.memmove(byref(x), byref(c_int(99)), 4); print("memmove", x.value, ctypes.string_at(b"abc", 2))
