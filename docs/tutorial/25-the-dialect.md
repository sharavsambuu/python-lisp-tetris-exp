# Chapter 25 — The dialect: shslisp vs R7RS

*The files it dissects: every `import` line in `scheme/`, and the
interpreter's `evaluator.py` / `prelude.scm` in the `shslisp` package.*

> **Where you are.** You have read a complete game written in a Scheme
> dialect. Before you take the style to another Scheme, you need to know
> which parts are **R7RS** (they travel), which are **SRFIs** (they travel
> with an import), and which are **shslisp's own** (they need a small shim
> or a rewrite).
>
> **By the end of this chapter you can** name every non-standard form the
> game uses, say what its standard equivalent is, and port the pure core
> (`domain/`) to Racket or Guile.

## 25.1 Three layers

Every name the game uses comes from exactly one of three places:

| Layer | Where it lives | Travels to another Scheme? |
|---|---|---|
| **R7RS-small** — `define-record-type`, `guard`/`raise`, `dynamic-wind`, `values`, `let-values`, `define-values`, `case-lambda`, `parameterize`, `when`/`unless`, `cond-expand`, `syntax-rules`, `define-library`/`import`/`include` | the standard | **Yes** — every R7RS implementation has them |
| **SRFIs** — 1, 26, 27, 28, 64, 88, 89, 125, 152, 158, 190, 197, 241 | `(import (srfi N))` | **Yes** — same number, same API (implementations vary in which SRFIs they ship) |
| **shslisp** — `define-variant`, `variant-match`, `tag-of`, `call-with-step-budget` | `shslisp/evaluator.py` | **No** — these are the interpreter's own |

Plus one wrinkle worth knowing: the **interaction environment** (the
top-level, where the conductor and the view live) is preloaded with a
*prelude* — `first`, `second`, `any`, `every`, `find`, `filter-map`,
`take-while`, `memoize`, `string-prefix?`, … and SRFI 158's generators —
while a **`define-library` scope sees only what it imports**. That is why
`domain/` files all start with `(import (scheme base) (srfi 1) …)` and the
conductor files do not need to.

## 25.2 The SRFIs, and how each arrives

| SRFI | What the game uses it for | How it arrives |
|---|---|---|
| 1 | `fold`, `filter`, `iota`, `list-index`, `take`, `drop`, `find`, `every`, `count`, `append-map` | `(import (srfi 1))` |
| 26 | `cut` — specializing the arrows (`(cut try-shift <> -1 0 #t)`) | `(import (srfi 26))` |
| 27 | `random-integer` — the seed for a fresh match (`new-seed`) | `(import (srfi 27))` |
| 28 | `format` — mode bounds, campaign keys, labels | `(import (srfi 28))` |
| 64 | `test-begin`/`test-equal`/`test-assert`/`test-error` — the test kit | `(import (srfi 64))` (tests only) |
| 88 | keywords — `cell:`, `board-x:`, `type:`, `key:`, `rows:` | `(import (srfi 88))` |
| 89 | `define*` — the keyword-taking constructors (`fall-by-one`, `profile-ref`, `landing-row/from-heights`) | `(import (srfi 89))` |
| 125 | `make-hash-table` — the locale table, the fit cache | `(import (srfi 125))` |
| 152 | `string-join`, `string-prefix?` | `(import (srfi 152))` |
| 158 | `make-coroutine-generator`, `gtake`, `generator->list`, `generator-fold` | `(import (srfi 158))` |
| 190 | `define-coroutine-generator` — the AI search's stepper | `(import (srfi 190))` |
| 197 | `chain` — one-shot coordinate pipelines (`centered-x`) | preloaded in the interaction env |
| 241 | `match` — the keymap, the award tables, `scoring-policy-for` | preloaded in the interaction env |
| 145 | `assume` — the assumption that compiles out unless `SHS_DEBUG` is set | preloaded by the DSL profile (`debug` feature) |
| 194 | `make-random-integer-generator`, `with-random-source` — the property suite's inputs | `(import (srfi 194))` (tests only) |
| 252 | `test-property` — a rule over generated inputs (25–100 runs) | `(import (srfi 252))` (tests only) |

The two *preloaded* ones are still standard SRFIs — a library that used
them would write `(import (srfi 241))`; the top level gets them for free
because the DSL's prelude installs them.

## 25.3 The four shslisp extensions, and what they become elsewhere

