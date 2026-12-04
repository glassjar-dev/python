"""kiwisolver defines methods that take no arguments, and getters, with one parameter, and
casts them to the two-parameter type Python calls them through. WebAssembly traps on a call
through the wrong type, so this gives each the second parameter."""
import pathlib, re, sys
for file in pathlib.Path(sys.argv[1]).glob("*.cpp"):
    text = file.read_text()
    names = re.findall(r"\(\s*PyCFunction\s*\)\s*(\w+),\s*METH_NOARGS", text) + re.findall(r"\(\s*getter\s*\)\s*(\w+)", text)
    for name in names:
        text, count = re.subn(rf"^({name}\(\s*\w+\s*\*\s*\w+)\s*\)", r"\1, void* )", text, flags=re.M)
        assert count == 1, (file, name)
    file.write_text(text)
