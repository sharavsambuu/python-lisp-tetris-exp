# Design patterns without the headaches

*How this codebase answers the problems the GoF catalogue was written for —
with values, functions, closed vocabularies, and a macro instead of a class
hierarchy.*

> **Read this after** the tutorial's chapters [2](tutorial/02-closed-vocabularies.md)
> and [3](tutorial/03-the-railway.md) — or on its own if you are coming from
> an OOP language and wondering why a Tetris has no `Game`, `Board`, or
> `Piece` class.

## 0. Why the catalogue exists — and why most of it is a workaround

The 23 patterns in *Design Patterns* (1994) were written for C++ and
Smalltalk-era languages. They are recipes for three problems those languages
have:

1. **Behaviour lives in classes.** To vary one step of an algorithm you need
   an interface, a subclass, and something to inject it — Strategy, Template
   Method, Factory, Dependency Injection.
2. **State lives in mutable objects.** To change a mode, notify a listener,
   or snapshot a value you need State, Observer, Memento, and defensive
   copies.
3. **The compiler only sees types.** To add an operation without touching a
   class you need Visitor — and even then a new class breaks the compiler.

Peter Norvig's 1998 talk *Design Patterns in Dynamic Languages* scored the
catalogue against Lisp and Dylan: **16 of the 23 patterns are simpler or
invisible** in a language with first-class functions, code as data, cheap
immutable values, and generic dispatch. The other 7 are architecture —
module boundaries, the seam, the cache — and they still exist, just smaller.

A Lisp removes the first two root causes by design (a function is a value; a
value is not mutated) and replaces the third with **closed vocabularies**
(`define-variant` / `variant-match`) plus tests. This repository is a
complete demonstration: it has phases, commands, policies, observers,
factories, iterators and a state machine, and **no `Game` class, no `Board`
interface, no `State` hierarchy, no `Observer` list, no `Factory` and no
`Builder`** anywhere under `scheme/`.

## 1. The map

| GoF pattern | The OOP version | What this codebase does | Where | Powered by |
|---|---|---|---|---|
| **State** | `Phase` interface + five subclasses + a transition table | `(define-variant phase (title) (playing) (paused) (won) (over))` + `variant-match`; the phase is a field of the `game` value | `domain/game.scm` | `define-variant`, `variant-match` |
| **Command** | `ICommand` classes with `execute()` / `undo()` | the `command` variant; commands are data, dispatched by `apply-command`, journaled as facts | `rules/commands.scm`, `rules/pipeline/commands.scm` | `define-variant`, `>=>`, SRFI 26 `cut` |
| **Strategy** | an interface + one class per algorithm, injected | a function value (`paced-interval`), a constant record picked by `variant-match` (`scoring-policy-for`), a composed arrow (`>=>`) | `policies/gravity.scm`, `rules/scoring.scm` | first-class functions, records, SRFI 26 |
| **Template Method** | an abstract class with overridable steps | a higher-order function: `step-time` takes the fall arrow; `define/contract` takes the body | `rules/pipeline/gravity.scm`, `core/contract/macro.scm` | closures, `syntax-rules` |
| **Decorator** | a wrapper class implementing the same interface | `define/contract`, `guard`, `with-batch-abort`, `parameterize` | `core/contract/`, `conductor/arcade.scm` | macros, `dynamic-wind`, parameters |
| **Chain of Responsibility** | a linked list of handler objects | `result-bind` short-circuits; `>=>` composes arrows; `apply-commands` folds and keeps the last good state | `core/rop.scm`, `rules/pipeline/commands.scm` | `define-variant result`, closures |
| **Null Object** | a do-nothing implementation of the interface | `Result` / refusal values; `#f` from probes; `result-unwrap-or` | `core/rop.scm` | `define-variant`, `match` |
| **Visitor** | `accept(visitor)` + one visitor class per operation | `variant-match` over the event variant; the journal drain is a fold over events | `conductor/effects.scm` | `variant-match`, SRFI 1 `for-each` |
| **Observer** | subject + observer list + `notify()` | **journal as data**: the core appends facts; `drain-journal!` reads them once at the edge | `domain/game.scm`, `conductor/effects.scm` | records, SRFI 1 |
| **Memento / undo** | snapshot objects, caretakers | the `game` is an immutable value; a snapshot *is* the value; replay = seed + inputs | `domain/game.scm`, `rules/pipeline/arrows.scm` | records, copy-on-write |
| **Builder** | a fluent `Builder` with setters | `define*` keyword constructors + the `game-with` updater | `domain/game.scm` | SRFI 89 `define*`, SRFI 88 keywords |
| **Prototype** | `clone()` on every class | `game-with` / `config-with` copy the record; `restart-match` rebuilds from the config | `domain/game.scm`, `domain/modes.scm` | records |
| **Factory / Abstract Factory** | factory classes and methods | `config-from` on a `mode` variant; `new-game`; records built by plain functions | `domain/modes.scm`, `domain/game.scm` | `define-variant`, records |
| **Singleton** | `getInstance()` | a module-level binding in the conductor — deliberately edge-only; a `parameter` where it must be scoped | `conductor/arcade.scm`, `core/contract.scm` | `define`, `make-parameter` |
| **Dependency Injection** | constructor injection, a container | pass functions and values; `parameterize` for ambient context; the seam's `install_primitives` | `host/pygame_host.py`, `tests/scm/fake-host.scm` | closures, parameters |
| **Facade** | a class hiding a subsystem | a `define-library` export list — the only names another module can see | every `scheme/` library | `define-library` |
| **Adapter / Bridge** | one class per third-party API | the host seam: `PygameHost.primitives()`; `fake-host.scm` is a second implementation of the same contract | `host/pygame_host.py`, `tests/scm/fake-host.scm` | the seam + the fence test |
| **Iterator** | `Iterator` interface with `next()` / `hasNext()` | SRFI 158/190 generators: `bag-generator`, `make-search-coro` | `domain/bag.scm`, `conductor/ai/search.scm` | SRFI 158, SRFI 190 |
| **Flyweight / Proxy / Lazy** | shared instances, lazy wrappers | the `fit-cache` hash table; identity caches; `memoize`; `delay` / `force` | `presentation/view/layout.scm`, `presentation/fx.scm` | SRFI 125, `(scheme lazy)` |
| **Interpreter** | an `Expression` hierarchy + `interpret()` | the language itself: macros, commands as data, `match` tables | `rules/commands.scm`, `core/` | homoiconicity, SRFI 241, `syntax-rules` |
| **Enum / Type Object** | `enum` + a `switch`; a "type object" class | `define-variant mode`, `define-variant event`, `define-variant screen`, … | all over `scheme/` | `define-variant`, `variant-match` |

