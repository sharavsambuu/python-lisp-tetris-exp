# Answers and hints

Short answers to the numbered exercises of every chapter. They are **hints and
reference answers**, not a second copy of the book: try the exercise first, then
read the answer and compare *reasoning*, not just the code.

The ⟡ **running project** steps (the Breakout clone) have no single answer —
the chapter's checkpoint is the test: if you can explain the mechanism back,
the step is done. Where an answer points at a file, open it; the point of the
exercise is usually that the code already has the answer.

---

## 1 — The seam

1. Three edits in the host — `PygameHost.window_title` (`pygame.display.set_caption`),
   its name in `PygameHost.primitives()`, and a `(window-title! ...)` twin in
   `tests/scm/fake-host.scm` — plus a fourth in the tutorial's table. The
   fourth is the one the exercise does not mention and the suite insists on:
   `tests/test_kernel_and_fences.py::test_primitive_names_match_between_real_and_fake_host`
   compares the two hosts' name sets, so a one-sided primitive fails CI.
2. Nothing breaks because `define-library` only *registers* a library when its
   file is loaded; the body runs at the first `import`. The catch is
   `rules/pipeline.scm`'s import list — `(tetris gravity)` is there, so if
   gravity were not registered before the first import of `(tetris rules)`, the
   import itself would raise `no such library (tetris gravity)`.
3. You would not write it: you would ask the host for a primitive
   (`read-file`, `read-profile-text`) and call it from Scheme. The seam is the
   point — a script cannot open a file, and that is a feature, not a gap.

## 2 — Closed vocabularies

1. Add `(locked-clear name rows)` to `define-variant event` in `domain/game.scm`,
   journal it from `lock-active`, and run the suites. The matchers over events —
   `*sfx-fact*`/`sfx-event!`/`award-journal!` in `conductor/effects.scm`,
   `journal-attack` and `duel-awardable?` in `versus/duel.scm` — all carry an
   `else` arm, so none raises: the blast radius is the number of places you
   *decide* to visit. That is the lesson: `else` buys compatibility and costs
   the loud failure.
2. `checked-option` in `domain/modes.scm` raises `("unknown mode option" key …)`
   and `("mode option out of range" key value …)`, naming the valid set in the
   irritants. A typo must not silently default: the player asked for something,
   and the refusal is the answer.
3. Because the host owns the spelling of a physical key (`KEY_NAMES` in
   `host/pygame_host.py`): `"space"` is SDL's name, and a variant in the domain
   would have to grow a case for every keyboard. The keymap translates the
   host's strings into the domain's closed `command` variant — one vocabulary
   per side of the seam.

## 3 — The railway

1. `(needs-confirm)` in `rules/pipeline/gates.scm` (the refusal variant), a
   `(restart)` arm in `apply-command` that refuses until the conductor's flag
   says the second press landed (`conductor/input.scm`), and a sound in
   `refusal-sfx!` if it should be heard. Files: gates, commands, input,
   effects, tests — the footprint of a refusal is the point of making it data.
2. `tests/scm/domain-tests.scm` already pins it: `(check (result-bind (ok 8)
   halve) (halve 8))` — left identity, line 348.
3. Without `cut`: `(lambda (state) (try-shift state -1 0 #t))` per arrow. That
   is what `pipeline/commands.scm` does for its precomputed arrows (`left-loud`,
   `right-quiet`, …) — a `cut` evaluated once at load costs nothing; one built
   per keypress would.

## 4 — Conditions

1. The check exists once: `option-limits` (the table) and `checked-option` (the
   reader) in `domain/modes.scm`. A table you have not read is a table you will
   re-type, worse.
2. `describe-condition` in `conductor/arcade.scm` renders `error-object-message`;
   adding `(error-object-irritants e)` would print the data a runtime error
   carries (an arity error's argument count, for one).
3. Narrow the guard to the domain's raised lists — `(and (pair? e) (member (car
   e) '("unknown mode" "unknown mode option" "mode option out of range" "mode
   option is not a (key value) pair" "unknown locale" "unknown persona")))` —
   and let anything else propagate (after the `'screen-changed` re-raise, which
   is not a refusal either). An unexpected error should be a bug report, not a
   polite message.

