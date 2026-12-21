# tests/test_export_scan.py — the export lists are a contract with the rest of the tree.
#
# Every `(export ...)` name of every `(define-library ...)` must be referenced
# somewhere outside its defining file: another Scheme file, a Scheme test
# suite, or a Python test that runs Scheme code. The scan is a token scan
# (comments and strings stripped), so it is conservative: a local variable
# that happens to share an export's name counts as a use. It still catches an
# export that nothing uses at all — the "0 unused exports" claim, checked
# rather than remembered (docs/risks.md R-11).

import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCHEME = ROOT / "scheme"
TESTS = ROOT / "tests"

# A name is a token: not glued to another identifier character on either side.
_BEFORE = r"(?<![\w!?*/<>=+-])"
_AFTER = r"(?![\w!?*/<>=+-])"


def _strip_comments_and_strings(text):
    """The text with `;` comments and `"..."` strings blanked out."""
    out = []
    i = 0
    n = len(text)
    while i < n:
        c = text[i]
        if c == ";":
            while i < n and text[i] != "\n":
                i += 1
            continue
        if c == '"':
            i += 1
            while i < n and text[i] != '"':
                if text[i] == "\\":
                    i += 1
                i += 1
            i += 1
            out.append(" ")
            continue
        out.append(c)
        i += 1
    return "".join(out)


def _balanced(text, start):
    """The balanced form starting at `start` (a `(`), comments/strings skipped."""
    depth = 0
    k = start
    while k < len(text):
        c = text[k]
        if c == ";":
            while k < len(text) and text[k] != "\n":
                k += 1
            continue
        if c == '"':
            k += 1
            while k < len(text) and text[k] != '"':
                if text[k] == "\\":
                    k += 1
                k += 1
            k += 1
            continue
        if c == "(":
            depth += 1
        elif c == ")":
            depth -= 1
            if depth == 0:
                return text[start:k + 1]
        k += 1
    return text[start:]


def _exported_names(text):
    """The names a library file exports, in order; `[]` for a non-library file."""
    stripped = _strip_comments_and_strings(text)
    start = stripped.find("(define-library")
    if start < 0:
        return []
    form = _balanced(stripped, start)
    match = re.search(r"\(export\b", form)
    if not match:
        return []
    exports = _balanced(form, match.start())[1:-1]
    return [token for token in re.findall(r"[^\s()]+", exports) if token != "export"]


def _used_outside(name, defining, corpus):
    pattern = re.compile(_BEFORE + re.escape(name) + _AFTER)
    return any(pattern.search(text) for path, text in corpus if path != defining)


def test_every_export_is_used_somewhere():
    """No library exports a name that nothing else in the tree references."""
    sources = {path: path.read_text(encoding="utf-8")
               for path in sorted(SCHEME.rglob("*.scm"))}
    corpus = [(path, _strip_comments_and_strings(text))
              for path, text in sources.items()]
    corpus += [(path, path.read_text(encoding="utf-8"))
               for path in sorted((TESTS / "scm").glob("*.scm"))]
    corpus += [(path, path.read_text(encoding="utf-8"))
               for path in sorted(TESTS.glob("*.py"))]

    libraries = 0
    unused = []
    for path, text in sources.items():
        names = _exported_names(text)
        if not names:
            continue
        libraries += 1
        for name in names:
            if not _used_outside(name, path, corpus):
                unused.append(f"{path.relative_to(ROOT)}: {name}")

    assert libraries >= 19, f"the scan found {libraries} libraries — the tree moved"
    assert not unused, "unused exports:\n  " + "\n  ".join(unused)
