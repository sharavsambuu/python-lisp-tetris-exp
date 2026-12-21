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

    ;; Bank the frame's milliseconds and run the gravity ticks they bought.
    ;; The bank is written once, in both branches: a frame with no tick
    ;; still banks its milliseconds.
    (define (bank-and-fall state dt)
      (let-values (((bank ticks)
                    (advance-bank (game-gravity-bank state)
                                  dt
                                  (paced-interval (game-level state)
                                                  (game-pace-multiplier state)))))
        (if (= ticks 0)
            (ok (game-with state gravity-bank: bank))
            (result-map (gravity-ticks state ticks)
                        (cut game-with <> gravity-bank: bank)))))

    ;; Survival's weather, counted: how many 8-second boundaries of match
    ;; clock this frame crossed — one garbage row each, and more than one
    ;; when a long frame (or a fat test dt) spans several.
    (define (survival-garbage-rows old-clock new-clock mode)
      (variant-match mode
        ((survival) (- (quotient new-clock survival-garbage-interval-ms)
                       (quotient old-clock survival-garbage-interval-ms)))
        (else 0)))

    ;; Deliver the weather to a match that is still live: garbage is rain on
    ;; a running world, never on a finished one.
    (define (deliver-survival-garbage next-state rows)
      (if (live-game next-state)
          (receive-garbage next-state rows)
          (ok next-state)))

    ;; One frame of world time. The bank is updated even when no tick is due,
    ;; so nothing accumulates out of sight — and the match's clock runs while
    ;; the phase is live, because an ultra is a race against exactly this
    ;; number. A grounded piece accumulates up to `lock-delay-ms` (500ms)
    ;; before locking, giving late slides and rotations room to breathe.
    (define (step-time state dt)
      (if (not (live-game state))
          (ok state)
          (let ((was-grounded (grounded? state)))
            (result-bind
             (bank-and-fall state dt)
             (lambda (stepped)
               (let* ((old-clock (game-elapsed-ms stepped))
                      (new-clock (+ old-clock dt))
                      (clocked (game-with stepped elapsed-ms: new-clock))
                      (locked-or-banked
                       (if (grounded? clocked)
                           (let ((lock-elapsed-ms (if was-grounded
                                                      (+ (game-lock-ms clocked) dt)
                                                      0)))
                             (if (>= lock-elapsed-ms lock-delay-ms)
                                 (lock-and-spawn (game-with clocked lock-ms: 0 lock-resets: 0))
                                 (ok (game-with clocked lock-ms: lock-elapsed-ms))))
                           (ok (game-with clocked lock-ms: 0))))
                      (garbage-rows (survival-garbage-rows
                                     old-clock new-clock
                                     (config-mode (game-config clocked)))))
                 (result-bind
                  (if (> garbage-rows 0)
                      (result-bind locked-or-banked
                                   (cut deliver-survival-garbage <> garbage-rows))
                      locked-or-banked)
                  announce-victory)))))))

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
    ;; — the AI's pure probe, and the definition the heights form is checked
    ;; against. `#f` when that placement does not even fit at the piece's
    ;; current height (a rotation into a wall), which is how the planner
    ;; tells an impossible placement from a bad one.
    ;;
    ;; Contracted: the answer is a row at or below the piece's current row and
    ;; above the floor — the same law the fast form's `ensures` names, so the
    ;; definition and its O(cells) twin carry one clause.
    (define/contract (landing-row-at state x rot)
      (requires)
      (ensures r (or (not r)
                     (and (exact-integer? r)
                          (>= r (piece-y (game-active-piece state)))
                          (< r matrix-height))))
      (let ((piece (game-active-piece state)))
        (if (not piece)
            #f
            (let* ((name (piece-kind piece))
                   (shape (piece-cells name rot))
                   (board (game-board state)))
              (if (not (shape-fits-at? board shape x (piece-y piece)))
                  #f
                  (let loop ((y (piece-y piece)))
                    (if (shape-fits-at? board shape x (+ y 1))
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
    ;; The contracted core of the probe. `x` is the piece's box origin, so a
    ;; cell's column is `x + dx` (a vertical I at the left wall sits at
    ;; x = -2 with its cells in column 0) — the contract names the
    ;; columns, not the origin. The answer is a row at or below `y` and below
    ;; `rows`, or #f — a landing ABOVE the piece is the cavity bug the scan
    ;; form refuses, so the clause names it.
    (define/contract (landing-row/from-heights* shape x y heights rows)
      (requires (and (exact-integer? x))
                (exact-integer? y)
                (and (exact-integer? rows) (> rows 0))
                (every (lambda (cell)
                         (and (>= (+ x (car cell)) 0)
                              (< (+ x (car cell)) (vector-length heights))))
                       shape))
      (ensures r (or (not r) (and (exact-integer? r) (>= r y) (< r rows))))
      (let loop ((cells shape) (best #f))
        (if (null? cells)
            (if (and best (>= best y)) best #f)
            (let* ((cell (car cells))
                   (cand (- (- rows (vector-ref heights (+ x (car cell))))
                            1
                            (cdr cell))))
              (loop (cdr cells)
                    (if (or (eq? best #f) (< cand best)) cand best))))))

    ;; The keyword door: `rows:` names the well's height (default the
    ;; matrix's), so a caller reads `rows: 20` as the board it is describing.
    (define* (landing-row/from-heights shape x y heights (rows: rows matrix-height))
      (landing-row/from-heights* shape x y heights rows))

    (define (landing-row-for/from-heights state heights x rot)
      (let ((piece (game-active-piece state)))
        (if (not piece)
            #f
            (let* ((name (piece-kind piece))
                   (shape (piece-cells name rot)))
              (if (not (shape-fits-at? (game-board state) shape x (piece-y piece)))
                  #f
                  (landing-row/from-heights shape x (piece-y piece) heights))))))

    ;; Where the piece would land, as cells — the ghost's shadow, from
    ;; precomputed heights. A piece that does not fit where it stands
    ;; (a transient the scan form never met, because it never asked)
    ;; draws no ghost rather than poisoning the arithmetic with #f.
    (define (ghost-cells/from-heights state heights)
      (let ((piece (game-active-piece state)))
        (if (not piece)
            '()
            (let ((landing (landing-row-for/from-heights state heights
                                          (piece-x piece)
                                          (piece-rot piece))))
              (if (eq? landing #f)
                  '()
                  (cells-at (piece-kind piece) (piece-rot piece)
                            (piece-x piece)
                            landing))))))

