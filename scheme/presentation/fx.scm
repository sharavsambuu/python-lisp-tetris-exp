;;; presentation/fx.scm — the effects rail: flash, shake, timers (edge).
;;;
;;; Purpose: the transient state the painter reads every frame — the shake
;;; offset, the clear flash, the timers that decay — and the grid-to-pixel
;;; helpers (`px`, `py`) shared with view.scm.
;;;
;;; Public names: view-shake!, view-flash!, view-clear-beam!, view-combo-pop!,
;;; view-b2b-pop!, view-new-best!, view-garbage!, view-hold-pulse!,
;;; view-drop-trail!, view-lock-flash!, view-reset!, view-fx-step!,
;;; apply-fx!, view-busy?, danger-tint?, px, py, cell-size, mix-rgb.
;;;
;;; Invariants: every timer decays to zero on `tick!` and nothing here reads
;;; the game — the conductor awards, the painter reads; `view-busy?` answers
;;; from a tracked board identity, not by diffing cells.
;;;
;;; See also: conductor/effects.scm (the awards), presentation/view.scm.

(import (scheme base)
        (rename (srfi 1) (map srfi-1:map) (for-each srfi-1:for-each))
        (srfi 88)
        (tetris geometry) (tetris board) (tetris bag) (tetris modes) (tetris game)
        (tetris duel) (tetris roster)
        (tetris rules) (tetris commands) (tetris locale))
  (begin
    ;; ---------------------------------------------------------------- ;;
    ;;  The effects rail — flash and shake, fed by the conductor           ;;
    ;; ---------------------------------------------------------------- ;;
    ;;
    ;; The conductor decides *what a fact is worth* (the award table is its
    ;; own); this module owns the decay and the paint. `view-fx-step!` runs
    ;; once a frame with the real dt, so a 60 fps run and a 144 fps run wear
    ;; a flash the same length.

    (define *shake-px* 0.0)
    (define *shake-phase* 1)
    (define *flash-rgb* #f)
    (define *flash-ms* 0)

    ;; The animation rail's own state: the score ticker's displayed value,
    ;; the line-clear beam (which rows, how long), the hold panel's swap
    ;; pulse, the clock the danger pulse breathes on — and the danger
    ;; repaint gate: the pulse is a slow sine, so the frames it costs are
    ;; spent at ~15 fps, not once per frame of the match.
    (define *displayed-score* 0)
    ;; The score the ticker is chasing, recorded by `view-fx-step!` from the
    ;; match it was fed. The ticker tracks ONE match (the solo game, or the
    ;; duel's left board); comparing the ticker against the *asked* state's
    ;; score made a duel's right board look "behind" forever (its score
    ;; differs from the tracked side's), and every idle duel frame painted.
    (define *ticker-target* 0)
    (define *clear-beam-rows* '())
    (define *clear-beam-ms* 0)
    (define *hold-pulse-ms* 0)
    (define *effect-seconds* 0.0)
    (define *danger-paint-ms* 0)
    ;; The popup rail: a run or a chain announcing itself over the well —
    ;; which kind ('combo, with the run's depth in *combo-depth*, or 'b2b) and
    ;; how long the pop still owes.
    (define *combo-popup-ms* 0)
    (define *combo-popup-kind* #f)
    (define *combo-depth* 0)
    ;; The result screen's badge: this match beat the session's best.
    (define *new-best?* #f)
    ;; The duel's per-side rails: the right board's clear beam, and the
    ;; garbage meters — how many rows just landed on each side, and how
    ;; long the warning still owes. The flash and the shake stay shared:
    ;; one window, one veil.
    (define *clear-beam-r-rows* '())
    (define *clear-beam-r-ms* 0)
    (define *garbage-l-ms* 0)
    (define *garbage-l-n* 0)
    (define *garbage-r-ms* 0)
    (define *garbage-r-n* 0)
    (define *drop-trail-l-ms* 0)
    (define *drop-trail-l-rows* 0)
    (define *drop-trail-l-cells* '())
    (define *drop-trail-l-color* '(160 200 245))
    (define *drop-trail-r-ms* 0)
    (define *drop-trail-r-rows* 0)
    (define *drop-trail-r-cells* '())
    (define *drop-trail-r-color* '(160 200 245))
    (define *last-drawn-l-cells* '())
    (define *last-l-color* '(160 200 245))
    (define *last-drawn-r-cells* '())
    (define *last-r-color* '(160 200 245))
    (define *lock-flash-l-ms* 0)
    (define *lock-flash-r-ms* 0)

    (define (view-shake! px)
      (set! *shake-px* (max *shake-px* px)))

    (define (view-flash! rgb ms)
      (set! *flash-rgb* rgb)
      (set! *flash-ms* (max *flash-ms* ms)))

    ;; The conductor awards a combo run: the popup pops in big, escalates
    ;; with the run's length, and fades — a five-link run shouts louder
    ;; and longer than a two. The b2b chain's opening gets the same stage,
    ;; in its own color; a rarer moment overwrites a commoner one.
    (define *combo-pop-ms* 900)
    (define (view-combo-pop! n)
      (set! *combo-popup-kind* 'combo)
      (set! *combo-depth* n)
      (set! *combo-popup-ms* (+ *combo-pop-ms* (* 100 (min 4 (- n 1))))))
    (define (view-b2b-pop!)
      (set! *combo-popup-kind* 'b2b)
      (set! *combo-popup-ms* 1100))
    (define (view-new-best!)
      (set! *new-best?* #t))

    ;; The conductor awards a clear: the beam paints the cleared rows for as
    ;; long as the flash burns — one flash length per line, so a tetris's
    ;; bars outlast a single's. The duel names the side: each board wears
    ;; its own beam.
    (define (view-clear-beam! side rows)
      (if (eq? side 'right)
          (begin (set! *clear-beam-r-rows* rows)
                 (set! *clear-beam-r-ms* (+ 120 (* 40 (length rows)))))
          (begin (set! *clear-beam-rows* rows)
                 (set! *clear-beam-ms* (+ 120 (* 40 (length rows)))))))

    ;; Incoming garbage, acknowledged: the meter under the receiving
    ;; side's well shows the count while it decays.
    (define (view-garbage! side n)
      (if (eq? side 'right)
          (begin (set! *garbage-r-n* n) (set! *garbage-r-ms* 900))
          (begin (set! *garbage-l-n* n) (set! *garbage-l-ms* 900))))

    (define (view-hold-pulse!)
      (set! *hold-pulse-ms* 150))

    (define (view-drop-trail! side d)
      (if (eq? side 'right)
          (begin (set! *drop-trail-r-rows* d)
                 (set! *drop-trail-r-cells* *last-drawn-r-cells*)
                 (set! *drop-trail-r-color* *last-r-color*)
                 (set! *drop-trail-r-ms* 160))
          (begin (set! *drop-trail-l-rows* d)
                 (set! *drop-trail-l-cells* *last-drawn-l-cells*)
                 (set! *drop-trail-l-color* *last-l-color*)
                 (set! *drop-trail-l-ms* 160))))

    (define (view-lock-flash! side)
      (if (eq? side 'right)
          (set! *lock-flash-r-ms* 100)
          (set! *lock-flash-l-ms* 100)))

    ;; A new screen is a clean slate: effects belong to the match that
    ;; earned them. Without this reset, a clear's beam outlived its match
    ;; and painted itself over the next board, and a flash burned through
    ;; the menu that came after. Called when a match starts and when the
    ;; shell shows a menu screen.
    (define (view-reset!)
      (set! *shake-px* 0.0)
      (set! *shake-phase* 1)
      (set! *flash-rgb* #f)
      (set! *flash-ms* 0)
      (set! *displayed-score* 0)
      (set! *ticker-target* 0)
      (set! *clear-beam-rows* '())
      (set! *clear-beam-ms* 0)
      (set! *clear-beam-r-rows* '())
      (set! *clear-beam-r-ms* 0)
      (set! *garbage-l-ms* 0)
      (set! *garbage-l-n* 0)
      (set! *garbage-r-ms* 0)
      (set! *garbage-r-n* 0)
      (set! *drop-trail-l-ms* 0)
      (set! *drop-trail-l-rows* 0)
      (set! *drop-trail-l-cells* '())
      (set! *drop-trail-r-ms* 0)
      (set! *drop-trail-r-rows* 0)
      (set! *drop-trail-r-cells* '())
      (set! *last-drawn-l-cells* '())
      (set! *last-drawn-r-cells* '())
      (set! *last-l-color* '(160 200 245))
      (set! *last-r-color* '(160 200 245))
      (set! *lock-flash-l-ms* 0)
      (set! *lock-flash-r-ms* 0)
      (set! *hold-pulse-ms* 0)
      (set! *combo-popup-ms* 0)
      (set! *combo-popup-kind* #f)
      (set! *new-best?* #f)
      (set! *danger-paint-ms* 0)
      ;; The caches: keyed by board identity, but a menu between matches
      ;; must not answer a stale list against a reused layout.
      (set! *board-rects-cache* '())
      (set! *stack-top-cache* '())
      (set! *heights-cache* '()))

    ;; Mix two rgb lists: t=0 answers a, t=1 answers b, between — a blend.
    (define (mix-rgb a b t)
      (srfi-1:map (lambda (x y)
                    (exact (round (+ (* x (- 1 t)) (* y t)))))
                  a b))

    ;; The stack's top row — matrix-height (an empty well) is the ceiling.
    ;; A direct scan with an early exit, not a flatten-and-fold: this runs
    ;; every frame inside `view-busy?`, and building a full board's cell
    ;; list to learn what the first row already knew cost ~12ms a call.
    (define (stack-top st)
      (let ((b (game-board st)))
        (let loop-y ((y 0))
          (if (>= y matrix-height)
              matrix-height
              (let loop-x ((x 0))
                (cond ((>= x matrix-width) (loop-y (+ y 1)))
                      ((board-ref b x y) y)
                      (else (loop-x (+ x 1)))))))))

    ;; Danger: a live piece with the stack four rows from the ceiling. Purely
    ;; presentational — the rules never read it.
    ;; The first occupied row, cached against the board's identity for
    ;; the same reason the rect list is: `stack-top` walks cells, and
    ;; `view-busy?` asks it every frame. A miss is a board change; a
    ;; hit is a list walk of four entries.
    (define *stack-top-cache* '())

    ;; The eviction all three caches share: the list is newest-first,
    ;; so the oldest entry is the LAST pair. The first version dropped
    ;; `(cdr cache)` — the HEAD — which is the *newest* entry: at a
    ;; full cache, every insert killed the previous insert, and a
    ;; duel's two live boards evicted each other every frame (two full
    ;; rebuilds, ~32ms, forever). Capacity was never the disease.
    (define (cache-without-oldest es)
      (cond ((null? es) es)
            ((null? (cdr es)) '())
            (else (cons (car es) (cache-without-oldest (cdr es))))))

    (define (cached-stack-top st)
      (let ((b (game-board st)))
        (let hit ((entries *stack-top-cache*))
          (cond ((null? entries)
                 (let ((top (stack-top st)))
                   (set! *stack-top-cache*
                         (cons (cons b top)
                               (if (> (length *stack-top-cache*) 4)
                                   (cache-without-oldest *stack-top-cache*)
                                   *stack-top-cache*)))
                   top))
                ((eq? (car (car entries)) b) (cdr (car entries)))
                (else (hit (cdr entries)))))))

    (define (danger-tint? st)
      (and (game-active-piece st) (<= (cached-stack-top st) 3)))

    ;; True while the rail still owes frames: a flash burning, a beam or
    ;; pulse decaying, the ticker short of the real score, or a danger
    ;; pulse whose paint gate has expired. The conductor repaints while
    ;; this answers true, so an animation finishes even though "nothing
    ;; happened" in the match. The danger arm is gated: a full repaint
    ;; every frame just to breathe a border cost more than the match
    ;; itself on a full board — the gate buys it back at ~15 fps, and
    ;; `draw-playing-field!` re-arms the gate when it paints.
    (define (view-busy? st)
      (or (> *flash-ms* 0)
          (> *clear-beam-ms* 0)
          (> *clear-beam-r-ms* 0)
          (> *garbage-l-ms* 0)
          (> *garbage-r-ms* 0)
          (> *drop-trail-l-ms* 0)
          (> *drop-trail-r-ms* 0)
          (> *lock-flash-l-ms* 0)
          (> *lock-flash-r-ms* 0)
          (> *hold-pulse-ms* 0)
          (> *combo-popup-ms* 0)
          ;; The ticker is a property of the tracked match (see
          ;; `*ticker-target*`), not of whichever state is asked about.
          (not (= *displayed-score* *ticker-target*))
          (and (danger-tint? st) (<= *danger-paint-ms* 0))))

    (define (view-fx-step! dt st)
      (set! *effect-seconds* (+ *effect-seconds* (/ dt 1000.0)))
      (set! *shake-px* (max 0.0 (* *shake-px* 0.85)))
      (if (> *shake-px* 0.05)
          (set! *shake-phase* (- *shake-phase*))
          (set! *shake-phase* 1))
      (set! *danger-paint-ms* (max 0 (- *danger-paint-ms* dt)))
      (if (and *flash-rgb* (> *flash-ms* 0))
          (set! *flash-ms* (max 0 (- *flash-ms* dt)))
          (set! *flash-rgb* #f))
      (if (> *clear-beam-ms* 0)
          (set! *clear-beam-ms* (max 0 (- *clear-beam-ms* dt)))
          (set! *clear-beam-rows* '()))
      (if (> *clear-beam-r-ms* 0)
          (set! *clear-beam-r-ms* (max 0 (- *clear-beam-r-ms* dt)))
          (set! *clear-beam-r-rows* '()))
      (when (> *garbage-l-ms* 0) (set! *garbage-l-ms* (max 0 (- *garbage-l-ms* dt))))
      (when (> *garbage-r-ms* 0) (set! *garbage-r-ms* (max 0 (- *garbage-r-ms* dt))))
      (if (> *drop-trail-l-ms* 0)
          (set! *drop-trail-l-ms* (max 0 (- *drop-trail-l-ms* dt)))
          (set! *drop-trail-l-rows* 0))
      (if (> *drop-trail-r-ms* 0)
          (set! *drop-trail-r-ms* (max 0 (- *drop-trail-r-ms* dt)))
          (set! *drop-trail-r-rows* 0))
      (when (> *lock-flash-l-ms* 0) (set! *lock-flash-l-ms* (max 0 (- *lock-flash-l-ms* dt))))
      (when (> *lock-flash-r-ms* 0) (set! *lock-flash-r-ms* (max 0 (- *lock-flash-r-ms* dt))))
      (when (> *hold-pulse-ms* 0) (set! *hold-pulse-ms* (max 0 (- *hold-pulse-ms* dt))))
      (set! *combo-popup-ms* (max 0 (- *combo-popup-ms* dt)))
      ;; The ticker chases the real score: an eighth of the gap per frame,
      ;; at least one, so a small gain still visibly rolls. `st` is the
      ;; tracked match; record its score so `view-busy?` can answer from
      ;; the ticker's own state.
      (let ((target (game-score st)))
        (set! *ticker-target* target)
        (cond ((> *displayed-score* target) (set! *displayed-score* target))
              ((< *displayed-score* target)
               (set! *displayed-score*
                     (min target (+ *displayed-score*
                                    (max 1 (quotient (- target *displayed-score*) 8))))))
              (else #f))))

    (define (apply-fx!)
      (if (and *flash-rgb* (> *flash-ms* 0))
          (tint! *flash-rgb*)
          #f))

    (define (shake-x) (* *shake-phase* (exact (round *shake-px*))))
    (define (shake-y) (* (- *shake-phase*) (quotient (exact (round *shake-px*)) 2)))
    (define (shake-offset) (shake-x))

    ;; Grid coordinate -> pixel coordinate: scale by the cell size, then
    ;; add the board origin — and the shake, so a thud moves the whole
    ;; well, not a rectangle here and there. Plain arithmetic ON PURPOSE:
    ;; these run once per settled cell per repaint, and a `chain` step
    ;; costs its macro expansion on every call — ~0.7ms against ~0.03ms
    ;; here. In an inner loop that is the difference between a frame and
    ;; a slideshow; `chain` keeps the one-shot pipelines (see centered-x).
    (define (px x) (+ (lay board-x:) (* x (lay cell:)) (shake-x)))
    (define (py y) (+ (lay board-y:) (* y (lay cell:)) (shake-y)))

    (define (cell-size) (- (lay cell:) 1))
)
