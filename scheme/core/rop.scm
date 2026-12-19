;;; core/rop.scm — (tetris result)
;;;
;;; The railway, as a library of our own. The DSL preloads its ROP prelude
;;; (``lisp/rope.scm``) into the interaction environment, but a ``define-library``
;;; is a closed scope: it sees only its imports. A domain that wants to speak
;;; in Results must therefore *import* the railway — so this context declares
;;; the same closed Result variant and re-exports the same vocabulary, spelled
;;; exactly as the prelude spells it (``lisp/rope.scm`` is the reference; the
;;; monad laws it pins are pinned here too by ``tests/test_scheme.py``).
;;;
;;; The one primitive is ``result-bind``: run the next arrow only on the
;;; success rail. Everything else — map, the fish, the do-notation — is built
;;; on it, which is why there is exactly one place a short-circuit can live.
;;; (The combinators no code ever used were pruned; the exported set is what
;;; the game and its tests read.)

(define-library (tetris result)
  (import (scheme base)
          (rename (srfi 1) (map srfi-1:map) (for-each srfi-1:for-each)))
  (export result-ok?
          result-err?
          ok
          err
          ok-value
          err-reason
          result-pure
          result-map
          result-bind
          result-unwrap
          result-unwrap-or
          >=>
          traverse-results
          attempt)

  (begin
    (define-variant result
      (ok value)
      (err reason))

    ;; The rails, asked one at a time. variant-match is the evaluator's own
    ;; dispatch, so it needs no import; the else arm keeps a non-Result value
    ;; from ever reading as a success.
    (define (result-ok? r)
      (variant-match r
        ((ok _) #t)
        ((err _) #f)
        (else #f)))

    (define (result-err? r)
      (variant-match r
        ((err _) #t)
        ((ok _) #f)
        (else #f)))

    ;; The functor: touch the success rail, leave a refusal alone.
    (define (result-map r f)
      (if (result-ok? r) (ok (f (ok-value r))) r))

    ;; THE one primitive. Every short-circuit in the game flows through here.
    (define (result-bind r f)
      (if (result-ok? r) (f (ok-value r)) r))

    (define (result-pure v) (ok v))

    ;; The ladder back off the rails.
    (define (result-unwrap r)
      (if (result-ok? r) (ok-value r) (error "unwrap of an err" (err-reason r))))

    (define (result-unwrap-or r default)
      (if (result-ok? r) (ok-value r) default))

    ;; Kleisli composition: two arrows A -> Result become one.
    (define (>=> f g)
      (lambda (x) (result-bind (f x) g)))

    ;; Collections of Results.
    (define (sequence-results rs)
      (let loop ((rs rs) (acc '()))
        (cond ((null? rs) (ok (reverse acc)))
              ((result-err? (car rs)) (car rs))
              (else (loop (cdr rs) (cons (ok-value (car rs)) acc))))))

    (define (traverse-results f xs) (sequence-results (map f xs)))

    ;; A raising computation joins the railway.
    (define (attempt thunk)
      (guard (e (#t (err e)))
        (ok (thunk))))

    ;; The do-notation: reads imperative, is result-bind all the way down.
    ;;
    ;; Deliberately NOT exported: a define-syntax macro defined in one
    ;; library scope cannot expand in another (its template identifiers
    ;; carry this library marks). Inside this library result-do works;
    ;; everywhere else, the preloaded lisp/rope.scm result-do is the same
    ;; sugar over the same tags and answers the same values.
    (define-syntax result-do
      (syntax-rules (<-)
        ((_ (name <- expr) rest ...)
         (result-bind expr (lambda (name) (result-do rest ...))))
        ((_ expr) expr)))) 
)
