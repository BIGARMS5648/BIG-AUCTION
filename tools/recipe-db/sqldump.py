"""Reads tables out of a MySQL dump (as written by mysqldump) without a database."""
import re

_CREATE = re.compile(r"CREATE TABLE `(\w+)` \((.*?)\n\)", re.S)
_COLUMN = re.compile(r"^\s*`(\w+)`", re.M)


def _values(text, start):
    """Yield tuples from `VALUES (...),(...);` starting at `start`."""
    i, n = start, len(text)
    while i < n:
        while i < n and text[i] in " ,\n\r\t":
            i += 1
        if i >= n or text[i] == ";":
            return
        assert text[i] == "(", text[i:i + 40]
        i += 1
        row, field, quoted = [], [], False
        while True:
            ch = text[i]
            if quoted:
                if ch == "\\":
                    nxt = text[i + 1]
                    field.append({"n": "\n", "r": "\r", "t": "\t", "0": "\0"}.get(nxt, nxt))
                    i += 2
                    continue
                if ch == "'":
                    if text[i + 1] == "'":
                        field.append("'")
                        i += 2
                        continue
                    quoted = False
                    i += 1
                    continue
                field.append(ch)
                i += 1
                continue
            if ch == "'":
                quoted = True
                field = ["\x01"]  # marks a string
                i += 1
                continue
            if ch in ",)":
                raw = "".join(field)
                if raw.startswith("\x01"):
                    row.append(raw[1:])
                else:
                    raw = raw.strip()
                    if raw.upper() == "NULL":
                        row.append(None)
                    else:
                        try:
                            row.append(int(raw))
                        except ValueError:
                            row.append(float(raw))
                field = []
                i += 1
                if ch == ")":
                    yield row
                    break
                continue
            field.append(ch)
            i += 1


def load(path, tables):
    text = open(path, encoding="utf-8", errors="replace").read()
    columns = {}
    for match in _CREATE.finditer(text):
        if match.group(1) in tables:
            columns[match.group(1)] = _COLUMN.findall(match.group(2))
    out = {name: [] for name in tables}
    for match in re.finditer(r"INSERT INTO `(\w+)`(?: \([^)]*\))? VALUES", text):
        name = match.group(1)
        if name not in tables:
            continue
        cols = columns[name]
        for row in _values(text, match.end()):
            out[name].append(dict(zip(cols, row)))
    return out
