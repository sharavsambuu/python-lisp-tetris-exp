;;; rules/pipeline/arrows.scm — included by rules/pipeline.scm: the arrows: move, rotate, fall, lock, spawn, hold.

    ;; ------------------------------------------------------------------ ;;
    ;;  The arrows                                                         ;;
    ;; ------------------------------------------------------------------ ;;

    (define lock-delay-ms 500)
    (define max-lock-resets 15)

    (define (grounded? state)
      (let ((piece (game-active-piece state)))
        (and piece
             (not (fits-at? state (piece-kind piece) (piece-rot piece)
                            (piece-x piece) (+ (piece-y piece) 1))))))

    (define (reset-lock-on-move state)
      (cond ((not (grounded? state))
             (game-with state lock-ms: 0))
            ((< (game-lock-resets state) max-lock-resets)
             (game-with state lock-ms: 0
                        lock-resets: (+ (game-lock-resets state) 1)))
            (else state)))

    ;; Slide by (dx dy), or refuse on a wall. `announce?` decides whether the
    ;; move is journaled: a player's key press is a moment worth a blip, a held
    ;; key's repeat is the pump's tick — the same distinction gravity keeps.
    (define (try-shift state dx dy announce?)
      (let* ((piece (game-active-piece state))
             (next-x (+ dx (piece-x piece)))
             (next-y (+ dy (piece-y piece))))
        (if (fits-at? state (piece-kind piece) (piece-rot piece) next-x next-y)
            (let ((next-state (reset-lock-on-move
                               (game-with state
                                          active-piece: (make-piece (piece-kind piece)
                                                                    next-x next-y
                                                                    (piece-rot piece))))))
              (ok (if announce? (with-event next-state (moved)) next-state)))
            (err (wall)))))

    ;; Rotate with SRS kicks: try each nudge in the table's order, and the
    ;; first that fits is the turn. Every nudge refused is a named refusal —
    ;; the caller decides it is just a wall.
    (define (try-rotate state dir)
      (let* ((piece (game-active-piece state))
             (name (piece-kind piece))
             (from (piece-rot piece))
             (to (modulo (+ from dir) 4)))
        (let loop ((kicks (kicks-for name from to)))
          (if (null? kicks)
              (err (wall))
              (let* ((kick (car kicks))
                     (next-x (+ (piece-x piece) (car kick)))
                     (next-y (+ (piece-y piece) (cdr kick))))
                (if (fits-at? state name to next-x next-y)
                    (ok (with-event
                         (reset-lock-on-move
                          (game-with state
                                     active-piece: (make-piece name next-x next-y to)))
                         (rotated)))
                    (loop (cdr kicks))))))))

    ;; Fall `distance` rows, scoring the drop. `drop-kind` names the price a
    ;; row carries — read from the mode's policy, so a race's fall is free
    ;; where a marathon's is worth a point.
    (define (fall-rows state distance drop-kind)
      (let* ((piece (game-active-piece state))
             (fallen (make-piece (piece-kind piece) (piece-x piece)
                                 (+ (piece-y piece) distance) (piece-rot piece)))
             (rate (variant-match drop-kind
                     ((soft) (policy-soft-row (policy-of state)))
                     ((hard) (policy-hard-row (policy-of state))))))
        (ok (with-event
             (game-with state
                        active-piece: fallen
                        score: (+ (game-score state) (* distance rate)))
             (dropped distance)))))



    ;; The match's scoring flavor — the mode's policy, read off the recipe.
    ;; One record construction per scored step; the policy is tiny data.
    (define (policy-of state)
      (scoring-policy-for (config-mode (game-config state))))

    ;; How many of the cleared rows carried garbage — the dig's harvest,
    ;; read off the board *before* the clear erased it. A row counts when
    ;; it held at least one garbage cell: cheese pays for the garbage the
    ;; clear lifted, whatever else shared the row.
    (define (garbage-rows-in row-indices board)
      (let loop ((rows row-indices) (count 0))
        (if (null? rows)
            count
            (loop (cdr rows)
                  (+ count (if (let loop-x ((x 0))
                                 (cond ((>= x matrix-width) #f)
                                       ((eq? (board-ref board x (car rows)) 'g) #t)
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
      (let* ((piece (game-active-piece state))
             (next-y (+ (piece-y piece) 1)))
        (if (fits-at? state (piece-kind piece) (piece-rot piece)
                      (piece-x piece) next-y)
            (let ((next-state (game-with state
                                         active-piece: (make-piece (piece-kind piece)
                                                                   (piece-x piece) next-y
                                                                   (piece-rot piece))
                                         score: (+ (game-score state)
                                                   (if earns-points?
                                                       (policy-soft-row
                                                        (policy-of state))
                                                       0)))))
              (ok (if announce? (with-event next-state (soft-dropped)) next-state)))
            (lock-and-spawn state))))

    ;; The soft-drop key's arrow: the shared descent, always paid for, and
    ;; announced only when the caller says it is a moment — a press is, a
    ;; repeat is not (the pump's 40ms cadence would be a 25-blip-a-second buzz).
    (define (soft-fall state announce?)
      (fall-by-one state announce?: announce? earns-points?: #t))

    ;; What a clear pays, in the heuristic's own currency: the classic table
    ;; scaled by the mode's policy (the race's clear pays double, the score
    ;; attack's chains double), the back-to-back half when THIS clear keeps
    ;; the chain alive, the combo for every link beyond the first, and
    ;; cheese's dig rate on every cleared row that carried garbage.
    ;;
    ;; The chain pays only when `(game-back-to-back? placed)` — the *previous*
    ;; clear's verdict — and `(is-b2b? cleared-count)` agree: a single on a
    ;; Tetris's heels breaks the chain rather than inheriting its price.
    (define (award-clear placed cleared-count row-indices)
      (let* ((policy (policy-of placed))
             (base (scale-points (clear-points cleared-count (game-level placed))
                                 (policy-clear-mult policy)))
             (awarded (if (and (game-back-to-back? placed) (is-b2b? cleared-count))
                          ;; The b2b half-step travels as halves: three
                          ;; halves floored, four if the mode's chains pay
                          ;; double.
                          (quotient (* base (policy-b2b-halves policy)) 2)
                          base))
             (bonus (scale-points
                     (combo-bonus (game-combo placed) (game-level placed))
                     (policy-combo-mult policy)))
             (dug (* (policy-garbage-row policy)
                     (garbage-rows-in row-indices (game-board placed)))))
        (+ awarded bonus dug)))

    ;; A lock that cleared rows: re-level, bank the award, and journal the
    ;; clear with its facts — the clear itself (with the back-to-back flag
    ;; the duel prices), the points, the combo from the second link on, and
    ;; the chain's opening.
    ;;
    ;; The rows go into the journal *as rows* — the edge's animation paints
    ;; where they were, so the fact must say where, not how many.
    (define (apply-clear placed board-cleared row-indices cleared-count)
      (let* ((lines-after (+ (game-lines placed) cleared-count))
             ;; The level climbs from the *config's* starting level, not
             ;; the current one — a level is a pure function of the line
             ;; count, so it can never compound on itself.
             (level-after (level-for lines-after
                                     (config-starting-level (game-config placed))))
             (points (award-clear placed cleared-count row-indices))
             (scored-state (game-with board-cleared
                                      lines: lines-after
                                      score: (+ (game-score board-cleared) points)
                                      level: level-after
                                      combo: (+ (game-combo placed) 1)
                                      back-to-back?: (is-b2b? cleared-count))))
        (ok (with-events
             (if (> level-after (game-level board-cleared))
                 (with-event scored-state (level-up level-after))
                 scored-state)
             ;; The combo fact announces the RUN, not the clear: from the
             ;; second consecutive clear on — the first paid nothing, this
             ;; one pays the chain. The speaker's pitch and the popup's
             ;; size read it.
             ;;
             ;; The clear fact carries its own back-to-back flag: whether
             ;; this Tetris continued the chain. The duel prices it there
             ;; (every linked Tetris sends the bonus); `(b2b)` below stays
             ;; the chain-opening announcement the edge plays.
             (append (list (cleared row-indices
                                    (and (is-b2b? cleared-count)
                                         (game-back-to-back? placed)))
                           (scored points))
                     (if (>= (game-combo scored-state) 2)
                         (list (combo (game-combo scored-state)))
                         '())
                     ;; The chain's START is the moment — a linked Tetris
                     ;; pays its half again silently, but opening the chain
                     ;; is a fact worth announcing.
                     (if (and (is-b2b? cleared-count)
                              (not (game-back-to-back? placed)))
                         (list (b2b))
                         '()))))))

    ;; Merge the active piece into the board, collapse any full rows, and
    ;; re-level. One arrow: lock is a single indivisible fact of the domain.
    ;; A sterile lock breaks the combo chain — silently, the way the
    ;; reference counts it.
    (define (lock-active state)
      (let* ((piece (game-active-piece state))
             (cells (cells-at (piece-kind piece) (piece-rot piece)
                              (piece-x piece) (piece-y piece)))
             (board-with-piece (board-place (game-board state) (piece-kind piece) cells))
             (placed (with-event
                      (game-with state board: board-with-piece active-piece: #f
                                 hold-available?: #t
                                 lock-ms: 0 lock-resets: 0)
                      (locked (piece-kind piece))))
             (row-indices (full-rows (game-board placed))))
        (let-values (((board-after-clear cleared-count)
                      (board-clear (game-board placed) row-indices)))
          (let ((board-cleared (game-with placed board: board-after-clear)))
            (if (= cleared-count 0)
                (ok (game-with board-cleared combo: 0))
                (apply-clear placed board-cleared row-indices cleared-count))))))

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
      (let ((distance (drop-distance state)))
        (if (= distance 0)
            (lock-and-spawn state)
            (result-bind (fall-rows state distance (hard)) lock-and-spawn))))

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

