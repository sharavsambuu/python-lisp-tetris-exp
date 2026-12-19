;;; conductor/duel.scm — the duel conductor: start/close, the frame, the leash.
;;;
;;; Purpose: run two matches as one fight — open the wide window, frame the
;;; two boards, exchange journals through the attack table, drive the right
;;; side with the opponent's AI and the duel director (the leash), settle the
;;; record once, restore the solo window on the way out.
;;;
;;; Public names: start-duel!, close-duel!, duel-frame, duel-events,
;;; duel-key!, settle-duel!, duel-direct!, duel-ai-budget,
;;; duel-awardable?, duel-pause!, duel-leave-result!.
;;;
;;; Invariants: the window is wide only while a duel is open (`close-duel!`
;;; restores the solo window); the record is written once (`*outcome-recorded?*`);
;;; pause flags on the duel and the left match move together; a duel key never
;;; reaches the solo keymap.
;;;
;;; See also: versus/duel.scm (the pure fight), conductor/arcade.scm.

(import (scheme base)
        (rename (srfi 1) (map srfi-1:map) (for-each srfi-1:for-each))
        (srfi 88)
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

    (define *current-duel* #f)
    (define *opponent* #f)
    (define *duel-paused?* #f)
    ;; The leash — the duel director (stage 6). The probe is the
    ;; closeness gap between the sides; the actuators touch only the
    ;; AI's side: its placement budget (*opponent-budget-scale*, the persona's
    ;; speed knob's multiplier) and its gravity (*opponent-pace*). The band is
    ;; the persona's own knob unless the profile holds a tuned one —
    ;; the roster promised the leash, the memory remembers the tuning.
    (define *duel-director* #f)
    (define *opponent-budget-scale* 1)
    (define *opponent-pace* 1)
    (define *duel-director-last-ms* 0)          ;; the duel clock of the last adjustment
    ;; Slower and quieter than the solo director (1000 ms, 0.05): visible
    ;; rubber-banding is the fastest way to kill a versus mode.
    (define *leash-cooldown* 2000)
    (define *leash-threshold* 0.03)

    (define (start-duel! persona)
      ;; A refused duel lands back on the title; the batch's own abort
      ;; (`'screen-changed`) is not a refusal and must pass through.
      (guard (e ((eq? e 'screen-changed) (raise e))
                (#t
                 (show-screen! (title-screen) (title-menu))
                 (display "duel refused: ")
                 (display (describe-condition e))
                 (newline)))
        (set! *opponent* persona)
        (set! *current-duel* (make-duel
                      (started-game seed: (or *pending-seed* (new-seed))
                                  mode: 'marathon options: '())
                      (started-game seed: (new-seed)
                                  mode: 'marathon options: '())))
        ;; The same expiry as a solo match: --seed steers the first
        ;; duel's left side, then the session deals fresh again.
        (set! *pending-seed* #f)
        (set! *opponent-pieces-locked* 0)
        (set! *pieces-locked* 0)
        (let* ((id (symbol->string (persona-id persona)))
               ;; The profile can be absent (a boot that refused every
               ;; document): a missing memory defaults the shelf, it
               ;; never refuses the fight.
               (leashes (if *profile*
                            (profile-ref *profile* "leashes" default: '())
                            '()))
               (entry (assoc id leashes))
               (band (if entry (cdr entry) (persona-band persona))))
          (set! *duel-director* (make-leash band: band))
          (set! *opponent-budget-scale* 1)
          (set! *opponent-pace* 1)
          (set! *duel-director-last-ms* 0))
        (set! *duel-paused?* #f)
        (set! *outcome-recorded?* #f)
        (set! *current-screen* (duel-screen))
        (set! *repaint-needed?* #t)
        (reset-ai!)
        (view-reset!)
        (ensure-duel-window!)
        (sfx! "start")
        (abort-screen-change!)))

    (define (close-duel!)
      (set! *current-duel* #f)
      (set! *opponent* #f)
      (set! *duel-paused?* #f)   ; a forfeit leaves the flag set otherwise
      (set! *duel-director* #f)
      (set! *opponent-budget-scale* 1)
      (set! *opponent-pace* 1)
      (ensure-solo-window!)
      (show-screen! (title-screen) (title-menu)))

    ;; The player's keys, minus the ones the duel answers itself (the
    ;; pause, the quit) and the solo-only controls: the AI toggle
    ;; (`a`) resets the shared search state the persona is using, the
    ;; pacing director (`d`) belongs to free play, and restart (`r`)
    ;; would clear only the player's half while the opponent keeps
    ;; playing — and leave the leash's clock ahead of the fresh match,
    ;; so the duel director stops correcting. In the duel these keys
    ;; are inert; the steering keys are everything else.
    (define (duel-events game events)
      (apply-events! game
                    (srfi-1:filter
                     (lambda (event)
                       (let ((event-type (cadr (assq type: event))))
                         (case event-type
                           ((quit) #f)
                           ((key-down)
                            (let ((pressed (cadr (assq key: event))))
                              (not (member pressed '("escape" "p" "a" "d" "r")))))
                           (else #t))))
                     events)))

    ;; The two shared moves: pausing a live duel, and leaving a result.
    (define (duel-pause!)
      (set! *current-duel*
            (duel-with-left *current-duel*
              (game-with (duel-left *current-duel*) phase: (paused))))
      (set! *duel-paused?* #t)
      (set! *repaint-needed?* #t)
      (sfx! "pause"))

    ;; The result is final: a scripted or forced terminal state may reach
    ;; frame entry before the frame's settle has run. Settle before the
    ;; state disappears, or the record is lost on the way out.
    (define (duel-leave-result!)
      (if *outcome-recorded?* #f (settle-duel!))
      (sfx! "menu-select")
      (close-duel!))

    (define (duel-key! key)
      (cond ((and (not (duel-over? *current-duel*)) *duel-paused?*)
             (match key
               ("p"
                ;; The painter reads the LEFT match's phase for its
                ;; veil; the two pause flags move together or the
                ;; paused duel paints as if it were still live.
                (set! *current-duel*
                      (duel-with-left *current-duel*
                        (game-with (duel-left *current-duel*) phase: (playing))))
                (set! *duel-paused?* #f)
                (set! *repaint-needed?* #t)
                (sfx! "pause"))
               ;; A forfeit is a loss: the fight happened, and the
               ;; record keeps it. Force the left side's top-out, let
               ;; the exchange decide, settle, leave.
               ("escape"
                (set! *current-duel*
                      (duel-with-left *current-duel*
                        (game-with (duel-left *current-duel*) phase: (over))))
                (set! *current-duel* (duel-exchange *current-duel*))
                (settle-duel!)
                (close-duel!))
               ("q" (quit!))
               (,_ #f)))
            ((duel-over? *current-duel*)
             (match key
               ("return" (duel-leave-result!))
               ("escape" (duel-leave-result!))
               ("q" (quit!))
               (,_ #f)))
            (else
             (match key
               ("escape" (duel-pause!))
               ("p" (duel-pause!))
               ("q" (quit!))
               (,_ #f)))))

    ;; A decided duel writes its record once: the per-persona tally in the
    ;; profile, the ladder's advance on a win over the rung it points at,
    ;; and the result sound. The ladder is strict — the roster's order is
    ;; the order you face them.
    (define (settle-duel!)
      (set! *outcome-recorded?* #t)
      (set! *repaint-needed?* #t)
      (let ((won (variant-match (duel-winner *current-duel*)
                     ((left-won) #t)
                     (else #f))))
        (when *profile* (let* ((id (symbol->string (persona-id *opponent*)))
                   (records (profile-ref *profile* "records" default: '()))
                   (entry (assoc id records))
                   (old (if entry (cdr entry) '()))
                   (wins (profile-ref old "wins" default: 0))
                   (losses (profile-ref old "losses" default: 0))
                   (margin (profile-ref old "margin" default: 0))
                   (diff (- (game-lines (duel-left *current-duel*))
                            (game-lines (duel-right *current-duel*))))
                   (ladder (profile-ref *profile* "ladder" default: 0))
                   (rank (let loop ((ls (persona-ids)) (i 0))
                           (cond ((null? ls) 0)
                                 ((eq? (car ls) (persona-id *opponent*)) i)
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
                                        (lambda (entry) (not (equal? (car entry) id)))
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
              (let* ((old-band (leash-band *duel-director*))
                     (new-band (min 0.25
                                    (max 0.01
                                         (+ old-band
                                            (if won -0.01 0.01))))))
                (set! *profile*
                      (profile-set *profile* "leashes"
                                   (cons (cons id new-band)
                                         (srfi-1:filter
                                          (lambda (entry)
                                            (not (equal? (car entry) id)))
                                          (profile-ref *profile*
                                                       "leashes" default: '()))))))
              (profile-save!)))))

    ;; The persona's placements-per-frame for this frame: its speed knob,
    ;; bent by the leash's throttle, halved (the search's own 2x rate) and
    ;; clamped to [1, 3]. Exact: the throttle is inexact once the leash
    ;; moves, and an inexact budget would make the search's budget checks
    ;; inexact forever.
    (define (duel-ai-budget persona throttle)
      (min 3
           (max 1
                (quotient
                 (exact (round (* (persona-speed persona) throttle)))
                 2))))

    ;; One leash step. The cooldown gates BEFORE the probe: the gap
    ;; costs two `pressure` reads (~17 ms measured — the interpreter's
    ;; cell walks), and the leash speaks at most twice a second, so
    ;; the reads ride the cadence instead of the frame. When the
    ;; cooldown expires and the change is under the threshold, the
    ;; clock still advances: a slow drift waits for the next tick of
    ;; the cadence, and the frames between stay free.
    (define (duel-direct!)
      (if (and *duel-director*
               (playing? (duel-left *current-duel*))
               (playing? (duel-right *current-duel*)))
          (let ((clock (game-elapsed-ms (duel-left *current-duel*))))
            (if (>= (- clock *duel-director-last-ms*) *leash-cooldown*)
                (let* ((gap (duel-gap (game-lines (duel-left *current-duel*))
                                      (game-lines (duel-right *current-duel*))
                                      (pressure (duel-left *current-duel*))
                                      (pressure (duel-right *current-duel*))))
                       (m (leash-throttle *duel-director* gap)))
                  (set! *duel-director-last-ms* clock)
                  (if (>= (abs (- m *opponent-budget-scale*)) *leash-threshold*)
                      (begin
                        (set! *opponent-budget-scale* m)
                        (set! *opponent-pace* (leash-pace *duel-director* m)))
                      #f))
                #f))
          #f))

    ;; The result fact belongs to the settle: it plays the duel's one
    ;; game-over/victory sound. Awarding the same fact on the per-side rail
    ;; would speak it twice. Everything else — a command, a lock gravity
    ;; produced, a clear — is the rail's.
    (define (duel-awardable? event)
      (variant-match event
        ((game-over) #f)
        ((victory) #f)
        (else #t)))

    ;; One frame of the fight, with the window as an invariant of the
    ;; frame's dynamic extent: `ensure-duel-window!` before, and — if the
    ;; frame does NOT finish normally (a raise in the painter, an abort) —
    ;; the solo window restored on the way out. `close-duel!` already
    ;; restores it on every normal exit; the wind covers the abnormal one,
    ;; so a crash mid-duel cannot leave a 1088-wide window with no duel in
    ;; it. A frame that finishes normally leaves the window alone (the next
    ;; frame's ensure would only re-open it; `open-window!` recreates the
    ;; display).
    (define (duel-frame)
      (let ((finished? #f))
        (dynamic-wind
          ensure-duel-window!
          (lambda ()
            (duel-frame-body)
            (set! finished? #t))
          (lambda ()
            (unless finished? (ensure-solo-window!))))))

    (define (duel-frame-body)
      (let* ((dt (tick!))
             (events (bot-events (poll-events!))))
        (view-fx-step! dt (duel-left *current-duel*))
        ;; Keys can LEAVE the fight (the result's RETURN/ESC, a pause's
        ;; forfeit): `close-duel!` calls `show-screen!`, which aborts this
        ;; batch's abort — the rest of the poll is not processed,
        ;; and the frame guard below sees the screen is no longer the duel's
        ;; and stops before touching a `*current-duel*` that is now #f.
        (with-batch-abort
         (lambda ()
           (let loop ((rest events))
             (unless (null? rest)
               (let ((event-type (cadr (assq type: (car rest)))))
                 (case event-type
                   ((quit) (quit!))
                   ((key-down)
                    (duel-key! (cadr (assq key: (car rest)))))
                   (else #f)))
               (loop (cdr rest))))))
        (if (not (showing? (duel-screen)))
            #f
            (begin
              (when (and (not *duel-paused?*) (not (duel-over? *current-duel*))) (begin
                    ;; The player's keys land before this frame's gravity;
                    ;; the leash reads the gap and maybe re-budgets the AI;
                    ;; the persona's AI takes its one step at the throttled
                    ;; budget; then the world moves — both sides, whole dt,
                    ;; the AI's gravity carrying its handicap.
                    (duel-direct!)
                    (set! *current-duel*
                          (duel-with-left *current-duel*
                            (duel-events (duel-left *current-duel*) events)))
                    (if (playing? (duel-right *current-duel*))
                        (set! *current-duel*
                              (duel-with-right *current-duel*
                                (ai-step-match! (duel-right *current-duel*)
                                                (persona-weights *opponent*)
                                                ;; The solo path triples its
                                                ;; budget when the future is
                                                ;; priced (160 scorings in ~9
                                                ;; frames); the duel must pay
                                                ;; the same triple or a slow
                                                ;; persona never finishes the
                                                ;; search before the piece
                                                ;; lands and falls straight.
                                                (duel-ai-budget *opponent*
                                                                *opponent-budget-scale*)
                                                *opponent-pieces-locked*)))
                        #f)
                    (set! *current-duel*
                          (duel-with-right *current-duel*
                            (game-with (duel-right *current-duel*) pace-multiplier: *opponent-pace*)))
                    ;; Advance and exchange are separate calls on purpose:
                    ;; the edge reads both journals AFTER gravity has
                    ;; written this frame's locks and clears, but BEFORE
                    ;; the exchange drains them. A natural lock used to be
                    ;; drained in the same call that produced it, so it
                    ;; never reached the sound and beam rails.
                    (set! *current-duel* (duel-advance *current-duel* dt))
                    (let ((jl (game-journal (duel-left *current-duel*)))
                          (jr (game-journal (duel-right *current-duel*))))
                      (if (not (null? jl))
                          (duel-award! (left-side) (srfi-1:filter duel-awardable? (reverse jl)))
                          #f)
                      (if (not (null? jr))
                          (duel-award! (right-side) (srfi-1:filter duel-awardable? (reverse jr)))
                          #f))
                    (set! *current-duel* (duel-exchange *current-duel*))))
              ;; The settle: the fight may have been decided inside the frame
              ;; above, or already sit decided at frame entry — a route that
              ;; must not skip the record.
              (when (and (duel-over? *current-duel*) (not *outcome-recorded?*))
                (settle-duel!))
              (set! *duel-repaint-elapsed-ms* (+ *duel-repaint-elapsed-ms* dt))
              ;; The solo gate's discipline, both wells: paint when
              ;; something changed (dirty, a journal fact, or either
              ;; side's effects still animating) — plus a slow heartbeat
              ;; for the duel clock. A flat 33ms forced repaint bought
              ;; nothing: pieces move on gravity ticks, not smoothly.
              (if (or *repaint-needed?*
                      (view-busy? (duel-left *current-duel*))
                      (view-busy? (duel-right *current-duel*))
                      (not (null? (game-journal (duel-left *current-duel*))))
                      (not (null? (game-journal (duel-right *current-duel*))))
                      (and (not *duel-paused?*)
                           (not (duel-over? *current-duel*))
                           (>= *duel-repaint-elapsed-ms* *duel-repaint-interval-ms*)))
                  (begin
                    (draw-duel! *current-duel* *opponent*)
                    (set! *duel-repaint-elapsed-ms* 0)
                    (set! *repaint-needed?* #f))
                  #f)))))

)
