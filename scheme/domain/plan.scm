;;; domain/plan.scm — (tetris plan)
;;;
;;; Arithmetic on a ten-column height profile: the questions a placement
;;; evaluator asks about the shape a piece would leave. No game state, no
;;; hooks, no commands — the purest layer of the AI, and the file that lets
;;; the conductor's planner score forty placements a piece without ever
;;; rebuilding a board.
;;;
;;; `heights` is a *vector* — the stack height of each column (0 = empty,
;;; `rows` = full) — because the planner scores forty placements per piece
;;; and a raise of a list profile allocates a new ten-list per cell; on the
;;; vector the same raise is one `vector-copy` plus one `vector-set!`, both
;;; single interpreter steps. The shape's cells stay little `(dx . dy)`
;;; pairs — four of them — and the profile stays 0-based-indexed, with
;;; `rows` passed in rather than hard-coded.
;;;
;;; The term order is the reference implementation's, term for term: the
;;; same weights choose the same placement.

(define-library (tetris plan)
  (import (scheme base)
          (rename (srfi 1) (map srfi-1:map) (for-each srfi-1:for-each))
          (tetris contract) (tetris geometry))
  (export weights
          w-cleared
          w-holes
          w-bumpiness
          w-wells
          w-attack
          w-roof
          min-of
          roofline
          bumpiness
          well-depth
          wells-sum
          raised-profile
          raised-heights
          collapsed-profile
          new-holes-count
          completed-row-count
          placement-score)

  ;; The `define/contract` macro, in this library's own scope.
  (include "../core/contract/macro.scm")

  (begin
    ;; Weights: (cleared holes bumpiness wells attack [roof]). `cleared` is
    ;; the height of the *lowest* column after the placement — keeping the
    ;; roofline low is what keeps the game alive; the next three are
    ;; penalties; `attack` prices the rows a placement completes *now* —
    ;; the style term that makes a Blitz out of the same forty placements.
    ;; `roof`, an optional sixth dial, penalizes the *tallest* column: the
    ;; term that says a mountain in any one lane is a death sentence no
    ;; matter how even the rest of the top is. A five-argument call stays
    ;; a five-dial list — the pinned persona shape — and reads roof 0.
    ;; The dials as a record: (cleared holes bumpiness wells attack roof).
    ;; `w-*` are O(1) field reads (they used to be `list-ref` walks), and
    ;; `weights` keeps its positional shape with the roof optional — a
    ;; five-argument call reads roof 0 (the pinned persona shape), and the
    ;; sixth dial may also be named: `(weights 2 3 1 1 0 roof: 0.8)`.
    (define-record-type weight-set
      (make-weights cleared holes bumpiness wells attack roof)
      weights?
      (cleared w-cleared)
      (holes w-holes)
      (bumpiness w-bumpiness)
      (wells w-wells)
      (attack w-attack)
      (roof w-roof))

    (define (weights cleared holes bumpiness wells attack . maybe-roof)
      (let ((roof (cond ((null? maybe-roof) 0)
                        ((eq? (car maybe-roof) roof:) (cadr maybe-roof))
                        (else (car maybe-roof)))))
        (make-weights cleared holes bumpiness wells attack roof)))

    ;; The smallest column height — the *cleared* height of a profile.
    (define (min-of heights)
      (let loop ((i 1) (lowest (vector-ref heights 0)))
        (if (>= i (vector-length heights))
            lowest
            (loop (+ i 1) (min lowest (vector-ref heights i))))))

    ;; The tallest column — how high the next piece has to climb.
    (define (roofline heights)
      (let loop ((i 1) (tallest (vector-ref heights 0)))
        (if (>= i (vector-length heights))
            tallest
            (loop (+ i 1) (max tallest (vector-ref heights i))))))

    ;; Total rise between neighbouring columns — a flat top clears rows.
    (define (bumpiness heights)
      (let ((columns (vector-length heights)))
        (let loop ((i 1) (total 0))
          (if (>= i columns)
              total
              (loop (+ i 1)
                    (+ total (abs (- (vector-ref heights (- i 1))
                                     (vector-ref heights i)))))))))

    ;; A column lower than both neighbours is a well; its depth is what has
    ;; to be filled. This is the term that saves an AI: every placement adds
    ;; four cells, so the *sum* of heights is the same wherever the piece
    ;; lands — nothing in it rewards filling a low column. The well term
    ;; does, and without it one early gap becomes an unfillable tomb.
    (define (well-depth heights i rows)
      (let* ((columns (vector-length heights))
             (height (vector-ref heights i))
             (left (if (= i 0) rows (vector-ref heights (- i 1))))
             (right (if (= i (- columns 1)) rows (vector-ref heights (+ i 1)))))
        (if (and (< height left) (< height right))
            (- (min left right) height)
            0)))

    (define (wells-sum heights rows)
      (let ((columns (vector-length heights)))
        (let loop ((i 0) (total 0))
          (if (>= i columns)
              total
              (loop (+ i 1) (+ total (well-depth heights i rows)))))))

    ;; One copy of the profile with column `col` raised to at least `height`.
    (define (raise-copy heights col height)
      (let ((out (vector-copy heights)))
        (vector-set! out col (max (vector-ref out col) height))
        out))

    ;; The raised profile in ONE allocation: copy once, raise each block's
    ;; column in place. `raised-heights` above answers the same vector but
    ;; pays a copy per cell — the planner calls this forty times a piece,
    ;; and the garbage the copies feed the collector is the difference
    ;; between a quiet frame and a hitch.
    (define (raised-profile heights cells x ly rows)
      (let ((out (vector-copy heights)))
        (let loop ((remaining cells))
          (if (null? remaining)
              out
              (let* ((cell (car remaining))
                     (col (+ x (car cell)))
                     (height (- rows (+ ly (cdr cell)))))
                (if (> height (vector-ref out col))
                    (vector-set! out col height))
                (loop (cdr remaining)))))))

    ;; Each block of the piece raises its own column. `cells` are `(dx . dy)`
    ;; pairs from the piece origin, with y increasing *downward*, so a
    ;; block's height in its column is `rows - y`.
    (define (raised-heights heights cells x ly rows)
      (let loop ((remaining cells) (profile heights))
        (if (null? remaining)
            profile
            (let* ((cell (car remaining))
                   (col (+ x (car cell)))
                   (height (- rows (+ ly (cdr cell)))))
              (loop (cdr remaining) (raise-copy profile col height))))))

    ;; Holes this placement buries: in each column the piece touches, the
    ;; gap between the piece's lowest block and the top of the existing
    ;; stack. (Holes already in the stack cost the same for every placement,
    ;; so only the *new* ones matter.) The piece scans once into a
    ;; lowest-row-per-column vector.
    (define (new-holes-count heights cells x ly rows)
      (let ((columns (vector-length heights))
            (low (make-vector (vector-length heights) -1)))
        (let fill ((remaining cells))
          (if (null? remaining)
              #f
              (let* ((cell (car remaining))
                     (col (+ x (car cell)))
                     (row (+ ly (cdr cell))))
                (vector-set! low col (max (vector-ref low col) row))
                (fill (cdr remaining)))))
        (let loop ((i 0) (hole-count 0))
          (if (>= i columns)
              hole-count
              (let ((lowest-row (vector-ref low i)))
                (if (< lowest-row 0)
                    (loop (+ i 1) hole-count)
                    (let ((top (- rows (vector-ref heights i))))
                      (loop (+ i 1)
                            (+ hole-count (max 0 (- top lowest-row 1)))))))))))

    ;; The rows this placement completes outright. A row is complete when
    ;; every column reaches it, so the count is exactly the rise of the
    ;; profile's minimum — before the clear collapses anything, which the
    ;; planner does not model. The duel's attack table prices these events
    ;; upstream; here they are counted, so a style can prefer them.
    (define (completed-row-count heights raised)
      (- (min-of raised) (min-of heights)))

    ;; The board AFTER the placement's clears: the `full` bottom rows were
    ;; complete in every column, so the collapse takes the same count from
    ;; every column, floored at the pre-existing minimum (never below zero).
    ;; This is the honest profile the NEXT piece lands on — the 1.5-ply
    ;; search scores its responses here, where `min-of raised` would lie
    ;; by exactly the rows that just left.
    (define (collapsed-profile raised full)
      (if (<= full 0)
          raised
          (let ((out (vector-copy raised)))
            (let loop ((i 0))
              (if (< i (vector-length out))
                  (begin
                    (vector-set! out i
                                 (max 0 (- (vector-ref out i) full)))
                    (loop (+ i 1)))
                  out)))))

    ;; Higher is better. One allocation per call (the raised profile);
    ;; the roof term prices the tallest column when the weights carry a
    ;; sixth dial.
    ;;
    ;; Contracted: the piece's cells must sit on the profile's columns, the
    ;; landing row must be an integer below the well's floor — above the
    ;; ceiling is legal (garbage lifts a piece there, and the heights math
    ;; still reads it) — and the answer is a number: the search compares
    ;; scores directly.
    (define/contract (placement-score weights heights cells x ly rows)
      (requires (and (exact-integer? x) (>= x 0) (< x (vector-length heights)))
                (and (exact-integer? ly) (< ly rows))
                (and (exact-integer? rows) (> rows 0))
                (every (lambda (cell)
                         (and (>= (+ x (car cell)) 0)
                              (< (+ x (car cell)) (vector-length heights))))
                       cells))
      (ensures r (number? r))
      (let* ((raised (raised-profile heights cells x ly rows))
             (cleared (min-of raised))
             (holes (new-holes-count heights cells x ly rows))
             (attack (completed-row-count heights raised)))
        ;; The shape of the judgment: rewards on one side, penalties on
        ;; the other. `attack` is the persona's appetite — a high weight
        ;; buys rows this piece, at the price the penalties name.
        (- (+ (* (w-cleared weights) cleared)
              (* (w-attack weights) attack))
           (+ (* (w-holes weights) holes)
              (* (w-bumpiness weights) (bumpiness raised))
              (* (w-wells weights) (wells-sum raised rows))
              (* (w-roof weights) (roofline raised)))))))
)
