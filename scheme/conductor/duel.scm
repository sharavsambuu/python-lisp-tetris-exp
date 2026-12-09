;;; conductor/duel.scm — split verbatim from arcade.scm
;;;
;;; The duel conductor: start/close, the frame, the leash, the awards.
;;; An edge module like the rest of the conductor: files share one
;;; interaction environment and are loaded in main.scm order
;;; (duel and ai immediately before arcade).

(import (scheme base)
        (rename (srfi 1) (map srfi-1:map) (for-each srfi-1:for-each))
        (srfi 26)
        (srfi 88)
        (srfi 158)
        (srfi 190)
        (tetris result)
        (tetris geometry) (tetris board) (tetris bag) (tetris modes) (tetris game)
        (tetris duel) (tetris roster)
        (tetris plan) (tetris telemetry) (tetris director) (tetris campaign) (tetris locale)
        (tetris commands) (tetris gravity) (tetris rules))
  (begin
    ;; ---------------------------------------------------------------- ;;
    ;;
    ;; The player is the left match; the persona drives the right through
    ;; the same one-ply search the solo AI runs (one AI at a time, so the
    ;; search state is shared; the weights, the placement budget — the
    ;; persona's speed knob — and the lock counter travel with the side).
    ;; The window re-opens wide for the fight and back for everything
    ;; else: two full-size wells do not fit 640, and the menus keep their
    ;; proven layout.

    (define *duel* #f)
    (define *persona* #f)
    (define *duel-paused* #f)
    ;; The leash — the duel director (stage 6). The probe is the
    ;; closeness gap between the sides; the actuators touch only the
    ;; AI's side: its placement budget (*r-throttle*, the persona's
    ;; speed knob's multiplier) and its gravity (*r-pace*). The band is
    ;; the persona's own knob unless the profile holds a tuned one —
    ;; the roster promised the leash, the memory remembers the tuning.
    (define *leash* #f)
    (define *r-throttle* 1)
    (define *r-pace* 1)
    (define *leash-last* 0)          ;; the duel clock of the last adjustment
    ;; Slower and quieter than the solo director (1000 ms, 0.05): visible
    ;; rubber-banding is the fastest way to kill a versus mode.
    (define *leash-cooldown* 2000)
    (define *leash-threshold* 0.03)

    (define (start-duel! persona)
      (guard (e (#t
                 (show-screen! 'title (title-menu))
                 (display "duel refused: ")
                 (display (describe-condition e))
                 (newline)))
        (set! *persona* persona)
        (set! *duel* (make-duel
                      (fresh-game seed: (or *seed* (new-seed))
                                  mode: 'marathon options: '())
                      (fresh-game seed: (new-seed)
                                  mode: 'marathon options: '())))
        ;; The same expiry as a solo match: --seed steers the first
        ;; duel's left side, then the session deals fresh again.
        (set! *seed* #f)
        (set! *r-lock-count* 0)
        (set! *lock-count* 0)
        (let* ((id (symbol->string (persona-id persona)))
               ;; The profile can be absent (a boot that refused every
               ;; document): a missing memory defaults the shelf, it
               ;; never refuses the fight.
               (leashes (if *profile*
                            (profile-ref *profile* "leashes" '())
                            '()))
               (entry (assoc id leashes))
               (band (if entry (cdr entry) (persona-band persona))))
          (set! *leash* (make-leash band: band))
          (set! *r-throttle* 1)
          (set! *r-pace* 1)
          (set! *leash-last* 0))
        (set! *duel-paused* #f)
        (set! *settled* #f)
        (set! *screen* 'duel)
        (set! *dirty* #t)
        (reset-ai!)
        (view-reset!)
        (open-window! duel-window-width window-height "Scheme Tetris — duel")
        (sfx! "start")))

    (define (close-duel!)
      (set! *duel* #f)
      (set! *persona* #f)
      (set! *duel-paused* #f)   ; a forfeit leaves the flag set otherwise
      (set! *leash* #f)
      (set! *r-throttle* 1)
      (set! *r-pace* 1)
      (open-window! window-width window-height "Scheme Tetris — shs DSL")
      (show-screen! 'title (title-menu)))

    ;; The player's keys, minus the ones the duel answers itself (the
    ;; pause, the quit) and the solo-only controls: the AI toggle
    ;; (`a`) resets the shared search state the persona is using, the
    ;; pacing director (`d`) belongs to free play, and restart (`r`)
    ;; would clear only the player's half while the opponent keeps
    ;; playing — and leave the leash's clock ahead of the fresh match,
    ;; so the duel director stops correcting. In the duel these keys
    ;; are inert; the steering keys are everything else.
    (define (duel-events st evs)
      (apply-events st
                    (srfi-1:filter
                     (lambda (ev)
                       (let ((type (cadr (assq type: ev))))
                         (case type
                           ((quit) #f)
                           ((key-down)
                            (let ((k (cadr (assq key: ev))))
                              (not (or (string=? k "escape")
                                       (string=? k "p")
                                       (string=? k "a")
                                       (string=? k "d")
                                       (string=? k "r")))))
                           (else #t))))
                     evs)))

    (define (duel-key! key)
      (cond ((and (not (duel-over? *duel*)) *duel-paused*)
             (cond ((string=? key "p")
                    ;; The painter reads the LEFT match's phase for its
                    ;; veil; the two pause flags move together or the
                    ;; paused duel paints as if it were still live.
                    (set! *duel*
                          (duel-with-left *duel*
                            (game-with (duel-left *duel*) phase: (playing))))
                    (set! *duel-paused* #f)
                    (set! *dirty* #t)
                    (sfx! "pause"))
                   ;; A forfeit is a loss: the fight happened, and the
                   ;; record keeps it. Force the left side's top-out, let
                   ;; the exchange decide, settle, leave.
                   ((string=? key "escape")
                    (set! *duel*
                          (duel-with-left *duel*
                            (game-with (duel-left *duel*) phase: (over))))
                    (set! *duel* (duel-exchange *duel*))
                    (settle-duel!)
                    (close-duel!))
                   ((string=? key "q") (quit!))
                   (else #f)))
            ((duel-over? *duel*)
             (cond ((or (string=? key "return") (string=? key "escape"))
                    ;; The result is final: a scripted or forced terminal
                    ;; state may reach frame entry before the frame's settle
                    ;; has run. Settle before the state disappears, or the
                    ;; record is lost on the way out.
                    (if *settled* #f (settle-duel!))
                    (close-duel!)
                    (sfx! "menu-select"))
                   ((string=? key "q") (quit!))
                   (else #f)))
            (else
             (cond ((or (string=? key "escape") (string=? key "p"))
                    (set! *duel*
                          (duel-with-left *duel*
                            (game-with (duel-left *duel*) phase: (paused))))
                    (set! *duel-paused* #t)
                    (set! *dirty* #t)
                    (sfx! "pause"))
                   ((string=? key "q") (quit!))
                   (else #f)))))

    ;; A decided duel writes its record once: the per-persona tally in the
    ;; profile, the ladder's advance on a win over the rung it points at,
    ;; and the result sound. The ladder is strict — the roster's order is
    ;; the order you face them.
    (define (settle-duel!)
      (set! *settled* #t)
      (set! *dirty* #t)
      (let ((won (eq? (duel-winner *duel*) 'left)))
        (if *profile*
            (let* ((id (symbol->string (persona-id *persona*)))
                   (records (profile-ref *profile* "records" '()))
                   (entry (assoc id records))
                   (old (if entry (cdr entry) '()))
                   (wins (profile-ref old "wins" 0))
                   (losses (profile-ref old "losses" 0))
                   (margin (profile-ref old "margin" 0))
                   (diff (- (game-lines (duel-left *duel*))
                            (game-lines (duel-right *duel*))))
                   (ladder (profile-ref *profile* "ladder" 0))
                   (rank (let loop ((ls (persona-ids)) (i 0))
                           (cond ((null? ls) 0)
                                 ((eq? (car ls) (persona-id *persona*)) i)
                                 (else (loop (cdr ls) (+ i 1)))))))
              (set! *profile*
                    (profile-set *profile* "records"
                                 (cons (cons id
                                             (list (cons "wins"
                                                         (if won (+ wins 1) wins))
                                                   (cons "losses"
                                                         (if won losses (+ losses 1)))
                                                   (cons "margin"
                                                         (if won (max margin diff) margin))))
                                       (srfi-1:filter
                                        (lambda (e) (not (equal? (car e) id)))
                                        records))))
              (if (and won (= rank ladder) (< ladder (length (persona-ids))))
                  (set! *profile* (profile-set *profile* "ladder" (+ ladder 1)))
                  #f)
              ;; The leash retunes itself, one step at a time: a win
              ;; tightens the band (a harder re-fight), a loss loosens
              ;; it — the homeostat's slow outer loop, across sessions.
              ;; The band is the only knob the outcome touches, and it
              ;; rides the profile's "leashes" shelf, so the tuning
              ;; survives the restart. Clamped: never zero, never loose
              ;; enough to stop caring.
              (let* ((old-band (leash-band *leash*))
                     (new-band (min 0.25
                                    (max 0.01
                                         (+ old-band
                                            (if won -0.01 0.01))))))
                (set! *profile*
                      (profile-set *profile* "leashes"
                                   (cons (cons id new-band)
                                         (srfi-1:filter
                                          (lambda (e)
                                            (not (equal? (car e) id)))
                                          (profile-ref *profile*
                                                       "leashes" '()))))))
              (profile-save!))
            #f)
        (sfx! (if won "victory" "over"))))

    ;; One leash step. The cooldown gates BEFORE the probe: the gap
    ;; costs two `pressure` reads (~17 ms measured — the interpreter's
    ;; cell walks), and the leash speaks at most twice a second, so
    ;; the reads ride the cadence instead of the frame. When the
    ;; cooldown expires and the change is under the threshold, the
    ;; clock still advances: a slow drift waits for the next tick of
    ;; the cadence, and the frames between stay free.
    (define (duel-direct!)
      (if (and *leash*
               (phase-playing? (duel-left *duel*))
               (phase-playing? (duel-right *duel*)))
          (let ((clock (game-clock (duel-left *duel*))))
            (if (>= (- clock *leash-last*) *leash-cooldown*)
                (let* ((gap (duel-gap (game-lines (duel-left *duel*))
                                      (game-lines (duel-right *duel*))
                                      (pressure (duel-left *duel*))
                                      (pressure (duel-right *duel*))))
                       (m (leash-throttle *leash* gap)))
                  (set! *leash-last* clock)
                  (if (>= (abs (- m *r-throttle*)) *leash-threshold*)
                      (begin
                        (set! *r-throttle* m)
                        (set! *r-pace* (leash-pace *leash* m)))
                      #f))
                #f))
          #f))

    ;; The result fact belongs to the settle: it plays the duel's one
    ;; game-over/victory sound. Awarding the same fact on the per-side rail
    ;; would speak it twice. Everything else — a command, a lock gravity
    ;; produced, a clear — is the rail's.
    (define (duel-awardable? ev)
      (variant-match ev
        ((game-over) #f)
        ((victory) #f)
        (else #t)))

    (define (duel-frame)
      (let* ((dt (tick!))
             (evs (poll-events!)))
        (view-fx-step! dt (duel-left *duel*))
        ;; Keys can LEAVE the fight (the result's RETURN/ESC, a pause's
        ;; forfeit), and `close-duel!` answers no duel at all. A poll may
        ;; carry several events, so the loop stops the moment the screen
        ;; changes — touching `*duel*` after that is the crash.
        (let loop ((rest evs))
          (if (or (null? rest) (not (eq? *screen* 'duel)))
              #f
              (begin
                (let ((type (cadr (assq type: (car rest)))))
                  (case type
                    ((quit) (quit!))
                    ((key-down)
                     (duel-key! (cadr (assq key: (car rest)))))
                    (else #f)))
                (loop (cdr rest)))))
        (if (not (eq? *screen* 'duel))
            #f
            (begin
              (if (and (not *duel-paused*) (not (duel-over? *duel*)))
                  (begin
                    ;; The player's keys land before this frame's gravity;
                    ;; the leash reads the gap and maybe re-budgets the AI;
                    ;; the persona's AI takes its one step at the throttled
                    ;; budget; then the world moves — both sides, whole dt,
                    ;; the AI's gravity carrying its handicap.
                    (duel-direct!)
                    (set! *duel*
                          (duel-with-left *duel*
                            (duel-events (duel-left *duel*) evs)))
                    (if (phase-playing? (duel-right *duel*))
                        (set! *duel*
                              (duel-with-right *duel*
                                (ai-step-match! (duel-right *duel*)
                                                (persona-weights *persona*)
                                                ;; The solo path triples its
                                                ;; budget when the future is
                                                ;; priced (160 scorings in ~9
                                                ;; frames); the duel must pay
                                                ;; the same triple or a slow
                                                ;; persona never finishes the
                                                ;; search before the piece
                                                ;; lands and falls straight.
                                                (min 3
                                                     (max 1
                                                          (quotient
                                                           (* (persona-speed *persona*)
                                                              *r-throttle*)
                                                           2)))
                                                *r-lock-count*)))
                        #f)
                    (set! *duel*
                          (duel-with-right *duel*
                            (game-with (duel-right *duel*) pace: *r-pace*)))
                    ;; Advance and exchange are separate calls on purpose:
                    ;; the edge reads both journals AFTER gravity has
                    ;; written this frame's locks and clears, but BEFORE
                    ;; the exchange drains them. A natural lock used to be
                    ;; drained in the same call that produced it, so it
                    ;; never reached the sound and beam rails.
                    (set! *duel* (duel-advance *duel* dt))
                    (let ((jl (game-journal (duel-left *duel*)))
                          (jr (game-journal (duel-right *duel*))))
                      (if (not (null? jl))
                          (duel-award! 'left (srfi-1:filter duel-awardable? (reverse jl)))
                          #f)
                      (if (not (null? jr))
                          (duel-award! 'right (srfi-1:filter duel-awardable? (reverse jr)))
                          #f))
                    (set! *duel* (duel-exchange *duel*)))
                  #f)
              ;; Settle once, whatever route the terminal state arrived by:
              ;; it can land inside the frame above, or already sit decided
              ;; at frame entry — a route that must not skip the record.
              (if (and (duel-over? *duel*) (not *settled*))
                  (settle-duel!)
                  #f)
              (set! *duel-paint-acc* (+ *duel-paint-acc* dt))
              ;; The solo gate's discipline, both wells: paint when
              ;; something changed (dirty, a journal fact, or either
              ;; side's effects still animating) — plus a slow heartbeat
              ;; for the duel clock. A flat 33ms forced repaint bought
              ;; nothing: pieces move on gravity ticks, not smoothly.
              (if (or *dirty*
                      (view-busy? (duel-left *duel*))
                      (view-busy? (duel-right *duel*))
                      (not (null? (game-journal (duel-left *duel*))))
                      (not (null? (game-journal (duel-right *duel*))))
                      (and (not *duel-paused*)
                           (not (duel-over? *duel*))
                           (>= *duel-paint-acc* *duel-paint-interval-ms*)))
                  (begin
                    (draw-duel! *duel* *persona*)
                    (set! *duel-paint-acc* 0)
                    (set! *dirty* #f))
                  #f)))))

)
