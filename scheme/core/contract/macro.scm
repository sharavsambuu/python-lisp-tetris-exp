;;; core/contract/macro.scm — the `define/contract` macro, as an includable
;;; snippet (not a library: a macro defined in one library cannot expand in
;;; another in shslisp — see core/contract.scm's header).
;;;
;;; Included by a library that has imported `(tetris contract)` (for the
;;; switch and the violation), or loaded at top level by a file that has.
;;;
;;;   (define/contract (name arg ...)
;;;     (requires req ...)       ; checked before the body; may be empty
;;;     (ensures r ens ...)      ; checked after it; `r` names the result
;;;     body ...)
;;;
;;; `requires` is checked before the body, `ensures` after it (against the
;;; named result), and both are skipped entirely while `(contracts-enabled?)`
;;; is #f.

(define-syntax define/contract
  (syntax-rules (requires ensures)
    ((_ (name arg ...) (requires req ...) (ensures r ens ...) body ...)
     (define (name arg ...)
       (when (contracts-enabled?)
         (unless (and req ...)
           (contract-violation 'name 'requires '(req ...) (list arg ...))))
       (let ((r (begin body ...)))
         (when (contracts-enabled?)
           (unless (and ens ...)
             (contract-violation 'name 'ensures '(ens ...) (list r))))
         r)))
    ((_ . _)
     (syntax-error
      "define/contract: expected (define/contract (name arg ...) (requires ...) (ensures result ...) body ...)"))))
