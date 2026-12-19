# 006 — The exported API renames

**Decision.** One mechanical pass renamed the vocabulary so a name says what
the value is:

- `phase-playing?` → `playing?`, `phase-over?` → `over?`, `phase-won?` → `won?`,
  `phase-paused?` → `paused?`, `phase-title?` → `title?` (the rules' composite
  gate became `live-game` so the name is free).
- `fresh-game` → `started-game`; `landing-y-at` → `landing-row-at`;
  `landing-row/hts` → `landing-row/from-heights`; `landing-y/hts` →
  `landing-row-for/from-heights`; `ghost-cells/hts` → `ghost-cells/from-heights`;
  `check-victory` → `announce-victory`; `fall-n` → `fall-rows`;
  `new-holes` → `new-holes-count`; `completed-rows` → `completed-row-count`.
- AI: `ai-drop` → `slam-piece!`, `steer-to` → `steer-toward`,
  `kill-plan!` → `mark-plan-unreachable!`, `best-1ply-score` →
  `best-one-ply-score`, `pick-candidates!` → `choose-top-candidates!`,
  `price-futures!` → `score-lookahead!`, `finish!` → `choose-plan!`,
  `score-sweep!` → `score-placements!`, `search-reset!` → `begin-search!`.
- Record fields: `active` → `active-piece`, `can-hold` → `hold-available?`,
  `bank` → `gravity-bank`, `clock` → `elapsed-ms`, `pace` → `pace-multiplier`,
  `b2b` → `back-to-back?`; the `falling` record became `piece`
  (`make-piece`, `piece-kind`, `piece-x`, `piece-y`, `piece-rot`).
- Globals: `*st*` → `*game*`, `*dirty*` → `*repaint-needed?*`,
  `*screen*` → `*current-screen*`, `*duel*` → `*current-duel*`,
  `*persona*` → `*opponent*`, `*leash*` → `*duel-director*`, `*lock-count*` →
  `*pieces-locked*`, and the fx/view/AI names in the same style.

**Why.** The `phase-*?` prefixes, `landing-y`/`landing-row` mix and bare `b2b`
made readers translate twice; `*st*` was the last two-letter global in a
session full of them. The rename touched `scheme/`, `tests/`, `docs/tutorial/`
and `README.md` in one pass and left no aliases — a leftover-name scan is
empty.

**Pinned by.** The whole suite (fast + slow) after the pass, plus the
export-usage scan.
