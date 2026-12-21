# tests/test_scheme.py — the Scheme suites, headless.
#
# Each suite runs through the DSL with no pygame: the checks themselves
# raise (or the testkit reports), so a clean load *is* the green light.

import os
from pathlib import Path

import pytest

import shslisp.evaluator
from shslisp import load_lisp, make_env, run

# The self-play tests steer whole matches through the one-ply planner — a
# duel is ~35M interpreter steps in one top-level form. In production the
# step budget is a PER-FRAME hang detector (the host's `tick!` resets the
# counter each frame); a test that *is* a long computation in one form asks
# for more. `_load` raises the budget per suite, and the autouse fixture
# below restores it afterwards, so one suite's ceiling can never leak into
# another's.
DEFAULT_BUDGET = 50_000_000

ROOT = Path(__file__).resolve().parent.parent
SCHEME = ROOT / "scheme"
TESTS = ROOT / "tests" / "scm"


@pytest.fixture(autouse=True)
def _restore_step_budget():
    """Snapshot the interpreter's step budget around every test.

    `_load` (and some tests directly) set `shslisp.evaluator.STEPS_BUDGET` —
    a module global shared by every suite in the process. Whatever a test
    raises it to, this puts it back, so a leaked ceiling can never quietly
    loosen another suite's hang detector.
    """
    saved = shslisp.evaluator.STEPS_BUDGET
    yield
    shslisp.evaluator.STEPS_BUDGET = saved


def _load(name, extra_paths=(), budget=DEFAULT_BUDGET):
    shslisp.evaluator.STEPS_BUDGET = budget
    env = make_env(search_paths=[SCHEME, *extra_paths])
    load_lisp(env, TESTS / name)
    assert env is not None


def test_pure_domain():
    """The pure checks: values, invariants, and refusals — no match is played.

    The whole-match simulations (self-play, the persona sweep) live in
    ``self-play-tests.scm``: one planner-driven duel is ~35M interpreter
    steps, so it belongs to the slow loop while this suite stays fast.
    """
    _load("domain-tests.scm", extra_paths=[TESTS])


def test_property_checks():
    """The properties: SRFI 252 `test-property` over SRFI 194 generators.

    A property runs on generated inputs (a seeded source, so a red run
    replays) and the SRFI 64 runner counts the verdicts: the heights form of
    the landing probe agrees with the scan form, a command never mutates the
    value it was handed, the bag deals a permutation every seven draws, the
    pressure probe stays in its documented range — and the game value's
    invariant (`game-invariant?`) holds after every step of a random run of
    commands and clock steps, with the laws the comments state (the bank
    conserves time, garbage rides the world up, the duel's exchange lands the
    net on its loser, a decided duel stays decided).
    """
    _load("property-tests.scm", extra_paths=[TESTS])


@pytest.mark.slow
def test_self_play_matches():
    """Whole matches through the pure planner: no conductor, no host.

    A self-play duel costs ~35M steps measured; the determinism check runs
    two in one form, and each persona's meeting is its own form. 150M gives
    the suite ~2x headroom over its hungriest form.
    """
    _load("self-play-tests.scm", extra_paths=[TESTS], budget=150_000_000)


@pytest.mark.slow
def test_gameplay_behavior():
    """Whole matches through the real conductor loop, against the fake host."""
    _load("gameplay-tests.scm", extra_paths=[TESTS])


def test_ui_behavior():
    """Screens and painter calls, asserted against the fake host's draw log."""
    _load("ui-tests.scm", extra_paths=[TESTS])


@pytest.mark.slow
def test_shell_transitions():
    """Every screen transition, keys through the fake host's event queue."""
    _load("shell-tests.scm", extra_paths=[TESTS])


@pytest.mark.slow
@pytest.mark.skipif(not os.environ.get("SCHEME_RUN_ALL"),
                    reason="run-all re-runs every Scheme suite under one "
                           "env — the slow walk. SCHEME_RUN_ALL=1 to "
                           "include it; the suites themselves run above.")
def test_run_all_orchestrates_every_suite():
    """The Scheme runner loads and guards all four suites in one env.

    `run-all.scm` is the Scheme-side entry point (`shs run
    tests/scm/run-all.scm`); this test proves the orchestration — shared
    env, cached module loads, per-suite guards — holds together, so the
    suites stay runnable with pytest as nothing but the bootstrap that
    raised the step budget. The shared env carries every earlier suite's
    top-level bindings, and the planner-heavy forms pay a little for that,
    so the ceiling here is sized for the whole walk, not one suite.
    """
    _load("run-all.scm", extra_paths=[TESTS], budget=500_000_000)


def test_host_free_modules_name_no_host_primitive():
    """The pure libraries name no host primitive and respect layers.

    A cheap architectural fence, generated from the tree so a new pure
    file cannot escape it by omission: every ``.scm`` under the pure
    directories (core, domain, rules, content, policies, versus) must
    be *host-free* — it may import only (scheme base), the SRFIs, each
    other, and (tetris result), never a painter or a speaker. (Pure
    means host-free, not stateless: content/locale keeps a cache.)
    Layering is fenced the same way: nothing under domain/ imports
    (tetris rules) — the duel lives in versus/ for exactly that reason.
    If someone wires the host into the domain, this goes red.
    """
    import re

    forbidden = (
        "open-window!", "clear-screen!", "draw-rect!", "draw-rects!",
        "draw-frame!", "draw-text!", "text-width", "present!", "tint!",
        "tick!", "poll-events!", "quit-requested?", "sfx!", "quit!",
        "boot-config", "host-best-placement", "read-profile",
        "write-profile!", "held?", "autostart?",
    )
    pure_dirs = ["core", "domain", "rules", "content", "policies", "versus"]
    files = sorted(p for d in pure_dirs for p in (SCHEME / d).rglob("*.scm"))
    assert files, "the fence found no pure modules — the tree moved"
    for path in files:
        rel = path.relative_to(SCHEME)
        text = path.read_text(encoding="utf-8")
        for word in forbidden:
            pattern = r"(?<![\w-])" + re.escape(word) + r"(?![\w-])"
            assert not re.search(pattern, text), f"{rel} names the host: {word}"
        if rel.parts[0] == "domain":
            assert "(tetris rules)" not in text, \
                f"{rel} imports rules — domain sits below rules (versus/ is above)"


