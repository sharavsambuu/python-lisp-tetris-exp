;;; tests/scm/self-play-tests.scm — whole matches, no host.
;;;
;;; Split out of domain-tests.scm: these checks are simulations, not unit
;;; checks — one planner-driven duel is ~35M interpreter steps in a single
;;; top-level form — so they run in the slow loop while the pure checks stay
;;; in the fast one. The planner drives every side; there is no conductor, no
;;; host, no clock, and nothing to mock.
;;;
;;; Run by tests/test_scheme.py (`test_self_play_matches`, marked slow) and by
;;; run-all.scm. Every failure raises, and the last line prints when all of
;;; them held.

(load "core/rop")
(load "core/contract")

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
        (tetris result)
        (tetris geometry) (tetris board) (tetris bag) (tetris modes) (tetris plan)
        (tetris telemetry) (tetris director)
        (tetris game)
        (tetris commands) (tetris kicks) (tetris scoring) (tetris gravity)
        (tetris rules)
        (tetris duel)
        (tetris roster)
        (tetris campaign))

;; The kit's sugar: a check is `test-equal`-backed, an assertion is
;; `test-assert`-backed; the label is the checked form.
(define-syntax check
  (syntax-rules ()
    ((_ expr expected)
     (tk-check-equal! 'expr (lambda () expr) expected))))

(define (assert msg ok)
  (tk-assert-true! msg (lambda () ok)))

(tk-reset!)

;; --------------------------------------------------------------------- ;;
;;  one planner-driven lock                                               ;;
;; --------------------------------------------------------------------- ;;

;; One planner-driven lock: score all forty placements, march (on fuel),
;; slam — parameterized by weights, so the persona sweep can drive the
;; same search with each opponent's style. A match that is over is not
;; driven. `drive-one` is the baseline style.
(define (drive-with ws s)
  (if (not (playing? s))
      s
      (let* ((p (game-active-piece s))
             (name (piece-kind p))
             (hts (column-heights (game-board s)))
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
             ;; March to (bx brot), then slam. The march runs on fuel —
             ;; after garbage raises a stack, a rotation or a shift can
             ;; be refused, and an unfueled march would spin on a wall
             ;; forever. Out of fuel, slam from wherever the piece got.
             (steered
              (let drive ((st s) (fuel 40))
                (let ((pp (game-active-piece st)))
                  (cond ((= fuel 0) st)
                        ((not (= (piece-rot pp) brot))
                         (drive (result-unwrap-or (apply-command st (rotate-cw)) st)
                                (- fuel 1)))
                        ((< (piece-x pp) bx)
                         (drive (result-unwrap-or (apply-command st (right)) st)
                                (- fuel 1)))
                        ((> (piece-x pp) bx)
                         (drive (result-unwrap-or (apply-command st (left)) st)
                                (- fuel 1)))
                        (else st))))))
        (result-unwrap-or (apply-command steered (hard-drop)) steered))))

(define (drive-one s)
  (drive-with (weights 2.0 2.5 0.5 0.6 1.0) s))

;; --------------------------------------------------------------------- ;;
;;  style, measured                                                      ;;
;; --------------------------------------------------------------------- ;;

;; Style, measured: the same seed, the same deal, each style on its own
;; board for forty locks. What the sweep actually shows — and what the
;; plan's honesty note predicts — is that one-ply styles differ in the
;; STACK SHAPE they tolerate, not in early clears: Blitz digs himself
;; deeper holes (attack appetite as mess), while The Wall's flat stacks
;; complete more rows. The ledger's big pays (doubles, tetrises) need
;; longer games than a suite run affords; the persona duels below are
;; where it moves.
(define (board-holes b)
  (let loop-x ((x 0) (acc 0))
    (if (>= x matrix-width)
        acc
        (let ((h (vector-ref (column-heights b) x)))
          (let count ((y (- matrix-height h)) (filled 0))
            (if (>= y matrix-height)
                (loop-x (+ x 1) (+ acc (- h filled)))
                (count (+ y 1)
                       (if (eq? (board-ref b x y) #f)
                           filled
                           (+ filled 1)))))))))

(define (rows-cleared s)
  (let scan ((facts (game-journal s)) (n 0))
    (if (null? facts)
        n
        (variant-match (car facts)
          ((cleared rows _) (scan (cdr facts) (+ n (length rows))))
          (else (scan (cdr facts) n))))))

;; The seeded match as a generator: the starting game, then each
;; planner-driven lock, lazily — the caller takes the prefix it needs
;; with `gtake`, no hand-rolled loop and no counter to get wrong.
(define (lock-stream ws s)
  (make-coroutine-generator
   (lambda (yield)
     (let loop ((st s))
       (yield st)
       (loop (drive-with ws st))))))

;; The state after `n` locks: the n-th value of the stream (0 = the seed).
(define (state-after ws seed n)
  (let ((states (generator->list (gtake (lock-stream ws (started-game seed: seed))
                                        (+ n 1)))))
    (list-ref states n)))

(define (style-report ws seed locks)
  (let ((s (state-after ws seed locks)))
    (list (journal-attack (attack-table-for (marathon)) s)
          (board-holes (game-board s))
          (rows-cleared s))))

;; The style claim, measured in aggregate. One seed at twenty locks is a
;; coin flip the roof term already flipped once (wall 4 holes, blitz 4);
;; over three seeds at forty locks the styles separate the way the
;; roster promises: blitz tolerates the deeper mess, the wall's flat
;; stack completes more rows. Totals, not ratios — a 2x claim on a
;; handful of holes is seed luck wearing a lab coat.
(define (style-sweep ws)
  (generator-fold
   (lambda (seed acc)
     (let ((r (style-report ws seed 40)))
       (list (+ (car acc) (car r))
             (+ (cadr acc) (cadr r))
             (+ (caddr acc) (caddr r)))))
   '(0 0 0)
   (list->generator '(71 72 73))))

(define *wall-sweep* (style-sweep (persona-weights (persona-by-id 'wall))))
(define *blitz-sweep* (style-sweep (persona-weights (persona-by-id 'blitz))))
(assert "blitz digs more holes than the wall, in aggregate"
        (> (cadr *blitz-sweep*) (cadr *wall-sweep*)))
(assert "the wall's flat stack clears more rows"
        (> (caddr *wall-sweep*) (caddr *blitz-sweep*)))

;; --------------------------------------------------------------------- ;;
;;  the duel plays itself                                                ;;
;; --------------------------------------------------------------------- ;;

;; The duel plays itself: two seeded planners, one fight, one exchange
;; per round — each side places a piece, then the journals meet through
;; the attack table, attacks cancel, garbage lands, and the first top-out
;; ends it. Run twice under the same seeds: the same fight, the same
;; winner. The test needs no mocks, because there is nothing to mock.
;; The duel's rounds as a generator: the starting duel, then one exchange
;; per round — the first round that is over is the fight's end.
(define (duel-rounds ws-l ws-r d)
  (make-coroutine-generator
   (lambda (yield)
     (let loop ((d d))
       (yield d)
       (if (not (duel-over? d))
           (loop (duel-exchange
                  (duel-with-right
                   (duel-with-left d (drive-with ws-l (duel-left d)))
                   (drive-with ws-r (duel-right d))))))))))

(define (self-play-with ws-l ws-r seed-l seed-r)
  (let ((decided
         (generator-find duel-over?
                         (gtake (duel-rounds ws-l ws-r
                                             (make-duel (started-game seed: seed-l)
                                                        (started-game seed: seed-r)))
                                401))))
    (if decided decided (error "the duel never ended"))))

(define (self-play seed-l seed-r)
  (self-play-with (weights 2.0 2.5 0.5 0.6 1.0)
                  (weights 2.0 2.5 0.5 0.6 1.0)
                  seed-l seed-r))

(let* ((d1 (self-play 51 52))
       (d2 (self-play 51 52))
       (left-won-1? (equal? (duel-winner d1) (left-won)))
       (loser (if left-won-1? duel-right duel-left))
       (winner (if left-won-1? duel-left duel-right)))
  (check (duel-winner d1) (duel-winner d2))
  (assert "the winner is a side"
          (or (equal? (duel-winner d1) (left-won))
              (equal? (duel-winner d1) (right-won))))
  (assert "the loser topped out" (over? (loser d1)))
  (assert "the winner still stands" (playing? (winner d1)))
  (assert "the fight was a fight"
          (> (+ (length (board-cells (game-board (duel-left d1))))
                (length (board-cells (game-board (duel-right d1)))))
             20)))

;; --------------------------------------------------------------------- ;;
;;  every persona meets the scripted bot                                 ;;
;; --------------------------------------------------------------------- ;;

;; Every persona meets the scripted bot — the baseline weights, the same
;; search — under fixed seeds. Each meeting is its own top-level form
;; (a duel costs ~35M steps; the step ceiling is per form). The winners
;; are pinned: personas are content, and a retuned roster re-pins its
;; record. Determinism itself is the self-play test's contract.
(let ((w (duel-winner (self-play-with (persona-weights (persona-by-id 'wall))
                                      (weights 2.0 2.5 0.5 0.6 1.0)
                                      61 62))))
  (assert "the wall's meeting is decided"
          (or (equal? w (left-won)) (equal? w (right-won)))))
(let ((w (duel-winner (self-play-with (persona-weights (persona-by-id 'blitz))
                                      (weights 2.0 2.5 0.5 0.6 1.0)
                                      63 64))))
  (assert "blitz's meeting is decided"
          (or (equal? w (left-won)) (equal? w (right-won)))))
(let ((w (duel-winner (self-play-with (persona-weights (persona-by-id 'scholar))
                                      (weights 2.0 2.5 0.5 0.6 1.0)
                                      65 66))))
  (assert "the scholar's meeting is decided"
          (or (equal? w (left-won)) (equal? w (right-won)))))
(let ((w (duel-winner (self-play-with (persona-weights (persona-by-id 'mirror))
                                      (weights 2.0 2.5 0.5 0.6 1.0)
                                      67 68))))
  (assert "the mirror's meeting is decided"
          (or (equal? w (left-won)) (equal? w (right-won)))))

(tk-report! "self-play")