## 2. Behaviour is a value

The whole Strategy family exists because in an OOP language *behaviour* has
to live inside an object. In a Lisp a function is already a value, so the
pattern collapses to "pass the function".

### 2.1 Strategy — a function, a record, or an arrow

**The OOP version.** `interface ScoringPolicy { int clearMult(); ... }`, four
classes, a `PolicyFactory`, and a `Game` that holds a `ScoringPolicy`
reference. Adding a mode touches five files.

**Here.** A policy is a **constant record**, chosen by a `variant-match`:

```scheme
(define-record-type scoring-policy
  (make-scoring-policy soft-row hard-row clear-mult combo-mult b2b-halves garbage-row)
  scoring-policy?
  (soft-row policy-soft-row)
  (hard-row policy-hard-row)
  (clear-mult policy-clear-mult)
  (combo-mult policy-combo-mult)
  (b2b-halves policy-b2b-halves)
  (garbage-row policy-garbage-row))

(define marathon-policy (make-scoring-policy 1 2 1 1 3 0))
(define sprint-policy   (make-scoring-policy 0 0 2 1 3 0))
(define ultra-policy    (make-scoring-policy 1 2 1 2 4 0))
(define cheese-policy   (make-scoring-policy 0 0 1 1 3 200))

(define (scoring-policy-for mode)
  (variant-match mode
    ((marathon) marathon-policy)
    ((sprint) sprint-policy)
    ((ultra) ultra-policy)
    ((cheese) cheese-policy)
    ((survival) survival-policy)
    ((zen) zen-policy)
    (else marathon-policy)))
```

A new mode is a `define-variant mode` case and one arm here — one declaration
and one decision, not a class hierarchy. The other Strategy shape is a plain
**function value**: the pacing policy is a function of level and pace.

```scheme
(define (paced-interval level pace)
  (max curve-floor
       (exact (round (* pace (drop-interval level))))))
```

And the third shape is a **composed arrow**: the pipeline builds its commands
once at load with the fish operator `>=>` and SRFI 26's `cut` — a command
*is* a function from state to `Result`.

```scheme
(define left-loud  (>=> falling (cut try-shift <> -1 0 #t)))
(define left-quiet (>=> falling (cut try-shift <> -1 0 #f)))
;; ... right, down, rotate, drop and hold are built the same way
```

**What it prevents.** No interface, no subclass, no injection; a policy is
inspectable data (`(policy-clear-mult (scoring-policy-for (ultra)))`), so a
test asserts the numbers instead of mocking a class.

### 2.2 Command — commands are data, not objects

**The OOP version.** An `ICommand` interface with eight classes
(`LeftCommand`, `RotateCwCommand`, …), an `execute()` and an `undo()` each,
a key map holding instances, and a history stack for undo.

**Here.** A `command` is a value of a closed variant:

```scheme
(define-variant command
  (left) (right) (down) (rotate-cw) (rotate-ccw) (hard-drop) (hold-piece) (restart))
```

The dispatch is one `variant-match`; the "undo" is free because the state is
a value — the old state is simply still there:

```scheme
(define* (apply-command state command (loud: loud? #t))
  (variant-match command
    ((left)       ((if loud? left-loud left-quiet) state))
    ((right)      ((if loud? right-loud right-quiet) state))
    ((down)       ((if loud? down-loud down-quiet) state))
    ((rotate-cw)  (rotate-cw-arrow state))
    ((rotate-ccw) (rotate-ccw-arrow state))
    ((hard-drop)  (hard-drop-arrow state))
    ((hold-piece) (hold-arrow state))
    ((restart)    (ok (restart-match state)))
    (else         (err (unknown-command)))))
```