| shslisp | What it does | Racket | Guile |
|---|---|---|---|
| `(define-variant phase (title) (playing) (paused) (won) (over))` | declares a closed set: a constructor per case, `tag-field` accessors, a `phase?` predicate, and registers the tags so a non-exhaustive `match` can name them | `struct` per case + a union predicate | `(srfi 9)` records + a union predicate |
| `(variant-match v ((playing) #t) (else #f))` | dispatch on the tag; **refuses to fall through** when no clause matches and there is no `else`, naming the tag and the declared set | `match` (raises on no match) | `(ice-9 match)` `match` |
| `(tag-of event)` | the tag symbol of a tagged value | a struct predicate/accessor | a `match` arm |
| `(call-with-step-budget n thunk)` | run `thunk` under a fresh interpreter-step ceiling (the per-frame hang detector) | none — interpreter-specific | none |

The first two are the game's whole idea of "typed control flow", and they
are **about twenty lines of macro in another Scheme**. Here is the Racket
shim, complete:

```racket
#lang racket
;; A stand-in for shslisp's define-variant: one struct per case, one
;; union predicate. `struct` already gives `tag?` and `tag-field`
;; accessors; Racket's `match` already gives the exhaustive dispatch
;; (it raises "no matching clause" when nothing matches).
(define-syntax-rule (define-variant name (tag field ...) ...)
  (begin
    (struct tag (field ...) #:transparent)
    ...
    (define (name? v) (or (tag? v) ...))))

(define-variant phase (title) (playing) (paused) (won) (over))

(match (playing)
  [(playing) "live"]
  [(title) "menu"])
;; => "live"
```

In Guile it is the same shape with `(srfi 9)` records and `(ice-9 match)`.

## 25.4 Interpreter quirks to know before you port

These are real differences between shslisp 0.3.3 and a strict R7RS — each
one is recorded in `docs/decisions/` because the game ran into it:

| Quirk | What happens | Record |
|---|---|---|
| `quotient` / `modulo` accept inexact numbers | `(quotient 10.0 3)` works here; a strict R7RS raises | avoid: `(exact (round ...))` first |
| `make-parameter` is a single global cell | a `parameterize` that yields inside its extent leaks to another fiber | [007](../decisions/007-optional-features.md) |
| `call-with-continuation-prompt` runs its thunk on a fresh Python thread | a prompt around the frame put SDL's calls on the wrong thread; the game uses a raised sentinel instead | [009](../decisions/009-main-thread-frames.md) |
| `eq?` on tagged values is **identity**; `equal?` compares tag and fields | `(eq? (title) (title))` is `#f`; use `equal?` or `variant-match` | — |
| `match` has no `(or ...)` patterns | two-tag arms are written as two clauses; the wildcard is `(,_ #f)` | — |
| `string-prefix?` in the prelude is `(s prefix)`; SRFI 152's is `(prefix s)` | the opposite argument order | [004](../decisions/004-srfi-adoption.md) |
| `json-read` answers arrays as **vectors**; a nested single-entry `cons` collapses | use `json-object` for nested objects; `'()` writes as `[]`; `null` is the symbol `null` | [007](../decisions/007-optional-features.md) |
| Fibers are a cooperative baton; `thread-join!` has no timeout | no parallelism; the host must stay on the main fiber | [007](../decisions/007-optional-features.md) |

## 25.5 Exercise: port the pure core

The whole of `domain/` — `geometry`, `board`, `bag`, `modes`, `game`,
`plan`, `telemetry`, `director` — is R7RS + SRFI 1 + the two shslisp
extensions. That makes it a weekend port, and a good one:

0. (running project) Copy `scheme/domain/*.scm` into a Racket (or Guile)
   project, drop the `define-library` wrappers, and add the
   `define-variant` shim from 25.3.
1. Replace `(define-variant ...)` / `(variant-match ...)` — the shim is the
   whole change for `phase`, `event`, and `mode`.
2. Replace `(import (srfi 1))` with the host's own list library (Racket's
   `racket/list` has `foldl`, `filter`, `iota`, `index-of`; Guile's
   `(srfi 1)` is the same SRFI).
3. `define*` becomes Racket's `(define (f x #:kw [kw default]) ...)`; Guile
   keeps `(srfi 89)`.
4. Run `domain-tests.scm` — the assertions are ordinary Scheme; only the
   `(tetris ...)` imports change.

What the exercise teaches: **most of this code is plain Scheme**. The
dialect's contribution is a vocabulary mechanism and a step budget — not a
different language.

## 25.6 Where to go next

- **R7RS-small report** — the reference for everything in 25.1.
- **SICP** / **How to Design Programs** / **The Little Schemer** — the
  fundamentals this game assumes (recursion, higher-order functions,
  data as functions); this repo is the *next* book, not the first.
- **Chapter 26** — how `define-variant` is actually implemented, in about
  forty lines of the interpreter.

---

*Next: [How `define-variant` works](26-how-variants-work.md) — the macro in
forty lines of the interpreter, and the same macro in Racket.*
