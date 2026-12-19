"""Fast Python AI placement kernel for Scheme Tetris.

Mirrors ``scheme/domain/geometry.scm`` and ``scheme/domain/plan.scm``
term for term (well-depth, placement scoring, the hold probe's 0.5 gate
and sampled columns, the joint/leaf scores), replacing thousands of
interpreted Scheme loops per piece with ~0.2 ms of native Python
arithmetic. Policy (weights, lookahead toggle, hold gate, drop-distance
floor, steering tabu, and pacing) remains in Scheme — the conductor
passes the lookahead gate and the side's budget (as a candidate cap)
with the request. Two deliberate differences from the Scheme search:
it plans in ~27 budgeted frames (latency the kernel does not pay), and
its budget paces frames where the kernel's caps candidates.
"""

from __future__ import annotations

MATRIX_WIDTH = 10
MATRIX_HEIGHT = 20

#: The hold gate's policy, mirrored from scheme/conductor/ai.scm
#: (*hold-gate*, *hold-margin*, *hold-probe-columns*).
HOLD_GATE = 0.5
HOLD_MARGIN = 1.5
HOLD_PROBE_COLUMNS = (2, 5, 7)

_SPAWN_SHAPES = {
    "i": ((0, 1), (1, 1), (2, 1), (3, 1)),
    "o": ((0, 0), (1, 0), (0, 1), (1, 1)),
    "t": ((1, 0), (0, 1), (1, 1), (2, 1)),
    "s": ((1, 0), (2, 0), (0, 1), (1, 1)),
    "z": ((0, 0), (1, 0), (1, 1), (2, 1)),
    "j": ((0, 0), (0, 1), (1, 1), (2, 1)),
    "l": ((2, 0), (0, 1), (1, 1), (2, 1)),
}


def _build_rotations() -> dict[str, tuple[tuple[tuple[int, int], ...], ...]]:
    table = {}
    for name, cells in _SPAWN_SHAPES.items():
        n = 4 if name == "i" else (2 if name == "o" else 3)
        rots = []
        cur = cells
        for _ in range(4):
            rots.append(cur)
            cur = tuple((n - 1 - y, x) for (x, y) in cur)
        table[name] = tuple(rots)
    return table


_ROTATIONS = _build_rotations()


def _column_heights(board) -> list[int]:
    heights = [0] * MATRIX_WIDTH
    for col in range(MATRIX_WIDTH):
        for r in range(MATRIX_HEIGHT):
            if board[r][col] is not False:
                heights[col] = MATRIX_HEIGHT - r
                break
    return heights


def _shape_fits_at(board, shape, ox: int, oy: int) -> bool:
    for cx, cy in shape:
        x = ox + cx
        y = oy + cy
        if x < 0 or x >= MATRIX_WIDTH or y >= MATRIX_HEIGHT:
            return False
        if y >= 0 and board[y][x] is not False:
            return False
    return True


def _landing_row_hts(shape, ox: int, oy: int, heights: list[int]) -> int:
    ly = MATRIX_HEIGHT
    for cx, cy in shape:
        x = ox + cx
        if x < 0 or x >= MATRIX_WIDTH:
            return -1
        cand = MATRIX_HEIGHT - heights[x] - 1 - cy
        if cand < ly:
            ly = cand
    return ly if ly >= oy else -1


def _raised_profile(heights: list[int], shape, x: int, ly: int) -> list[int]:
    hs = heights[:]
    for cx, cy in shape:
        col = x + cx
        h = MATRIX_HEIGHT - (ly + cy)
        if h > hs[col]:
            hs[col] = h
    return hs


def _new_holes(heights: list[int], shape, x: int, ly: int) -> int:
    low = [-1] * MATRIX_WIDTH
    for cx, cy in shape:
        col = x + cx
        r = ly + cy
        if r > low[col]:
            low[col] = r
    total = 0
    for i in range(MATRIX_WIDTH):
        rlo = low[i]
        if rlo >= 0:
            top = MATRIX_HEIGHT - heights[i]
            gap = top - rlo - 1
            if gap > 0:
                total += gap
    return total


def _bumpiness(hs: list[int]) -> int:
    return sum(abs(hs[i] - hs[i + 1]) for i in range(MATRIX_WIDTH - 1))


def _wells_sum(hs: list[int]) -> int:
    # plan.scm's well-depth, term for term: a column below BOTH
    # neighbours contributes its linear depth, min(left, right) - h.
    # (A triangular d*(d+1)/2 here silently re-ranked placements
    # against the Scheme planner under identical weights.)
    total = 0
    for i in range(MATRIX_WIDTH):
        left = MATRIX_HEIGHT if i == 0 else hs[i - 1]
        right = MATRIX_HEIGHT if i == MATRIX_WIDTH - 1 else hs[i + 1]
        d = min(left, right) - hs[i]
        if d > 0:
            total += d
    return total


def _score_profile(ws, prof: list[int], holes: int, attack: int) -> float:
    w_cleared, w_holes, w_bump, w_wells, w_attack, w_roof = ws
    cleared = min(prof)
    roof = max(prof)
    return (w_cleared * cleared + w_attack * attack) - (
        w_holes * holes
        + w_bump * _bumpiness(prof)
        + w_wells * _wells_sum(prof)
        + w_roof * roof
    )


