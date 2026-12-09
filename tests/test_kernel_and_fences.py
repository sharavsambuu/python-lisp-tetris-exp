"""Kernel parity + seam fences (fast loop, no subprocess).

The Python AI kernel and the Scheme planner are two implementations of
one scoring contract; these tests pin their agreement, the kernel's
hold gate, and the cross-language fences that keep the fake host, the
real host, the sound vocabulary, and the locale table from drifting
apart silently.
"""

import os
import re
from pathlib import Path

os.environ.setdefault("SDL_VIDEODRIVER", "dummy")
os.environ.setdefault("SDL_AUDIODRIVER", "dummy")

import pytest
from shslisp import load_lisp, make_env, run

from host import ai_kernel
from host.ai_kernel import host_best_placement

ROOT = Path(__file__).resolve().parent.parent
SCHEME = ROOT / "scheme"

WS6 = (1.0, 5.0, 1.0, 1.0, 2.0, 0.0)


def _empty_board():
    return [[False] * 10 for _ in range(20)]


def _board_with_well(well_col=4, height=4):
    grid = _empty_board()
    for x in range(10):
        if x == well_col:
            continue
        for y in range(20 - height, 20):
            grid[y][x] = True
    return grid


def _scheme_plan_env():
    env = make_env(search_paths=[SCHEME])
    for rel in ("domain/geometry.scm", "domain/board.scm", "domain/plan.scm"):
        load_lisp(env, SCHEME / rel)
    run("(import (tetris plan) (tetris geometry))", env=env)
    return env


def test_kernel_scoring_matches_scheme_placement_score():
    """Every fitted placement scores identically in both implementations.

    The heights profile has a well (col 3 at depth 2 under both
    neighbours) and the board buries a hole — the two terms where the
    kernel once diverged (triangular wells) or could drift again.
    """
    heights = [3, 3, 5, 2, 4, 4, 1, 2, 2, 3]
    grid = _empty_board()
    for x, h in enumerate(heights):
        for y in range(20 - h, 20):
            grid[y][x] = True
    grid[15][5] = False  # a buried hole under the surface at x=5

    env = _scheme_plan_env()
    ws_literal = " ".join(repr(float(w)) for w in WS6)
    heights_literal = "(vector " + " ".join(str(h) for h in heights) + ")"

    cands = ai_kernel._sweep_1ply(grid, heights, "t", 0, WS6)
    assert cands, "fixture board should fit the T somewhere"
    for score, x, rot, ly in cands:
        scheme_score = run(
            f"(placement-score (weights {ws_literal}) {heights_literal} "
            f"(piece-cells 't {rot}) {x} {ly} 20)",
            env=env,
        )
        assert float(scheme_score) == pytest.approx(score, abs=1e-9), (
            f"x={x} rot={rot} ly={ly}: kernel {score} != scheme {scheme_score}"
        )


def test_kernel_hold_fires_only_past_the_gate():
    """Hold: cur scores under 0.5 and the sampled alt (x in 2,5,7) wins by >1.5."""
    grid = _board_with_well(well_col=4)
    # Cur is the O (best flat score is deeply negative beside the well);
    # the I at sampled x=2 fills the well col 4 and clears four rows.
    res = host_best_placement(grid, "o", 0, "i", False, True, WS6, 0)
    assert res == [0, 0, True]


def test_kernel_no_hold_when_cur_piece_is_strong():
    """The same well with roles swapped: the I fills it for 12 points —
    at or above the 0.5 gate, so no hold is even probed."""
    grid = _board_with_well(well_col=4)
    res = host_best_placement(grid, "i", 0, "o", False, True, WS6, 0)
    assert res is not False and res[2] is False
    assert res[:2] == [2, 1]


def test_kernel_no_placement_returns_false():
    grid = [[True] * 10 for _ in range(20)]
    assert host_best_placement(grid, "t", 0, "o", False, False, WS6, 0) is False


def test_kernel_five_dial_weights_read_roof_zero():
    grid = _empty_board()
    five = host_best_placement(grid, "t", 0, "o", False, False, WS6[:5], 0)
    six = host_best_placement(grid, "t", 0, "o", False, False, WS6, 0)
    assert five == six


