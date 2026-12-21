# python-lisp-tetris-exp

Scheme LISP Tetris but uses Python as runtime.

Serves as a demonstration of [shs-python-scheme-dsl](https://github.com/sharavsambuu/shs-python-scheme-dsl)
library usage — and a flex: **the Tetris is Scheme.** Python owns only
the window, the clock, the pixels, and the speaker, plus one native AI
kernel (`host/ai_kernel.py`) that implements the same placement-scoring
contract as the Scheme planner (parity is test-pinned); the domain, the
rules, the pacing, the input policy, the screens, the campaigns, and
the game loop itself all run on the DSL.

# Run it

```
virtualenv -p python3 env
source env/bin/activate
pip install -r requirements-dev.txt

python -m host                 # the game, windowed — title menu first

# headless, straight into a match, seeded, steered by the AI:
python -m host --headless --frames 900 --autostart --mode sprint --seed 7 --ai

# the same, with the director pacing the match toward its pressure band:
python -m host --headless --frames 900 --autostart --mode sprint --seed 7 --ai --director

# the AI plans this piece only (no next-piece lookahead):
python -m host --headless --frames 900 --autostart --mode sprint --seed 7 --ai --no-lookahead
```

Windows (PowerShell):

```
py -m venv env
.\env\Scripts\Activate.ps1
pip install -r requirements-dev.txt
.\env\Scripts\python -m host --headless --frames 900 --autostart --mode sprint --seed 7 --ai
```

Modes: `marathon` (endless), `sprint` (`target-lines`), `ultra`
(`time-limit`), `cheese` (`cheese-rows`, at least one row — a dig needs
something to dig), `survival` (a garbage row
every eight seconds), `zen` (endless practice — a spawn that does not
fit clears the well instead of ending the match). The title menu groups
the campaigns (each a ladder) at the top, then versus, free play and the
language setting; a campaign walks its level ladder → play, and free play
picks a mode and a starting level. In a match: `a` toggles the AI, `d`
toggles the director, `g` toggles the ghost, `p` pauses, `r` restarts,
`esc` backs one screen; `q` quits from the title and result screens.

# The seam

`host/pygame_host.py` publishes the primitives in `PygameHost.primitives()`
through the DSL's declared `install_primitives` seam (a fence test pins the
set against the fake host) — painters (`draw-rect!`, `draw-text!`,
`tint!`, …), the clock (`tick!`), the event pump (`poll-events!`), the boot
config (`boot-config`), the profile (`read-profile`, `write-profile!`), the
speaker (`sfx!`), and the teardown. Nothing is
discovered at runtime; a reviewer reads one list and sees every name Python
offers.

One primitive is not a painter: `host-best-placement` is the native AI
kernel. The decision, recorded: the kernel is the production fast path
(instant plans); the frame-budgeted Scheme coroutine search remains as
the fallback when no kernel is installed and as the planner the test
suites exercise (the fake host deliberately does not define the kernel
primitive). Both implement the same scoring contract — wells, hold
gate, joint/leaf prices — pinned by a parity test; the kernel takes the
conductor's budget as a lookahead candidate cap, the search spends it
as frames.

Everything else is Scheme, in `scheme/`:

```
scheme/
├── core/rop.scm              (tetris result)   — the railway, as a library
├── domain/
│   ├── geometry.scm          (tetris geometry) — shapes; rotations are generated
│   ├── board.scm             (tetris board)    — an immutable grid, fold-cleared
│   ├── bag.scm               (tetris bag)      — the 7-bag as a pure value
│   ├── modes.scm             (tetris modes)    — the six ways to play, as data
│   ├── game.scm              (tetris game)     — the aggregate + phase/event ADTs
│   ├── plan.scm              (tetris plan)     — the AI's profile arithmetic
│   ├── telemetry.scm         (tetris telemetry) — the match's vital signs, as probes
│   └── director.scm          (tetris director) — the pacing decision core
├── rules/
│   ├── commands.scm          (tetris commands) — the closed command set + keymap
│   ├── kicks.scm             (tetris kicks)    — SRS wall-kick tables
│   ├── scoring.scm           (tetris scoring)  — awards, combo, back-to-back
│   ├── pipeline.scm          (tetris rules)    — the Kleisli transition layer
│   └── pipeline/             included parts: gates, probes, arrows, garbage, gravity, commands
├── versus/duel.scm           (tetris duel)     — two matches, one fight (above rules)
├── content/campaign.scm      (tetris campaign) — challenges, ladders, progress
├── content/roster.scm        (tetris roster)   — the personas, as content
├── content/locale.scm        (tetris locale)   — every player string, as data
├── policies/gravity.scm      (tetris gravity)  — pacing curves
├── presentation/fx.scm       the effects rail: flash and shake (edge)
├── presentation/view.scm     the painter (edge module); view/ holds its included parts
├── conductor/effects.scm     the effects rail: speaker policy, screen awards (edge)
├── conductor/screens.scm     the menu values, the screens, the menu input (edge)
├── conductor/input.scm       the key dispatch: events, keys, repeats (edge)
├── conductor/profile.scm     the session memory: load, settle, save (edge)
├── conductor/duel.scm        the duel conductor: the fight, the leash (edge)
├── conductor/ai.scm          the AI: budgeted search, steering, hold (edge); ai/ holds its parts
├── conductor/arcade.scm      the conductor: session state, lifecycle, loop (edge)
└── main.scm                  loads contexts in order, runs (arcade-main)
```

The three biggest modules are thin fronts that `include` named parts beside
them (`presentation/view/`, `rules/pipeline/`, `conductor/ai/`) — textual
inclusion in one scope, so a part is a table of contents the loader enforces
(see [`docs/decisions/008-module-and-test-shape.md`](docs/decisions/008-module-and-test-shape.md)).

The vocabulary this code speaks in — the metaphors (rail, leash, journal,
well) and the canonical words for values (`row`, `piece`, `landing-row`,
`back-to-back?`) — is mapped in [`docs/glossary.md`](docs/glossary.md).

# What is being flexed

- **DDD.** Every pure context is a real R7RS `define-library` with an explicit
  export list — a closed scope that *cannot* see the host, which is what makes
  the purity fence enforceable (a test checks it). The edge layers (view,
  conductor) are deliberately prelude-style modules, because they speak to the
  host by nature. Dependency direction: conductor → view/versus/rules/content →
  domain; the domain imports nobody, and versus sits above rules (the duel
  imports the pipeline).
- **Typed control flow.** `phase`, `event`, `refusal`, `command`, and `mode`
  are closed variants declared with `define-variant`; every dispatch is a
  `variant-match` with no silent arm. Forgetting a case is a named error that
  lists the cases that exist.
- **ROP.** Every transition is a Kleisli arrow — state in, `(ok state')` or
  `(err refusal)` out — composed with the fish operator `>=>`. Slide, rotate
  (with kicks), soft drop, hard drop, hold, lock, spawn, victory: all arrows.
  A wall refusal cancels exactly that command and nothing else.
- **Monadic pipelines.** One `result-bind` implements the short-circuit; map,
  fold, traverse, `result-do`, and the fish are built on it. The monad laws
  are pinned in the test suite.
- **Conditions.** Mode options and campaign lookups refuse *by name* —
  `raise` with the valid set in the irritants, caught by `guard` at the
  conductor — a menu typo is a message, never a silent default.
- **Functional programming.** The whole session is a value: the board is an
  immutable vector-of-vectors, the bag's random future is a value under a
  seed, the campaign progress and bests are pure alists, and the journal is
  data the conductor drains into the speaker and the effects rail.