def _sweep_1ply_full(board, heights: list[int], name: str, oy: int, ws, xs=None):
    """The 1-ply sweep carrying each placement's own profile:
    ``(score, x, rot, ly, raised, attack, holes)``.

    ``min(heights)`` is hoisted out of the loop, and the lookahead reuses
    the profile/holes the sweep already built instead of recomputing them.
    """
    rots = _ROTATIONS[name]
    h_min = min(heights)
    results = []
    for rot in range(4):
        shape = rots[rot]
        for x in (range(MATRIX_WIDTH) if xs is None else xs):
            if not _shape_fits_at(board, shape, x, oy):
                continue
            ly = _landing_row_hts(shape, x, oy, heights)
            if ly < 0:
                continue
            raised = _raised_profile(heights, shape, x, ly)
            attack = min(raised) - h_min
            holes = _new_holes(heights, shape, x, ly)
            sc = _score_profile(ws, raised, holes, attack)
            results.append((sc, x, rot, ly, raised, attack, holes))
    return results


def _sweep_1ply(board, heights: list[int], name: str, oy: int, ws, xs=None) -> list[tuple[float, int, int, int]]:
    """The sweep's public shape: ``(score, x, rot, ly)`` per fitted placement."""
    return [cand[:4] for cand in _sweep_1ply_full(board, heights, name, oy, ws, xs)]


def _weights_tuple(weights) -> tuple[float, float, float, float, float, float]:
    """The six dials in plan order.

    Accepts a plain sequence (production passes the conductor's six-element
    list) or a shslisp Record — its ``fields`` is a POSITIONAL list, not a
    dict, so a record's dials read in declaration order.
    """
    fields = getattr(weights, "fields", None)
    if isinstance(fields, dict):
        keys = ("cleared", "holes", "bumpiness", "wells", "attack", "roof")
        vals = [fields[k] for k in keys if k in fields]
    elif isinstance(fields, (list, tuple)):
        vals = list(fields)
    else:
        vals = list(weights)
    while len(vals) < 6:
        vals.append(0.0)
    return tuple(float(v) for v in vals[:6])


def host_best_placement(
    board,
    cur_name,
    cur_y,
    next_name,
    hold_name,
    can_hold,
    weights,
    lookahead_k,
    budget=None,
):
    """Return ``[x, rot, hold?]`` for the best placement, or ``False`` if none."""
    cur = str(cur_name)
    if cur not in _ROTATIONS:
        return False
    ws = _weights_tuple(weights)
    raw_rows = board.items if hasattr(board, "items") else board
    grid = [row.items if hasattr(row, "items") else row for row in raw_rows]
    heights = _column_heights(grid)
    oy = int(cur_y)
    cands = _sweep_1ply_full(grid, heights, cur, oy, ws)
    if not cands:
        return False

    cands.sort(key=lambda item: item[0], reverse=True)
    best_1ply_sc, best_x, best_rot = cands[0][0], cands[0][1], cands[0][2]

    # Hold check, the Scheme search's own gate (ai-should-hold?): only a
    # cur piece scoring under 0.5 may be held away, and only when the
    # sampled alternate (x in 2, 5, 7 at spawn — best-1ply-score's cheap
    # probe) beats it by more than 1.5.
    if can_hold and best_1ply_sc < HOLD_GATE:
        alt = str(hold_name) if hold_name is not False else (str(next_name) if next_name is not False else "")
        if alt and alt != cur and alt in _ROTATIONS:
            alt_cands = _sweep_1ply(grid, heights, alt, 0, ws, xs=HOLD_PROBE_COLUMNS)
            if alt_cands:
                alt_best = max(item[0] for item in alt_cands)
                if alt_best > best_1ply_sc + HOLD_MARGIN:
                    return [0, 0, True]

    k = int(lookahead_k)
    if budget is not None:
        # The conductor's per-frame budget becomes a work cap here: a
        # persona with speed 4 prices fewer futures than one with 12.
        # (In the Scheme search the same budget paces frames instead —
        # the kernel is instant, so candidate count is its only knob.)
        try:
            k = min(k, max(0, int(budget)))
        except (TypeError, ValueError):
            pass
    nxt = str(next_name) if next_name is not False else ""
    if k > 0 and nxt in _ROTATIONS:
        nxt_rots = _ROTATIONS[nxt]
        best_joint = None
        for _, cx, crot, cly, raised1, attack1, holes1 in cands[:k]:
            prof1 = [max(0, h - attack1) for h in raised1] if attack1 > 0 else raised1

            p2_best = None
            for r2 in range(4):
                shape2 = nxt_rots[r2]
                xs2 = [c[0] for c in shape2]
                min_cx, max_cx = min(xs2), max(xs2)
                for x2 in range(-min_cx, MATRIX_WIDTH - max_cx):
                    ly2 = _landing_row_hts(shape2, x2, 0, prof1)
                    if ly2 < 0:
                        continue
                    raised2 = _raised_profile(prof1, shape2, x2, ly2)
                    attack2 = min(raised2) - min(prof1)
                    holes2 = _new_holes(prof1, shape2, x2, ly2)
                    final = [max(0, h - attack2) for h in raised2] if attack2 > 0 else raised2
                    sc2 = _score_profile(ws, final, holes1 + holes2, attack1 + attack2)
                    if p2_best is None or sc2 > p2_best:
                        p2_best = sc2
            joint = p2_best if p2_best is not None else _score_profile(ws, prof1, holes1, attack1)
            if best_joint is None or joint > best_joint:
                best_joint = joint
                best_x = cx
                best_rot = crot

    return [best_x, best_rot, False]
