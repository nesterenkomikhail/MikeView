"""Typed interface to MikeView's shared native scanner and treemap."""
import ctypes as ct
from pathlib import Path

HERE = Path(__file__).resolve().parent
_lib = ct.CDLL(str(HERE / "libmikeview.so"))
P, S, I, U, N, L = ct.c_void_p, ct.c_char_p, ct.c_int, ct.c_uint, ct.c_size_t, ct.c_uint64


def bind(name, result, *args):
    func = getattr(_lib, "mv_" + name)
    func.argtypes = args
    func.restype = result
    return func


new = bind("new", P)
free = bind("free", None, P)
scan = bind("scan", I, P, S)
stop = bind("stop", None, P)
files = bind("files", L, P)
dirs = bind("dirs", L, P)
total = bind("total", L, P)
root = bind("root", P, P)
count = bind("count", U, P)
child = bind("child", P, P, U)
parent = bind("parent", P, P)
name = bind("name", S, P)
_path = bind("path", P, P)
_release = bind("release", None, P)
kind = bind("kind", I, P)
size = bind("size", L, P)
skips = bind("skips", N, P)
_skip = bind("skip", S, P, N, ct.POINTER(I), ct.POINTER(I))
color = bind("color", U, U)
render = bind("render", P, P, P, I, I, I, I, I)
rgba = bind("rgba", None, P)
hit = bind("hit", P, P, I, I)
_area = bind("area", P, P, N, ct.POINTER(I))


def path(node):
    address = _path(node)
    if not address:
        raise MemoryError
    try:
        return ct.string_at(address)
    finally:
        _release(address)


def skipped(engine):
    reason, err = I(), I()
    for i in range(skips(engine)):
        raw = _skip(engine, i, ct.byref(reason), ct.byref(err))
        yield raw, reason.value, err.value


def areas(engine):
    box = (I * 4)()
    i = 0
    while True:
        node = _area(engine, i, box)
        if not node:
            return
        yield node, tuple(box)
        i += 1