- **The SRFIs, doing real work:**
  - **SRFI 1** — `fold`/`every`/`find`/`count`/`iota`/`list-index` carry the
    grid math, the journal scans, and the ladder walks.
  - **SRFI 26** — `cut` specializes arrows and cell rotators (`(cut try-shift
    <> -1 0)`).
  - **SRFI 28** — `format` (`~a`) renders mode bounds, campaign keys, and
    menu scoreboard labels cleanly.
  - **SRFI 27** — `random-integer` seeds a fresh match (`new-seed`); the
    domain's own Lehmer generator stays the replayable stream.
  - **SRFI 64** — backs `tests/scm/testkit.scm` (`test-begin`/`test-assert`/
    `test-end`) so the Scheme suites run through a standard test runner.
  - **SRFI 88** — keywords name the layout table (`cell:`, `board-x:`), the
    palette, the shape table, and the event alist keys the host sends.
  - **SRFI 89** — `define*` gives the game its difficulty surface
    (`(new-game seed: … mode: … options: …)`) and the config/gravity curves
    their knobs.
  - **SRFI 125** — O(1) hash tables (`make-hash-table eq?`) back `locale.scm`'s
    translation lookup table.
  - **SRFI 152** — `string-join` formats valid-option error hints in
    `modes.scm` and `campaign.scm`.
  - **SRFI 158 + 190** — generators/coroutines: the AI search is a
    resumable coroutine (`define-coroutine-generator`) that yields its
    per-frame budget slice and resumes next frame, so a 160-placement
    lookahead never stalls a frame.
  - **SRFI 197** — `chain` spells the view's one-shot pipelines (`centered-x`);
    the per-cell pixel math is plain arithmetic, because a `chain` step pays
    its expansion on every call (§12.5's scar).
  - **SRFI 241** — `match` with string and integer constant patterns reads
    the keymap and the award table as the tables they are (note the `,_`
    wildcard: bare symbols are constants in this SRFI).
  - **SRFI 145** — `assume`, the assertion that compiles out unless
    `SHS_DEBUG` is set; preloaded by the DSL profile.
  - **SRFI 194 + 252** — the property suite: random data generators and
    `test-property` over generated inputs per rule (25–100 runs each).
- **Host seam tooling (`shslisp 0.3.0`).** `host.pygame_host:install` plugs
  into `python -m shslisp --plugin host.pygame_host:install` for headless
  REPLs and scripts; `main()` prints multi-frame Scheme tracebacks via
  `LispError.format_traceback()`; and `profile_scheme()` wraps
  `shslisp.evaluator.measure_calls` for per-procedure call-count profiling.
- **Per-frame budgets, the public way.** `arcade-frame!` wraps each frame in
  `(call-with-step-budget frame-steps-budget arcade-step!)` — the DSL's own
  door for a scoped step budget — so the hang detector is per frame and
  the host reaches into no interpreter internals.
- **Records and keywords for the shapes that carry state**: the game, the
  falling piece, the weights, the menu, the director/leash knobs, the
  challenges and campaigns, and the mode config are records; the key table
  carries locale keys directly (no label slugifying). The vocabulary is in
  [`docs/glossary.md`](docs/glossary.md), the decisions in
  [`docs/decisions/`](docs/decisions/README.md).
- **The director.** A second loop over the match: `(tetris telemetry)` reads
  the stack's pressure off the game value (pure probes, documented ranges),
  `(tetris director)` turns a pressure reading into a pace multiplier
  (dead band, proportional error, hard clamps), and the match carries the
  pace as a field — so `step-time` bends the gravity curve through
  `(tetris gravity)`'s `paced-interval`, and every adjustment journals as a
  `(paced n)` fact. The director may bend the curve; it may never leave the
  player's hands. `--director` (or `d` in a match) turns it on; seeded
  headless runs pace it against the same disturbances with and without it.
- **Contracts (the guardrail).** `(tetris contract)` is a `requires` /
  `ensures` macro for the pure core — `define/contract` on the boundary
  functions (`board-place`, `pressure`, `placement-score`, the landing probes,
  `bag-peek`, `receive-garbage`, `director-pace`, `leash-throttle`) — with a
  `contracts-enabled?` switch the suites keep on and a measured run can turn
  off. A violation raises a named condition carrying the function, the
  clause, the expression and the values (the Rattle idea's dynamic half;
  [`docs/decisions/010-contracts.md`](docs/decisions/010-contracts.md),
  [`docs/tutorial/27-contracts.md`](docs/tutorial/27-contracts.md)).
- **The other two rungs (`shslisp 0.3.3`).** The `variant-match`
  exhaustiveness lint — on in the suites and both CI jobs (`SHS_LINT=strict`
  raises for a partial match with no `else`), and the property suite
  (`tests/scm/property-tests.scm`) — thirteen properties with SRFI 194 + 252
  on a seeded source: the four boundary laws, the game value's invariant
  (`game-invariant?`, checked after every step of a random run of commands and
  clock steps) and the laws the comments state. SRFI 145 `assume` is preloaded
  by the DSL profile for the invariants a contract is too heavy for.

# Tests

```
python -m pytest tests/ -m "not slow" -q   # the fast loop
python -m pytest tests/ -q                 # everything, slow suites included
```

The tests are Scheme: `tests/scm/` holds the suites (the pure domain, the
property suite over generated inputs, whole matches played by the planner
against itself with no host at all, whole match playthroughs against a fake
host implemented in Scheme, screen behavior asserted against a draw-call log,
the shell's whole transition table), and
`tests/scm/run-all.scm` orchestrates them all under one interpreter. Python
is the bootstrap — it boots the DSL, sizes the step budget, and keeps a thin
real-SDL layer (subprocess smoke runs, one pixel test). The full story,
including where Python makes sense and which suite a new test belongs in,
is in [`tests/README.md`](tests/README.md).

# Layout of a frame

On the play screen the loop is: poll events → keys become commands → the
AI takes its one step (if on) → the repeat policy (DAS/ARR) injects held
keys → gravity banks the frame's milliseconds → draw only if the world
changed → drain the journal into the speaker and the effects rail → loop.
A quiet frame costs a few comparisons; a loud one crosses the seam a few
hundred times, all batched.

# Known limits

Said plainly, because a demo that hides its ceiling is a sales pitch:

- **Interpreter speed.** Every frame runs through a pure-Python
  tree-walking interpreter: a painted frame costs a few thousand
  interpreter steps, an AI-assisted frame a few tens of thousands (the
  next-piece lookahead triples the planner's per-frame budget — a
  smarter plan bought with frame steps, not wall time). That is fine
  at Tetris's pace and wrong for anything that needs real
  per-frame math — physics, many sprites, shaders. The host's painting
  and event pump are native; the *game* is not.
- **The step budget is per frame.** The DSL's step budget is a hang
  detector scoped to one root evaluation, and the whole session is one
  root evaluation (`arcade-main`'s loop) — so the conductor wraps every
  frame in `(call-with-step-budget frame-steps-budget ...)` (`arcade-frame!`),
  and a 5M-step ceiling bounds a single frame. An endless loop in a frame
  dies with a `LispBudgetError`; a session runs forever under fresh counts.
  The host sets the DSL's root budget to the same number; the per-frame
  door is the public Scheme one, so nothing reaches into the interpreter's
  internals.
- **One runtime, pinned.** The game runs on one interpreter, pinned to
  one release tag (`v0.3.3`) of one repository. That is deliberate — the DSL
  is the whole runtime, and a HEAD change can break it — but it does mean the
  project's life is tied to that repo.
- **Scheme literacy.** The entire game is R7RS libraries, SRFIs, and
  hygienic macros. The [`docs/tutorial/`](docs/tutorial/README.md)
  series exists to get a contributor over that wall; without it, the
  bus factor on this code is small.

The dialect risks that remain — the Lisp-curse side of the story — are in
[`docs/risks.md`](docs/risks.md): what the remedy is and what could still go
wrong.

# Reading it

New here? [`CONTRIBUTING.md`](CONTRIBUTING.md) is the map: the reading order,
the rules the code keeps, and the checklist for a change. The tutorial's
[reading paths](docs/tutorial/README.md) pick a route by the time you have;
[`docs/tutorial/25-the-dialect.md`](docs/tutorial/25-the-dialect.md) says what
is R7RS, what is an SRFI, and what is shslisp's own; the exercises are
answered in [`docs/tutorial/answers.md`](docs/tutorial/answers.md). Coming
from an OOP language? [`docs/design-patterns.md`](docs/design-patterns.md)
walks the GoF catalogue pattern by pattern and shows what replaces each one
here — functions, values, closed vocabularies and a macro instead of a class
hierarchy.
