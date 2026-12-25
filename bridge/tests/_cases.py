"""Review R1/R2 (Antigravity #4) · stdlib-only test cases for function-style tests.

`bridge/tests` runs with `python3 -m unittest discover -s bridge/tests` (no pytest on the Mac's python3). A module
writes its tests as `check_<name>(tmp_path, monkeypatch, <fixture>…)` functions and its fixtures as
`fixture_<name>(…)`, then ends with `Test<Name> = cases(globals())`; each check becomes a `unittest.TestCase`
method with a fresh temporary folder (a `pathlib.Path`), a monkeypatch that is undone after the test, and every
fixture it names (resolved by parameter name, once per test).
"""
import contextlib
import inspect
import os
import pathlib
import tempfile
import unittest

_MISSING = object()


class MonkeyPatch:
    def __init__(self):
        self._undo = []

    def setattr(self, obj, name, value, raising=True):
        old = getattr(obj, name, _MISSING)
        if old is _MISSING and raising:
            raise AttributeError(name)
        self._undo.append(lambda: delattr(obj, name) if old is _MISSING else setattr(obj, name, old))
        setattr(obj, name, value)

    def setenv(self, name, value):
        old = os.environ.get(name)
        self._undo.append(lambda: os.environ.pop(name, None) if old is None else os.environ.__setitem__(name, old))
        os.environ[name] = str(value)

    def delenv(self, name, raising=True):
        if name not in os.environ:
            if raising:
                raise KeyError(name)
            return
        old = os.environ[name]
        self._undo.append(lambda: os.environ.__setitem__(name, old))
        del os.environ[name]

    def undo(self):
        while self._undo:
            self._undo.pop()()


@contextlib.contextmanager
def raises(exc):
    try:
        yield
    except exc:
        return
    raise AssertionError("%s was not raised" % exc.__name__)


def cases(ns, autouse=()):
    """A TestCase class with one test per `check_*` function in the module namespace `ns`."""
    def make(fn):
        def test(self):
            tmp = tempfile.TemporaryDirectory()
            self.addCleanup(tmp.cleanup)
            mp = MonkeyPatch()
            self.addCleanup(mp.undo)
            got = {"tmp_path": pathlib.Path(tmp.name), "monkeypatch": mp}

            def call(f):
                args = []
                for p in inspect.signature(f).parameters:
                    if p not in got:
                        got[p] = call(ns["fixture_" + p])
                    args.append(got[p])
                return f(*args)
            for a in autouse:
                got[a] = call(ns["fixture_" + a])
            call(fn)
        test.__doc__ = fn.__doc__
        return test

    body = {"test_" + n[len("check_"):]: make(f) for n, f in list(ns.items()) if n.startswith("check_") and callable(f)}
    return type("Cases", (unittest.TestCase,), body)
