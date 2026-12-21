;;; tests/scm/domain-tests.scm — the pure domain, checked headlessly.
;;;
;;; Run by tests/test_scheme.py through `make_env(search_paths=[scheme])` —
;;; no pygame, no window, no speaker. Every failure raises, so the runner
;;; only has to check that this file loads; the last line prints when all of
;;; them held.
;;;
;;; The checks are the domain's own documentation: rotations are generated,
;;; so their invariants are verified; the bag is deterministic under a seed;
;;; and every refusal is matched by name, never by accident.
;;;
;;; Whole-match simulations — self-play under seeds, the persona sweep — live
;;; in self-play-tests.scm: they cost minutes, and this suite stays in the
;;; fast loop.

(load "core/rop")
(load "core/contract")
(load "core/contract/macro")

(load "domain/geometry")
(load "domain/board")
(load "domain/bag")
(load "domain/modes")
(load "domain/game")
(load "domain/plan")
(load "domain/telemetry")
(load "domain/director")

(load "rules/commands")
(load "rules/kicks")
(load "rules/scoring")
(load "policies/gravity")
(load "rules/pipeline")
(load "versus/duel")

(load "content/campaign")
(load "content/roster")

(load "testkit")

(import (scheme base)
        (rename (srfi 1) (map srfi-1:map) (for-each srfi-1:for-each))
        (srfi 26)
        (srfi 88)
        (srfi 158)
        (tetris result) (tetris contract)
        (tetris geometry) (tetris board) (tetris bag) (tetris modes) (tetris plan)
        (tetris telemetry) (tetris director)
        (tetris game)
        (tetris commands) (tetris kicks) (tetris scoring) (tetris gravity)
        (tetris rules)
        (tetris duel)
        (tetris roster)
        (tetris campaign))

