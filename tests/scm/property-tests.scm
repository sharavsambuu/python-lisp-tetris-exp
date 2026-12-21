;;; tests/scm/property-tests.scm — the properties, over generated inputs.
;;;
;;; SRFI 252's `test-property` over SRFI 194's generators: instead of one
;;; hand-written case per rule, a property runs on generated inputs (25 to
;;; 100, depending on what a run costs) and the SRFI 64 runner counts the
;;; verdicts. The random source is seeded, so a red run replays.
;;;
;;; What the contracts check on ONE call, a property checks on many: the
;;; heights form of the landing probe agrees with the scan form, a command
;;; never mutates the value it was handed, the bag deals a permutation every
;;; seven draws, and the pressure probe stays in its documented range.
;;;
;;; The second half is the invariant of the game value itself — what every
;;; reachable state satisfies (a live piece fits on free cells, the level is
;;; a function of the lines, the board is the well's shape, the journal is a
;;; paper trail) — plus the laws the comments state: the bank conserves time,
;;; garbage rides the world up without refusing, the duel's exchange lands
;;; the net on its loser, and a decided duel stays decided.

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
(load "versus/duel")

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
        (tetris rules) (tetris duel))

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

;; -- the game value's invariant ---------------------------------------------- ;;

;; Every fact a transition can journal — the closed `event` vocabulary.
(define event-tags
  '(spawned locked dropped moved soft-dropped rotated hold-swapped cleared
    scored combo b2b level-up victory restarted paced garbage game-over))

;; The board is the well's shape: `matrix-height` rows of `matrix-width` cells.
(define (board-shaped? board)
  (and (vector? board)
       (= (vector-length board) matrix-height)
       (every (lambda (row)
                (and (vector? row) (= (vector-length row) matrix-width)))
              (vector->list board))))

;; A journal is a list of facts from the closed event vocabulary.
(define (journal-shaped? journal)
  (every (lambda (fact) (memq (tag-of fact) event-tags)) journal))

