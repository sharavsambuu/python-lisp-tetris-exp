# Risks — the Lisp curse, and what remains of it

*The criticism: every Lisp project grows its own dialect, and then only its
author can read it. What this repository does about that — and the risks that
remain of the remedy.*

The complaint is old enough to have a name: the **Lisp curse** (Rudolf
Winestock, 2002) — a Lisp makes it cheap to build a personal dialect, so every
project grows one, the dialect is undocumented and personal, and a team ends up
with several. This document is the counterweight: the **remedy** this repo puts
against the curse, then the **residual risks** of that remedy — each with
likelihood, impact, what already mitigates it, and the warning sign to watch.

It is deliberately not a general project risk register. The non-dialect limits
(interpreter speed, the per-frame step budget, the pinned runtime, the "Scheme
literacy" wall) are in the README's [Known limits](../README.md#known-limits).

## What the remedy is

| The curse's symptom | The remedy here | Where |
|---|---|---|
| Every project grows its own dialect | **Four non-standard forms** — `define-variant`, `variant-match`, `tag-of`, `call-with-step-budget`; everything else is R7RS-small (manifest complete: `KNOWN_MISSING` is empty) or an SRFI (22 registered) | tutorial ch. 25; decisions 004, 007 |
| Only the author can read it | The dialect is taught: the three layers, the Racket/Guile shim, the quirks table, how `define-variant` works; a glossary and a patterns doc | ch. 25, ch. 26, `docs/glossary.md`, `docs/design-patterns.md` |
| The dialect has no spec | 1,330 interpreter tests, a complete R7RS manifest, a changelog, a version tag | shslisp repo, `v0.3.3` |
| The dialect traps newcomers | Every quirk is written down with the decision that recorded it; the pure core ports to Racket/Guile in a weekend | ch. 25 §25.4–25.5 |
| The dialect leaks everywhere | `define-library` export lists, a purity fence, macros confined to `core/` | `tests/test_scheme.py` |
| The dialect can't be trusted | property tests, contracts, a parity sweep, 264 fast tests | `tests/` |

## How to read it

- **Likelihood** — **H** (likely, or already happened once), **M** (plausible
  within a year of work), **L** (rare, or needs an unlucky combination).
- **Impact** — **H** (a teammate is blocked, or behaviour is wrong), **M**
  (a day of confusion), **L** (inconvenience).
- "Mitigated" means *there is a test, a fence, a doc or a habit that catches
  it* — not that it cannot happen.

## The register

| ID | Risk | L | I | First mitigation |
|---|---|---|---|---|
| R-01 | The interpreter is a single-maintainer project — bus factor of one | M | H | shslisp has its own 1,330-test suite, a complete R7RS manifest, a changelog and a `v0.3.3` tag; the pure core ports to Racket/Guile (tutorial ch. 25) |
| R-02 | ~~The dialect is not pinned — `requirements.txt` fetched shslisp from the **branch head**~~ **fixed**: pinned to `v0.3.3`; the README says one release tag | — | — | the pin is one line; bump it deliberately |
| R-03 | The dialect differs from strict R7RS in a few documented places | M | M | tutorial ch. 25's quirks table + decisions 007/009; the game avoids the sharp edges |
| R-04 | Lock-in to the four forms, the SRFIs and the Python host | L | M | the port exercise in ch. 25; the pure core is R7RS + SRFI 1 + two forms; the seam is a closed list |
| R-05 | Macro creep — a second dialect growing on top of the first | M | M | `define/contract` is the only macro the game's libraries add; `CONTRIBUTING.md`'s rules write the macro test down (a reason a function cannot serve, a decision record, a ch-26-style explanation) |
| R-06 | The "type system" is checks, not proofs — contracts are switchable, property tests are samples | M | M | contracts on nine boundary functions; `tests/scm/property-tests.scm` (13 properties, 25–100 runs, seeded, incl. the play fuzz); decision 010 says what it is not |
| R-07 | `variant-match` `else` arms weaken the loud failure where a matcher is partial by intent; the `SHS_LINT` lint is heuristic | M | M | `SHS_LINT=strict` in the pytest bootstrap and both CI jobs — a partial match with no `else` is a red load (`test_partial_variant_match_raises_at_load`); the complete matchers carry no `else` |
| R-08 | The fast path leaves the dialect — `host/ai_kernel.py` duplicates the Scheme planner | M | M | the parity sweep (cavity included) and the hold-probe parity; decision 003 |
| R-09 | The interpreter is also the test runner — a shslisp bug can mask or break tests | L | H | shslisp's own 1,330 tests; the parity sweep compares two implementations |
| R-10 | Dialect docs drift — 27 chapters + 10 decisions + glossary; only the Scheme snippets are fenced | M | L | `tests/test_tutorial_snippets.py` parses every Scheme block and checks retired names; `docs/design-patterns.md` is fenced the same way |
| R-11 | Fences are partial — the retired-name list is manual, the purity fence is a text scan (the export scan is a test now) | M | L | the snippet parser, the fence tests, `tests/test_export_scan.py` (every library's export list is used somewhere) |
| R-12 | The dialect is a wall for a newcomer | M | M | ch. 25/26, the reading paths, the glossary, `docs/design-patterns.md`, `answers.md` |

## A. The dialect itself

### R-01 — The interpreter is a single-maintainer project

**What could go wrong.** shslisp is one person's R7RS implementation. If its
author stops, the dialect freezes; if it changes at HEAD, the game can break
without a line of the game changing. The curse's worst form is a dialect that
is *also* someone's private runtime.

**What mitigates it.** shslisp is not a toy: a complete R7RS-small export
manifest (`KNOWN_MISSING` is empty), 22 registered SRFIs, 1,330 tests, a
changelog and a version tag (`v0.3.3`). The pure core of the game is R7RS +
SRFI 1 + two forms and ports to Racket or Guile in a weekend (tutorial ch. 25).

**Warning sign.** A shslisp release that needs a game change; a game bug that
needs an interpreter change to fix.

### R-02 — The dialect was not actually pinned — **fixed**

**What could go wrong.** `requirements.txt` said
`git+https://github.com/sharavsambuu/shs-python-scheme-dsl.git` — the **branch
head**, not a tag. A fresh install or a CI run picks up whatever was pushed
last, and the README's "pinned" claim was untrue.

**What mitigates it.** The tag `v0.3.3` exists; shslisp's own suite is green
at every release; the game's parity and fence tests catch most breakage; the
game's `env` can be rebuilt from the tag at any time.

**Warning sign.** CI red after a push that touched only shslisp; a local run
behaving differently from a CI run.

**Fixed.** `requirements.txt` now pins `@v0.3.3` (the installed version is
0.3.3), and the README says "pinned to one release tag (`v0.3.3`)". Bump the
pin deliberately when a new shslisp release is wanted.

### R-03 — The dialect differs from strict R7RS

**What could go wrong.** Code that works here can fail on a strict Scheme, and
code from a strict Scheme can behave differently here: `quotient`/`modulo`
tolerate floats, `make-parameter` is a single global cell (not fiber-local),
`call-with-continuation-prompt` runs its thunk on a fresh thread, `match` has
no `(or ...)` patterns, `eq?` is identity on tagged values, `string-prefix?`
in the prelude has the opposite argument order from SRFI 152, and `json-read`
answers arrays as vectors.

**What mitigates it.** The quirks are tabulated in tutorial ch. 25 with links
to the decision that recorded each; the game avoids the sharp edges; the
porting exercise makes the boundary explicit.

**Warning sign.** A contributor (or an LLM) writing Racket/Guile idioms into
`scheme/`; a "works on my machine" difference between two Schemes.

### R-04 — Lock-in to the dialect and the host

**What could go wrong.** The game imports four shslisp forms (`define-variant`,
`variant-match`, `tag-of`, `call-with-step-budget`), SRFIs (1, 26, 27, 28, 88,
89, 125, 152, 158, 190 in `scheme/`, plus 197/241 preloaded and 64/194/252 in
the suites), and runs on a Python host with pygame-ce. It will not run on
another Scheme or another host without work.

**What mitigates it.** The pure core (`domain/`) is R7RS + SRFI 1 + two forms
and ports in a weekend (ch. 25); the seam is a closed primitive list, so a
second host is conceivable; the dialect is four forms, not a language.

**Warning sign.** A new feature that reaches into the interpreter rather than
the language; a host call added outside `PygameHost.primitives()`.

## B. Dialect growth

### R-05 — Macro creep

**What could go wrong.** `define/contract` is already a game-level macro on
top of the interpreter's four forms — the only one the game's libraries add
(`result-do` in `core/rop.scm` is deliberately not exported, and the prelude's
`result-do` is used once in a test). A few more macros in `core/` and the
"tiny dialect" becomes a second dialect — the curse by the back door.

**What mitigates it.** The rule is written down in `CONTRIBUTING.md` ("Macros
are the last resort"): a new `define-*` needs a reason a function cannot
serve, a decision record, and a ch-26-style explanation of what it expands to;
the docs describe the dialect as four forms and the SRFIs; the macros live in
`core/`, not sprinkled through the domain.

**Warning sign.** A new `define-*` macro in `core/` with no decision record;
a teammate asking "what does this macro expand to?" and the answer not being
in ch. 26's style.

### R-06 — The "type system" is checks, not proofs

**What could go wrong.** The typed-looking parts are the parts the curse's
critics worry about most, and none of them is a proof: a `requires`/`ensures`
clause can be wrong or switched off (`contracts-enabled?`), and it sits on
eight boundary functions — `board-place`, `pressure`, `placement-score`,
`landing-row/from-heights*`, `bag-peek`, `receive-garbage`, `director-pace`,
`leash-throttle` — and nowhere in the per-cell hot paths; the property suite
is thirteen properties on one seeded source (25–100 generated runs each),
which can miss a rare shape.

**What mitigates it.** `tests/scm/domain-tests.scm` pins both directions of
the switch; the seeded source means a red run replays; `game-invariant?` in
`tests/scm/property-tests.scm` checks the whole game value after every step of
a random command run (the piece fits, the level is a function of the lines,
the board is the well's shape, the journal is a paper trail); the parity
sweep covers the fixed grid (all pieces × rotations × boards); decision 010
says plainly what a contract is not.

**Warning sign.** A new boundary function added with no contract; a property
that has never failed on any seed; a contract added inside a per-cell loop.

### R-07 — `else` arms and the exhaustiveness lint

**What could go wrong.** Most `variant-match` forms carry an `else` arm —
deliberately, where the matcher is partial by intent (a predicate over one
tag, a documented fallback, the `unknown-command` refusal). The danger is a
matcher that *means* to be complete but quietly leans on its `else`: a missing
case falls through instead of raising. The `SHS_LINT` load-time lint that names
missing cases is heuristic — a plain list can look like a tagged value.

**What mitigates it.** Small closed vocabularies; `variant-match`'s run-time
refusal is the guarantee. The game runs with the lint on: `tests/conftest.py`
sets `SHS_LINT=strict` for the suites, both CI jobs set it, and
`tests/test_scheme.py::test_partial_variant_match_raises_at_load` pins that a
partial match with no `else` is a red load. The complete matchers carry no
`else` (`mode-tag-of`, the screen, phase and side dispatches), so a missing
case there is a load error; tutorial ch. 27 documents the split.

**Warning sign.** A new variant case that no test notices; an `else` arm
returning `#f` where the code meant "all other cases"; a complete matcher
growing an `else` "for safety".

## C. The dialect's edges

### R-08 — The fast path leaves the dialect

**What could go wrong.** `host/ai_kernel.py` re-implements the Scheme planner
for speed. A rule change in one and not the other makes the production AI
differ from the tested one — and the kernel is the fast path the game actually
runs. The "everything is Scheme" claim has a Python hole in it.

**What mitigates it.** A parity sweep over all pieces × rotations × boards
(including a cavity), a hold-probe parity test against the Scheme
`best-one-ply-score`, and decision 003 recording why the duplication exists.

**Warning sign.** A planner change with no matching kernel change; the parity
test needing a new board to pass.

### R-09 — The interpreter is also the test runner

**What could go wrong.** A shslisp bug can make tests pass or fail wrongly —
the tests are executed by the same interpreter they exercise, and the dialect
is the only runtime.

**What mitigates it.** shslisp's own 1,330-test suite; the parity sweep
compares two independent implementations (Scheme planner vs Python kernel)
rather than one implementation against itself.

**Warning sign.** A test that passes under one interpreter version and fails
under another; a test that "fixes itself" after an interpreter upgrade.

## D. Keeping the dialect honest

### R-10 — Dialect docs drift

**What could go wrong.** 27 tutorial chapters, 10 decision records and a
glossary are a lot to keep true. Only the Scheme code blocks are fenced;
prose, tables and cross-references are reviewed by hand. We already fixed
several drifts: "26 chapters" vs 27, "nine records" vs ten, a split code
block in ch. 8, stale AI names.

**What mitigates it.** `tests/test_tutorial_snippets.py` parses every Scheme
block and checks a retired-identifier list; `docs/design-patterns.md` is
fenced the same way.

**Warning sign.** A rename that updates the code but not the prose; a chapter
that describes a function that no longer exists; a quirk in the interpreter
with no row in ch. 25.

### R-11 — Fences are partial

**What could go wrong.** The retired-identifier list in
`tests/test_tutorial_snippets.py` is manual (a new rename needs a new entry);
the purity fence is a text scan for host primitive names, which a clever alias
could evade; the export-usage scan is a token scan, so a local variable that
shares an export's name could mask a dead export.

**What mitigates it.** The snippet parser catches any Scheme block that stops
parsing; the fence tests catch the common cases; `tests/test_export_scan.py`
checks every library's `(export ...)` list against every other Scheme file and
the tests (19 libraries, 0 unused when it landed), so "0 unused exports" is a
checked claim, not a remembered one.

**Warning sign.** A rename that leaves an old name in prose or in a doc; an
export that nothing uses; a host name reached through an alias.

## E. Adoption

### R-12 — The dialect is a wall for a newcomer

**What could go wrong.** A teammate who knows R7RS (or Racket) still has to
learn four forms, a handful of quirks and a codebase vocabulary before the
code reads itself. A dialect that is only *documented* is still a wall; a
dialect that is *taught* is a ramp.

**What mitigates it.** The tutorial's reading paths, ch. 25 (three layers,
quirks, Racket/Guile shim), ch. 26 (how `define-variant` works), the glossary,
`docs/design-patterns.md`, and `answers.md` for the exercises.

**Warning sign.** A question the docs cannot answer; a contributor asking
what a form expands to; a newcomer starting at `scheme/` instead of at the
tutorial.

## What I would do first

Ordered by cost-to-close against impact. None of these is large. (Three
earlier entries are done: the pin — R-02 — the export scan — R-11 — and the
macro rule, now in `CONTRIBUTING.md` — R-05.)

1. **Keep ch. 25's quirks table current** — a new interpreter quirk gets a row
   and a decision record. *(R-03, R-10.)*
2. **When a rename touches dialect-facing names, add them to the
   retired-identifier list** in the snippet test. *(R-11.)*

## What is not a risk here

Worth saying so the register is not read as "everything is on fire":

- **No reader extensions.** The dialect is plain S-expressions — no `#lang`, no
  custom brackets — so every editor, paren-matcher and formatter works.
- **Hygienic `syntax-rules` only.** No `syntax-case`, no accidental capture.
- **The R7RS-small manifest gate is complete** (`KNOWN_MISSING` is empty): the
  dialect is four forms on top of a complete standard.
- **22 SRFIs** — the standard library is standard, not homegrown.
- **The pure core ports to Racket/Guile** (tutorial ch. 25's exercise).
- **No `eval` of data**; the game loads only `scheme/main.scm`.

## See also

- [Tutorial ch. 25 — the dialect and its quirks](tutorial/25-the-dialect.md)
- [Tutorial ch. 26 — how `define-variant` works](tutorial/26-how-variants-work.md)
- [Decision 003 — the kernel duplication and parity](decisions/003-kernel-duplication-and-parity.md)
- [Decision 004 — SRFI adoption](decisions/004-srfi-adoption.md)
- [Decision 007 — optional features not adopted](decisions/007-optional-features.md)
- [Decision 009 — main-thread frames](decisions/009-main-thread-frames.md)
- [Decision 010 — contracts](decisions/010-contracts.md)
- [Design patterns without the headaches](design-patterns.md) — what replaces
  the GoF catalogue here.
- [Glossary](glossary.md) — the words this code speaks in.
- [README — Known limits](../README.md#known-limits) — the non-dialect limits.





