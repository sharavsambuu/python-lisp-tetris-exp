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
    for rel in ("core/contract.scm", "domain/geometry.scm", "domain/board.scm", "domain/plan.scm"):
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


def test_kernel_weights_tuple_reads_sequence_and_record():
    """Production passes a six-element list; a shslisp Record carries its
    dials as a positional ``fields`` list (the old dict branch raised)."""
    class FakeRecord:
        def __init__(self, fields):
            self.fields = fields

    ws = (1.0, 5.0, 1.0, 1.0, 2.0, 0.0)
    assert ai_kernel._weights_tuple(list(ws)) == ws
    assert ai_kernel._weights_tuple(FakeRecord(list(ws))) == ws
    assert ai_kernel._weights_tuple(FakeRecord(list(ws[:5]))) == ws
    grid = _board_with_well(well_col=4)
    assert host_best_placement(grid, "o", 0, "i", False, True,
                               FakeRecord(list(ws)), 0) == [0, 0, True]


def test_kernel_budget_zero_prices_no_futures(monkeypatch):
    """A budget of 0 is a real cap: the lookahead prices nothing, and the
    answer is the 1-ply best. `max(1, budget)` used to price one future at
    budget 0 — harmless to the answer (the first candidate keeps its own
    slot) but a wasted future on every call."""
    grid = _board_with_well(well_col=4)
    calls = {"n": 0}
    real = ai_kernel._raised_profile

    def counting(heights, shape, x, ly):
        calls["n"] += 1
        return real(heights, shape, x, ly)

    monkeypatch.setattr(ai_kernel, "_raised_profile", counting)

    one_ply = host_best_placement(grid, "t", 0, "o", False, False, WS6, 0)
    calls["n"] = 0
    zero = host_best_placement(grid, "t", 0, "o", False, False, WS6, 2, budget=0)
    sweep_only = calls["n"]
    assert zero == one_ply

    calls["n"] = 0
    host_best_placement(grid, "t", 0, "o", False, False, WS6, 2, budget=1)
    assert calls["n"] > sweep_only, "a budget of 1 must price a future"


def test_kernel_landing_refuses_a_pocket_under_an_overhang():
    """A piece standing in a pocket under an overhang: the column profile
    puts the landing on top of the overhang (above the piece), so the
    kernel refuses it — the Scheme `landing-row/from-heights` answers #f there."""
    grid = _cavity_board()
    heights = ai_kernel._column_heights(grid)
    assert heights[4] == 13 and heights[5] == 13
    o_shape = ai_kernel._ROTATIONS["o"][0]
    assert ai_kernel._shape_fits_at(grid, o_shape, 4, 8)
    assert ai_kernel._landing_row_hts(o_shape, 4, 8, heights) == -1
    # The sweep at oy=8 skips the pocket placement; at oy=0 it rests on
    # top of the overhang (row 5) — the same answer Scheme gives.
    at_pocket = ai_kernel._sweep_1ply(grid, heights, "o", 8, WS6)
    assert (4, 0) not in {(x, rot) for _, x, rot, _ in at_pocket}
    at_spawn = ai_kernel._sweep_1ply(grid, heights, "o", 0, WS6)
    assert any(x == 4 and rot == 0 and ly == 5 for _, x, rot, ly in at_spawn)


def _jagged_board():
    heights = [3, 3, 5, 2, 4, 4, 1, 2, 2, 3]
    grid = _empty_board()
    for x, h in enumerate(heights):
        for y in range(20 - h, 20):
            grid[y][x] = True
    grid[15][5] = False  # a buried hole under the surface at x=5
    return grid


def _cavity_board():
    grid = _empty_board()
    for y in (7, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19):
        grid[y][4] = True
        grid[y][5] = True
    return grid


def _cheese_board():
    grid = _empty_board()
    for y in (18, 19):
        for x in range(10):
            grid[y][x] = True
    grid[18][4] = False
    grid[19][7] = False
    return grid


def _scheme_board_literal(grid):
    rows = ["(vector " + " ".join("'i" if c else "#f" for c in row) + ")"
            for row in grid]
    return "(vector " + " ".join(rows) + ")"