;; The kit's sugar: a check is `test-equal`-backed (the failure diff is
;; SRFI 64's), an assertion is `test-assert`-backed; the label is the
;; checked form.
(define-syntax check
  (syntax-rules ()
    ((_ expr expected)
     (tk-check-equal! 'expr (lambda () expr) expected))))

(define (assert msg ok)
  (tk-assert-true! msg (lambda () ok)))

(tk-reset!)

;; --------------------------------------------------------------------- ;;
;;  geometry — generated rotations, honest offsets                        ;;
;; --------------------------------------------------------------------- ;;

(check matrix-width 10)
(check matrix-height 20)
(check (length piece-names) 7)

;; Every piece, every rotation: four cells, none repeated.
(assert "every rotation has 4 distinct cells"
        (every (lambda (name)
                 (every (lambda (rot)
                          (let ((cells (piece-cells name rot)))
                            (and (= (length cells) 4)
                                 (= (length (delete-duplicates cells)) 4))))
                        (iota 4)))
               piece-names))

;; The I piece: a row in its box at spawn, a column one turn later.
(check (piece-cells 'i 0) '((0 . 1) (1 . 1) (2 . 1) (3 . 1)))
(check (piece-cells 'i 1) '((2 . 0) (2 . 1) (2 . 2) (2 . 3)))

;; The O piece never changes its cells: all four rotations agree, as sets.
(assert "O rotations identical"
        (let ((rots (map (cut piece-cells 'o <>) (iota 4))))
          (every (lambda (r) (lset= equal? r (car rots))) rots)))

;; Cells land where the offset says; shifting is pure.
(check (cells-at 'o 0 4 0) '((4 . 0) (5 . 0) (4 . 1) (5 . 1)))
(check (cells-shifted '((1 . 2)) -1 3) '((0 . 5)))

;; --------------------------------------------------------------------- ;;
;;  board — an immutable grid                                             ;;
;; --------------------------------------------------------------------- ;;

(define b0 (make-board))
(assert "a new board is empty" (board-empty? b0))
(assert "no full rows yet" (null? (full-rows b0)))

;; Fill the bottom row across all ten columns: full, then clear.
(define b1
  (board-place b0 'i (map (lambda (x) (cons x 19)) (iota matrix-width))))
(assert "the row is full now" (equal? (full-rows b1) '(19)))
(assert "the original board is untouched" (board-empty? b0))

(let-values (((b2 n) (board-clear b1)))
  (check n 1)
  (assert "cleared board is empty again" (board-empty? b2)))

;; A sterile lock allocates nothing: a board with no full rows comes back
;; as the same value, and a caller that already knows the rows passes them.
(let-values (((b3 n) (board-clear b0)))
  (check n 0)
  (assert "a sterile clear returns the same board" (eq? b3 b0)))
(let-values (((b4 n) (board-clear b1 '(19))))
  (check n 1)
  (assert "cleared board with precomputed rows is empty again" (board-empty? b4)))

;; Collision: walls refuse, the ceiling does not.
(assert "left wall is solid"
        (not (cells-fit? b0 '((0 . 0) (-1 . 0)))))
(assert "the floor is solid"
        (not (cells-fit? b0 '((0 . 20)))))
(assert "above the ceiling is free"
        (cells-fit? b0 '((0 . -1) (1 . -1))))

;; Column heights see the stack.
(check (column-heights (board-place b0 'o (cells-at 'o 0 4 18)))
       '#(0 0 0 0 2 2 0 0 0 0))

;; --------------------------------------------------------------------- ;;
;;  bag — randomness as a value                                           ;;
;; --------------------------------------------------------------------- ;;

(define bag (make-bag 42))
(assert "a fresh bag holds a full deal"
        (= 7 (length (delete-duplicates (bag-queue bag)))))

;; Seven draws answer all seven pieces, once each — and the state threads.
(let loop ((st bag) (drawn '()) (i 0))
  (if (= i 7)
      (assert "a bag deals all seven" (= 7 (length (delete-duplicates drawn))))
      (let-values (((piece st*) (bag-next st)))
        (loop st* (cons piece drawn) (+ i 1)))))

;; Determinism: the same seed, the same deal.
(check (bag-queue (make-bag 1234)) (bag-queue (make-bag 1234)))

;; The peek never differs from what the draws answer.
(let-values (((first-bag-draw st*) (bag-next (make-bag 7))))
  (check (car (bag-peek (make-bag 7) 3)) first-bag-draw))

;; The queue as a generator: deals the same future `bag-peek` shows, and
;; leaves the bag value untouched.
(let* ((b (make-bag 42))
       (dealt (generator->list (gtake (bag-generator b) 5))))
  (check dealt (bag-peek b 5))
  (check (bag-queue b) (bag-queue (make-bag 42)))
  (check (bag-seed b) (bag-seed (make-bag 42))))

;; --------------------------------------------------------------------- ;;
;;  game — the aggregate, its updater, its journal                        ;;
;; --------------------------------------------------------------------- ;;

(define g (new-game seed: 5 level: 2))
(assert "a new game is on the title screen" (title? g))
(check (game-level g) 2)
(check (game-score g) 0)
(assert "a new game holds no piece" (not (game-active-piece g)))

;; game-with names only what changed.
(check (game-score (game-with g score: 100)) 100)
(check (game-level (game-with g score: 100)) 2)

;; The `level:` override lives in the recipe: the level is a pure function of
;; the line count over the config's starting level, so a field-only override
;; was discarded by the first clear (level 5 -> 1 on one line).
(check (config-starting-level (game-config g)) 2)
(let* ((started (started-game seed: 7 level: 5))
       (board (let loop ((bd (make-board)) (x 0))
                (if (>= x matrix-width)
                    bd
                    (loop (if (or (= x 3) (= x 4))
                              bd
                              (board-place bd 'i (list (cons x (- matrix-height 1)))))
                          (+ x 1)))))
       (ready (game-with started board: board
                         active-piece: (make-piece 'o 3 (- matrix-height 2) 0)))
       (after (ok-value (apply-command ready (hard-drop)))))
  (check (game-lines after) 1)
  (check (game-level after) 5)
  (check (game-level after) (level-for (game-lines after) 5)))

;; started-game is already falling, and says so in the journal.
(define gf (started-game seed: 5))
(assert "started-game is playing" (playing? gf))
(assert "started-game holds a piece" (game-active-piece gf))
(check (map tag-of (reverse (game-journal gf))) '(spawned))

;; Draining empties the journal and nothing else.
(check (game-journal (journal-drained gf)) '())
(check (game-score (journal-drained gf)) (game-score gf))

;; --------------------------------------------------------------------- ;;
;;  commands — the published vocabulary                                   ;;
;; --------------------------------------------------------------------- ;;

(assert "left maps to a command" (command? (key->command "left")))
(assert "x rotates cw" (eq? (tag-of (key->command "x")) 'rotate-cw))
(assert "z rotates ccw" (eq? (tag-of (key->command "z")) 'rotate-ccw))
(assert "space slams" (eq? (tag-of (key->command "space")) 'hard-drop))
(assert "an unmapped key is #f, not a guess" (not (key->command "f1")))
(check (command-name (left)) "left")

;; --------------------------------------------------------------------- ;;
;;  kicks — the SRS tables                                                ;;
;; --------------------------------------------------------------------- ;;

(check (kicks-for 'o 0 1) '((0 . 0)))
(check (length (kicks-for 'j 0 1)) 5)
(check (length (kicks-for 'i 0 1)) 5)
(check (car (kicks-for 'j 0 1)) '(0 . 0))

;; --------------------------------------------------------------------- ;;
;;  scoring — the award table                                             ;;
;; --------------------------------------------------------------------- ;;

(check (line-points 1) 100)
(check (line-points 2) 300)
(check (line-points 3) 500)
(check (line-points 4) 800)
(check (line-points 5) 0)
(check (clear-points 4 3) 2400)
(check (level-for 25 1) 3)

;; --------------------------------------------------------------------- ;;
;;  gravity — the pacing policy                                           ;;
;; --------------------------------------------------------------------- ;;

(assert "level 1 is the base interval" (= (drop-interval 1) 900))
(assert "the curve descends" (< (drop-interval 5) (drop-interval 1)))
(assert "the floor holds" (= (drop-interval 999) 60))

;; Banking: whole ticks come out, the remainder stays.
(let-values (((bank ticks) (advance-bank 880 100 900)))
  (check ticks 1)
  (check bank 80))
(let-values (((bank ticks) (advance-bank 880 40 900)))
  (check ticks 1)
  (check bank 20))
(let-values (((bank ticks) (advance-bank 880 10 900)))
  (check ticks 0)
  (check bank 890))

;; --------------------------------------------------------------------- ;;
;;  rules — the railway                                                   ;;
;; --------------------------------------------------------------------- ;;

;; Slide: the piece moves left, the journal says so.
(define g1 (ok-value (apply-command gf (left))))
(check (piece-x (game-active-piece g1))
       (- (piece-x (game-active-piece gf)) 1))
(check (tag-of (car (game-journal g1))) 'moved)

;; A soft drop is its own fact: a *row* by a player's hand, where a slide is a
;; column. Two gestures, two facts — the ear tells them apart without the edge
;; remembering which key caused a move.
(define g-soft (ok-value (apply-command gf (down))))
(check (piece-y (game-active-piece g-soft)) (+ (piece-y (game-active-piece gf)) 1))
(check (tag-of (car (game-journal g-soft))) 'soft-dropped)
(check (game-score g-soft) (+ (game-score gf) 1))

;; A repeat is a tick, not a moment: the same move, the same wage, no fact.
;; Muting a repeat must never turn it into gravity — the player still earns
;; the row (this is why `loud?` and `paid?` are two questions, not one).
(define g-repeat (ok-value (apply-command gf (down) loud: #f)))
(check (piece-y (game-active-piece g-repeat)) (+ (piece-y (game-active-piece gf)) 1))
(check (game-journal g-repeat) (game-journal gf))
(check (game-score g-repeat) (+ (game-score gf) 1))

;; A wall is a named refusal — eleven lefts still leave the piece legal.
(define g-wall
  (let loop ((s gf) (i 0))
    (if (= i 11)
        s
        (loop (if (result-ok? (apply-command s (left)))
                  (ok-value (apply-command s (left)))
                  s)
              (+ i 1)))))
(check (piece-x (game-active-piece g-wall)) 0)
(assert "the wall refuses"
        (result-err? (apply-command g-wall (left))))
(assert "the refusal is the wall"
        (eq? (tag-of (err-reason (apply-command g-wall (left)))) 'wall))

;; Rotation: x turns the piece clockwise.
(define g-rot (ok-value (apply-command gf (key->command "x"))))
(check (piece-rot (game-active-piece g-rot)) 1)
(check (tag-of (car (game-journal g-rot))) 'rotated)

;; Hard drop: to the floor, locked, refilled, scored.
(define g-drop (ok-value (apply-command gf (hard-drop))))
(assert "a new piece spawned" (game-active-piece g-drop))
(assert "the drop locked the old one"
        (not (equal? (piece-kind (game-active-piece gf))
                     (piece-kind (game-active-piece g-drop)))))
(let ((tags (map tag-of (reverse (game-journal g-drop)))))
  (assert "drop journal is spawn drop lock spawn"
          (equal? tags '(spawned dropped locked spawned))))
(assert "the drop scored 2 a row"
        (> (game-score g-drop) (game-score gf)))

;; Hold: park it, then refuse the second hold.
(define g-hold (ok-value (apply-command gf (hold-piece))))
(check (game-hold g-hold) (piece-kind (game-active-piece gf)))
(assert "hold can be used once"
        (result-err? (apply-command g-hold (hold-piece))))
(assert "the hold refusal names itself"
        (eq? (tag-of (err-reason (apply-command g-hold (hold-piece))))
             'hold-used))

;; Gravity: before the interval, nothing; at it, one row down.
(define g-t0 (ok-value (step-time gf 400)))
(check (piece-y (game-active-piece g-t0)) (piece-y (game-active-piece gf)))
(define g-t1 (ok-value (step-time gf 900)))
(check (piece-y (game-active-piece g-t1)) (+ 1 (piece-y (game-active-piece gf))))

;; A burst of commands: a refusal mid-burst does not cancel the rest.
(define g-burst
  (ok-value (apply-commands gf (list (left) (left) (left) (left) (left)
                                     (left) (left) (left) (left) (left)
                                     (rotate-cw)))))
(assert "the burst finished with a turn"
        (= (piece-rot (game-active-piece g-burst)) 1))

;; The end of the game: hard-drop until the well fills.
(let loop ((s gf) (i 0))
  (cond ((over? s)
         (assert "the journal announced the end"
                 (memq 'game-over (map tag-of (game-journal s))))
         (assert "the last piece is still on the board"
                 (not (board-empty? (game-board s)))))
        ((> i 40) (error "the game never ended"))
        (else (loop (ok-value (apply-command s (hard-drop))) (+ i 1)))))

;; The gates: a paused game refuses piece commands, by name.
(define g-paused (game-with gf phase: (paused)))
(assert "a paused game refuses"
        (result-err? (apply-command g-paused (left))))
(assert "the gate names itself"
        (eq? (tag-of (err-reason (apply-command g-paused (left))))
             'inactive))

;; --------------------------------------------------------------------- ;;
;;  the monad, pinned here too                                            ;;
;; --------------------------------------------------------------------- ;;

(define (halve n) (if (even? n) (ok (/ n 2)) (err "odd")))

;; left identity: (bind (pure x) f) == (f x)
(check (result-bind (ok 8) halve) (halve 8))
;; right identity: (bind m pure) == m
(check (result-bind (err "x") result-pure) (err "x"))
;; associativity: bind (bind m f) g == bind m (lambda (x) (bind (f x) g))
(check (result-bind (result-bind (ok 12) halve) halve)
       (result-bind (ok 12) (lambda (x) (result-bind (halve x) halve))))
;; short-circuit: the first refusal is the whole answer. (result-do stays
;; outside the check macro on purpose: a do-notation expansion inside
;; another macro's template is a hygiene corner this test avoids, not a
;; feature it hides.)
(define short-circuit
  (result-do (a <- (ok 1))
             (b <- (err "stop"))
             (ok (+ a b))))
(check short-circuit (err "stop"))
;; the fish composes arrows and short-circuits in one place
(check ((>=> halve halve) 8) (ok 2))
(check ((>=> halve halve) 7) (err "odd"))
;; collections traverse
(check (traverse-results halve '(8 4 2)) (ok '(4 2 1)))
(check (traverse-results halve '(8 3 2)) (err "odd"))
;; a raising computation joins the railway
(check (result-err? (attempt (lambda () (car '())))) #t)

;; --------------------------------------------------------------------- ;;
;;  modes — the four ways to play, as data                                ;;
;; --------------------------------------------------------------------- ;;

;; The config a menu hands to new-game: defaults, then named options.
(check (mode-label (default-config)) "marathon")
(check (config-starting-level (config-from 'sprint '())) 1)
(check (config-target-lines (config-from 'sprint '((target-lines 5)))) 5)
(check (config-time-limit (config-from 'ultra '((time-limit 30)))) 30)
(check (config-cheese-rows (config-from 'cheese '((cheese-rows 7)))) 7)
(check (tag-of (config-mode (config-from 'cheese '()))) 'cheese)

;; Validation refuses by name: mode, option, range — each names the fix.
;; `test-error` with a predicate: the refusal must carry the named reason.
(define (refuses? message)
  (lambda (e) (and (pair? e) (equal? (car e) message))))
(test-error (refuses? "unknown mode") (config-from 'nope '()))
(test-error (refuses? "unknown mode option") (config-from 'sprint '((nope 5))))
(test-error (refuses? "mode option out of range") (config-from 'cheese '((cheese-rows 400))))
(test-error (refuses? "mode option expects an exact integer")
            (config-from 'sprint '((target-lines "x"))))
;; A dig needs at least one row: 0 garbage rows won on the first read.
(test-error (refuses? "mode option out of range") (config-from 'cheese '((cheese-rows 0))))
;; A malformed option pair is refused by name, not by a raw `cadr` crash.
(test-error (refuses? "mode option is not a (key value) pair")
            (config-from 'sprint '((starting-level))))
(test-error (refuses? "mode option is not a (key value) pair")
            (config-from 'sprint '((starting-level 1 2))))
;; An odd `game-with` keyword list is refused by name too.
(test-error (refuses? "game-with: keyword without a value")
            (game-with (new-game) journal:))

;; A cheese board: `rows` garbage rows at the bottom, one hole each, seeded.
(define cb (cheese-board 42 5))
(check (garbage-count cb) 45)
(assert "the same seed replays the same board"
        (equal? (vector->list cb) (vector->list (cheese-board 42 5))))

;; Victory, per mode: the dispatch is the rule.
(assert "sprint wins on the target"
        (victory? 40 0 (make-board) (config-from 'sprint '((target-lines 40)))))
(assert "sprint does not win early"
        (not (victory? 39 0 (make-board) (config-from 'sprint '((target-lines 40))))))
(assert "ultra wins when the clock runs out"
        (victory? 0 60000 (make-board) (config-from 'ultra '((time-limit 60)))))
(assert "cheese wins when the dig is done"
        (victory? 0 0 (make-board) (config-from 'cheese '())))
(assert "cheese does not win mid-dig"
        (not (victory? 0 0 cb (config-from 'cheese '()))))
(assert "marathon never wins"
        (not (victory? 100 999999 (make-board) (default-config))))
(check (time-remaining 45000 (config-from 'ultra '((time-limit 60)))) 15)
;; Every default is a counted thing, and a count is exact: an inexact
;; time-limit leaked a decimal point into the ultra HUD ("TIME 120.0") because
;; `time-remaining` subtracts whole seconds from it.
(check (exact? (config-time-limit (config-from 'ultra '()))) #t)
(check (exact? (time-remaining 0 (config-from 'ultra '()))) #t)
(check (exact? (clock-limit (config-from 'ultra '()))) #t)
(check (time-remaining 0 (config-from 'ultra '())) 120)

;; --------------------------------------------------------------------- ;;
;;  scoring — combo, back-to-back                                         ;;
;; --------------------------------------------------------------------- ;;

(check (combo-bonus 0 1) 0)
(check (combo-bonus 2 3) 300)
(assert "only a tetris keeps the chain"
        (and (is-b2b? 4) (not (is-b2b? 1)) (not (is-b2b? 2)) (not (is-b2b? 3))))
;; A mode's scoring policy is one constant record, not a fresh allocation
;; per read; an unknown tag falls back to marathon.
(assert "a mode's scoring policy is a constant"
        (eq? (scoring-policy-for (marathon)) (scoring-policy-for (marathon))))
(assert "an unknown tag falls back to marathon"
        (eq? (scoring-policy-for 'nope) (scoring-policy-for (marathon))))

;; --------------------------------------------------------------------- ;;
;;  plan — the AI's pure arithmetic                                       ;;
;; --------------------------------------------------------------------- ;;

(check (bumpiness (vector 3 3 3 3 3 3 3 3 3 3)) 0)
(check (bumpiness (vector 0 5 0 5 0 5 0 5 0 5)) 45)
(assert "wells count what has to be filled"
        (= (wells-sum (vector 5 2 5 5 5 5 5 5 5 5) 20) 3))
(assert "a flat profile has no wells"
        (= (wells-sum (vector 3 3 3 3 3 3 3 3 3 3) 20) 0))
(assert "a placement that fills the well scores better"
        (let ((ws (weights 2.0 2.5 0.5 0.6 1.0))
              (hs (vector 4 6 6 6 6 6 6 6 6 6)))
          (> (placement-score ws hs (piece-cells 'o 0) 0 13 20)
             (placement-score ws hs (piece-cells 'o 0) 8 13 20))))

;; The dials are a record: O(1) accessors, the roof positional or named.
(check (w-cleared (weights 2.0 2.5 0.5 0.6 1.0)) 2.0)
(check (w-roof (weights 2.0 2.5 0.5 0.6 1.0)) 0)
(check (w-roof (weights 2.0 2.5 0.5 0.6 1.0 roof: 0.8)) 0.8)
(check (w-roof (weights 2.0 2.5 0.5 0.6 1.0 0.8)) 0.8)

;; The sixth dial: a roof penalty on the tallest column. The five-dial
;; form still reads — a missing roof is 0, so old personas and old
;; drivers score exactly as they always did — and the one-allocation
;; raised profile agrees with the copy-per-cell form it replaced.
(assert "the roof dial prices the mountain, and only the mountain"
        (let* ((hs (vector 4 6 6 6 6 6 6 6 6 6))
               (cells (piece-cells 'o 0))
               (raised (raised-profile hs cells 4 13 20))
               (roof-price (roofline raised))
               (with-roof (weights 2 3 1 1 0 1))
               (without (weights 2 3 1 1 0)))
          (and (= (w-roof without) 0)
               (= (w-roof with-roof) 1)
               (equal? raised (raised-heights hs cells 4 13 20))
               (= (- (placement-score with-roof hs cells 4 13 20)
                     (placement-score without hs cells 4 13 20))
                  (- 0 roof-price)))))
(assert "a roof-aware judge refuses the mountain the flat judge forgives"
        (let* ((hs (vector 14 3 3 3 3 3 3 3 3 3))
               (cells (piece-cells 'o 0))
               ;; Same piece, same landing row — on the flat side and on
               ;; the mountain. Flat keeps the roofline; the mountain
               ;; raises it. Only the roof dial can tell them apart.
               (roofy (weights 0 0 0 0 0 1.0))
               (flat-side (placement-score roofy hs cells 2 15 20))
               (peak-side (placement-score roofy hs cells 0 5 20)))
          (> flat-side peak-side)))

;; The collapse: what a completed row count does to a profile. The
;; bottom `full` rows were full in EVERY column, so the collapse takes
;; the same count from every column — the honest board the next piece
;; lands on, and the lookahead's ground truth.
(assert "a zero collapse is the same vector, not a copy"
        (let ((raised (vector 5 7 5 5 5 5 5 5 5 5)))
          (eq? (collapsed-profile raised 0) raised)))
(check (collapsed-profile (vector 3 3 3 3 3 3 3 3 3 3) 3)
       (vector 0 0 0 0 0 0 0 0 0 0))
(check (collapsed-profile (vector 5 7 5 5 5 5 5 5 5 5) 2)
       (vector 3 5 3 3 3 3 3 3 3 3))
;; The lookahead's composition: raise, count the completed rows, collapse
;; — and the collapsed minimum lands back at the pre-placement minimum.
(assert "raise, count, collapse — the round trip lands flat"
        (let* ((hs (vector 0 2 2 2 2 2 2 2 2 2))
               (raised (vector 5 7 5 5 5 5 5 5 5 5))
               (full (completed-row-count hs raised))
               (collapsed (collapsed-profile raised full)))
          (and (= full 5)
               (= (min-of collapsed) (min-of hs))
               (equal? collapsed (vector 0 2 0 0 0 0 0 0 0 0)))))

;; --------------------------------------------------------------------- ;;
;;  campaign — content as data, and the progress it carries               ;;
;; --------------------------------------------------------------------- ;;

(check (length (challenge-ids)) 9)
(check (challenge-title (challenge-by-id "one-minute")) "One Minute")
(check (challenge-mode (challenge-by-id "cheese-five")) 'cheese)
(check (length (campaign-levels (campaign-by-id "ascent"))) 8)
(assert "the campaign's levels are real challenges"
        (every (lambda (c) (member (challenge-id c) (challenge-ids)))
               (campaign-levels (campaign-by-id "ascent"))))
(test-error (refuses? "no challenge") (challenge-by-id "nope"))

(define done0 '())
(define done1 (mark-done done0 (level-key "ascent" "first-lines")))
(assert "a marked level is done" (level-done? done1 (level-key "ascent" "first-lines")))
(assert "the original set is untouched" (not (level-done? done0 (level-key "ascent" "first-lines"))))
(assert "marking twice is a no-op"
        (equal? done1 (mark-done done1 (level-key "ascent" "first-lines"))))
;; A save written with position keys still reads at its rung.
(assert "legacy position keys still count"
        (level-done-at? (mark-done done0 (level-key-legacy "ascent" 1))
                        "ascent" 1 "first-lines"))

;; --------------------------------------------------------------------- ;;
;;  the match record — modes ride along, wins are announced               ;;
;; --------------------------------------------------------------------- ;;

(assert "a cheese match starts buried"
        (= (garbage-count (game-board (started-game seed: 3 mode: 'cheese
                                                     options: '((cheese-rows 4)))))
           36))

;; A well with no room for its first piece is a lost match, not a piece folded
;; into the stack: the boot reads the spawn the way the lock track does, and the
;; board it could not play on is left exactly as it was dealt.
(let ((packed (started-game seed: 3 mode: 'cheese options: '((cheese-rows 20)))))
  (check (tag-of (game-phase packed)) 'over)
  (check (memq 'game-over (map tag-of (game-journal packed))) '(game-over))
  (check (garbage-count (game-board packed)) 180))
(assert "a sprint match carries its target"
        (= (config-target-lines (game-config (started-game seed: 1 mode: 'sprint
                                                         options: '((target-lines 20)))))
           20))
(assert "the clock runs while the phase is live"
        (= (game-elapsed-ms (ok-value (step-time (started-game seed: 7) 500))) 500))
(assert "the clock holds while paused"
        (= (game-elapsed-ms (ok-value (step-time
                                  (game-with (started-game seed: 7) phase: (paused)) 500)))
           0))

;; A restart keeps the recipe: the replay is the same match again.
(let* ((g0 (started-game seed: 9 mode: 'sprint options: '((target-lines 3))))
       (g1 (ok-value (apply-command g0 (restart)))))
  (assert "a restart keeps the mode"
          (eq? (tag-of (config-mode (game-config g1))) 'sprint))
  (assert "a restart keeps the target"
          (= (config-target-lines (game-config g1)) 3))
  (assert "a restart resets the score" (= (game-score g1) 0))
  (assert "a restart announces itself"
          (memq 'restarted (map tag-of (game-journal g1)))))

;; A sprint match steered to its target is a won match, and the journal
;; said so. The steering is the one-ply planner doing its job in miniature:
;; score all forty placements with the pure probes, take the best, march
;; the piece there, slam — the same search the conductor's AI runs, minus
;; the frame budget.
(let loop ((s (started-game seed: 21 mode: 'sprint options: '((target-lines 2))))
           (i 0))
  (cond ((won? s)
         (assert "the journal announced the victory"
                 (memq 'victory (map tag-of (game-journal s)))))
        ((over? s) (error "the sprint match ended before its target"))
        ((> i 200) (error "the sprint match never finished"))
        (else
         (let* ((ws (weights 2.0 2.5 0.5 0.6 1.0))
                (p (game-active-piece s))
                (name (piece-kind p))
                (hts (column-heights (game-board s)))
                ;; Score every (x rot); the best placement wins.
                (best
                 (let scan ((x 0) (rot 0) (bx 3) (brot 0) (bscore -1000000))
                   (cond ((>= rot 4) (list bx brot))
                         ((>= x 10) (scan 0 (+ rot 1) bx brot bscore))
                         (else
                          (let ((ly (landing-row-at s x rot)))
                            (if (not ly)
                                (scan (+ x 1) rot bx brot bscore)
                                (let ((score (placement-score
                                              ws hts (piece-cells name rot)
                                              x ly matrix-height)))
                                  (scan (+ x 1) rot
                                        (if (> score bscore) x bx)
                                        (if (> score bscore) rot brot)
                                        (max score bscore)))))))))
                (bx (car best))
                (brot (cadr best))
                ;; March to (bx brot), then slam — one arrow per step.
                (steered
                 (let drive ((st s))
                   (let ((pp (game-active-piece st)))
                     (cond ((not (= (piece-rot pp) brot))
                            (drive (result-unwrap-or (apply-command st (rotate-cw)) st)))
                           ((< (piece-x pp) bx)
                            (drive (result-unwrap-or (apply-command st (right)) st)))
                           ((> (piece-x pp) bx)
                            (drive (result-unwrap-or (apply-command st (left)) st)))
                           (else st)))))
                (s* (result-unwrap-or (apply-command steered (hard-drop)) steered)))
           (loop s* (+ i 1))))))




;; --------------------------------------------------------------------- ;;
;;  rules — receive-garbage: the opponent's arrow                           ;;
;; --------------------------------------------------------------------- ;;

;; The hole columns come from the match's own bag stream: one Lehmer step
;; per row, seeded by the bag's position — so a seeded test predicts every
;; hole before it lands, and a seeded match replays through garbage.
(let* ((g (started-game seed: 20261103))
       (seed (bag-seed (game-bag g)))
       (s1 (next-seed seed))
       (s2 (next-seed s1))
       (s3 (next-seed s2))
       (predicted (list (modulo s1 matrix-width)
                        (modulo s2 matrix-width)
                        (modulo s3 matrix-width)))
       (r (result-unwrap-or (receive-garbage g 3) #f)))
  ;; Each bottom row is garbage full but for its predicted hole.
  (let loop ((i 0) (hs predicted))
    (if (not (null? hs))
        (let ((row (vector->list
                    (vector-ref (game-board r) (- matrix-height 1 i)))))
          (assert "the garbage row is full but for its hole"
                  (every (lambda (x)
                           (if (= x (car hs))
                               (eq? (list-ref row x) #f)
                               (eq? (list-ref row x) 'g)))
                         (iota matrix-width)))
          (loop (+ i 1) (cdr hs)))))
  ;; The stream advanced by exactly the holes spent; the deal untouched.
  (check (bag-seed (game-bag r)) s3)
  (check (bag-queue (game-bag r)) (bag-queue (game-bag g)))
  ;; The fact is announced, newest first.
  (check (tag-of (car (game-journal r))) 'garbage)
  (assert "the fact carries its count"
          (variant-match (car (game-journal r)) ((garbage n) (= n 3)) (else #f)))
  ;; The board it came from is untouched — the raise is pure.
  (assert "the original board is unchanged" (board-empty? (game-board g))))

;; The falling piece rides the shift: same column, same rotation, n rows
;; higher — and it still fits where it did, because the world moved under
;; it as one.
(let* ((g (started-game seed: 7))
       (p (game-active-piece g))
       (r (result-unwrap-or (receive-garbage g 2) #f))
       (p* (game-active-piece r)))
  (check (piece-x p*) (piece-x p))
  (check (piece-rot p*) (piece-rot p))
  (check (piece-y p*) (- (piece-y p) 2))
  (assert "the piece keeps its footing"
          (cells-fit? (game-board r)
                      (cells-at (piece-kind p*) (piece-rot p*)
                                (piece-x p*) (piece-y p*)))))

;; Top-out by garbage: the raise itself refuses nothing and flips no
;; phase — the over phase waits for the next spawn that does not fit.
;; One game-over path for every death.
(let* ((g (started-game seed: 11))
       (cells (let loop ((y 0) (acc '()))
                (if (>= y matrix-height)
                    acc
                    (loop (+ y 1)
                          (append acc
                                  (map (lambda (x) (cons x y))
                                       (iota matrix-width)))))))
       (g1 (game-with g board: (board-place (game-board g) 'i cells)))
       (g2 (result-unwrap-or (receive-garbage g1 1) #f))
       (g3 (result-unwrap-or (apply-command g2 (hold-piece)) #f)))
  (assert "garbage itself never ends the match" (playing? g2))
  (assert "the spawn after garbage tops out" (over? g3))
  (assert "the death is announced like any other"
          (memq 'game-over (map tag-of (game-journal g3)))))

;; Nothing delivered, nothing announced: no fact, no stream spent.
(let* ((g (started-game seed: 5))
       (r (result-unwrap-or (receive-garbage g 0) #f)))
  (check (game-journal r) (game-journal g))
  (check (bag-seed (game-bag r)) (bag-seed (game-bag g))))

;; A garbage row pressures the stack exactly like the same row hand-built:
;; the probes do not know where the ink came from.
(let* ((g (started-game seed: 23))
       (r (result-unwrap-or (receive-garbage g 1) #f))
       (hole (let scan ((x 0))
               (if (eq? (board-ref (game-board r) x (- matrix-height 1)) #f)
                   x
                   (scan (+ x 1)))))
       (hand (let ((b (make-board)))
               (vector-set! b (- matrix-height 1)
                            (let ((row (make-vector matrix-width 'g)))
                              (vector-set! row hole #f)
                              row))
               (game-with g board: b))))
  (check (pressure r) (pressure hand))
  (assert "a garbage row has weight" (> (pressure r) 0)))

;; Garbage composes UNDER the cheese: new rows enter from the bottom and
;; lift the old garbage up, holes and all — the dig's count only grows by
;; what arrived.
(let* ((g (started-game seed: 29 mode: 'cheese options: '((cheese-rows 5))))
       (before (garbage-count (game-board g)))
       (r (result-unwrap-or (receive-garbage g 2) #f)))
  ;; The count is in cells: each newcomer carries nine inked cells —
  ;; a full row but for its hole.
  (check (garbage-count (game-board r))
         (+ before (* 2 (- matrix-width 1))))
  (assert "the cheese lifted intact, two rows up"
          (let loop ((y 15))
            (or (>= y matrix-height)
                (and (equal? (vector->list (vector-ref (game-board r) (- y 2)))
                             (vector->list (vector-ref (game-board g) y)))
                     (loop (+ y 1)))))))

;; --------------------------------------------------------------------- ;;
;;  duel — two matches, one fight                                           ;;
;; --------------------------------------------------------------------- ;;

;; The attack table is the design doc: a single sends nothing, a double
;; one, a triple two, a Tetris four. The sprint's whole diff is one row —
;; nothing sends at all, the race is the target. The combo escalates and
;; caps; the b2b bonus is a named one.
(check (attack-rows-for-clear (attack-table-for (marathon)) 1) 0)
(check (attack-rows-for-clear (attack-table-for (marathon)) 2) 1)
(check (attack-rows-for-clear (attack-table-for (marathon)) 3) 2)
(check (attack-rows-for-clear (attack-table-for (marathon)) 4) 4)
(check (attack-rows-for-clear (attack-table-for (sprint)) 2) 0)
(check (attack-rows-for-clear (attack-table-for (sprint)) 4) 0)
(check (combo-attack-rows 1) 0)
(check (combo-attack-rows 3) 1)
(check (combo-attack-rows 8) 4)
(check (combo-attack-rows 20) 4)
(check b2b-attack-bonus 1)

;; The ledger reads like the journal: a double, the chain's second link,
;; and a back-to-back are one attack of three rows. The b2b bonus rides
;; the `cleared` fact's own flag — every linked Tetris sends it — so the
;; `(b2b)` fact stays the edge's chain-opening announcement.
(let ((g (game-with (started-game seed: 1)
                    journal: (list (combo 2) (cleared '(0 1) #t)))))
  (check (journal-attack (attack-table-for (marathon)) g) 3))

;; A linked Tetris sends its bonus on EVERY link, not just the opening.
(let ((g (game-with (started-game seed: 1)
                    journal: (list (cleared '(0 1 2 3) #t)
                                   (cleared '(0 1 2 3) #t)))))
  (check (journal-attack (attack-table-for (marathon)) g) 10))

;; The offset rule: a simultaneous exchange cancels — equal attacks land
;; nowhere, and both journals drain exactly once.
(let* ((l (game-with (started-game seed: 31) journal: (list (cleared '(0 1 2) #f))))
       (r (game-with (started-game seed: 32) journal: (list (cleared '(0 1 2) #f))))
       (d (duel-exchange (make-duel l r))))
  (assert "equal simultaneous clears cancel"
          (and (board-empty? (game-board (duel-left d)))
               (board-empty? (game-board (duel-right d)))))
  (check (game-journal (duel-left d)) '())
  (check (game-journal (duel-right d)) '()))

;; Garbage lands only on the loser of the exchange: a triple over a
;; single sends the net two rows, rightward.
(let* ((l (game-with (started-game seed: 31) journal: (list (cleared '(0 1 2) #f))))
       (r (game-with (started-game seed: 32) journal: (list (cleared '(0) #f))))
       (d (duel-exchange (make-duel l r))))
  (assert "the loser's side takes the garbage"
          (and (board-empty? (game-board (duel-left d)))
               (not (board-empty? (game-board (duel-right d))))))
  (assert "the delivery is announced on the receiver"
          (memq 'garbage (map tag-of (game-journal (duel-right d))))))

;; The defender's own pending clear is the cancellation: a triple against
;; an incoming double not only blocks it — the net row flies back.
(let* ((l (game-with (started-game seed: 31) journal: (list (cleared '(0 1) #f))))
       (r (game-with (started-game seed: 32) journal: (list (cleared '(0 1 2) #f))))
       (d (duel-exchange (make-duel l r))))
  (assert "the bigger clear turns the exchange around"
          (and (board-empty? (game-board (duel-right d)))
               (not (board-empty? (game-board (duel-left d)))))))

;; A duel-step takes dt on both sides whole: two clocks, one tick, and
;; the exchange runs underneath.
(let ((d (duel-step (make-duel (started-game seed: 61) (started-game seed: 62)) 250)))
  (check (game-elapsed-ms (duel-left d)) 250)
  (check (game-elapsed-ms (duel-right d)) 250))

;; A decided duel stays decided: re-running the exchange returns the duel
;; untouched — no drain, no garbage on a finished fight.
(let* ((l (game-with (started-game seed: 31) journal: (list (cleared '(0 1 2) #f))))
       (r (game-with (started-game seed: 32) phase: (over)))
       (decided (duel-exchange (make-duel l r)))
       (armed (duel-with-left decided
                             (game-with (duel-left decided)
                                        journal: (list (cleared '(0 1 2) #f))))))
  (assert "the top-out decided the duel" (equal? (duel-winner decided) (left-won)))
  (assert "a decided duel is returned untouched"
          (eq? (duel-exchange armed) armed))
  (check (length (game-journal (duel-left (duel-exchange armed)))) 1))

;; --------------------------------------------------------------------- ;;
;;  roster — the opponents, as content                                       ;;
;; --------------------------------------------------------------------- ;;

;; The roster is a closed list with load-bearing ids: the ladder, the
;; save file, and (later) the locale table all key on them.
(check (persona-ids) '(wall blitz scholar mirror))
(assert "every persona is fully specified"
        (let loop ((ids (persona-ids)))
          (or (null? ids)
              (let ((p (persona-by-id (car ids))))
                (and p
                     (string? (persona-name p))
                     (string? (persona-title p))
                     ;; The dials are a record: six numbers (roof may be 0).
                     (let ((ws (persona-weights p)))
                       (and (number? (w-cleared ws))
                            (number? (w-holes ws))
                            (number? (w-bumpiness ws))
                            (number? (w-wells ws))
                            (number? (w-attack ws))
                            (number? (w-roof ws))))
                     (positive? (persona-speed p))
                     (positive? (persona-band p))
                     (loop (cdr ids)))))))
(assert "an unknown id answers #f, not a guess" (not (persona-by-id 'nobody)))

;; The speed knob is the honest strength lever: the Scholar plays the
;; slowest clock, Blitz the fastest — the conductor's search budget
;; spends these numbers as placements scored per frame.
(assert "the scholar plays the slowest clock"
        (every (lambda (p)
                 (>= (persona-speed p)
                     (persona-speed (persona-by-id 'scholar))))
               (map persona-by-id (persona-ids))))
(assert "blitz plays the fastest clock"
        (every (lambda (p)
                 (<= (persona-speed p)
                     (persona-speed (persona-by-id 'blitz))))
               (map persona-by-id (persona-ids))))

;; --------------------------------------------------------------------- ;;
;;  telemetry — the match's vital signs                                    ;;
;; --------------------------------------------------------------------- ;;

;; An empty board holds no pressure.
(check (pressure (new-game)) 0)
(check (stack-mean (new-game)) 0)
(check (stack-peak (new-game)) 0)
(check (stack-wells (new-game)) 0)

;; The well's edge convention is plan.scm's: the frame is a wall at
;; `matrix-height`, so an edge column lower than its single neighbour is
;; a well and a full column never is.
(let* ((b (let loop ((y 10) (b (make-board)))
            (if (>= y 20)
                b
                (loop (+ y 1)
                      (board-place b 'i (list (cons 1 y)))))))
       (b (let loop ((y 15) (b b))
            (if (>= y 20)
                b
                (loop (+ y 1)
                      (board-place b 'i (list (cons 0 y)))))))
       (g (game-with (new-game) board: b)))
  (check (stack-wells g) 1)
  (check (wells-sum (column-heights b) matrix-height) 5))

;; A placed piece reads as pressure: the peak is at least the mean, the
;; pressure lands in its documented range, and the band question answers.
(let* ((g (new-game))
       (b (board-place (game-board g) 'i (cells-at 'i 0 4 18)))
       (g* (game-with g board: b)))
  (assert "a placed piece carries pressure" (> (pressure g*) 0))
  (assert "the peak is at least the mean" (>= (stack-peak g*) (stack-mean g*)))
  (assert "the pressure stays under 1" (< (pressure g*) 1))
  (check (in-band? g* 0 1) #t)
  (check (in-band? (new-game) 0.5 1) #f))

;; --------------------------------------------------------------------- ;;
;;  director — pressure in, pace out                                       ;;
;; --------------------------------------------------------------------- ;;

(let ((d (make-director)))
  (check (director-pace d 0.4) 1)     ;; dead on the target: hold
  (check (director-pace d 0.38) 1)    ;; inside the band: hold
  (assert "an empty board heats the pace" (< (director-pace d 0) 1))
  (assert "a full stack cools it" (> (director-pace d 1) 1))
  (check (director-pace d -1) (director-low-pace d))   ;; the clamp holds
  (check (director-pace d 2) (director-high-pace d)))

;; The knobs are data: a moved target is a different director.
(let ((d (make-director target: 0.6 band: 0.0)))
  (check (director-pace d 0.6) 1)
  (assert "a moved target moves the hold" (< (director-pace d 0.4) 1)))

;; Nonsensical knobs are refused by name at the constructor, not as a raw
;; division-by-zero three calls later.
(test-error (refuses? "director: band must be nonnegative") (make-director band: -0.1))
(test-error (refuses? "director: gain must be nonnegative") (make-director gain: -1))
(test-error (refuses? "director: low-pace must be below high-pace")
            (make-director low-pace: 2.0 high-pace: 1.0))
(test-error (refuses? "leash: scale must be positive") (make-leash scale: 0))
(test-error (refuses? "leash: band must be below 1") (make-leash band: 1))
(test-error (refuses? "leash: gain must be nonnegative") (make-leash gain: -1))
(test-error (refuses? "leash: low-throttle must be below high-throttle")
            (make-leash low-throttle: 2.0 high-throttle: 1.0))

;; --------------------------------------------------------------------- ;;
;;  the leash — the duel director: a gap in, an AI-only throttle out       ;;
;; --------------------------------------------------------------------- ;;

;; The probe: lines plus four lines' worth of pressure a side, signed
;; left-minus-right. Even sides read zero, whatever their pressure.
(check (duel-gap 3 3 0.2 0.2) 0.0)
(check (duel-gap 5 3 0.0 0.0) 2.0)
(check (duel-gap 3 5 0.0 0.0) -2.0)
(assert "pressure weighs four lines a side"
        (= (duel-gap 0 4 1.0 0.0) 0))          ; a full board ≈ a 4-line lead

;; The probe, normalized: 0 is a knife's edge, 1 is the blowout scale.
(let ((l (make-leash)))
  (check (closeness l 0) 0)
  (check (closeness l 8) 1)
  (check (closeness l -8) 1)
  (assert "past the scale it stays a blowout" (= (closeness l 80) 1)))

;; The throttle: inside the band hold, outside move — toward the AI
;; only, and clamped.
(let ((l (make-leash band: 0.1)))
  (check (leash-throttle l 0) 1)       ; knife's edge: the AI's own knob
  (check (leash-throttle l 0.5) 1)     ; 0.5/8 = 0.0625, inside the band
  (assert "the AI behind speeds up" (> (leash-throttle l 4) 1))
  (assert "the AI ahead slows down" (< (leash-throttle l -4) 1))
  (check (leash-throttle l 100) (leash-high-throttle l))
  (check (leash-throttle l -100) (leash-low-throttle l)))

;; The band is the leash's width: a tighter band acts sooner.
(let ((tight (make-leash band: 0.02)) (loose (make-leash band: 0.2)))
  (assert "a tight band acts on a small gap" (> (leash-throttle tight 1) 1))
  (check (leash-throttle loose 1) 1))

;; The pace handicap is the same move, damped — the quiet actuator.
(let ((l (make-leash pace-gain: 0.5)))
  ;; pace-gain 0.5 is inexact, so leash-pace reads 1.0, not 1.
  (check (leash-pace l 1) 1.0)
  (let ((p (leash-pace l 1.5)))
    (assert "the pace moves less than the budget" (< (abs (- p 1)) 0.5))
    (assert "a behind AI falls faster, not slower" (< p 1)))
  (assert "a slowed AI gets a lighter well, not a faster one"
          (> (leash-pace l 0.8) 1)))

;; The paced interval bends the level's curve and holds the floor.
(check (paced-interval 1 1) (drop-interval 1))
(assert "a hot pace shortens the interval"
        (< (paced-interval 1 0.5) (drop-interval 1)))
(assert "a cool pace lengthens it"
        (> (paced-interval 1 1.5) (drop-interval 1)))
;; In an inexact pace, the floor still holds — and exactly: 60, not 60.0.
;; The interval is whole milliseconds; an inexact one made the frame bank
;; inexact forever after a single paced step.
(check (paced-interval 30 0.5) 60)

;; The bank stays exact under a paced (inexact) multiplier.
(let ((g (game-with (started-game seed: 1) pace-multiplier: 0.85)))
  (assert "a paced step keeps the bank exact"
          (exact? (game-gravity-bank (ok-value (step-time g 16))))))

;; The pace rides on the match record: default 1, settable as a value.
(check (game-pace-multiplier (new-game)) 1)
(check (game-pace-multiplier (game-with (new-game) pace-multiplier: 1.75)) 1.75)

;; The heights form of the landing probe agrees with the scan form:
;; same row, piece after piece, on a board the AI has been stacking.
;; The scan is the definition; the heights form is what the painter
;; and the planner can afford per frame.
(let loop ((i 0) (s (new-game)))
  (if (>= i 40)
      (assert "the heights ghost matches the scan ghost" #t)
      (let* ((r (apply-command s (hard-drop)))
             (s* (if (result-ok? r) (ok-value r) s)))
        (when (game-active-piece s*)
          (let ((hts (column-heights (game-board s*))))
            (for-each
             (lambda (x)
               (for-each
                (lambda (rot)
                  (let ((scan (landing-row-at s* x rot))
                        (fast (landing-row-for/from-heights s* hts x rot)))
                    (when (and scan fast)
                      (check fast scan))))
                (list 0 1 2 3)))
             (list 0 3 5 9))))
        (loop (+ i 1) s*))))

;; A pocket under an overhang: the column profile puts the landing on top
;; of the overhang — ABOVE where the piece stands — so the heights form
;; refuses the placement and the scan form is the definition. The heights
;; form used to answer that row (above the piece) and the ghost painted in
;; empty space. The kernel agrees: `_landing_row_hts` answers -1 when the
;; landing is above `oy`.
(define (cavity-board)
  ;; Columns 4 and 5: an overhang at row 7, a two-row pocket (8, 9), and
  ;; a stack from row 10 to the floor.
  (let loop ((y 7) (b (make-board)))
    (if (>= y 20)
        b
        (loop (+ y 1)
              (if (or (= y 7) (>= y 10))
                  (board-place b 'z (list (cons 4 y) (cons 5 y)))
                  b)))))
(let* ((st (game-with (started-game seed: 7)
                      board: (cavity-board)
                      active-piece: (make-piece 'o 4 8 0)))
       (hts (column-heights (game-board st))))
  (assert "the pocket fits the piece where it stands"
          (cells-fit? (game-board st) (cells-at 'o 0 4 8)))
  (check (landing-row-at st 4 0) 8)
  (check (drop-distance st) 0)
  (check (landing-row-for/from-heights st hts 4 0) #f)
  (check (ghost-cells st) '((4 . 8) (5 . 8) (4 . 9) (5 . 9)))
  (check (ghost-cells/from-heights st hts) '())
  (check (landing-row/from-heights (piece-cells 'o 0) 4 8 hts rows: 20) #f)
  ;; On top of the overhang the heights form is right: y=0 asks for a
  ;; fresh drop, and the piece rests above row 7.
  (check (landing-row/from-heights (piece-cells 'o 0) 4 0 hts rows: 20) 5))

;; --------------------------------------------------------------------- ;;
;;  lock delay, combo and b2b at the lock — the scenario pins              ;;
;; --------------------------------------------------------------------- ;;

;; The lock elapsed-ms: grounded rotations reset it, but only fifteen times.
;; After the cap, rotations still turn the piece — they just stop
;; buying time, and step-time locks on schedule.
(let* ((g (started-game seed: 3))
       (grounded (game-with g board: (make-board)
                               active-piece: (make-piece 'o 4 18 0)
                               lock-ms: 0 lock-resets: 0))
       (capped (let loop ((s grounded) (i 0))
                 (if (>= i 20)
                     s
                     (loop (result-unwrap-or (apply-command s (rotate-cw)) s)
                           (+ i 1))))))
  (check (game-lock-resets capped) 15)
  (let loop ((s capped) (i 0))
    (cond ((= i 4)
           (assert "four hundred ms is not yet a lock"
                   (not (memq 'locked (map tag-of (game-journal s)))))
           (loop (result-unwrap-or (step-time s 100) s) (+ i 1)))
          ((>= i 5)
           (assert "the grounded piece locks at 500ms"
                   (memq 'locked (map tag-of (game-journal s)))))
          (else (loop (result-unwrap-or (step-time s 100) s) (+ i 1))))))

(define (well-with-hole-rows nrows hole)
  (board-place (make-board) 'i
               (let loop ((y (- matrix-height nrows)) (acc '()))
                 (if (>= y matrix-height)
                     acc
                     (loop (+ y 1)
                           (append acc
                                   (map (lambda (x) (cons x y))
                                        (filter (lambda (x) (not (= x hole)))
                                                (iota matrix-width)))))))))

;; Combo: the first clear starts the run at 1 and pays no bonus; the
;; second consecutive clear pays 50*level on top of the same row. A
;; sterile lock zeroes the run.
(let* ((base (started-game seed: 5))
       (single (lambda (st)
                 (result-unwrap-or
                  (apply-command (game-with st board: (well-with-hole-rows 1 2)
                                               active-piece: (make-piece 'i 0 0 1))
                                 (hard-drop))
                  st)))
       (s1 (single base))
       (s2 (single s1)))
  (check (game-combo s1) 1)
  (check (game-combo s2) 2)
  (check (- (game-score s2) (game-score s1))
         (+ (- (game-score s1) (game-score base)) 50))
  (assert "the second consecutive clear announces the combo"
          (memq 'combo (map tag-of (game-journal s2))))
  (let ((sterile (result-unwrap-or
                  (apply-command (game-with s2 board: (make-board)
                                               active-piece: (make-piece 'o 4 0 0))
                                 (hard-drop))
                  s2)))
    (check (game-combo sterile) 0))

  ;; B2B: a Tetris opens the chain, a sterile lock keeps it, the chained
  ;; Tetris pays 3/2 base, and a single breaks the chain.
  (let* ((tetris (lambda (st)
                   (result-unwrap-or
                    (apply-command (game-with st board: (well-with-hole-rows 4 2)
                                                 active-piece: (make-piece 'i 0 0 1))
                                   (hard-drop))
                    st)))
         (t1 (tetris base)))
    (check (game-back-to-back? t1) #t)
    (let* ((sterile (result-unwrap-or
                     (apply-command (game-with t1 board: (make-board)
                                                  active-piece: (make-piece 'o 4 0 0))
                                    (hard-drop))
                     t1))
           (t2 (tetris sterile)))
      (check (game-back-to-back? sterile) #t)
      (check (- (game-score t2) (game-score sterile))
             (+ (- (game-score t1) (game-score base)) 400))
      (check (game-back-to-back? (single t2)) #f))))

;; Survival's heartbeat: every eight seconds of match clock a garbage
;; row lands through the one receive-garbage path.
(let loop ((s (started-game seed: 3 mode: 'survival)) (i 0))
  (if (>= i 80)
      (assert "survival delivered its garbage"
              (memq 'garbage (map tag-of (game-journal s))))
      (loop (result-unwrap-or (step-time s 100) s) (+ i 1))))

;; A long step that crosses several survival boundaries delivers one row
;; per boundary (not one row for the whole step).
(let ((s (ok-value (step-time (started-game seed: 3 mode: 'survival) 16000))))
  (assert "two survival boundaries deliver two garbage rows"
          (variant-match (car (game-journal s))
            ((garbage n) (= n 2))
            (else #f))))

;; A restart's journal reads chronologically: the restart fact first, then
;; the fresh piece's spawn (newest-first: spawned ahead of restarted).
(let* ((g (started-game seed: 5))
       (r (ok-value (apply-command g (restart)))))
  (assert "the restart fact precedes the spawn"
          (equal? (reverse (map tag-of (game-journal r)))
                  '(restarted spawned))))

;; Zen's mercy: a spawn that does not fit clears the well (the zen
;; branch of the one spawn law) instead of ending the match.
(let* ((full (let loop ((bd (make-board)) (y 0))
               (if (>= y matrix-height)
                   bd
                   (loop (board-place bd 'i
                                      (map (lambda (x) (cons x y))
                                           (iota matrix-width)))
                         (+ y 1)))))
       (g (started-game seed: 3 mode: 'zen))
       (s (result-unwrap-or (spawn-into (game-with g board: full) 't (game-bag g)) g)))
  (check (board-ref (game-board s) 0 19) #f)
  (assert "zen plants the piece on the cleared well" (game-active-piece s))
  (check (playing? s) #t))


;; --------------------------------------------------------------------- ;;
;;  contracts — the guardrail, and its switch                            ;;
;; --------------------------------------------------------------------- ;;

;; The macro is loaded at top level above; the library-side contracts ride on
;; board-place, pressure, placement-score, landing-row/from-heights, bag-peek,
;; receive-garbage, director-pace and leash-throttle (the calls throughout
;; this suite already exercise the passing half).

;; Run `thunk`; answer (name clause) when it raises a contract violation, #f
;; when it returns or raises something else.
(define (contract-failure thunk)
  (guard (e ((and (pair? e)
                  (string? (car e))
                  (string=? (car e) "contract violated"))
             (list (cadr e) (caddr e)))
            (#t #f))
    (thunk)
    #f))

;; A requires violation names the function and the clause — the blame.
(check (contract-failure
        (lambda () (board-place (make-board) 'i (list (cons 99 0)))))
       '(board-place requires))
(check (contract-failure
        (lambda () (board-place (make-board) 'x (list (cons 0 0)))))
       '(board-place requires))
(check (contract-failure
        (lambda () (landing-row/from-heights (piece-cells 'o 0) 99 0
                                             (make-vector matrix-width 0))))
       '(landing-row/from-heights* requires))
(check (contract-failure
        (lambda () (placement-score (weights 1 1 1 1 1)
                                    (make-vector matrix-width 0)
                                    (piece-cells 'o 0) 9 0 20)))
       '(placement-score requires))
;; The landing row must be an integer below the floor — `ly` past it is a
;; caller bug the clause names.
(check (contract-failure
        (lambda () (placement-score (weights 1 1 1 1 1)
                                    (make-vector matrix-width 0)
                                    (piece-cells 'o 0) 9 25 20)))
       '(placement-score requires))
;; Above the ceiling is legal: garbage lifts a piece there and its landing
;; row goes negative — the heights math still reads it (the self-play duel
;; found the first draft of the clause refusing this).
(check (contract-failure
        (lambda () (placement-score (weights 1 1 1 1 1)
                                    (make-vector matrix-width 0)
                                    (piece-cells 'o 0) 0 -1 20)))
       #f)
;; bag-peek: n is a nonnegative exact count.
(check (contract-failure (lambda () (bag-peek (make-bag 1) -1)))
       '(bag-peek requires))
;; receive-garbage: rows is a nonnegative exact count — a caller typo, not a
;; refusal, so the contract names it where the raw `error` used to.
(check (contract-failure (lambda () (receive-garbage (started-game seed: 1) -1)))
       '(receive-garbage requires))

;; The contracted probe still answers the same rows (the contract is a
;; check, not a change of behaviour).
(check (landing-row/from-heights (piece-cells 'o 0) 4 0 (make-vector matrix-width 0)
                                 rows: 20)
       18)
(check (pressure (new-game)) 0)

;; The form itself: a passing contract, a failing ensures, empty clauses.
(define/contract (contracted-double x)
  (requires (exact-integer? x))
  (ensures r (= r (* 2 x)))
  (* 2 x))

(define/contract (broken-post x)
  (requires (exact-integer? x))
  (ensures r (>= r 0))
  (- x 100))

(define/contract (only-requires x)
  (requires (number? x))
  (ensures r)
  (* x 2))

(define/contract (only-ensures x)
  (requires)
  (ensures r (= r (* 3 x)))
  (* 3 x))

(check (contracted-double 21) 42)
(check (contract-failure (lambda () (contracted-double "x")))
       '(contracted-double requires))
(check (contract-failure (lambda () (broken-post 1)))
       '(broken-post ensures))
(check (only-requires 5) 10)
(check (only-ensures 5) 15)

;; The switch: `contracts-enabled?` off skips every check — the suite's own
;; contracts and a library's alike (the way Rattle's `--unproved` build does).
(assert "the switch turns a contract off"
        (parameterize ((contracts-enabled? #f))
          (= (broken-post 1) -99)))
(assert "the switch turns a library contract off too"
        (parameterize ((contracts-enabled? #f))
          (let ((b (board-place (make-board) 'x (list (cons 0 0)))))
            (eq? (board-ref b 0 0) 'x))))
(assert "a parameterize of the switch is scoped"
        (begin
          (parameterize ((contracts-enabled? #f)) #t)
          (equal? (contract-failure (lambda () (broken-post 1)))
                  '(broken-post ensures))))

(tk-report! "domain")
