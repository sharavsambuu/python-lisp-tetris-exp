# 010 — Runtime contracts: the dynamic half of Rattle's guardrails

**The idea.** Rattle (Anthropic's Rust-like dependently-typed language) attaches
`requires` / `ensures` clauses to functions and *proves* them; a verified build
has no undefined behavior for any input. shslisp is a dynamic tree-walking
Scheme: it can't prove anything — but it can **check** the same clauses at the
boundaries, name the function and the clause that broke, and switch the checks
off for a measured run. That is the half this game takes.

**What exists.** `scheme/core/contract.scm` — `(tetris contract)` — exports two
things:

- `contracts-enabled?` — a parameter, **#t** by default. The suites and the
  game run with checks on; a measured run turns them off with `parameterize`,
  the way Rattle's `--unproved` build does.
- `contract-violation` — `(contract-violation name which expr args)` raises
  `("contract violated" name clause expression-text values)` — the same
  list-of-irritants shape the game's other refusals use, so
  `describe-condition` renders it.

The form itself, `define/contract`, is a macro in an includable snippet,
`scheme/core/contract/macro.scm`:

```scheme
(define/contract (name arg ...)
  (requires req ...)       ; checked before the body; may be empty
  (ensures r ens ...)      ; checked after it; `r` names the result
  body ...)
```

`ensures` names the result with an identifier the *caller* writes (`r`, or any
name): shslisp's `syntax-rules` is hygienic and has no `syntax-case`, so a
macro cannot introduce an anaphoric binding — the name written in the clause is
the name the `let` binds. The function's parameters are in scope in both
clauses.

**Why a snippet and not a library export.** shslisp scopes `define-syntax` to
the library that writes it: a macro defined in one library cannot expand in
another (its template identifiers carry the defining library's marks — the same
note `core/rop.scm` makes about `result-do`). So the libraries that want the
form include the snippet **in their own scope** — `(include
"../core/contract/macro.scm")`, a library declaration — and a top-level file
loads it with `(load "core/contract/macro")`. The library keeps the runtime
(the switch and the violation), which imports cleanly everywhere.

**Where the contracts are attached.** Nine boundary functions of the pure
core, chosen for documented pre/postconditions and for being off the per-cell
hot paths:

| Function | requires | ensures |
|---|---|---|
| `board-place` (`domain/board.scm`) | the name is a piece or `'g`; every cell's column is inside the well | the answer is a fresh board (`not eq?`) |
| `pressure` (`domain/telemetry.scm`) | — | the documented range, 0 .. 1 |
| `placement-score` (`domain/plan.scm`) | `x` a column of the profile, cells on the profile, `ly` an integer row below the floor (above the ceiling is legal — garbage lifts a piece there), `rows` positive | the answer is a number |
| `landing-row/from-heights*` (`rules/pipeline/gravity.scm`) | every cell's column is inside the profile, `rows` positive | a row at or below `y` and below `rows`, or `#f` |
| `landing-row-at` (`rules/pipeline/gravity.scm`) | — | a row at or below the piece's current row and below `matrix-height`, or `#f` |
| `bag-peek` (`domain/bag.scm`) | `n` an exact non-negative integer | a list no longer than `n` |
| `receive-garbage` (`rules/pipeline/garbage.scm`) | `rows` a non-negative exact integer | the answer is `ok` — garbage never refuses |
| `director-pace` (`domain/director.scm`) | — | 1 (in the band) or inside `[low-pace, high-pace]` |
| `leash-throttle` (`domain/director.scm`) | — | 1 (in the band) or inside `[low-throttle, high-throttle]` |

`landing-row/from-heights` keeps its `rows:` keyword door; the contracted core
is the plain function behind it (`landing-row/from-heights*`), because
`define/contract` wraps a `define`, not a `define*`.

**What it is not.** A proof. A contract violation is a *bug report* — the
clause is checked, not guaranteed. The other rungs landed in `shslisp 0.3.3`:
the `variant-match` exhaustiveness lint runs in the suites and both CI jobs
(`SHS_LINT=strict` raises for a partial match with no `else` — it cannot be
shslisp's default, because a plain list shaped like a tagged value is
indistinguishable from one), SRFI 194 + 252 power `tests/scm/property-tests.scm`
(thirteen properties over generated inputs — the four boundary laws, probe
parity, command purity, the bag's permutation, the pressure range, plus the
invariant of the game value and the laws the comments state: the bank
conserves time, garbage rides the world up, the duel's exchange lands the net,
a decided duel stays decided), and SRFI 145 `assume` is preloaded by the DSL
profile for the invariants a contract is too heavy for.

**Limits of the form** (tutorial chapter 27 §27.8): `define/contract` binds one
value, so the multi-value functions (`board-clear`, `bag-next`, `advance-bank`)
are covered by properties instead; it wraps a `define`, not a `define*`; the
`ensures` result name is the caller's and shadows a parameter of the same
name; and `contracts-enabled?` is one global cell (shslisp's `make-parameter`
is not fiber-local), so the switch is dynamic extent.

**Alternatives considered.** SRFI 145 (`assume`) covers one check with no
postcondition and no switch; `define/contract` was kept because it names the
clause, checks `ensures` against a named result, and can be turned off as a
whole. SRFI 35 (typed conditions) would replace the raised list with a
condition hierarchy — the house style is the list, and `describe-condition`
already renders it. Racket's higher-order contract combinators (`->`, `and/c`,
`listof`) buy nothing here: the pure core's functions are first-order.