def test_kernel_budget_caps_lookahead_candidates():
    """A budget of 1 prices at most one future; the call still answers."""
    grid = _empty_board()
    res = host_best_placement(grid, "t", 0, "o", False, False, WS6, 2, budget=1)
    assert res is not False and len(res) == 3


# --------------------------------------------------------------------- ;;
#  Seam fences                                                            ;;
# --------------------------------------------------------------------- ;;


def test_real_host_text_width_uses_the_bundled_font():
    """The fake host's length*size/2 is a stand-in; the real painter's
    measure must at least be positive, deterministic (cached), and
    monotone in size — for Mongolian text too, not just Latin."""
    from host.pygame_host import PygameHost

    host = PygameHost(headless=True)
    for text in ("Монгол хэл", "CHOOSE YOUR OPPONENT", "RETURN: ТУЛАЛДАХ"):
        w20 = host.text_width(text, 20)
        assert w20 > 0
        assert host.text_width(text, 20) == w20  # cached, deterministic
        assert host.text_width(text, 40) >= w20


def test_primitive_names_match_between_real_and_fake_host():
    """The fake defines every primitive the real host publishes, minus
    the one deliberate exception (host-best-placement — the Scheme
    search stays the suites' planner)."""
    from host.pygame_host import PygameHost

    real = {name for name, _ in PygameHost(headless=True).primitives()}
    fake_text = (ROOT / "tests" / "scm" / "fake-host.scm").read_text(encoding="utf-8")
    fake = set(re.findall(r"\(define \(([a-zA-Z0-9?!-]+)", fake_text))
    assert real - fake == {"host-best-placement"}


def test_fake_das_cadence_matches_the_real_pump():
    """DAS/ARR are tuned by feel in two languages; fence the pair."""
    from host.pygame_host import REPEAT_DELAY_MS, REPEAT_INTERVAL_MS

    fake_text = (ROOT / "tests" / "scm" / "fake-host.scm").read_text(encoding="utf-8")
    das = re.search(r"\(define \*host-das\* (\d+)\)", fake_text)
    arr = re.search(r"\(define \*host-arr\* (\d+)\)", fake_text)
    assert das and arr, "fake-host DAS constants not found"
    assert int(das.group(1)) == REPEAT_DELAY_MS
    assert int(arr.group(1)) == REPEAT_INTERVAL_MS


def test_every_sfx_literal_is_in_the_sound_vocabulary():
    """An unknown sfx name is dropped by the host (with a warning);
    this fence makes the typo a red test instead of a silent hole."""
    from host.pygame_host import BEEP_SPECS

    used = set()
    for path in SCHEME.rglob("*.scm"):
        used |= set(re.findall(r'\(sfx! "([^"]+)"\)', path.read_text(encoding="utf-8")))
    assert used, "no sfx! literals found — the fence is looking at the wrong tree"
    assert used <= set(BEEP_SPECS), f"unknown sfx names: {sorted(used - set(BEEP_SPECS))}"


def test_every_strict_tr_key_has_a_locale_row():
    """`(tr 'key)` must resolve in both columns' row set (the English
    slot is never #f; a #f Mongolian slot is the documented partial-
    translation state and falls back). `(tr-or ...)` keys may be
    absent by design and are not fenced. Dynamically built keys
    (mode-*, campaign-*) bypass this fence — their rows are pinned by
    the suites that display them."""
    locale_text = (SCHEME / "content" / "locale.scm").read_text(encoding="utf-8")
    row_re = re.compile(
        r"^\s*\(([\w-]+)\s+(\#f|\"(?:[^\"\\]|\\.)*\")\s+(\#f|\"(?:[^\"\\]|\\.)*\")\)",
        re.MULTILINE,
    )
    rows = {m.group(1): (m.group(2), m.group(3)) for m in row_re.finditer(locale_text)}
    assert len(rows) > 50, "locale rows not parsed — the table shape moved"

    used = set()
    for path in SCHEME.rglob("*.scm"):
        if path.name == "locale.scm":
            continue
        used |= set(re.findall(r"\(tr\s+'([\w-]+)\)", path.read_text(encoding="utf-8")))
    assert used, "no tr usages found — the fence is looking at the wrong tree"
    missing = used - set(rows)
    assert not missing, f"tr keys without a locale row: {sorted(missing)}"
    english_missing = [k for k in used if rows[k][0] == "#f"]
    assert not english_missing, f"tr keys with no English text: {english_missing}"
