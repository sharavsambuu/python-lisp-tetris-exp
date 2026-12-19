;;; domain/telemetry.scm — (tetris telemetry)
;;;
;;; The match's vital signs, as pure probes: what a director (or any
;;; observer) can read off a game value without touching it. Every probe
;;; answers a number in a documented range, so a decision can be arithmetic
;;; on them — and the tests can pin the ranges.
;;;
;;; `pressure` is the one number the director regulates: a blend of the
;;; stack's mean and peak heights, normalized by the well's height. An
;;; empty board reads 0, a full board 1. The peak's minority share keeps
;;; one tall column visible in an otherwise flat stack — the shape that
;;; actually ends matches, and the thing an average alone would hide.

(define-library (tetris telemetry)
  (import (scheme base)
          (tetris contract)
          (tetris geometry) (tetris board) (tetris game))
  (export stack-mean
          stack-peak
          stack-wells
          pressure
          in-band?)

  ;; The `define/contract` macro, in this library's own scope.
  (include "../core/contract/macro.scm")

  (begin
    (define (game-heights game) (column-heights (game-board game)))

    ;; The mean and the peak of a heights vector — the reads `pressure`
    ;; shares, so it computes the heights once.
    (define (mean-of heights)
      (let ((columns (vector-length heights)))
        (let loop ((i 0) (sum 0))
          (if (= i columns)
              (/ sum columns)
              (loop (+ i 1) (+ sum (vector-ref heights i)))))))

    (define (peak-of heights)
      (let loop ((i 1) (tallest (vector-ref heights 0)))
        (if (>= i (vector-length heights))
            tallest
            (loop (+ i 1) (max tallest (vector-ref heights i))))))

    ;; The stack's mean height, in rows (0 .. matrix-height).
    (define (stack-mean game)
      (mean-of (game-heights game)))

    ;; The tallest column, in rows.
    (define (stack-peak game)
      (peak-of (game-heights game)))

    ;; Columns strictly lower than both neighbours — the gaps an average
    ;; cannot see. The edge columns read the frame as a full-height wall
    ;; at `matrix-height` — plan.scm's `well-depth` convention, so a full
    ;; column is never a well.
    (define (stack-wells game)
      (let* ((heights (game-heights game))
             (columns (vector-length heights))
             (wall matrix-height))
        (let loop ((i 0) (well-count 0))
          (if (>= i columns)
              well-count
              (let* ((height (vector-ref heights i))
                     (left (if (= i 0) wall (vector-ref heights (- i 1))))
                     (right (if (= i (- columns 1)) wall (vector-ref heights (+ i 1)))))
                (loop (+ i 1)
                      (if (and (< height left) (< height right))
                          (+ well-count 1)
                          well-count)))))))

    ;; The regulated number: 2/3 the mean, 1/3 the peak, over the well's
    ;; height. 0 = empty, 1 = full. One heights read for both terms.
    ;;
    ;; Contracted: the documented range is the postcondition — the
    ;; director's arithmetic and the tests both assume 0 .. 1.
    (define/contract (pressure game)
      (requires)
      (ensures r (and (<= 0 r) (<= r 1)))
      (let ((heights (game-heights game)))
        (/ (+ (* 2 (mean-of heights)) (peak-of heights))
           (* 3 matrix-height))))

    ;; Is the pressure inside the band a director is holding?
    (define (in-band? game low high)
      (let ((reading (pressure game)))
        (and (>= reading low) (<= reading high)))))
)