def _scheme_rules_env(include_ai=False):
    env = make_env(search_paths=[SCHEME])
    for rel in (
        "core/rop.scm", "core/contract.scm",
        "domain/geometry.scm",
        "domain/board.scm",
        "domain/bag.scm",
        "domain/modes.scm",
        "domain/game.scm",
        "domain/plan.scm",
        "domain/telemetry.scm",
        "domain/director.scm",
        "rules/commands.scm",
        "rules/kicks.scm",
        "rules/scoring.scm",
        "policies/gravity.scm",
        "rules/pipeline.scm",
        "versus/duel.scm",
        "content/campaign.scm",
        "content/roster.scm",
        "content/locale.scm",
    ):
        load_lisp(env, SCHEME / rel)
    if include_ai:
        load_lisp(env, SCHEME / "conductor" / "ai.scm")
    run("(import (tetris result) (tetris geometry) (tetris board) (tetris game)"
        " (tetris modes) (tetris rules) (tetris plan))", env=env)
    return env


def test_kernel_parity_sweep_all_pieces_rotations_boards():
    """All seven pieces × four rotations over five boards: every fitted
    placement agrees in both implementations (landing row and score), and
    both refuse the same placements. The cavity's pocket is the case that
    used to disagree: the kernel refused it, Scheme answered a row above
    the piece."""
    env = _scheme_rules_env()
    ws_literal = " ".join(repr(float(w)) for w in WS6)
    run(f"(define ws (weights {ws_literal}))", env=env)
    run("""
(define (sweep name oy)
  (let loop ((rot 0) (acc '()))
    (if (>= rot 4)
        (reverse acc)
        (loop (+ rot 1)
              (append (reverse
                       (let xl ((x 0) (xs '()))
                         (if (>= x 10)
                             xs
                             (let* ((shape (piece-cells name rot))
                                    (ly (if (shape-fits-at? b shape x oy)
                                            (landing-row/from-heights shape x oy hts rows: 20)
                                            #f)))
                               (xl (+ x 1)
                                   (if ly
                                       (cons (list x rot ly
                                                   (placement-score ws hts shape x ly 20))
                                             xs)
                                       xs))))))
                      acc)))))
""", env=env)
    boards = {
        "empty": _empty_board(),
        "well": _board_with_well(),
        "jagged": _jagged_board(),
        "cavity": _cavity_board(),
        "cheese": _cheese_board(),
    }
    for bname, grid in boards.items():
        heights = ai_kernel._column_heights(grid)
        run(f"(define b {_scheme_board_literal(grid)})", env=env)
        run("(define hts (vector " + " ".join(str(h) for h in heights) + "))", env=env)
        for name in ai_kernel._ROTATIONS:
            for oy in ((0, 8) if bname == "cavity" else (0,)):
                scheme = run(f"(sweep '{name} {oy})", env=env)
                kernel = ai_kernel._sweep_1ply(grid, heights, name, oy, WS6)
                got = {(int(x), int(rot)): (int(ly), float(sc))
                       for sc, x, rot, ly in kernel}
                want = {(int(x), int(rot)): (int(ly), float(sc))
                        for x, rot, ly, sc in scheme}
                assert set(got) == set(want), (
                    f"{bname}/{name}/oy={oy}: placements differ — "
                    f"kernel-only {sorted(set(got) - set(want))}, "
                    f"scheme-only {sorted(set(want) - set(got))}")
                for key, (kly, ksc) in got.items():
                    sly, ssc = want[key]
                    assert kly == sly, (
                        f"{bname}/{name}/{key}: landing {kly} != {sly}")
                    assert ksc == pytest.approx(ssc, abs=1e-9), (
                        f"{bname}/{name}/{key}: score {ksc} != {ssc}")


def test_hold_probe_parity_between_kernel_and_scheme():
    """The hold gate's two numbers — the current piece's best sampled score
    and the alternate's — agree between the kernel's `_sweep_1ply` (xs =
    2, 5, 7) and Scheme's `best-one-ply-score` on the same board."""
    grid = _board_with_well(well_col=4)
    heights = ai_kernel._column_heights(grid)
    env = _scheme_rules_env(include_ai=True)
    ws_literal = " ".join(repr(float(w)) for w in WS6)
    run(f"(define b {_scheme_board_literal(grid)})", env=env)
    run("(define hts (vector " + " ".join(str(h) for h in heights) + "))", env=env)
    run(f"(define ws (weights {ws_literal}))", env=env)
    for name in ("o", "i", "t"):
        kernel = ai_kernel._sweep_1ply(grid, heights, name, 0, WS6, xs=(2, 5, 7))
        scheme_best = run(f"(best-one-ply-score b hts 20 '{name} ws)", env=env)
        if not kernel:
            assert scheme_best is False
        else:
            assert float(scheme_best) == pytest.approx(
                max(item[0] for item in kernel), abs=1e-9)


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
