;;; tests/scm/testkit.scm — the shared assertion kit for Scheme tests.
;;;
;;; Backed by standard `(srfi 64)`: `test-equal` for checks, `test-assert`
;;; for assertions, `test-error` for the refusal tests, `test-begin` for a
;;; section banner, `test-runner-simple` for the runner. The kit keeps its
;;; own tally so `tk-report!` can raise on a failure (the pytest bootstrap
;;; treats a clean load as the green light) while the diff lines are the
;;; runner's.

(import (scheme base)
        (srfi 64))

(define *tk-passed* 0)
(define *tk-failures* '())   ; newest first: (label actual expected)

(define (tk-reset!)
  (test-runner-current (test-runner-simple))
  (test-begin "testkit")
  (set! *tk-passed* 0)
  (set! *tk-failures* '()))

(define (tk-ensure-runner!)
  (if (not (test-runner-current))
      (begin
        (test-runner-current (test-runner-simple))
        (test-begin "testkit"))))

;; The kit's tally, after SRFI 64 has printed the verdict.
(define (tk-tally! label ok actual expected)
  (if ok
      (set! *tk-passed* (+ *tk-passed* 1))
      (set! *tk-failures*
            (cons (list label actual expected) *tk-failures*)))
  #t)

;; One verdict from a truthiness check: `test-assert` prints the failure,
;; the kit counts it. `tk-record!` stays the kit's oldest entry point.
(define (tk-record! label ok actual expected)
  (tk-ensure-runner!)
  (test-assert label (if ok #t #f))
  (tk-tally! label (if ok #t #f) actual expected))

;; A check as SRFI 64's `test-equal`: the runner prints the diff
;; (`FAIL: label / expected / actual`), the kit tallies for the summary.
(define (tk-check-equal! label thunk expected)
  (tk-ensure-runner!)
  (let* ((actual (thunk))
         (ok (equal? actual expected)))
    (test-equal label expected actual)
    (tk-tally! label ok actual expected)))

;; An assertion as SRFI 64's `test-assert`.
(define (tk-assert-true! label thunk)
  (tk-ensure-runner!)
  (let ((value (thunk)))
    (test-assert label (if value #t #f))
    (tk-tally! label (if value #t #f) value #t)))

;; A named section: SRFI 64's `test-begin` banner in the output.
(define (tk-section name)
  (if (test-runner-current) (test-begin name))
  name)

(define (tk-report! suite)
  (if (test-runner-current)
      (test-end "testkit"))
  (let* ((runner (test-runner-current))
         (n (if runner (vector-ref runner 2) (length *tk-failures*))))
    (if (= n 0)
        (begin (display suite) (display ": all ")
               (display *tk-passed*) (display " checks passed") (newline))
        (begin
          (display suite) (display ": ") (display *tk-passed*)
          (display " passed, ") (display n) (display " FAILED") (newline)
          (for-each
           (lambda (f)
             (display "  FAIL ") (display (car f)) (newline)
             (display "    actual:   ") (write (cadr f)) (newline)
             (display "    expected: ") (write (caddr f)) (newline))
           (reverse *tk-failures*))
          (error (string-append suite ": failed checks") n)))))