## 5 — State as a value

1. A fold that keeps the non-full rows, then pads the top with fresh rows: the
   board is top-down, so the surviving rows keep their relative order and the
   new empty rows are prepended. `board-clear` answers `(values fresh n)`.
2. Three lines: `(let* ((g (started-game seed: 1)) (b (game-board g)))
   (apply-command g (rotate-cw)) (eq? b (game-board g)))` — the snapshot is a
   value; nothing you do to the new game can touch it.
3. It already is: `apply-clear` journals `(level-up level-after)` and
   `conductor/effects.scm` consumes it (`view-flash! '(80 220 200) 170` plus a

## 6 — Frames and time

1. `play-step!` only calls `play-frame` (and so `step-time`) while `(playing?
   *game*)`; a paused match goes to `result-step!`, which never steps the
   clock. Test: pause, run 100 frames, assert `game-elapsed-ms` unchanged.
2. `REPEAT_INTERVAL_MS` lives in `host/pygame_host.py` (the fake host mirrors
   it as `*host-arr*`); a 500 ms hold moves once at the DAS delay plus
   `(500 - delay) / interval` repeats — assert the cursor's travel, not a
   timestamp.
3. The conductor is the right owner: the host does not know the game's phase,
   and clearing `_held` on pause would make a held key die on an unrelated
   screen change (the pause key is a *game* decision).

## 7 — The edge

1. The fact exists (`apply-clear` journals `(level-up level-after)`), and the
   award table already consumes it. The test is the exercise: drive a clear
   through `drain-journal!` and assert the fake host's `tint` log holds the
   accent colour.
2. The hold pulse is a flat 150 ms decay (`view-hold-pulse!`); breathing it on
   `*effect-seconds*` (`(sin (* 8 *effect-seconds*))`) makes it read as a live
   indicator rather than a flash — decide by looking at both.
3. `menu-move` wraps because a menu is a ring; a ladder is not. Add a clamp
   (`(max 0 (min (- count 1) raw))`) for the campaign screen and pin it in
   `tests/scm/ui-tests.scm`.

## 8 — The planner

1. A weight is a dial on the `weights` record (`domain/plan.scm`), read by
   `placement-score`, set per persona in `content/roster.scm` — and mirrored in
   `host/ai_kernel.py` (`_weights_tuple` and the score formula), which the
   parity sweep in `tests/test_kernel_and_fences.py` pins. Add it to both, or
   the sweep fails: that is the kernel's contract.
2. `*placements-per-frame*` is a constant in `conductor/ai/search.scm`; make
   the budget a function of `(drop-distance game)` (a piece about to lock has
   fewer frames to spend). Measure with `--headless` runs under fixed seeds.
3. The stepper already *is* a coroutine generator (`make-search-coro`, SRFI
   190): `score-placements!` yields `'pending` until its budget is spent. A
   hand-rolled `'pending` protocol would be the same code with the yield
   written out — the SRFI spelling is the one a maintainer should meet.

## 9 — Testing

1. `(host-ops 'tint)` is the fake host's log of `tint!` calls; assert the
   level-up colour is in it after a clear.
2. Grep the suites for `host-clock! 1000` / `2000` (the fat clock) — the clamp
   is in `tick!` (`min(dt, 66)` in the host, `dt` capped in the fake host); a
   test that would catch its removal steps a 2-second frame and asserts
   gravity moved by at most the clamped amount.
3. `host-screenshot!` = `(map render-op (reverse *host-log*))` — a canonical
   string of the draw log; snapshot the title screen's layout with it.
4. The real-pump twin lives in `tests/test_menu_transitions.py` (real pygame
   events, real `poll_events!`); breaking a dispatch arm makes the real-pump
   test fail first, and the scripted `shell-tests.scm` fail too — if only one
   of them fails, the other harness is not covering what you think.

## 10 — Performance

1. `cProfile` over `python -m host --headless --frames 900 --autostart --play`
   — the frame-type table in §10.2 is the reference; drift usually means a
   bigger board (more settled cells) or a cold cache.
2. `_text_cache` in `host/pygame_host.py` is bounded at 256 entries; the
   working set is the strings a frame draws (a few dozen), so the bound is
   generous — log hits/misses to see the real working set.
3. The profile's top Scheme procedure is usually `draw-rect!`/`draw-text!`'s
   caller or `cells-at`; one step cheaper means hoisting a lookup or an
   allocation out of the loop. Measure before and after — honest numbers, not
   hopeful ones.

## 11 — Bounded contexts

1. `(tetris stats)` would import `(tetris game)` (it reads `game-lines` and
   `game-elapsed-ms`) and nothing else — a pure context above `domain/`, below
   `conductor/`. Put it in the DAG beside `telemetry`: no cycles, no host.
2. `tests/test_scheme.py::test_host_free_modules_name_no_host_primitive` fails
   with `bag.scm names the host: sfx!` — the message *is* the fence working.
3. Lazy ladders (`levels as ids, resolved on read`) move work from load to
   first use and make the data smaller; the consumer that breaks is the one
   that walked `(campaign-levels c)` eagerly (the title menu's level count).
   Decide by measuring: eager resolution of three campaigns is microseconds.

## 12 — The SRFIs

1. `bag.scm`'s `shuffle` is a named-`let` fold over the remaining pieces, while

## 13 — Hot paths

1. `stack-top` walks rows until it finds an occupied cell: a full board exits at
   row 0 (one cell), an *empty* board scans every row — so the empty board is
   the worst case, and it is also the case where the answer does not matter
   (nothing is near the ceiling). The cache is keyed on the board's identity,
   so the walk runs once per board, not per frame.
2. `map`-then-`fold` can early-exit when a *short-circuit* answer is wanted
   (`find`, `every`, `any`); `full-rows` is not one — a row can be full
   anywhere, so every row must be examined. The distinction: does the answer
   depend on *all* the elements, or on the first that settles it?
3. The fake host's `*host-log*` counts every crossing; a full-board frame's
   `draw-rects!` is one crossing for ~200 cells, `draw-text!` a dozen, `tick!`
   and `poll-events!` one each. At the measured per-crossing cost, a bulk
   `draw-rects!` is already the answer — and a bulk `draw-text!` would have to
   give up `fit-size`'s per-string width budget.

## 14 — Gameplay elements

1. `define-variant mode` in `domain/modes.scm`, then `mode-names`, and then
   every `variant-match` the evaluator's error messages send you to:
   `scoring-policy-for` (rules/scoring.scm), `attack-table-for`
   (versus/duel.scm), `victory?`/`time-remaining`/`clock-limit` (modes.scm),
   `mode-tag-of` and its callers, `checked-option`'s table. Each needs a real
   row, not just an `else`.
2. The harvest is `garbage-rows-in` (rows that carry a `'g`); per *cell* means
   counting `'g` cells in the cleared rows — a small change in
   `rules/pipeline/arrows.scm` and a pinned number in `domain-tests.scm`.
3. `(victory? lines ms board config)` is the pure question: a sprint wins at
   `(>= lines (config-target-lines config))`, an ultra only when the clock runs
   out (`(>= ms (config-time-limit config))`) — 40 lines in an ultra is not a
   win.

## 15 — Game animations

1. `view-b2b-pop!` sets a flat 1100 ms; the payout is the clear's points, which
   the journal already carries (`(scored points)`). Whether a player can read a
   100 ms difference is the comment you are asked to write.
2. `view-fx-step!`'s ticker eases with `(max 1 (quotient gap 8))`; a square
   ease (`gap² / 1000`, floored at 1) starts slower and lands harder — feel it
   on an 800-point tetris against a 100-point single.
3. `draw-danger-tint!` re-arms `*danger-paint-ms*` at 66 ms (~15 fps); making
   the gate a function of `(cached-stack-top game)` (say 66 → 33 ms as the
   stack rises) breathes faster near the ceiling without ever repainting twice
   in a frame.
4. `fit-size` floors at 10 (`view/layout.scm`): a 60-character label shrinks to
   the floor and paints (the panel is 140 px wide) — assert the painted size is
   10, not that the string vanished.

## 16 — Game sound

1. `*sfx-fact*` is the ranking table: one headline per frame, loudest first.
   Playing the lock blip under the clear headline is a one-line change
   (`sfx-event!` already plays it for non-ranked frames) — listen, then decide
   in a comment. The build's answer: the ranking exists so a clear is *not*
   buried in clicks.
2. A cooldown in `effects.scm` gets two cases wrong: a deliberate fast tap is
   swallowed, and a held key's buzz is only half-muted. The press/repeat
   distinction exists only at the input edge (`loud?`), and a rate limiter
   downstream is guessing at information it has already thrown away.
3. The audit as a test: parse `BEEP_SPECS` in `host/pygame_host.py` and the
   `(sfx! "…")` literals in `scheme/`, assert the two sets match — an orphan
   fails CI. (`tests/test_kernel_and_fences.py::test_every_sfx_literal_is_in_the_sound_vocabulary`
   is the one-way half of it already.)
4. `envelope ** 2` on `"over"` (0.4 s) decays faster and lands on zero more
   gently; the linear ramp clicks because it stops abruptly. Listen, then pick.

## 17 — The director

1. Pass knobs at `start-match!` time: `make-director` takes `band:`/`gain:`
   (see `domain/director.scm`); nothing in `(tetris director)` changes — the
   pure core is already parameterized by its knobs.
2. A generosity knob on the bag (weight the shuffle toward I-pieces) would make
   the *replay* depend on the director's state, so the seed alone would no
   longer reproduce a match — the bag is a value, and a knob on it must be part
   of that value. Ship it only if you also ship the knob in the replay record.
3. Log the pressure with each `(paced m)` fact (`with-event … (paced pace)`)
   and plot both series from a seeded run; the overshoot is where the pace
   change lags the pressure — a smaller gain or a shorter cooldown calms it.

## 18 — The duel

1. The sprint's diff is `attack-table-for`'s `sprint` row (all zeros); a cheese
   flavor is a `cheese` row — e.g. `((1 . 0) (2 . 1) (3 . 1) (4 . 2))` — plus
   the test that pins `attack-rows-for-clear` for it. Whether the dig attacks
   or defends is the seeded duels' answer.
2. A double + combo chain (2 rows + 1) against a back-to-back Tetris (4 + 1
   bonus) — `journal-attack` sums each side's journal: the Tetris side sends
   5, the chain 3, so the difference (2) lands on the chain's side.
3. Pressure is a pure probe over either board (`telemetry.scm`), so the same
   probe works on both sides; plotting it per round shows where the fight turns
   — and whether the garbage or the bag turned it.

   `board-clear`/`full-rows` and the journal scans use SRFI 1's `fold`/`filter`.
   Both are right where they are: the named `let` carries an extra accumulator
   (`left`), which `fold` would have to fake. Standardize on *readability*, not
   on a single spelling.
2. Breaking `K_TYPE = intern_keyword("type")` in the host makes
   `(assq type: event)` answer `#f` deep in the conductor's event loop
   (`(cadr (assq type: event))` raises on `#f`) — far from the cause. The
   keyword's spelling is a contract between two languages; pin it in a test.
3. `(let ((row (assq rows '((1 . 100) (2 . 300) (3 . 500) (4 . 800)))))
   (if row (cdr row) 0))` — a table is a `match` when the cases are a
   vocabulary, an alist when they are data. `line-points` is a small closed
   set, so `match` reads better in review.

   small shake). The exercise is a reminder that a feedback feature can be a
   table row.

## 19 — The roster

1. A persona is content: `(mk-persona id name title weights speed band)` in
   `content/roster.scm`. The sweep assertion that fails on a copy of The Wall
   is a *difference* assertion: run both personas under the same seeds and
   assert the boards differ (the self-play suite's style sweep is the model).
2. A table-aware attack term would make `domain/plan.scm` read the duel's
   table, i.e. `domain/` would import `versus/` — the DAG points the other way.
   Either duplicate the four-row table (a comment says why) or move the table
   down into a shared context; the fence should not bend for four rows.
3. At forty locks the style gaps usually *close*: one-ply horizons converge as
   both sides see more of the same board. That tells you the sweep's evidence
   is only as long as its horizon — twenty locks is a decision, not a law.

## 20 — The profile

1. Dotted pairs everywhere in the campaign would shrink `pairs->dotted`/
   `dotted->pairs` to nothing, and every `assoc` call site would pay one `cdr`
   (the pair is already `(key . value)`) — the library would own the document's
   shape. The build keeps proper two-element lists because `(cadr entry)` reads
   better in the campaign code and the conversion is two lines.
2. Precedence: `--profile` flag > `SCHEME_TETRIS_PROFILE` env var > platform
   default (`default_profile_path()`). The middle link's test is two lines:
   set the env var, construct `PygameHost()` with no `profile_path`, assert
   `host.profile_path` is the env path.
3. Read-only is the conservative answer for a *player* (never write a document
   you do not understand); a merge is the right answer for an *editor* (it
   knows both versions and can keep the unknown fields). The build chooses
   read-only and says so in a console note — the failure posture of a save file
   is a promise.

## 21 — Versus

1. A pending-garbage queue is a second field on the duel value: the exchange
   appends `(rows, due-round)` instead of calling `receive-garbage` at once;
   the offset rule would have to learn about it in two places — the exchange's
   netting (`duel-exchange`) and the win check (a pending row is not yet a
   loss).
2. Per-side shake would mean two `*shake-px*` values and two offsets threaded
   through `px`/`py`; it would read as *two windows* fighting for one screen —
   the flash and the shake are the window's because there is one window.
3. `draw-text!` batching would buy one crossing for ~20 strings, but each
   string's size is `fit-size`'s answer (a per-string width budget) — a batch
   would have to pre-compute every fitted size anyway, so the win is the
   crossing, not the fitting. "Never" is the answer when the batching layer
   starts to re-implement the layout.

## 22 — The closeness band

1. Sweep the gain (1.0, 2.0, 4.0) with the clamps fixed and the seeded A/B
   harness; the boundary is the gain at which the directed run's win rate
   stops being noise — report it as a number (e.g. "at 2.0 the band still
   keeps it close; at 4.0 it decides").
2. The four lines is a *taste* constant; the honest replacement is a probe
   whose scale is measurable (lines behind per 30 s of match clock) — the A/B
   harness is sixty lines and reuses the self-play seeds.
3. A persistent losing streak walks the band down 0.01 per loss to the clamp's
   floor (0.01) — after ten losses the Scholar is at the floor, i.e. maximally
   helpful. The floor should be the persona's band (its identity) or the clamp
   (a safety net); the build clamps at 0.01–0.25 and the band is what moves.

## 23 — Localization

1. `locale-specs` in `content/locale.scm` is a list of `(code name)` pairs and
   the rows below it are `(key en mn)`; add a `ja` column to the rows (and the
   code to `locale-specs`), leave most `#f`, and `tr` falls back to English
   because `tr-or` answers the default when the column is `#f`.
2. `challenge-by-id` builds its error message from the challenge list, so a new
   `challenge` record in `campaign.scm` shows up in the "try one of: …" list
   automatically — add one and call `(challenge-by-id "typo")` to see it.

## 24 — Tooling and profiling

1. `python -m shslisp --plugin host.pygame_host:install -e "(boot-config)"`
   with `SDL_VIDEODRIVER=dummy` prints the alist the host would hand
   `boot!`: `((mode . "sprint") …)` — the same shape `boot-config` returns, and
   a quick way to check a flag reaches the seam.
2. `ph.profile_scheme(lambda: run("(draw-board! *game*)", env))` (see
   `host/pygame_host.py`) prints the most-called Scheme procedures; on a
   full-board repaint the top of the list is `px`/`py` and the cell loops —
   which is exactly the hot path chapter 13 is about.

## 25 — The dialect

1. The shim in §25.3 is the whole change for `phase`, `event` and `mode` —
   one `struct` per case plus a union predicate, and Racket's `match` raises
   on a missing clause for free. `tag-of` is one line over the shim
   (`(vector-ref (struct->vector v) 0)`); `(equal? (title) (title))` is `#t`
   for structs, so the comparisons behave.
2. Racket: `racket/list` has `foldl`, `filter`, `iota`, `index-of` (note the
   argument order of `foldl` — the list comes last); Guile keeps `(srfi 1)`
   unchanged. `full-rows`'s `fold` is the one to eyeball.
3. Racket: `(define (new-game #:seed [seed 20261101] #:level [level #f] …) …)`;
   Guile keeps `(srfi 89)`. The keyword names are the contract — keep them.
4. One `(require "domain/…")` per file replaces the `(tetris …)` imports; the
   kit's `check`/`assert` are `syntax-rules`, so they port unchanged. The
   §25.4 quirk table is the checklist: `quotient`/`modulo` on inexact numbers
   is the one place the port gets *stricter*, and the code already calls
   `exact` first.

## 26 — How `define-variant` works

1. A `syntax-rules` that collects the case names at expansion time and hands
   them to a `match` wrapper (or Racket's `define-match-expander`) is the tag
   table: shslisp builds the same table at run time in `_eval_define_variant`,
   Racket can build it at compile time because the macro sees the declaration.
2. The tags are known at declaration time and the clause list at the match,
   so the check needs the union's tag list at the match site — which is what
   shslisp's lint does (`SHS_LINT=strict`, chapter 27): at a form's first
   evaluation it raises for a partial match with no `else`, naming the missing
   tags. Racket gets the same guarantee from the compiler.

## 27 — Contracts

1. `bag-peek` (`domain/bag.scm`) carries exactly this contract now — `(define/contract (bag-peek bag n) (requires (and (exact-integer? n) (>= n 0))) (ensures r (<= (length r) n)) (take (car bag) n))` — with `(include "../core/contract/macro.scm")` and `(tetris contract)` in the library's imports. The `ensures` costs one `length` of a list that is at most 7 long: nothing next to the `take` it wraps, and it now *says* what the type cannot.
2. On this machine the 900-frame seeded sprint with the AI takes ~30.9 s with the contracts on and ~30.9 s with them off — the run is paced by `tick!` at 60 fps, and the contracted functions sit on the boundary (one `board-place` per lock, one `pressure` per director tick, `bag-peek` at the HUD, `receive-garbage` at the exchange, the probe and the score in the search's own budget). If a difference ever shows up, drop the `every` cell walk in `placement-score` first: it is the one clause with a lambda per cell.
3. The property test is a loop: for each seed, build a board and heights, then for each name, rotation and column assert `(equal? (landing-row/from-heights* shape x y hts rows) (landing-row-at state x rot))` (or that both refuse). The contract checks *one call*'s precondition and postcondition; the property checks the *agreement of two implementations* over many boards — it is the poor man's proof that the fast heights form and the slow scan are the same function, which is exactly what a contract cannot say. (`tests/scm/property-tests.scm` is exactly this property, wired as `test_scheme.py::test_property_checks`.)
