# tests/test_tutorial_snippets.py — the tutorial's code stays real code.
#
# Every ```scheme block in docs/tutorial/*.md is read with the game's own
# reader, so a snippet that no longer parses (a dropped paren, a fence left
# open, a half-deleted form) fails here instead of surprising a reader. A
# second fence catches drift by name: a retired identifier reappearing in a
# snippet means the chapter is describing code the game no longer has.
#
# The blocks are excerpts, not whole files — they are allowed to say `...`,
# to name locals, and to show one form of a function. What they are not
# allowed to do is stop being Scheme, or name something that is gone.

import re
from pathlib import Path

import pytest

from shslisp.reader import read_all

ROOT = Path(__file__).resolve().parent.parent
TUTORIAL = ROOT / "docs" / "tutorial"
#: Docs outside the tutorial whose ```scheme fences are fenced the same way.
DOCS = (ROOT / "docs" / "design-patterns.md",)

#: Names the game used to have and no longer does (the renames of decision
#: 006, the variant refactors, the AI search's rewrite). A snippet that
#: mentions one is stale even if it still parses.
RETIRED = (
    # the screen/state globals before their renames
    "*screen*", "*st*", "*duel*", "*persona*", "*leash*", "*lock-count*",
    "*r-lock-count*", "*r-throttle*", "*r-pace*", "*ai*", "*dirty*",
    "*menu*", "*campaign*", "*challenge*",
    # the phase questions before they took a game
    "phase-playing?", "phase-over?", "phase-won?", "phase-paused?",
    "phase-title?", "phase-live?",
    # the landing probes before the `/from-heights` rename
    "landing-y-at", "landing-row/hts", "landing-y/hts", "ghost-cells/hts",
    # the rules functions before their renames
    "check-victory", "fall-n", "fresh-game", "config-mode-tag",
    "new-holes", "completed-rows",
    # the AI search before the stepper rewrite
    "*best-per-frame*", "*search-bx*", "*search-brot*", "*search-best*",
    "*search-i*", "*search-p2-j*", "*search-dead*", "*search-elite*",
    "steer-to!", "ai-drop!", "kill-plan!", "best-1ply-score",
    "pick-candidates!", "price-futures!", "score-sweep!", "search-reset!",
    "*plan-slam?*", "*fast-dead*",
    # the per-side effects before the side rails
    "*clear-beam-ms*", "*clear-beam-rows*", "*garbage-l-ms*",
    "*drop-trail-l-cells*", "*lock-flash-l-ms*", "*last-drawn-l-cells*",
)


def _scheme_blocks():
    """Every ```scheme fence in the tutorial and the fenced docs, with file and line."""
    blocks = []
    paths = sorted(TUTORIAL.glob("*.md")) + [p for p in DOCS if p.exists()]
    for path in paths:
        text = path.read_text(encoding="utf-8")
        for match in re.finditer(r"```scheme\n(.*?)```", text, re.S):
            line = text[: match.start()].count("\n") + 1
            blocks.append((path.name, line, match.group(1)))
    return blocks


BLOCKS = _scheme_blocks()


def test_the_tutorial_has_scheme_blocks():
    """The extractor found the chapters — a moved directory is loud."""
    assert len(BLOCKS) > 100, f"only {len(BLOCKS)} scheme blocks found"


def test_the_fenced_docs_have_scheme_blocks():
    """The design-patterns doc is fenced too — a missing file is loud."""
    names = {name for name, _, _ in BLOCKS}
    for doc in DOCS:
        assert doc.name in names, f"{doc.name} has no scheme blocks (or is missing)"


@pytest.mark.parametrize("name,line,source", BLOCKS, ids=[f"{n}:{l}" for n, l, _ in BLOCKS])
def test_snippet_parses(name, line, source):
    """A snippet is Scheme the game's own reader accepts."""
    read_all(source)  # raises LispSyntaxError on a dropped paren / open fence


def test_no_snippet_names_a_retired_identifier():
    """The tutorial describes the code the game has, not the code it had."""
    stale = []
    for name, line, source in BLOCKS:
        for word in RETIRED:
            pattern = r"(?<![\w?!*/<>=+-])" + re.escape(word) + r"(?![\w?!*/<>=+-])"
            if re.search(pattern, source):
                stale.append(f"{name}:{line} names {word}")
    assert not stale, "stale tutorial snippets:\n  " + "\n  ".join(stale)