A command is also a **fact**: `apply-command` returns `(ok state')` or
`(err refusal)` — the refusal (`(wall)`, `(unknown-command)`, …) is data the
caller can log, count or render. The key map is data too (`match` on string
literals, SRFI 241):

```scheme
(define (key->command key)
  (match key
    ("left" (left)) ("right" (right)) ("down" (down))
    ("up" (rotate-cw)) ("x" (rotate-cw)) ("z" (rotate-ccw))
    ("space" (hard-drop)) ("shift" (hold-piece)) ("c" (hold-piece))
    ("r" (restart))
    (,_ #f)))
```

**What it prevents.** No `execute()`/`undo()` pair, no history stack, no
command objects — a test can call `(apply-command game (hard-drop))` directly,
and a replay is a list of values.

### 2.3 Template Method — a function that takes the varying step

**The OOP version.** `abstract class Frame { final void step() { poll(); ai();
gravity(); draw(); } protected abstract void draw(); }` — a base class whose
subclasses override the holes.

**Here.** The varying step is a **parameter**. `step-time` takes the arrow
that a gravity tick runs; `with-batch-abort` takes the thunk of the whole
batch; `define/contract` takes the body:

```scheme
(define (with-batch-abort thunk)
  (guard (e ((eq? e 'screen-changed) 'screen-changed))
    (dynamic-wind
      (lambda () (set! *batch-depth* (+ *batch-depth* 1)))
      thunk
      (lambda () (set! *batch-depth* (- *batch-depth* 1))))))
```

**What it prevents.** No abstract base class, no `super()` ordering rules, no
fragile-method problem — the sequence and the hole are both visible at the
call site.

### 2.4 Decorator — wrap the body, not the class

**The OOP version.** `class LoggingRepository implements Repository` wrapping
another `Repository`, and one such wrapper per concern; each must re-declare
every method of the interface.

**Here.** Three forms, all shorter than a wrapper class:

- **A macro wraps a definition.** `define/contract` puts a check around a
  `define` without changing its name or its callers:

  ```scheme
  (define/contract (board-place board name cells)
    (requires (memq name (cons 'g piece-names))
              (every (lambda (cell)
                       (and (exact-integer? (car cell))
                            (>= (car cell) 0)
                            (< (car cell) matrix-width)))
                     cells))
    (ensures r (not (eq? r board)))
    ...)
  ```

  The contract is the `requires`/`ensures` pair; the switch is a parameter
  (`contracts-enabled?`), so a measured run turns every check off at once —
  `(parameterize ((contracts-enabled? #f)) ...)`.

- **`guard` wraps a computation** with a handler — the "catch" decorator
  without a class: `(guard (e ((eq? e 'screen-changed) 'screen-changed)) ...)`.
- **`>=>` composes arrows**: `(>=> falling (cut try-shift <> -1 0 #t))` is a
  "slide then, if it worked, announce" decorator — one line, and the same
  decorator works on any arrow.

**What it prevents.** No wrapper class per concern, no interface to
re-implement, no ordering puzzle — the decorator is the `define` or the
composition, and the un-decorated version is still callable in a test.

### 2.5 Chain of Responsibility — `result-bind` is the whole chain

**The OOP version.** `Handler` base class with a `next` pointer; each concrete
handler decides whether to pass the request along.

**Here.** The railway is the chain. `result-bind` runs the next arrow **only
on the success rail**, and `>=>` builds the chain out of functions:

```scheme
(define-variant result (ok value) (err reason))

(define (result-bind r f)
  (if (result-ok? r) (f (ok-value r)) r))

(define (>=> f g)
  (lambda (x) (result-bind (f x) g)))
```

A burst of commands is a fold that *keeps the last good state and goes on* —
a wall cancels one command, never the frame's input:

```scheme
(define (apply-commands state commands)
  (fold (lambda (command acc)
          (let ((result (result-bind acc (cut apply-command <> command))))
            (if (result-ok? result) result acc)))
        (ok state)
        commands))
```

**What it prevents.** No handler list, no `next.handle()` calls, no null
checks — the refusal is a value that stops the chain by construction, and
every arrow is independently testable.

### 2.6 Null Object — a refusal is a value, not a missing object

**The OOP version.** `NullLogger`, `NullPolicy`, a do-nothing implementation
of every interface so that "absent" can be called safely.

**Here.** "Absent" is `#f` from a probe, or an `(err refusal)` on the railway.
`result-unwrap-or` supplies the default, and `variant-match`/`match` force the
caller to name what "nothing" means (`(,_ #f)`, `(else ...)`). A missing
active piece is `#f` — `(if (not (game-active-piece game)) #f ...)` — not a
`NullPiece` object with `isNull() == true`.

**What it prevents.** No null-object classes; the absence is checked once, by
a predicate or a `variant-match`, and a forgotten check is caught by the
closed vocabulary, not by a `NullPointerException` three frames later.

## 3. Dispatch without double dispatch

