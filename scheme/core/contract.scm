;;; core/contract.scm — (tetris contract)
;;;
;;; Contracts for a dynamic language: a `requires` / `ensures` pair attached
;;; to a `define`, checked at call and return, and switchable off for a
;;; measured run. They are *checks*, not proofs — the dynamic half of the
;;; idea Rattle, Racket and Eiffel share (docs/decisions/010-contracts.md):
;;; a violation raises a named condition carrying the function, the clause,
;;; the expression as written, and the values that broke it.
;;;
;;; This library is the *runtime*: the switch and the violation. The macro
;;; itself — `define/contract` — lives in the includable snippet
;;; `core/contract/macro.scm`, because shslisp's `define-syntax` is scoped to
;;; the library that writes it: a macro defined in one library cannot expand
;;; in another (its template identifiers carry the defining library's marks,
;;; as `core/rop.scm`'s `result-do` notes). A library that wants the form
;;; includes the snippet in its own scope; a top-level file `(load ...)`s it.
;;;
;;; The form, once included or loaded:
;;;
;;;   (define/contract (name arg ...)
;;;     (requires req ...)       ; checked before the body; may be empty
;;;     (ensures r ens ...)      ; checked after it; `r` names the result
;;;     body ...)
;;;
;;; `ensures` names the result with an identifier the *caller* writes (`r`
;;; above, or any name): `syntax-rules` is hygienic and has no `syntax-case`,
;;; so a macro cannot introduce an anaphoric binding — the name the caller
;;; writes is the name the clause reads. The function's parameters are in
;;; scope in both clauses.
;;;
;;; `contracts-enabled?` is the switch — a parameter, on by default. The
;;; suites run with it on; a measured run may turn it off with
;;; `parameterize`, the way Rattle's `--unproved` build does.

(define-library (tetris contract)
  (import (scheme base))
  (export contracts-enabled?
          contract-violation)
  (begin
    ;; The switch: on by default — the suites and the game run with checks.
    (define contracts-enabled? (make-parameter #t))

    ;; A violated contract is a named condition: the same list-of-irritants
    ;; shape the game's other refusals use — the function, the clause, the
    ;; expression text, the values.
    (define (contract-violation name which expr args)
      (raise (list "contract violated" name which expr args)))))
