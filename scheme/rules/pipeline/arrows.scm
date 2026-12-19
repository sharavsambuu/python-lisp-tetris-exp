;;; rules/pipeline/arrows.scm — included by rules/pipeline.scm: the arrows: move, rotate, fall, lock, spawn, hold.

    ;; ------------------------------------------------------------------ ;;
    ;;  The arrows                                                         ;;
    ;; ------------------------------------------------------------------ ;;

    (define lock-delay-ms 500)
    (define max-lock-resets 15)

    (define (grounded? state)
      (let ((p (game-active-piece state)))
        (and p
             (not (fits-at? state (piece-kind p) (piece-rot p)
                            (piece-x p) (+ (piece-y p) 1))))))

    (define (reset-lock-on-move state)
      (cond ((not (grounded? state))
             (game-with state lock-ms: 0))
            ((< (game-lock-resets state) max-lock-resets)
             (game-with state lock-ms: 0
                        lock-resets: (+ (game-lock-resets state) 1)))
            (else state)))

    ;; Slide by (dx dy), or refuse on a wall. `loud?` decides whether the move
    ;; is journaled: a player's key press is a moment worth a blip, a held
    ;; key's repeat is the pump's tick — the same distinction gravity keeps.
    (define (try-shift state dx dy loud?)
      (let* ((p (game-active-piece state))
             (nx (+ dx (piece-x p)))
             (ny (+ dy (piece-y p))))
        (if (fits-at? state (piece-kind p) (piece-rot p) nx ny)
            (let ((s* (reset-lock-on-move
                       (game-with state
                                  active-piece: (make-piece (piece-kind p) nx ny
                                                        (piece-rot p))))))
              (ok (if loud? (with-event s* (moved)) s*)))
            (err (wall)))))

    ;; Rotate with SRS kicks: try each nudge in the table's order, and the
    ;; first that fits is the turn. Every nudge refused is a named refusal —
    ;; the caller decides it is just a wall.
    (define (try-rotate state dir)
      (let* ((p (game-active-piece state))
             (name (piece-kind p))
             (from (piece-rot p))
             (to (modulo (+ from dir) 4)))
        (let loop ((ks (kicks-for name from to)))
          (if (null? ks)
              (err (wall))
              (let* ((k (car ks))
                     (nx (+ (piece-x p) (car k)))
                     (ny (+ (piece-y p) (cdr k))))
                (if (fits-at? state name to nx ny)
                    (ok (with-event
                         (reset-lock-on-move
                          (game-with state
                                     active-piece: (make-piece name nx ny to)))
                         (rotated)))
                    (loop (cdr ks))))))))

    ;; Fall n rows, scoring the drop. The kind ('soft or 'hard) names the
    ;; price a row carries — read from the mode's policy, so a race's fall
    ;; is free where a marathon's is worth a point.
    (define (fall-rows state d kind)
      (let* ((p (game-active-piece state))
             (p* (make-piece (piece-kind p) (piece-x p)
                               (+ (piece-y p) d) (piece-rot p)))
             (rate (if (eq? kind 'hard)
                       (policy-hard-row (policy-of state))
                       (policy-soft-row (policy-of state)))))
        (ok (with-event
             (game-with state
                        active-piece: p*
                        score: (+ (game-score state) (* d rate)))
             (dropped d)))))



    ;; The match's scoring flavor — the mode's policy, read off the recipe.
    ;; One record construction per scored step; the policy is tiny data.
    (define (policy-of state)
      (scoring-policy-for (config-mode-tag (game-config state))))

    ;; How many of the cleared rows carried garbage — the dig's harvest,
    ;; read off the board *before* the clear erased it. A row counts when
    ;; it held at least one garbage cell: cheese pays for the garbage the
    ;; clear lifted, whatever else shared the row.
    (define (garbage-rows-in rows board)
      (let loop ((ys rows) (n 0))
        (if (null? ys)
            n
            (loop (cdr ys)
                  (+ n (if (let loop-x ((x 0))
                             (cond ((>= x matrix-width) #f)
                                   ((eq? (board-ref board x (car ys)) 'g) #t)
                                   (else (loop-x (+ x 1)))))
                           1
                           0))))))

    ;; One pull of descent: down a row, or — if the floor is there — the
    ;; lock track. Two questions travel with a pull, and they are deliberately
    ;; separate, because answering them with one flag muted a player's repeat
    ;; into a clock tick:
    ;;
    ;;   `announce?` — is this a *moment* worth announcing? A key press is; a
    ;;   held key's repeat and gravity's own pull are not (a blip a tick is a
    ;;   buzz).
    ;;
    ;;   `earns-points?` — whose wage is the row? The **player's** key earns
    ;;   the mode's soft-drop row rate, and the clock earns nothing in any
    ;;   mode. Muting a repeat must never turn it into gravity: the wage does
    ;;   not depend on the volume.
    (define* (fall-by-one state
                          (announce?: announce? #f)
                          (earns-points?: earns-points? #f))
      (let* ((p (game-active-piece state))
             (ny (+ (piece-y p) 1)))
        (if (fits-at? state (piece-kind p) (piece-rot p)
                      (piece-x p) ny)
            (let ((s* (game-with state
                                 active-piece: (make-piece (piece-kind p)
                                                       (piece-x p) ny
                                                       (piece-rot p))
                                 score: (+ (game-score state)
                                           (if earns-points?
                                               (policy-soft-row
                                                (policy-of state))
                                               0)))))
              (ok (if announce? (with-event s* (soft-dropped)) s*)))
            (lock-and-spawn state))))

    ;; The soft-drop key's arrow: the shared descent, always paid for, and
    ;; announced only when the caller says it is a moment — a press is, a
    ;; repeat is not (the pump's 40ms cadence would be a 25-blip-a-second buzz).
    (define (soft-fall state loud?)
      (fall-by-one state announce?: loud? earns-points?: #t))

    ;; Merge the active piece into the board, collapse any full rows, and
    ;; re-level. One arrow: lock is a single indivisible fact of the domain.
    ;;
    ;; The scoring chain lives here because it is a *rule*: a clear pays its
    ;; table award at the level it happened at, a Tetris on the heels of a
    ;; Tetris pays half again, and every clear beyond the first in a run pays
    ;; the combo. A sterile lock breaks the combo chain — silently, the way
    ;; the reference counts it.
    (define (lock-active state)
      (let* ((p (game-active-piece state))
             (cells (cells-at (piece-kind p) (piece-rot p)
                              (piece-x p) (piece-y p)))
             (b* (board-place (game-board state) (piece-kind p) cells))
             (s1 (with-event
                  (game-with state board: b* active-piece: #f hold-available?: #t
                             lock-ms: 0 lock-resets: 0)
                  (locked (piece-kind p)))))
        ;; The rows go into the journal *as rows* — the edge's animation
        ;; paints where they were, so the fact must say where, not how many.
        (let* ((rows (full-rows (game-board s1))))
          (let-values (((b2 n) (board-clear (game-board s1) rows)))
          (let ((s2 (game-with s1 board: b2)))
            (if (= n 0)
                (ok (game-with s2 combo: 0))
                (let* ((lines* (+ (game-lines s1) n))
                       ;; The level climbs from the *config's* starting
                       ;; level, not the current one — a level is a pure
                       ;; function of the line count, so it can never
                       ;; compound on itself.
                       (level* (level-for lines*
                                          (config-starting-level
                                           (game-config s1))))
                       ;; The mode's flavor scales the classic table —
                       ;; the race's clear pays double, the score attack's
                       ;; chains double — and cheese's harvest pays its
                       ;; dig rate on every cleared row that carried
                       ;; garbage.
                       (pol (policy-of s1))
                       (base (scale-points (clear-points n (game-level s1))
                                           (policy-clear-mult pol)))
                       ;; The chain pays only when THIS clear keeps it
                       ;; alive: `(game-back-to-back? s1)` is the *previous* clear's
                       ;; verdict, and a single on a Tetris's heels breaks
                       ;; the chain rather than inheriting its price.
                       (awarded (if (and (game-back-to-back? s1) (is-b2b? n))
                                    ;; The b2b half-step travels as halves:
                                    ;; three halves floored, four if the
                                    ;; mode's chains pay double.
                                    (quotient (* base
                                                 (policy-b2b-halves pol))
                                              2)
                                    base))
                       (bonus (scale-points
                               (combo-bonus (game-combo s1) (game-level s1))
                               (policy-combo-mult pol)))
                       (dug (* (policy-garbage-row pol)
                               (garbage-rows-in rows (game-board s1))))
                       (points (+ awarded bonus dug))
                       (s3 (game-with s2
                                      lines: lines*
                                      score: (+ (game-score s2) points)
                                      level: level*
                                      combo: (+ (game-combo s1) 1)
                                      back-to-back?: (is-b2b? n))))
                  (ok (with-events
                       (if (> level* (game-level s2))
                           (with-event s3 (level-up level*))
                           s3)
                       ;; The combo fact announces the RUN, not the clear:
                       ;; from the second consecutive clear on — the first
                       ;; paid nothing, this one pays the chain. The
                       ;; speaker's pitch and the popup's size read it.
                       ;;
                       ;; The clear fact carries its own back-to-back
                       ;; flag: whether this Tetris continued the chain.
                       ;; The duel prices it there (every linked Tetris
                       ;; sends the bonus); `(b2b)` below stays the
                       ;; chain-opening announcement the edge plays.
                       (append (list (cleared rows
                                              (and (is-b2b? n) (game-back-to-back? s1)))
                                     (scored points))
                               (if (>= (game-combo s3) 2)
                                   (list (combo (game-combo s3)))
                                   '())
                               ;; The chain's START is the moment — a
                               ;; linked Tetris pays its half again
                               ;; silently, but opening the chain is a
                               ;; fact worth announcing.
                               (if (and (is-b2b? n) (not (game-back-to-back? s1)))
                                   (list (b2b))
                                   '())))))))))))

    ;; The one spawn law: put a named piece into the well, or read the refusal
    ;; as the match's death. The lock track, both hold branches and the restart
    ;; all land here, because a spawn that does not fit is the *only* way a game
    ;; ends — and a piece the hold slot made is no less a spawn than one the bag
    ;; dealt. (It used to be a second, unchecked path: a hold into a packed
    ;; well left a piece standing inside the stack, and the lock that followed
    ;; wrote over settled cells instead of topping out.)
    ;; spawn-into itself lives in (tetris game) now — the one spawn law,
    ;; shared by the boot and every lock and hold here.

    ;; Draw the next piece. The one way a game ends: a spawn that does not
    ;; fit. That is not a refusal — it is the over phase, announced in the
    ;; journal like any other fact.
    (define (spawn-piece state)
      (let-values (((name bag) (bag-next (game-bag state))))
        (spawn-into state name bag)))

    ;; The lock track: three arrows composed with the fish. Locking *then*
    ;; asking whether the mode's win condition just fired *then* spawning
    ;; (only if the match is still live) — victory is read off the lock's
    ;; own facts, so a completing lock can never be re-read as a top-out
    ;; by the spawn that follows it.
    (define (spawn-if-playing state)
      (if (playing? state)
          (spawn-piece state)
          (ok state)))

    (define (lock-and-spawn state)
      ((>=> lock-active (>=> announce-victory spawn-if-playing)) state))

    ;; The mode's win condition, read after every lock. A sprint's target
    ;; reached, a cheese board dug clean, an ultra clock run out — each is a
    ;; phase change to `won`, announced in the journal like any other fact.
    (define (announce-victory state)
      (if (and (playing? state)
               (victory? (game-lines state) (game-elapsed-ms state)
                         (game-board state) (game-config state)))
          (ok (with-event (game-with state phase: (won)) (victory)))
          (ok state)))

    ;; Slam the piece to its ghost and lock in the same breath. A zero
    ;; distance still locks — the pipeline does not care how far it fell.
    (define (hard-drop! state)
      (let ((d (drop-distance state)))
        (if (= d 0)
            (lock-and-spawn state)
            (result-bind (fall-rows state d 'hard) lock-and-spawn))))

    ;; Park the current piece and pick up the hold slot — or refuse when the
    ;; hold was already spent on this piece. The piece that answers the swap is
    ;; a spawn like any other: `spawn-into` decides whether there is room, so a
    ;; hold into a packed well tops the match out instead of leaving a piece
    ;; standing inside the stack. The swap is announced before the spawn's own
    ;; fact, because the swap is the command and the spawn its aftermath.
    (define (hold-swap state)
      (if (not (game-hold-available? state))
          (err (hold-used))
          (let* ((cur (piece-kind (game-active-piece state)))
                 (held (game-hold state))
                 (spent (with-event
                         (game-with state hold: cur hold-available?: #f)
                         (hold-swapped))))
            (if held
                (spawn-into spent held (game-bag state))
                (let-values (((name bag) (bag-next (game-bag state))))
                  (spawn-into spent name bag))))))

