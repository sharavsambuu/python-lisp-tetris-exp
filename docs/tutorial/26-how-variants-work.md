# Chapter 26 — How `define-variant` works

*The file it dissects: `shslisp/evaluator.py` (`_eval_define_variant`,
`_define_variant_case`) — the interpreter that runs the game.*

> **Where you are.** Every chapter has used `define-variant` and
> `variant-match` as if they were part of the language. They are — but they
> are **forty lines of the interpreter**, and reading them is the shortest
> way to see what a "closed vocabulary" really is.
>
> **By the end of this chapter you can** read `_eval_define_variant`, say
> what each generated name is for, and write the same macro in another
> Scheme.

## 26.1 What the declaration generates

```scheme
(define-variant event (spawned what)
                      (locked what)
                      (cleared rows back-to-back?)
                      ...)
```

That one form defines:

| Generated | For `(cleared rows back-to-back?)` |
|---|---|
| a **constructor** `cleared` | `(cleared '(0 1) #t)` → a tagged value `(cleared (0 1) #t)` |
| one **accessor per field**, `tag-field` | `cleared-rows`, `cleared-back-to-back?` — each *refuses* a value with the wrong tag |
| a **union predicate** `event?` | true for any of the event tags, false for anything else |
| an entry in the interpreter's **tag table** | so a `match` that misses a case can say: *this is an `event`, the cases are `spawned locked dropped …`* |

A tagged value is not a record and not a list: it is `Tagged(tag, fields)`
in Python, it prints as its constructor call — `(cleared (0 1) #t)` — and
`tag-of` answers its tag symbol. `eq?` is identity; `equal?` compares tag
and fields.

## 26.2 The declaration, trimmed

From `shslisp/evaluator.py` (comments and error text trimmed for the page):

```python
def _eval_define_variant(expr, env):
    """(define-variant name (tag field...) ...) — declare a closed set."""
    union = expr[1]                       # the variant's name: `event`
    cases = []                            # [(tag, [field, ...]), ...]
    seen = set()
    for clause in expr[2:]:
        tag = clause[0]                   # `cleared`
        if tag in seen:
            raise LispSyntaxError(f"define-variant: tag {tag} is declared twice")
        seen.add(tag)
        cases.append((tag, clause[1:]))   # the fields: `(rows back-to-back?)`

    # The tag table: `match` reads it to name the set when a clause is missing.
    _VARIANTS[union] = tuple(tag for tag, _ in cases)
    for tag, _ in cases:
        _TAG_UNIONS[tag] = union

    for tag, fields in cases:
        _define_variant_case(env, union, tag, fields)

    env.define(intern(f"{union}?"),         # the union predicate: `event?`
               Primitive(f"{union}?",
                         lambda value, _union=union:
                             isinstance(value, Tagged)
                             and _TAG_UNIONS.get(value.tag) is _union))
    return union
```

and the per-case half:

```python
def _define_variant_case(env, union, tag, fields):
    arity = len(fields)

    def construct(*args, _tag=tag, _arity=arity):
        if len(args) != _arity:
            raise LispArityError(str(_tag), str(_arity), len(args))
        return Tagged(_tag, args)

    env.define(tag, Primitive(str(tag), construct))      # the constructor

    for index, field_name in enumerate(fields):
        accessor = intern(f"{tag}-{field_name}")          # cleared-rows

        def read(value, _tag=tag, _index=index, _name=str(accessor)):
            if not (isinstance(value, Tagged) and value.tag is _tag):
                raise LispTypeError(f"{_name}: expected a {_tag} {union}, ...")
            return value.fields[_index]

        env.define(accessor, Primitive(str(accessor), read))
```

Three things are worth noticing:

1. **There is no compiler pass.** `define-variant` is a special form that
   runs when the form is evaluated; it *installs* ordinary procedures into
   the environment. The variant is a runtime object, not a type system.
2. **The refusal is in the accessor and in `match`.** `(cleared-rows
   (locked 't))` raises *"expected a cleared event"* — and `variant-match`
   with no matching clause and no `else` raises naming the value, its tag,
   and the cases the union declared. That is what "closed" buys: the loud
   failure.
3. **The tag table is global** (`_VARIANTS`, `_TAG_UNIONS`), which is why
   two variants cannot share a tag — and why the game's constructors carry
   a prefix when they would collide (`(left-side)` vs the `(left)` command;
   `(title-screen)` vs the `(title)` phase).

## 26.3 `variant-match` in one line

`variant-match` reads the tag of the value, finds the first clause whose
pattern names that tag, binds the fields positionally, and runs the body:

```scheme
(variant-match event
  ((cleared rows back-to-back?) ...rows... ...back-to-back?...)
  ((locked _) ...)
  (else #f))
```

A pattern is `(tag field ...)`; `_` is a wildcard; `else` is the escape
hatch — and a dispatch with no `else` is a claim that the set is complete.
The interpreter checks the claim at run time: no matching clause, no `else`
→ raise, with the declared cases in the message. The suites also run the
load-time lint (`SHS_LINT=strict`, chapter 27), so a partial match with no
`else` is a red load before any call happens.

## 26.4 Exercise: the same macro in Racket

0. Write `define-variant` in Racket with `define-syntax-rule` (the six-line
   shim in chapter 25, 25.3 is the whole of it) and check that
   `(define-variant event (spawned what) (locked what))` gives you
   `event?`, `spawned-what`, and that `match` raises on a missing case.
1. Add the **tag table** to the shim: a `syntax-rules` that records the
   cases at expansion time and a `match` wrapper that names them on
   failure. That is the part shslisp does at run time and Racket does at
   compile time — the difference between a dynamic and a macro
   implementation.
2. Read `_eval_define_variant` again and answer: what would it take to make
   `variant-match` check exhaustiveness *before* running? (Hint: the tags
   are known at declaration time; the clause list is known at the match.)

## 26.5 What this chapter is really about

A "type" in a dynamic language is a convention plus a loud failure. The
game's whole vocabulary discipline — every dispatch exhaustive, every
missing case a named error — rests on forty lines of `evaluator.py` and on
`match` refusing to guess. When you port the style to another Scheme, you
are porting *this*, not the syntax.

---

*Next: [Contracts: the guardrail](27-contracts.md) — the dynamic half of the
type system, and what a contract is not.*