def test_partial_variant_match_raises_at_load(monkeypatch):
    """The exhaustiveness lint is on: a partial match with no `else` is a red load.

    shslisp's lint runs at a form's first evaluation; ``tests/conftest.py``
    sets ``SHS_LINT=strict`` (as the CI workflow does), so a ``variant-match``
    over a declared union that omits a tag and has no ``else`` raises
    ``LispSyntaxError`` naming the union and the missing tags. The probe
    declares its own union so it cannot collide with the game's; the lint's
    per-form cache is cleared first because it keys on the form's identity.
    """
    import shslisp.evaluator
    from shslisp.errors import LispSyntaxError

    monkeypatch.setenv("SHS_LINT", "strict")
    shslisp.evaluator._MATCH_LINTED.clear()
    env = make_env(search_paths=[SCHEME])
    code = (
        "(define-variant probe (alpha) (beta))\n"
        "(define (probe-name p) (variant-match p ((alpha) 'alpha)))\n"
        "(probe-name (alpha))"
    )
    with pytest.raises(LispSyntaxError) as excinfo:
        run(code, env=env)
    message = str(excinfo.value)
    assert "probe" in message and "beta" in message


@pytest.mark.slow
def test_painter_keeps_up_with_a_full_board():
    """draw-board! on a full board stays far under the frame budget.

    A regression guard for the `chain`-in-the-inner-loop slowdown: px/py
    once paid ~0.7 ms a call in macro expansion, and a full board's
    repaint burned ~300 ms — a slideshow. Plain arithmetic paints the
    same 200 cells in ~15 ms. The bound sits far above the fixed cost
    and far below the regressed one, so only a real regression trips it.
    """
    import time

    shslisp.evaluator.STEPS_BUDGET = 100_000_000
    env = make_env(search_paths=[SCHEME, TESTS])
    load_lisp(env, TESTS / "bench-view.scm")

    run("(draw-board! *game*)", env)  # warm
    t0 = time.perf_counter()
    for _ in range(5):
        run("(draw-board! *game*)", env)
    per_call_ms = (time.perf_counter() - t0) / 5 * 1000
    assert per_call_ms < 100, (
        f"draw-board! on a full board takes {per_call_ms:.0f} ms — the "
        "painter is burning its budget in the inner loop again")


@pytest.mark.slow
def test_duel_painter_keeps_up_with_two_full_boards():
    """The two-board worst frame — the number that decided stage 5's layout.

    Measured before the layout was committed: one full board through
    per-cell `draw-rect!` crossings cost ~27ms, so two boards were an
    18fps worst case and the batch painter (`draw-rects!`, one seam
    crossing per board) earned its place on the seam. This pin stays far
    above the batched number and far above the per-cell regression.
    """
    import time

    shslisp.evaluator.STEPS_BUDGET = 200_000_000
    env = make_env(search_paths=[SCHEME, TESTS])
    load_lisp(env, TESTS / "bench-view.scm")

    run("(draw-duel! *current-duel* *opponent*)", env)  # warm
    t0 = time.perf_counter()
    for _ in range(5):
        run("(draw-duel! *current-duel* *opponent*)", env)
    per_call_ms = (time.perf_counter() - t0) / 5 * 1000
    assert per_call_ms < 60, (
        f"draw-duel! on two full boards takes {per_call_ms:.0f} ms — the "
        "two-board worst case cannot hold the frame rate")


@pytest.mark.slow
def test_duel_rect_cache_survives_a_shake():
    """A slam's shake must not rebuild either board — on any frame.

    The rect cache is keyed by (board, origin) alone: the shake rides
    the `draw-rects!` crossing as a (dx dy) offset instead of living in
    the cached identity. The first cache keyed on the shake too — a
    decaying slam walked seven rounded offsets per board, and the
    capacity could not hold them, so every frame of the decay rebuilt
    both boards (~44 ms measured against ~13 ms stable) exactly while
    the fighting was most intense.
    """
    import time

    shslisp.evaluator.STEPS_BUDGET = 200_000_000
    env = make_env(search_paths=[SCHEME, TESTS])
    load_lisp(env, TESTS / "bench-view.scm")

    run("(draw-duel! *current-duel* *opponent*)", env)  # warm both boards

    def per_draw(n, shake):
        t0 = time.perf_counter()
        for i in range(n):
            if shake:
                run(f"(set! *shake-px* {i % 7}.0)", env)
            run("(draw-duel! *current-duel* *opponent*)", env)
        return (time.perf_counter() - t0) / n * 1000

    stable = per_draw(7, shake=False)
    shaken = per_draw(14, shake=True)
    assert shaken < max(stable * 2, stable + 8), (
        f"a shaken draw costs {shaken:.0f} ms against {stable:.0f} ms "
        "stable — the shake is reaching the cached rect list")