The State family exists because a mode is an object whose class decides what
each method does. In a Lisp a mode is a **tag in a value**, and the decision
is a pattern match that names every case.

### 3.1 State — the phase is a field, not a subclass

**The OOP version.** `interface Phase { Phase onTick(); Phase onInput(); }`,
five classes, a transition table, and a `Game` that delegates every call to
its current `Phase`.

**Here.** Five constructors, one declaration, and the phase is a field of the
`game` value:

```scheme
(define-variant phase (title) (playing) (paused) (won) (over))

(define (playing? game)
  (variant-match (game-phase game)
    ((playing) #t)
    (else #f)))
```

A transition is a new value: `(game-with game phase: (paused))`. There is no
"current state object" to swap, no method to delegate to, and the whole
machine is testable as data: `(equal? (game-phase g) (paused))`.

**What it prevents.** No `Phase` interface, no five classes, no delegation
boilerplate; adding a phase is a constructor and every `variant-match` that
was exhaustive is now loud (the `SHS_LINT=strict` lint the suites run under
raises at load time when a declared union's case is missing).

### 3.2 Visitor — `variant-match` is the visitor

**The OOP version.** `interface Shape { void accept(Visitor v); }`, a
`Visitor` interface with one method per operation, and an implementation per
operation. Adding an operation costs a class; adding a shape breaks every
visitor.

**Here.** The data is a closed variant and the operation is a pattern match.
The journal's vocabulary is one closed set:

```scheme
(define-variant event (spawned what) (locked what) (dropped distance)
                      (moved) (soft-dropped) (rotated) (hold-swapped)
                      (cleared rows back-to-back?) (scored points)
                      (combo n) (b2b) (level-up n) (victory)
                      (restarted) (paced n) (garbage n) (game-over))
```

and the edge reads it with a fold over the facts — the "visitor" is an
ordinary lambda:

```scheme
(define (drain-journal! game)
  (let ((events (reverse (game-journal game))))
    (for-each
     (lambda (event)
       (variant-match event ((locked _) (set! *pieces-locked* (+ *pieces-locked* 1))) (else #f)))
     events)
    (sfx-journal! events)
    (award-journal! events)
    (journal-drained game)))
```

`variant-match` refuses to fall through when no clause matches and there is no
`else`, naming the tag and the declared set — so a new event is loud at the
one place that must handle it, without a visitor class.

**What it prevents.** No double dispatch, no `accept()`, no visitor class per
operation; adding an operation is a new function over the same variant, and
adding a case is a new constructor that every exhaustive matcher will report.

### 3.3 Interpreter — the language is the interpreter

**The OOP version.** An `Expression` hierarchy (`Number`, `Add`, `Multiply`),
an `interpret(Context)` method on every class, and a parser that builds the
tree. A new expression is a new class; a new operation is a visitor.

**Here.** Code is data, so the interpreter is the evaluator and the "AST" is
the source. The game uses that in three ways:

- **Macros are the compiler.** `define-variant` turns a declaration into
  constructors, accessors, a predicate and a tag table; `variant-match` turns
  a set of clauses into a dispatcher that knows the declared set. Writing a
  new closed vocabulary is one form, not a class per case.
- **Rules are data.** Commands, events, refusals, modes, screens and menu
  actions are variant values; the key map is a `match` table over strings;
  the award table is a `match` over integers (SRFI 241):

  ```scheme
  (define (line-points rows)
    (match rows
      (1 100) (2 300) (3 500) (4 800) (,_ 0)))
  ```

- **The pipeline is a fold over command values.** `apply-command` dispatches
  a data value onto an arrow; `apply-commands` folds a list of them; the
  journal records what happened as more data.

**What it prevents.** No `Expression` class hierarchy, no `interpret()`
methods, no parser for a bespoke rule format — the rules *are* the language,
and a new rule is a new constructor plus the arms that handle it.

### 3.4 Enum / Type Object — a closed set is one declaration

**The OOP version.** An `enum Mode { MARATHON, SPRINT, ... }` plus a `switch`
in every function that cares, or a "type object" class with one instance per
mode and virtual methods on it.

**Here.** `define-variant` declares the set once and every dispatch is a
`variant-match` over the same constructors:

```scheme
(define-variant mode (marathon) (sprint) (ultra) (cheese) (survival) (zen))
```

The mode travels as a value — a `mode` is a field of the config, the scoring
policy is chosen by `variant-match mode`, the attack table, the cheese
configuration and the zen restart all dispatch on the same variant. A new
mode is one constructor and the exhaustive matchers tell you every place that
must decide what it means:

```scheme
(define (config-from name options)
  (let loop ((config (config-with (default-config) mode: (mode-from-name name)))
             (opts options))
    ...))
```

`config-from` is also where a typo becomes a named refusal: a malformed
option raises `("mode option is not a (key value) pair" option)`, never a
silent default.

**What it prevents.** No `switch` duplicated across files, no `ClassCastException`,
no "add an enum value and find the two forgotten switches at runtime" — the
set is one declaration and the matchers name the cases they know.

## 4. Change without mutation

The Observer family exists because state lives in mutable objects that must
tell other mutable objects about themselves. Here the state is a value and
the "notification" is a list of facts inside it.

### 4.1 Observer — the journal is the subject, the drain is the observer

**The OOP version.** `class Game { List<Listener> listeners; void lock() {
...; for (var l : listeners) l.onLocked(); } }` — every producer knows the
listener interface, and a test must mock the listener to see what happened.

**Here.** The core **appends facts** to a journal carried in the `game`
value; it never calls a listener. The edge reads the journal once per frame
and does the speaking, the flash, the shake and the sound:

```scheme
;; domain/game.scm — the core journals, it does not notify
(define (with-event game event)
  (game-with game journal: (cons event (game-journal game))))

;; conductor/effects.scm — the edge drains once
(define (drain-journal! game)
  (let ((events (reverse (game-journal game))))
    (sfx-journal! events)
    (award-journal! events)
    (journal-drained game)))
```

There is no `Listener` interface, no `addListener`, no `notify()`; the facts
are values, so a test asserts `(memq (combo 3) (game-journal g))` instead of
verifying a mock.

**What it prevents.** No observer list, no memory leaks from unregistered
listeners, no re-entrancy — and the journal doubles as an audit log, a replay
source and a test oracle.

### 4.2 Memento / undo — a snapshot is just the value

**The OOP version.** `class GameMemento { private final State state; }`, a
`Caretaker` stack, `save()`/`restore()` methods and deep-copy bugs.

**Here.** Every state is immutable: `game-with` returns a **new** record and
the old one is untouched, so a snapshot is the value itself:

```scheme
(define (game-with game . kvs)
  (if (null? kvs)
      game
      (let ((phase (game-phase game)) (board (game-board game))
            (score (game-score game)) (lines (game-lines game))
            ;; ... the other fields, each named after its accessor
            )
        (let loop ((rest kvs))
          (cond
            ((null? rest)
             (make-game phase board ... score lines ...))
            ((null? (cdr rest))
             (raise (list "game-with: keyword without a value" (car rest))))
            (else
             (let ((keyword (car rest)) (value (cadr rest)))
               (case keyword
                 ((board:) (set! board value))
                 ((score:) (set! score value))
                 ((phase:) (set! phase value))
                 ;; ... one arm per field
                 (else (error "game-with: unknown keyword" keyword)))
               (loop (cddr rest)))))))))
```

Undo is `(let ((before game)) ...)`; replay is the seed plus the inputs; the
tests keep old states around without copying them.

**What it prevents.** No memento class, no deep copy, no "someone mutated
the snapshot" bug — immutability is the memento.

### 4.3 Builder / Prototype — keywords and an updater

**The OOP version.** `new GameBuilder().withSeed(7).withMode(MARATHON).build()`
— a builder class per aggregate, and a `clone()` per class for "copy with one
change".

**Here.** The constructor takes **keywords** (SRFI 89 `define*` + SRFI 88
keywords) with defaults, and the updater is one function for all fields:

```scheme
(define* (new-game (seed: seed 20261101)
                   (level: start-level #f)
                   (mode: mode-name 'marathon)
                   (options: options '()))
  ...)
```

```scheme
;; a transition says what changed and nothing more
(game-with game score: (+ score 800) lines: (+ lines 4))
```

`game-with` is the "builder" *and* the "prototype": it starts from the current
value, replaces only the named fields, and refuses an unknown keyword by
name. `config-with` does the same for a mode config; `restart-match` rebuilds
a fresh game from the config.

**What it prevents.** No builder class, no telescoping constructors, no
`clone()` — a named-argument constructor plus one updater covers both
patterns, and a bad keyword is an error with the keyword in it.

### 4.4 Singleton — a module binding, and why it stays at the edge

**The OOP version.** `Game.getInstance()` — a static field, a private
constructor, and global mutable state hidden behind a method.

**Here.** The conductor's state is a **module-level binding** in the edge
file — `(define *current-screen* (title-screen))`, `(define *game* (new-game))`
— because the edge *is* the place where "the one running session" lives.
Anything that must be scoped is a **parameter** instead, so a test or a
measured run can rebind it without touching the global:

```scheme
;; core/contract.scm
(define contracts-enabled? (make-parameter #t))

;; a test or a measured run
(parameterize ((contracts-enabled? #f))
  ...)
```

The pure core has no singletons at all: a `game`, a `board`, a `bag` are
values passed as arguments.

**What it prevents.** No `getInstance()`, no hidden static state inside the
domain — the one global is at the edge where it belongs, and the scoped switch
is a parameter rather than a setter.

## 5. Creation and wiring without factories

### 5.1 Factory Method / Abstract Factory — a function that returns a record

**The OOP version.** `interface ModeFactory { Config create(); }`, one factory
class per mode, an abstract factory to pick a family, and a registry of
factories.

**Here.** A **function** over the `mode` variant returns a record:

```scheme
(define (config-from name options)
  (let loop ((config (config-with (default-config) mode: (mode-from-name name)))
             (opts options))
    (if (null? opts)
        config
        (let ((option (car opts)))
          (if (not (and (pair? option)
                        (symbol? (car option))
                        (pair? (cdr option))
                        (null? (cddr option))))
              (raise (list "mode option is not a (key value) pair" option))
              (loop (checked-option config (car option) (cadr option))
                    (cdr opts)))))))
```

`new-game` / `started-game` are the same shape: a `define*` function that
builds a record. A mode's whole "family" — its scoring policy, its attack
table, its win condition, its option bounds — is a `variant-match` over the
same `mode` value, not a factory class.

**What it prevents.** No factory classes, no registry, no `AbstractFactory`
hierarchy — a constructor is a function, a family is a variant, and a typo is
a named refusal with the offending value in it.

### 5.2 Dependency Injection — pass the function, or parameterize it

**The OOP version.** A DI container, constructor injection, interfaces for
everything, and a test that builds a graph of mocks.

**Here.** There is nothing to inject because nothing hides its dependencies:

- **A function takes what it needs.** `step-time` takes the gravity arrow;
  `apply-command` takes the state and the command; the view's painters take
  the `game` and the host primitives.
- **Ambient context is a parameter.** `contracts-enabled?` is read by every
  contract, and `parameterize` scopes it to a dynamic extent — the container
  is one form.
- **The host is a value.** `PygameHost.primitives()` is a list of
  `(name . callable)` pairs installed once; `fake-host.scm` is the same list
  in pure Scheme. A test does not mock the host, it *swaps* the host.

**What it prevents.** No container, no interface per dependency, no mock
graph — the seam is a list, and the test's "mock" is a second implementation
of the same contract.

### 5.3 Facade / Adapter / Bridge — the library and the seam

**The OOP version.** A `Facade` class over a subsystem, an `Adapter` per
third-party API, a `Bridge` to split abstraction from implementation.

**Here.** Two mechanisms do all three jobs:

- **The library is the facade.** A `define-library`'s export list is the only
  vocabulary another module can see; the purity fence (`tests/test_scheme.py`)
  fails if a pure library names a host primitive. A facade is an export list,
  not a class.
- **The seam is the adapter and the bridge.** `host/pygame_host.py` publishes
  one closed list of primitives; the Scheme side never imports pygame, and
  Python never imports `scheme/`. The bridge between the two worlds is the
  primitive table:

  ```python
  def primitives(self) -> list:
      """The vocabulary this host publishes, as (name, callable) pairs."""
      return [
          ("open-window!", self.open_window),
          ("draw-rect!", self.draw_rect),
          ("draw-rects!", self.draw_rects),
          ("draw-text!", self.draw_text),
          ("present!", self.present),
          ("tick!", self.tick),
          ("poll-events!", self.poll_events),
          # ...
      ]
  ```

  The fake host implements the same names in Scheme, so the game runs
  headless with no adapter objects at all — just two implementations of one
  contract.

**What it prevents.** No adapter class per library, no facade object, no
bridge hierarchy — an export list and a declared primitive table, both
pinned by a test.

## 6. Iteration and laziness without iterators

### 6.1 Iterator — generators, resumable across frames

**The OOP version.** `interface Iterator<T> { boolean hasNext(); T next(); }`,
an inner class per collection, and a `ConcurrentModificationException` if
anything mutates during the walk.

**Here.** SRFI 158 generators and SRFI 190 coroutine generators. The bag's
future is a generator over a pure value — the domain keeps `bag-next` as the
source of truth, and the view reads three pieces lazily:

```scheme
(define (bag-generator bag)
  (make-coroutine-generator
   (lambda (yield)
     (let loop ((st bag))
       (let-values (((piece next) (bag-next st)))
         (yield piece)
         (loop next))))))
```

The AI's search is the same idea with a reason to pause — a coroutine that
yields `'pending` when its per-frame budget runs out and resumes next frame:

```scheme
(define-coroutine-generator (make-search-coro game weights budget)
  (let sweep-loop ()
    (if (not (score-placements! game weights budget))
        (begin (yield 'pending) (sweep-loop))
        #f))
  (choose-top-candidates!)
  ;; ... the lookahead pass, yielding 'pending while it has budget
  (yield (choose-plan!)))
```

The view calls `(generator->list (gtake (bag-generator bag) 3))`; the search
is stepped once per frame with `(*search-coro*)`.

**What it prevents.** No iterator class, no `hasNext()`/`next()` pair, no
concurrent-modification exception — the collection is a value and the walk is
a function; a coroutine is an iterator that can *pause between frames*.

### 6.2 Flyweight / Proxy / Lazy — caches, sharing, and `delay`

**The OOP version.** A `FlyweightFactory` returning shared instances, a
`Proxy` class per lazy object, a `Lazy<T>` wrapper.

**Here.** Three ordinary tools:

- **A hash table is the flyweight factory.** The view's fit cache (SRFI 125)
  keys a measured text size by `(s size max-w)` and replaces itself when it
  outgrows its bound:

  ```scheme
  (define *fit-cache* (make-hash-table equal?))

  (define (fit-size s size max-w)
    (let ((key (list s size max-w)))
      (or (hash-table-ref/default *fit-cache* key #f)
          (let ((sz (let loop ((cur size))
                      (if (or (<= cur 10) (<= (text-width s cur) max-w))
                          cur
                          (loop (- cur 1))))))
            (when (> (hash-table-size *fit-cache*) 48)
              (set! *fit-cache* (make-hash-table equal?)))
            (hash-table-set! *fit-cache* key sz)
            sz))))
  ```

- **Identity is the proxy check.** The view remembers the last drawn board and
  cells and skips repainting when they are `eq?` — the "proxy" is a pointer
  comparison.
- **`delay` / `force` and `memoize`** are in `(scheme lazy)` and the prelude —
  one line each where a computation should happen once.

**What it prevents.** No flyweight factory, no proxy class, no `Lazy<T>` — a
hash table, an `eq?` check, and a form.

## 7. What replaces the type system

The patterns above lean on something an OOP language gets from its compiler.
Here is what carries that weight instead:

| What the compiler gives an OOP language | What carries it here |
|---|---|
| `interface` / abstract base class | a closed `define-variant` + functions over it; or a higher-order function |
| `enum` | `define-variant` (one declaration, constructors, `tag-of`, a tag table) |
| exhaustive `switch` | `variant-match` (refuses to fall through, naming the tag and the declared cases) — plus the `SHS_LINT=strict` load-time lint the suites and CI run under |
| `instanceof` / downcast | `variant-match` / `match`; `tag-of` when a tag is all you need |
| checked exceptions | `(tetris result)` — `ok` / `err`, `>=>`, `result-bind`; `raise`/`guard` with named irritants for the rest |
| `null` / `Optional<T>` | `#f` from probes; `(err refusal)`; `result-unwrap-or` |
| `assert` / preconditions | `define/contract`'s `requires` / `ensures`, switchable off with `contracts-enabled?` |
| generics | ordinary polymorphic functions; records; a `variant` where the shapes differ |
| unit tests for types | property tests (`tests/scm/property-tests.scm`, SRFI 252 over SRFI 194) + contracts + the parity sweep |
| access modifiers / module boundaries | `define-library` export lists + the purity fence (`tests/test_scheme.py`) |
| `static final` constants | `define` — records are immutable by convention |
| a build that fails on a missing case | the suite: `variant-match` raises at run time; `SHS_LINT=strict` (on in the suites and CI) raises at load time |

The important line is the last one. A dynamic language does not get
exhaustiveness for free: it gets it from **closing the vocabulary** and from
**tests that make a forgotten case loud**. That is the trade this codebase
makes everywhere — the vocabulary is declared once, the matchers are written
by pattern, and a contract or a property test pins what the type system
would have said.

## 8. What the patterns still are — the honest part

The headaches don't vanish; they move. The price of this style is **data-shape
discipline**:

- **Keep the vocabularies closed.** A `variant-match` with `(else ...)` buys
  compatibility and costs the loud failure — the tutorial's chapter 2 makes
  this point with the game's own history. When a union is complete, leave the
  `else` out so the matcher can tell you what is missing.
- **Write the invariants down.** No compiler checks that `pressure` is in
  0 … 1 or that `board-place` returns a fresh board — `define/contract` and
  the property suite do.
- **Test the seam twice.** `fake-host.scm` and `host/pygame_host.py` are two
  implementations of one contract; a disagreement between them is a finding,
  not noise.
- **Record the decisions.** `docs/decisions/` exists because the *reason* a
  rule is the way it is (b2b semantics, the well edge, the main-thread frames)
  is not visible in the code.

And a few patterns remain as real shapes, just smaller: **module boundaries**
(the `define-library` DAG and the purity fence), **the seam** (an adapter,
one closed list), **the cache** (a flyweight, a hash table), **the record**
(a data class, one form). The Lisp win is that the remaining structure is
about the problem, not about the language's missing features.

## 9. The SRFIs and language features behind the answers

Each row is a tool doing one of the jobs a class hierarchy would do in an OOP
codebase.

| SRFI / form | What it retires | Where it shows up here |
|---|---|---|
| `define-variant` / `variant-match` / `tag-of` (shslisp) | `enum` + `switch`, State, Visitor, the type-object class | `phase`, `event`, `refusal`, `command`, `mode`, `screen`, `menu-action`, `side`, `drop-kind`, `search-phase`, `popup-kind`, `origin`, `winner` |
| `match` (SRFI 241) | a lookup table as a class or a `Map` | `key->command`, `line-points`, the award table, `menu-key!` |
| SRFI 89 `define*` + SRFI 88 keywords | the Builder class, the options object | `new-game`, `apply-command`'s `loud:`, `landing-row/from-heights`'s `rows:`, `draw-hint!`'s `rows:` |
| SRFI 26 `cut` | a Strategy class per partial application | `(cut try-shift <> -1 0 #t)`, the precomputed command arrows |
| SRFI 1 (`fold`, `every`, `find`, `count`, `iota`, `for-each`) | a visitor loop or an iterator class | `apply-commands`, `drain-journal!`, the grid math |
| SRFI 125 hash tables | the Flyweight factory / the `HashMap` field | `locale.scm`'s lookup table, the view's `fit-cache` |
| SRFI 158 + SRFI 190 generators | the Iterator class, the "lazy list" wrapper | `bag-generator`, `make-search-coro` (a coroutine that pauses per frame) |
| SRFI 197 `chain` | a one-shot pipeline of helper methods | `centered-x` in the view (never in a hot loop — §12.5's scar) |
| SRFI 27 `random-integer` | a seeded PRNG service | `new-seed`; the domain's own Lehmer stream stays the replayable future |
| SRFI 28 `format` | a `toString()` builder | error hints, menu labels |
| SRFI 152 `string-join` | a hand-rolled join loop | `modes.scm`, `campaign.scm` error hints |
| SRFI 64 test runner | a home-grown assertion framework | `tests/scm/testkit.scm` |
| SRFI 145 `assume` | an `assert` that stays in release | preloaded by shslisp 0.3.3's DSL profile; the cheap check for the hot paths a contract is too heavy for |
| SRFI 194 + SRFI 252 | the "we tested it on one example" claim | `tests/scm/property-tests.scm`: thirteen properties, 25–100 generated runs each |
| `define/contract` + `contracts-enabled?` (this repo) | `assert` / `Preconditions.checkArgument` / an interface's javadoc | the nine boundary functions: `board-place`, `pressure`, `placement-score`, `landing-row/from-heights*`, `landing-row-at`, `bag-peek`, `receive-garbage`, `director-pace`, `leash-throttle` |
| `(tetris result)` (`ok` / `err` / `>=>` / `result-bind`) | checked exceptions, the Null Object, Chain of Responsibility | every transition in `rules/pipeline/` |
| `parameterize` + `make-parameter` | a configuration singleton / a DI container | `contracts-enabled?` (the contract switch), scoped in tests and measured runs |
| `guard` / `raise` with irritants | a hierarchy of exception classes | refusals from `modes.scm`, the conductor's messages, `contract-violation` |
| `define-library` + export lists | a Facade class / package-private | every `scheme/` library; the purity fence in `tests/test_scheme.py` |
| `syntax-rules` (hygienic macros) | a code generator, a template method at compile time | `define-variant`, `define/contract`, the test kit's `tk-check` |

## 10. A checklist: when you reach for a class, ask first

1. **Is the behaviour a function?** Then pass the function — you do not need
   an interface and a class per implementation.
2. **Is the thing a closed set of shapes?** Declare a `define-variant` and
   `variant-match` it; leave the `else` out so the matcher tells you what is
   missing.
3. **Is the state a value?** Make a record and an updater (`-with`); do not
   mutate, do not clone.
4. **Does something need to react to what happened?** Append a fact to a
   journal and read it once at the edge — do not call a listener.
5. **Is it a family of constants?** A record per member, chosen by
   `variant-match` on the variant — not a subclass per member.
6. **Is it a creation with options?** A `define*` keyword constructor plus an
   updater — not a Builder class.
7. **Is it a lookup?** A `match` table, an `assq` alist, or a hash table —
   not a factory or a `Map` field.
8. **Is it a sequence?** A generator (`make-coroutine-generator`) — not an
   iterator class; a coroutine if it must pause.
9. **Is it a boundary?** An export list or a primitive table — not a facade
   or an adapter class.
10. **Is it an invariant?** `define/contract`, a property test, or a named
    refusal — not a comment.

## 11. Try it — and where to read next

**Exercises** (answers in [answers.md](tutorial/answers.md) where the
tutorial covers the same ground):

1. Take one `interface` from your own codebase and replace it with a function
   value. What disappears — the interface, the implementations, or the
   injection point?
2. Take a `switch` over an `enum` and turn it into a `define-variant` +
   `variant-match` (drop the `else`). How many places does the matcher tell
   you about?
3. Replace an observer list with a journal and one drain. What does the test
   look like without a mock?
4. Write a property test for one invariant you currently assert in a
   comment.
5. Port `domain/` to Racket or Guile — the exercise in
   [25-the-dialect.md](tutorial/25-the-dialect.md) — and notice which patterns
   survive the port and which were only ever language workarounds.

**See also:**

- [Chapter 2 — Closed vocabularies](tutorial/02-closed-vocabularies.md) — the
  mechanism behind State, Visitor and Enum here.
- [Chapter 3 — The railway](tutorial/03-the-railway.md) — `ok`/`err`, `>=>`,
  and the short-circuit.
- [Chapter 5 — State as a value](tutorial/05-state-as-a-value.md) — the
  Memento and Observer answers.
- [Chapter 7 — The edge](tutorial/07-the-edge.md) — the effects rail and the
  journal drain.
- [Chapter 12 — The SRFIs](tutorial/12-the-srfis.md) — every SRFI in the table
  above, with its judgment call.
- [Chapter 25 — The dialect](tutorial/25-the-dialect.md) and
  [26 — How `define-variant` works](tutorial/26-how-variants-work.md) — what
  travels to another Scheme and what does not.
- [Decision 004 — SRFI adoption](decisions/004-srfi-adoption.md),
  [006 — API renames](decisions/006-api-renames.md),
  [010 — Contracts](decisions/010-contracts.md).
- [Glossary](glossary.md) — the words this code speaks in.













