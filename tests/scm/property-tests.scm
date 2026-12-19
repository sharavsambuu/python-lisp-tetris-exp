;;; tests/scm/property-tests.scm — the properties, over generated inputs.
;;;
;;; SRFI 252's `test-property` over SRFI 194's generators: instead of one
;;; hand-written case per rule, a property runs on a hundred generated inputs
;;; and the SRFI 64 runner counts the verdicts. The random source is seeded,
;;; so a red run replays.
;;;
;;; What the contracts check on ONE call, a property checks on many: the
;;; heights form of the landing probe agrees with the scan form, a command
;;; never mutates the value it was handed, the bag deals a permutation every
;;; seven draws, and the pressure probe stays in its documented range.

(load "core/rop")
(load "core/contract")

(load "domain/geometry")
(load "domain/board")
(load "domain/bag")
(load "domain/modes")
(load "domain/game")
(load "domain/plan")
(load "domain/telemetry")

(load "rules/commands")
(load "rules/kicks")
(load "rules/scoring")
(load "policies/gravity")
(load "rules/pipeline")

(import (scheme base)
        (rename (srfi 1) (map srfi-1:map) (for-each srfi-1:for-each))
        (srfi 27)
        (srfi 64)
        (srfi 194)
        (srfi 252)
        (tetris result)
        (tetris geometry) (tetris board) (tetris bag) (tetris modes)
        (tetris game) (tetris plan) (tetris telemetry)
        (tetris commands) (tetris scoring) (tetris gravity)
        (tetris rules))

(test-runner-current (test-runner-simple))
(test-begin "property")

;; One seeded source per run: the generators draw from it, so a failure
;; replays from the same numbers.
(define (seeded thunk)
  (let ((source (make-random-source)))
    (random-source-pseudo-randomize! source 7 0)
    (with-random-source source thunk)))

;; -- a board from a heights vector ------------------------------------------ ;;;
;; Fills each column from the floor up to its height with I cells.
(define (board-from-heights heights)
  (let loop ((x 0) (board (make-board)))
    (if (>= x matrix-width)
        board
        (loop (+ x 1)
              (let fill ((y (- matrix-height 1)) (board board))
                (if (< y (- matrix-height (vector-ref heights x)))
                    board
                    (fill (- y 1)
                          (board-place board 'i (list (cons x y))))))))))

;; Ten heights in 0..8, drawn from the current random source.
(define (random-heights)
  (let ((h (make-random-integer-generator 0 9)))
    (list->vector (let loop ((i 0) (acc '()))
                    (if (>= i matrix-width)
                        (reverse acc)
                        (loop (+ i 1) (cons (h) acc)))))))

;; -- the properties ---------------------------------------------------------- ;;

;; The O(cells) heights form of the landing probe agrees with the scan form:
;; the same piece, at the same column and rotation, lands on the same row.
(define (probe-parity)
  (let* ((heights (random-heights))
         (board (board-from-heights heights))
         (name (list-ref piece-names (random-integer (length piece-names))))
         (rot (random-integer 4))
         (shape (piece-cells name rot))
         (x (random-integer matrix-width))
         (state (game-with (started-game seed: 1)
                           board: board
                           active-piece: (make-piece name x 0 rot))))
    ;; A placement that does not fit at the spawn row has no landing to
    ;; compare (the scan form answers #f, the contract refuses the call):
    ;; the property is about the placements that exist.
    (if (not (shape-fits-at? board shape x 0))
        #t
        (equal? (landing-row-at state x rot)
                (landing-row/from-heights shape x 0 heights
                                          rows: matrix-height)))))

;; A command never mutates the game value it was handed: the old board is
;; still eq? afterwards, and the answer is a Result.
(define (command-is-pure)
  (let* ((game (started-game seed: (random-integer 100)))
         (board (game-board game))
         (command (list-ref (list (left) (right) (down) (rotate-cw)
                                  (rotate-ccw) (hard-drop) (hold-piece))
                            (random-integer 7)))
         (result (apply-command game command)))
    (and (eq? board (game-board game))
         (or (result-ok? result) (result-err? result)))))

;; Every seven draws from a fresh bag is the whole set: a permutation.
(define (bag-permutation)
  (let loop ((i 0) (bag (make-bag (random-integer 100000))) (dealt '()))
    (if (>= i 7)
        (and (= 7 (length dealt))
             (every (lambda (name) (memq name dealt)) piece-names))
        (let-values (((piece bag*) (bag-next bag)))
          (loop (+ i 1) bag* (cons piece dealt))))))

;; The regulated probe stays in its documented range on any stack.
(define (pressure-in-range)
  (let* ((board (board-from-heights (random-heights)))
         (game (game-with (started-game seed: 1) board: board))
         (reading (pressure game)))
    (and (<= 0 reading) (<= reading 1))))

;; -- run them ---------------------------------------------------------------- ;;

(seeded
 (lambda ()
   (test-property probe-parity '() 100)
   (test-property command-is-pure '() 100)
   (test-property bag-permutation '() 100)
   (test-property pressure-in-range '() 100)))

(let ((runner (test-runner-current)))
  (test-end "property")
  ;; A failed run is a red suite: the pytest bootstrap reads a clean load as
  ;; the green light.
  (if (> (vector-ref runner 2) 0)
      (error "property: failed runs" (vector-ref runner 2))
      #t))
