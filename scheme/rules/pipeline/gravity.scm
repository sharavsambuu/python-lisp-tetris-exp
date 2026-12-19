;;; rules/pipeline/gravity.scm — included by rules/pipeline.scm: the clock's arrow and the landing probes.

    ;; ------------------------------------------------------------------ ;;
    ;;  Gravity — the clock's arrow                                        ;;
    ;; ------------------------------------------------------------------ ;;

    ;; Run the gravity ticks the bank paid for, stopping cleanly if the piece
    ;; reaches the floor (lock delay handles locking in `step-time`).
    (define (gravity-ticks state n)
      (let loop ((s state) (i 0))
        (if (or (>= i n) (not (live-game s)) (grounded? s))
            (ok s)
            (result-bind (fall-by-one s) (cut loop <> (+ i 1))))))

    ;; Survival's weather: one garbage row per interval of match clock,
    ;; delivered when the clock crosses a boundary — and one row per
    ;; boundary when a long frame (or a fat test dt) crosses several.
    (define survival-garbage-interval-ms 8000)

    ;; One frame of world time. The bank is updated even when no tick is due,
    ;; so nothing accumulates out of sight — and the match's clock runs while
    ;; the phase is live, because an ultra is a race against exactly this
    ;; number. A grounded piece accumulates up to `lock-delay-ms` (500ms)
    ;; before locking, giving late slides and rotations room to breathe.
    (define (step-time state dt)
      (if (not (live-game state))
          (ok state)
          (let ((was-grounded (grounded? state)))
            (let-values (((bank ticks)
                          (advance-bank (game-gravity-bank state)
                                        dt
                                        (paced-interval (game-level state)
                                                        (game-pace-multiplier state)))))
              (result-bind
               ;; The bank is written once, in both branches: a frame with
               ;; no tick still banks its milliseconds.
               (if (= ticks 0)
                   (ok (game-with state gravity-bank: bank))
                   (result-map (gravity-ticks state ticks)
                               (cut game-with <> gravity-bank: bank)))
               (lambda (s)
                 (let* ((old-clock (game-elapsed-ms s))
                        (new-clock (+ old-clock dt))
                        (s-clocked (game-with s elapsed-ms: new-clock))
                        (s-locked
                         (if (grounded? s-clocked)
                             (let ((lms (if was-grounded
                                            (+ (game-lock-ms s-clocked) dt)
                                            0)))
                               (if (>= lms lock-delay-ms)
                                   (lock-and-spawn (game-with s-clocked lock-ms: 0 lock-resets: 0))
                                   (ok (game-with s-clocked lock-ms: lms))))
                             (ok (game-with s-clocked lock-ms: 0)))))
                   (result-bind
                    (let ((garbage-rows
                           (if (eq? (config-mode-tag (game-config s-clocked)) 'survival)
                               (- (quotient new-clock survival-garbage-interval-ms)
                                  (quotient old-clock survival-garbage-interval-ms))
                               0)))
                      (if (> garbage-rows 0)
                          (result-bind s-locked
                                       (lambda (s2)
                                         (if (live-game s2)
                                             (receive-garbage s2 garbage-rows)
                                             (ok s2))))
                          s-locked))
                    announce-victory))))))))

    ;; A restart keeps the recipe and the random stream: the config is the
    ;; match's own, the bag continues where it was — a replay is a new board
    ;; dealt from the same future, which is what makes a seeded match's
    ;; replay differ from its original only in the player's hands. A cheese
    ;; board re-seeds from the bag's generator, so the dig is fresh.
    (define (restart-match state)
      (let* ((config (game-config state))
             (seed (bag-seed (game-bag state)))
             (board (if (cheese-config? config)
                        (cheese-board seed (config-cheese-rows config))
                        (make-board)))
             ;; The fresh match before its first piece: the recipe kept, the
             ;; counters cleared, the bag where the last match left it.
             (fresh (game-with state
                               phase: (playing)
                               board: board
                               active-piece: #f
                               hold: #f
                               hold-available?: #t
                               score: 0
                               lines: 0
                               level: (config-starting-level config)
                               gravity-bank: 0
                               combo: 0
                               back-to-back?: #f
                               elapsed-ms: 0
                               pace-multiplier: 1
                               lock-ms: 0
                               lock-resets: 0
                               journal: '())))
        (let-values (((name bag*) (bag-next (game-bag state))))
          ;; The spawn law again: a board with no room for its first piece (a
          ;; full cheese well) is a lost match, not a piece folded into the
          ;; stack. `spawn-into` answers a Result; a restart answers a state.
          ;; The restart happened BEFORE the spawn: journaling `(restarted)`
          ;; on the fresh state puts it behind `(spawned ...)` (the journal
          ;; is newest-first), so the drain hears the restart first.
          (result-unwrap
           (spawn-into (with-event fresh (restarted)) name bag*)))))

    ;; Where the piece would land if it were at column `x` in rotation `rot`
    ;; — the AI's pure probe. `#f` when that placement does not even fit at
    ;; the piece's current height (a rotation into a wall), which is how the
    ;; planner tells an impossible placement from a bad one.
    (define (landing-row-at state x rot)
      (let ((p (game-active-piece state)))
        (if (not p)
            #f
            (let* ((name (piece-kind p))
                   (shape (piece-cells name rot))
                   (b (game-board state)))
              (if (not (shape-fits-at? b shape x (piece-y p)))
                  #f
                  (let loop ((y (piece-y p)))
                    (if (shape-fits-at? b shape x (+ y 1))
                        (loop (+ y 1))
                        y)))))))

    ;; The same answers in O(cells) instead of O(rows × cells): the
    ;; landing row reads straight off the settled column heights — the
    ;; piece rests at the lowest `y` that keeps every cell above its
    ;; column's top occupied row. `hts` is `(column-heights board)`;
    ;; the caller caches it against the board, because the scan form
    ;; costs ~3 ms of interpreted calls and the view scans every frame
    ;; (the ghost) and the planner 40 times a piece. The precondition
    ;; is unchanged: #f when the placement does not fit where the
    ;; piece is.
    ;;
    ;; A landing ABOVE `y` is refused (#f), exactly like the kernel's
    ;; `_landing_row_hts` (`-1` when `ly < oy`): a piece inside a pocket
    ;; under an overhang has a column profile that puts the landing on top
    ;; of the overhang, above where the piece already stands — the heights
    ;; form cannot see the pocket, and the scan form is the definition.
    ;;
    ;; The pure core takes the shape, the column, the row and the
    ;; heights directly — no game state — which is what lets the
    ;; planner's forty-placement sweep reuse its cached shape lists and
    ;; cached columns without touching the board at all.
    ;; `rows:` names the well's height (default `matrix-height`): the one
    ;; keyword this probe takes, so a caller reads `rows: 20` as the
    ;; board it is describing rather than a fifth bare number.
    (define* (landing-row/from-heights shape x y hts (rows: rows matrix-height))
      (let loop ((cells shape) (best #f))
        (if (null? cells)
            (if (and best (>= best y)) best #f)
            (let* ((c (car cells))
                   (cand (- (- rows (vector-ref hts (+ x (car c))))
                            1
                            (cdr c))))
              (loop (cdr cells)
                    (if (or (eq? best #f) (< cand best)) cand best))))))

    (define (landing-row-for/from-heights state hts x rot)
      (let ((p (game-active-piece state)))
        (if (not p)
            #f
            (let* ((name (piece-kind p))
                   (shape (piece-cells name rot)))
              (if (not (shape-fits-at? (game-board state) shape x (piece-y p)))
                  #f
                  (landing-row/from-heights shape x (piece-y p) hts))))))

    ;; Where the piece would land, as cells — the ghost's shadow, from
    ;; precomputed heights. A piece that does not fit where it stands
    ;; (a transient the scan form never met, because it never asked)
    ;; draws no ghost rather than poisoning the arithmetic with #f.
    (define (ghost-cells/from-heights state hts)
      (let ((p (game-active-piece state)))
        (if (not p)
            '()
            (let ((landing (landing-row-for/from-heights state hts
                                          (piece-x p)
                                          (piece-rot p))))
              (if (eq? landing #f)
                  '()
                  (cells-at (piece-kind p) (piece-rot p)
                            (piece-x p)
                            landing))))))

