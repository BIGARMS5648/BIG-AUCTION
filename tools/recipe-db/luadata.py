"""Reads Lua table literals (`pfDB["units"]["data"] = { ... }`) as data, without running them."""
import re

_TOKEN = re.compile(r"""
    (?P<ws>\s+|--[^\n]*)
  | (?P<str>"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*')
  | (?P<num>-?\d+(?:\.\d+)?(?:[eE][-+]?\d+)?)
  | (?P<name>[A-Za-z_]\w*)
  | (?P<sym>[{}\[\]=,;])
""", re.X)

_ESCAPES = {"n": "\n", "t": "\t", "r": "\r", "\\": "\\", '"': '"', "'": "'"}


def _unquote(text):
    body = text[1:-1]
    return re.sub(r"\\(.)", lambda m: _ESCAPES.get(m.group(1), m.group(1)), body)


def _tokens(text):
    position = 0
    for match in _TOKEN.finditer(text):
        if match.start() != position:
            raise ValueError("unexpected text at %d: %r" % (position, text[position:position + 30]))
        position = match.end()
        kind = match.lastgroup
        if kind == "ws":
            continue
        value = match.group(kind)
        if kind == "str":
            yield ("str", _unquote(value))
        elif kind == "num":
            yield ("num", float(value) if "." in value or "e" in value.lower() else int(value))
        else:
            yield (kind, value)
    if position != len(text):
        raise ValueError("unexpected text at %d" % position)


class _Parser:
    def __init__(self, text):
        self.tokens = list(_tokens(text))
        self.i = 0

    def peek(self):
        return self.tokens[self.i] if self.i < len(self.tokens) else (None, None)

    def take(self, kind=None, value=None):
        token = self.peek()
        if (kind and token[0] != kind) or (value is not None and token[1] != value):
            raise ValueError("expected %s %s, got %r" % (kind, value, token))
        self.i += 1
        return token

    def value(self):
        kind, value = self.peek()
        if kind in ("str", "num"):
            self.i += 1
            return value
        if kind == "name" and value in ("true", "false", "nil"):
            self.i += 1
            return {"true": True, "false": False, "nil": None}[value]
        if kind == "sym" and value == "{":
            return self.table()
        raise ValueError("unexpected %r" % (self.peek(),))

    def table(self):
        self.take("sym", "{")
        result, index = {}, 1
        while self.peek() != ("sym", "}"):
            kind, value = self.peek()
            if kind == "sym" and value == "[":
                self.take()
                key = self.value()
                self.take("sym", "]")
                self.take("sym", "=")
                result[key] = self.value()
            elif kind == "name" and self.tokens[self.i + 1] == ("sym", "="):
                self.take()
                self.take("sym", "=")
                result[value] = self.value()
            else:
                result[index] = self.value()
                index += 1
            if self.peek()[1] in (",", ";"):
                self.take()
        self.take("sym", "}")
        return result

    def assignments(self):
        """`pfDB["a"]["b"] = {...}` statements -> {("a", "b"): table}"""
        out = {}
        while self.i < len(self.tokens):
            self.take("name")
            path = []
            while self.peek() == ("sym", "["):
                self.take()
                path.append(self.value())
                self.take("sym", "]")
            self.take("sym", "=")
            out[tuple(path)] = self.value()
        return out


def load(path):
    return _Parser(open(path, encoding="utf-8").read()).assignments()


def array(table):
    """A Lua array (1..n) as a Python list."""
    return [table[i] for i in range(1, len(table) + 1) if i in table]