;; The invariant of a game value: what every reachable state satisfies. The
;; contracts check one call's boundary; this checks the state itself.
(define (game-invariant? game)
  (let ((piece (game-active-piece game)))
    (and (board-shaped? (game-board game))
         (journal-shaped? (game-journal game))
         ;; a live match's falling piece sits on free cells — a piece is never
         ;; left standing inside the stack (the hold-into-a-packed-well bug);
         ;; a top-out is the one state allowed to overlap
         (or (not (playing? game))
             (and piece
                  (shape-fits-at? (game-board game)
                                  (piece-cells (piece-kind piece) (piece-rot piece))
                                  (piece-x piece) (piece-y piece))))
         ;; the level is a pure function of the line count over the recipe
         (= (game-level game)
            (level-for (game-lines game) (config-starting-level (game-config game))))
         (and (exact-integer? (game-score game)) (>= (game-score game) 0))
         (and (exact-integer? (game-lines game)) (>= (game-lines game) 0))
         ;; the hold slot is empty or holds a piece name — and a spent hold
         ;; (available? false) still holds the piece it parked
         (or (not (game-hold game)) (memq (game-hold game) piece-names))
         (or (game-hold-available? game) (game-hold game))
         ;; the lock delay and its reset budget stay inside their rules
         (and (exact-integer? (game-lock-ms game))
              (>= (game-lock-ms game) 0)
              (< (game-lock-ms game) lock-delay-ms))
         (and (exact-integer? (game-lock-resets game))
              (>= (game-lock-resets game) 0)
              (<= (game-lock-resets game) max-lock-resets))
         ;; the clock, the bank and the chain counters are counted things
         (and (exact-integer? (game-elapsed-ms game)) (>= (game-elapsed-ms game) 0))
         (and (exact-integer? (game-gravity-bank game)) (>= (game-gravity-bank game) 0))
         (and (exact-integer? (game-combo game)) (>= (game-combo game) 0))
         (or (eq? (game-back-to-back? game) #t) (eq? (game-back-to-back? game) #f))
         (and (real? (game-pace-multiplier game)) (> (game-pace-multiplier game) 0)))))

;; Structural equality of two game values. shslisp's `equal?` on records is
;; identity, so the fields are read one by one; the fields that carry the
;; same object through an update (board, piece, bag, config) are `eq?` and
;; the variants compare structurally.
(define (same-game? a b)
  (and (equal? (game-phase a) (game-phase b))
       (eq? (game-board a) (game-board b))
       (eq? (game-active-piece a) (game-active-piece b))
       (eq? (game-hold a) (game-hold b))
       (eq? (game-hold-available? a) (game-hold-available? b))
       (eq? (game-bag a) (game-bag b))
       (= (game-score a) (game-score b))
       (= (game-lines a) (game-lines b))
       (= (game-level a) (game-level b))
       (= (game-gravity-bank a) (game-gravity-bank b))
       (eq? (game-config a) (game-config b))
       (= (game-combo a) (game-combo b))
       (eq? (game-back-to-back? a) (game-back-to-back? b))
       (= (game-elapsed-ms a) (game-elapsed-ms b))
       (= (game-pace-multiplier a) (game-pace-multiplier b))
       (= (game-lock-ms a) (game-lock-ms b))
       (= (game-lock-resets a) (game-lock-resets b))
       (equal? (game-journal a) (game-journal b))))

;; The vocabulary a burst of commands draws from.
(define command-vocabulary
  (list (left) (right) (down) (rotate-cw) (rotate-ccw) (hard-drop)
        (hold-piece) (restart)))

(define (random-command)
  (list-ref command-vocabulary (random-integer (length command-vocabulary))))

(define (random-commands n)
  (let loop ((i 0) (acc '()))
    (if (>= i n)
        (reverse acc)
        (loop (+ i 1) (cons (random-command) acc)))))

;; The invariant is preserved by every step of play: a seeded game, a random
;; run of commands and clock steps, the state well-formed after each (a
;; refusal leaves the state alone; a clock step is `step-time` with a random
;; dt, so gravity, lock delay, lock/spawn, survival garbage and victory are
;; exercised too — the command paths alone never reach them). This is the
;; property the example tests cannot write — it says *every reachable state*
;; is well-formed, not one outcome of one key. Thirty steps is the fuzz's
;; budget: a step costs milliseconds of interpreted board work, so the run
;; count is the cheap lever.
(define (play-preserves-the-invariant)
  (let* ((mode (if (= 0 (random-integer 4)) 'survival 'marathon))
         (game (started-game seed: (random-integer 100000) mode: mode)))
    (let loop ((i 0) (g game))
      (if (>= i 30)
          #t
          (let ((next (if (= 0 (random-integer 3))
                          (result-unwrap (step-time g (+ 1 (random-integer 400))))
                          (let ((result (apply-command g (random-command))))
                            (if (result-err? result) g (result-unwrap result))))))
            (and (game-invariant? next)
                 (loop (+ i 1) next)))))))

;; A burst of commands never refuses: the fold keeps the last good state and
;; goes on — a wall does not cancel the rest of the frame's input.
(define (bursts-never-refuse)
  (let* ((game (started-game seed: (random-integer 100000)))
         (burst (random-commands (random-integer 6)))
         (result (apply-commands game burst)))
    (and (result-ok? result)
         (game-invariant? (result-unwrap result)))))

;; -- gravity's bank: the conservation law ------------------------------------ ;;

;; The bank's laws: a frame's milliseconds are conserved (the remainder stays
;; banked in [0, interval), the ticks pay for whole intervals, nothing is
;; lost), and a paced interval is whole milliseconds, never below the curve's
;; floor — the pace is often inexact once the director moves it.
(define (gravity-bank-laws)
  (let* ((interval (+ 60 (random-integer 841)))        ; 60 .. 900 ms
         (bank (random-integer interval))              ; 0 .. interval-1
         (dt (random-integer 3001))                    ; 0 .. 3000 ms
         (level (+ 1 (random-integer 20)))
         (pace (/ (+ 25 (random-integer 376)) 100))    ; 0.25 .. 4.00
         (paced (paced-interval level pace)))
    (let-values (((remainder ticks) (advance-bank bank dt interval)))
      (and (exact-integer? remainder)
           (<= 0 remainder)
           (< remainder interval)
           (exact-integer? ticks)
           (>= ticks 0)
           (= (+ remainder (* ticks interval)) (+ bank dt))
           (exact-integer? paced)
           (>= paced 60)))))

;; -- garbage: weather that never refuses ------------------------------------ ;;

;; A row is garbage when every cell is the 'g mark but one hole.
(define (garbage-row? row)
  (and (vector? row)
       (= (vector-length row) matrix-width)
       (let loop ((cells (vector->list row)) (holes 0))
         (if (null? cells)
             (= holes 1)
             (let ((cell (car cells)))
               (cond ((eq? cell #f) (loop (cdr cells) (+ holes 1)))
                     ((eq? cell 'g) (loop (cdr cells) holes))
                     (else #f)))))))

;; `n` rows of garbage enter from the bottom: each new row has one hole, the
;; settled rows shift up by `n`, the falling piece rides the shift, and the
;; bag's stream steps `n` times — the seeded replay promise.
(define (garbage-delivery-invariant)
  (let* ((game (started-game seed: (random-integer 100000)))
         (rows (random-integer 5))                     ; 0 .. 4 rows
         (before-board (game-board game))
         (before-piece (game-active-piece game))
         (before-bag (game-bag game))
         (result (receive-garbage game rows))
         (after (result-unwrap result)))
    (and (result-ok? result)
         (every (lambda (y) (garbage-row? (vector-ref (game-board after) y)))
                (iota rows (- matrix-height rows)))
         ;; the settled rows above the shift are the old rows, moved up — the
         ;; rows are shared, so the check is one `eq?` per row
         (every (lambda (y)
                  (eq? (vector-ref (game-board after) (- y rows))
                       (vector-ref before-board y)))
                (iota (- matrix-height rows) rows))
         (or (not before-piece)
             (= (piece-y (game-active-piece after)) (- (piece-y before-piece) rows)))
         (= (bag-seed (game-bag after)) (bag-seed (bag-advance before-bag rows)))
         (equal? (bag-queue (game-bag after)) (bag-queue before-bag))
         (equal? (game-phase after) (game-phase game)))))

;; -- the duel's exchange: the offset rule as an invariant -------------------- ;;

;; A game carrying a clear worth `rows` rows in its journal — the attack
;; table's input, the way a lock journals it.
(define (game-with-clear game rows)
  (with-event game (cleared (iota rows) #f)))

;; The bottom `rows` rows are garbage: each all 'g but one hole.
(define (bottom-rows-garbage? board rows)
  (every (lambda (y) (garbage-row? (vector-ref board y)))
         (iota rows (- matrix-height rows))))

;; The exchange is the offset rule: the net of the two journals lands on its
;; loser as that many garbage rows, a net of 0 leaves both boards alone.
(define (duel-exchange-invariant)
  (let* ((base (started-game seed: (random-integer 100000)))
         (left (game-with-clear base (+ 1 (random-integer 4))))
         (right (game-with-clear base (+ 1 (random-integer 4))))
         (net (- (journal-attack (attack-table-for (config-mode (game-config left))) left)
                 (journal-attack (attack-table-for (config-mode (game-config right))) right)))
         (duel (make-duel left right))
         (after (duel-exchange duel)))
    (and (not (duel-over? duel))
         (if (> net 0)
             (bottom-rows-garbage? (game-board (duel-right after)) net)
             #t)
         (if (< net 0)
             (bottom-rows-garbage? (game-board (duel-left after)) (- net))
             #t)
         (if (= net 0)
             (and (eq? (game-board (duel-left after)) (game-board base))
                  (eq? (game-board (duel-right after)) (game-board base)))
             #t))))

;; A decided duel stays decided: once one side has topped out, the exchange
;; returns the duel as it is — no drain, no garbage on a finished fight.
(define (decided-duel-stays-decided)
  (let* ((base (started-game seed: (random-integer 100000)))
         (decided (duel-exchange (make-duel base (game-with base phase: (over))))))
    (and (duel-over? decided)
         (equal? (duel-exchange decided) decided))))

;; -- the bag: a queue that never runs dry ------------------------------------ ;;

;; The bag's laws: the queue always holds at least a full bag (so a peek never
;; sees past the shuffle that has not happened yet) and every draw is a piece;
;; the peek agrees with the draws; stepping the generator for garbage's holes
;; leaves the deal untouched.
(define (bag-laws)
  (let* ((bag (make-bag (random-integer 100000)))
         (n (+ 1 (random-integer 7)))
         (peeked (bag-peek bag n))
         (advanced (bag-advance bag (+ 1 (random-integer 10)))))
    (and ;; stepping the generator leaves the deal alone
         (equal? (bag-queue advanced) (bag-queue bag))
         ;; the peek is what the next `n` draws would deal
         (let loop ((i 0) (bag bag) (dealt '()))
           (if (>= i n)
               (equal? peeked (reverse dealt))
               (let-values (((piece bag*) (bag-next bag)))
                 (and (memq piece piece-names)
                      (loop (+ i 1) bag* (cons piece dealt))))))
         ;; the queue never runs dry: twelve draws later it still holds a bag
         (let loop ((i 0) (bag bag))
           (if (>= i 12)
               #t
               (and (>= (length (bag-queue bag)) 7)
                    (let-values (((piece bag*) (bag-next bag)))
                      (loop (+ i 1) bag*))))))))

;; -- the board and its profile ----------------------------------------------- ;;

;; Ten heights in 0..4 — a short stack for the profile law, the same
;; generator shape as `random-heights` and cheaper to build.
(define (random-short-heights)
  (let ((h (make-random-integer-generator 0 5)))
    (list->vector (let loop ((i 0) (acc '()))
                    (if (>= i matrix-width)
                        (reverse acc)
                        (loop (+ i 1) (cons (h) acc)))))))

;; The board's laws: a fresh board's adjacent rows are distinct (no shared
;; vector to write through — the aliasing a `make-vector` fill would create),
;; and the column heights describe the profile the AI and the director read —
;; one exact height per column, inside the well.
(define (board-laws)
  (let ((board (make-board)))
    (and (let loop ((i 1))
           (if (>= i matrix-height)
               #t
               (and (not (eq? (vector-ref board (- i 1)) (vector-ref board i)))
                    (loop (+ i 1)))))
         (let ((heights (column-heights
                         (board-from-heights (random-short-heights)))))
           (and (vector? heights)
                (= (vector-length heights) matrix-width)
                (every (lambda (h) (and (exact-integer? h) (<= 0 h) (<= h matrix-height)))
                       (vector->list heights)))))))

;; -- the journal: a paper trail, never a rewrite ----------------------------- ;;

;; The journal's laws: draining empties it and nothing else — putting the
;; journal back answers the same game (`same-game?`); and a command's journal
;; either extends the old trail (the old facts are still the newest-first
;; tail) or starts a fresh one at `(restarted)`.
(define (journal-laws)
  (let* ((game (started-game seed: (random-integer 100000)))
         (old (game-journal game))
         (drained (journal-drained game))
         (result (apply-command game (random-command))))
    (and (null? (game-journal drained))
         (same-game? (game-with drained journal: old) game)
         ;; the paper trail
         (if (result-err? result)
             #t
             (let* ((next (result-unwrap result))
                    (new (game-journal next))
                    (old-count (length old))
                    (new-count (length new)))
               (or (and (>= new-count old-count)
                        (equal? (list-tail new (- new-count old-count)) old))
                   (and (> new-count 0)
                        (eq? 'restarted (tag-of (list-ref new (- new-count 1)))))))))))

;; -- run them ---------------------------------------------------------------- ;;

(seeded
 (lambda ()
   (test-property probe-parity '() 100)
   (test-property command-is-pure '() 100)
   (test-property bag-permutation '() 100)
   (test-property pressure-in-range '() 100)
   ;; the invariant of the game value, and the laws the comments state. The
   ;; play fuzz is the one expensive run (thirty steps of interpreted board
   ;; work each), so it takes fewer generated runs; the rest are cheap.
   (test-property play-preserves-the-invariant '() 25)
   (test-property bursts-never-refuse '() 50)
   (test-property gravity-bank-laws '() 100)
   (test-property garbage-delivery-invariant '() 50)
   (test-property duel-exchange-invariant '() 50)
   (test-property decided-duel-stays-decided '() 50)
   (test-property bag-laws '() 50)
   (test-property board-laws '() 50)
   (test-property journal-laws '() 50)))

(let ((runner (test-runner-current)))
  (test-end "property")
  ;; A failed run is a red suite: the pytest bootstrap reads a clean load as
  ;; the green light.
  (if (> (vector-ref runner 2) 0)
      (error "property: failed runs" (vector-ref runner 2))
      #t))
