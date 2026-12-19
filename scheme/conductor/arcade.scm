;;; conductor/arcade.scm — the conductor: session state, match lifecycle,
;;; the AI, the loop.
;;;
;;; Like the view, this file speaks to the host (the window, the clock, the
;;; event pump, the speaker), so it lives at top level, outside the library
;;; fence. The pure contexts it drives are the libraries under ``domain/``,
;;; ``rules/`` and ``content/`` — the conductor may call them; they may not
;;; know it.
;;;
;;; The conductor is seven files, one shared interaction environment,
;;; loaded in this order (cross-file calls resolve at run time):
;;;
;;;   conductor/effects.scm   the journal drain: sounds and screen effects
;;;   conductor/screens.scm   the menu values, the screens, the menu input
;;;   conductor/input.scm     the key dispatch: events, keys, repeats
;;;   conductor/profile.scm   the session memory: load, settle, save
;;;   conductor/duel.scm      the duel conductor: the fight, the leash
;;;   conductor/ai.scm        the AI: budgeted search, steering, hold
;;;   conductor/arcade.scm    this file — the state they all share, the
;;;                           match lifecycle, the director, the frame loop
;;;
;;; The product around one match, campaign-first with free play kept:
;;;
;;;   title ──enter──▶ campaign ──enter──▶ play      (a level ladder)
;;;     └────enter──▶ mode ──enter──▶ level ──enter──▶ play   ("Free play")
;;;
;;; Escape means "back one step" (screens.scm); from a live match it *pauses*
;;; instead, so leaving a match takes a second escape. The AI lives in
;;; ai.scm —
;;; its pure arithmetic is ``(tetris plan)``, its frame-budgeted search and
;;; its steering are edge code, because a plan that costs frames is a
;;; scheduling decision.
;;;
;;; Public names: arcade-main.
(import (scheme base)
        (rename (srfi 1) (map srfi-1:map) (for-each srfi-1:for-each))
        (srfi 88)
        (srfi 27)
        (tetris result)
        (tetris geometry) (tetris board) (tetris bag) (tetris modes) (tetris game)
        (tetris duel) (tetris roster)
        (tetris plan) (tetris telemetry) (tetris director) (tetris campaign) (tetris locale)
        (tetris commands) (tetris gravity) (tetris rules))
  (begin
    ;; ---------------------------------------------------------------- ;;
    ;;  The session — the edge's own state, never inside a match record    ;;
    ;; ---------------------------------------------------------------- ;;

    (define *current-screen* 'title)   ;; title | campaign | mode | level | play
    ;; The current menu — a menu record (make-menu lives in screens.scm; the
    ;; conductor's files share one interaction environment, screens.scm loads
    ;; first).
    (define *current-menu* (make-menu '()))
    (define *free-play-mode* 'marathon) ;; the free-play mode the player picked (a symbol)
    (define *free-play-level* 1)         ;; the free-play level a match starts on
    (define *best-scores* '())       ;; ((label score) ...) — this session's bests
    (define *current-campaign* #f)     ;; the campaign whose levels the screen shows
    (define *current-challenge* #f)    ;; the challenge the live match was built from
    (define *match-origin* 'free)    ;; free | campaign
    (define *campaign-level-key* #f)  ;; the campaign level key being played, if any
    (define *campaign-level-index* #f)
    (define *campaign-levels-won* '())        ;; the campaign levels already won
    (define *ai-enabled?* #f)           ;; does Lisp play? (A toggles)
    (define *game* (new-game))   ;; the live match, when there is one
    (define *repaint-needed?* #t)        ;; does the screen need paint?
    (define *duel-repaint-elapsed-ms* 0)
    (define *duel-repaint-interval-ms* 500) ;; heartbeat: the duel clock's refresh

    ;; How far up the level ladder *free play* offers. A design choice, not
    ;; a rule: the domain's progression keeps going, this is just how high a
    ;; cold start is worth offering.
    (define *level-count* 10)

    ;; The next match's seed: SRFI 27's default random source (the domain's
    ;; Lehmer generator stays untouched — a seed is only where its stream
    ;; starts).
    (define (new-seed)
      (+ 1 (random-integer 1000000007)))

    ;; The seed the host handed us (--seed), or the clock's.
    (define *pending-seed* #f)

    ;; The AI the "A" key turns on. The same search as the one-ply library,
    ;; so watching the arcade play is watching that arithmetic again.
    ;; Five dials now: attack prices the rows a placement completes — the
    ;; term the roster's personas lean on. A persona's weights replace
    ;; this value wholesale when the versus screens arrive (stage 5).
    (define *ai-weights* (weights 2.0 2.5 0.5 0.6 1.0))

    ;; The director the "D" key turns on. Its decision core is the pure
    ;; arithmetic of (tetris director); the edge owns the loop around it —
    ;; on/off, the knobs, and the cooldown memory (the clock reading of
    ;; the last adjustment, so the pace speaks slowly, not every frame).
    (define *director-enabled?* #f)
    (define *director-config* (make-director))
    (define *director-last-ms* 0)
    (define *director-cooldown* 1000)  ;; ms of match clock between adjustments
    (define *director-pace-epsilon* 0.05) ;; pace change worth announcing
    ;; ---------------------------------------------------------------- ;;
    ;;  The match — start, finish, the ladder walk                         ;;
    ;; ---------------------------------------------------------------- ;;

    ;; Start a match from a mode name + options, from the seed the host
    ;; handed us (--seed) or the clock's. A typo in the mode or the options
    ;; raises a named condition; the guard at the call site shows the
    ;; message instead of dying.
    (define (start-match! mode-name options origin challenge key index)
      (guard (e (#t
                 ;; The refusal must leave a HEALTHY title: the menu value
                 ;; rebuilt, the flag dirty. Only assigning the symbol here
                 ;; froze whatever screen the player was on — and, on a cold
                 ;; boot with a bad --mode, left the never-built empty menu,
                 ;; whose first RETURN crashed.
                 (show-screen! 'title (title-menu))
                 (display "match refused: ")
                 (display (describe-condition e))
                 (newline)))
        (let ((seed (or *pending-seed* (new-seed))))
          ;; The host's --seed steers the FIRST match of the session and
          ;; then expires: a pinned seed is a test's handle and a replay
          ;; wish, never a session-long sentence — without this, every
          ;; match after the first re-dealt the same opening forever.
          (set! *pending-seed* #f)
          (set! *game* (started-game seed: seed mode: mode-name options: options))
          (set! *match-origin* origin)
          (set! *current-challenge* challenge)
          (set! *campaign-level-key* key)
          (set! *campaign-level-index* index)
          (set! *repaint-needed?* #t)
          (set! *outcome-recorded?* #f)
          (set! *current-screen* 'play)
          (set! *director-last-ms* 0)   ; the cooldown restarts with the match
          (set! *pieces-locked* 0)      ; the AI's piece key is per match
          (reset-ai!)
          (view-reset!)
          (sfx! "start"))))

    (define (describe-condition e)
      ;; A raised condition is a list of irritants, or an error object —
      ;; both render as the message the player can act on.
      (cond ((list? e) (join " " (map ->text e)))
            ((error-object? e) (error-object-message e))
            (else (->text e))))
    ;; A finished match: free play records a best, a campaign level marks
    ;; its rung done. Both are edge state — the match record stays a value.
    (define (settle-match! st)
      (let ((label (mode-label (game-config st))))
        ;; The best is FREE PLAY's scoreboard: a campaign's score is the
        ;; rung's, and recording it here leaked ladder wins (and ladder
        ;; losses) into the mode list the title decorates.
        (when (eq? *match-origin* 'free) (let ((prev (best-for *best-scores* label)))
              (set! *best-scores* (record-best *best-scores* label (game-score st)))
              ;; A beaten best is worth a moment: the result overlay wears
              ;; its badge, and the speaker has its own little fanfare.
              (if (and (> (game-score st) 0) (> (game-score st) prev))
                  (begin (view-new-best!) (sfx! "record"))
                  #f)))
        (when (and (eq? *match-origin* 'campaign)
                 *campaign-level-key*
                 (won? st)) (begin
              (set! *campaign-levels-won* (mark-done *campaign-levels-won* *campaign-level-key*))
              #t))
        ;; The settle is the save point: the outcome is final, so the
        ;; disk is worth exactly one write.
        (profile-sync-progress!)
        (profile-save!)))

    ;; The level a won campaign match hands the player: the next rung of the
    ;; ladder, or #f when the ladder is finished.
    (define (next-challenge)
      (if (and *current-campaign* *campaign-level-index*)
          (let ((levels (campaign-levels *current-campaign*))
                (next (+ *campaign-level-index* 1)))
            (if (<= next (length levels))
                (list-ref levels (- next 1))
                #f))
          #f))

    ;; ---------------------------------------------------------------- ;;
    ;;  The duel — the human's side and a persona's, one fight            ;;
    ;; One director step: read the pressure, ask the core for a pace, and
    ;; speak only when there is something to say — a change past the
    ;; threshold, after the cooldown. The decision is journaled like any
    ;; other fact, so a match's record carries the director's side of the
    ;; story too.
    ;; One director step. The cooldown gates BEFORE the probe — same
    ;; discipline as the duel's leash: the pressure read is a cell
    ;; walk, and the director speaks at most once a second, so the
    ;; read rides the cadence, not the frame.
    (define (direct! st)
      (if (>= (- (game-elapsed-ms st) *director-last-ms*) *director-cooldown*)
          (let ((m (director-pace *director-config* (pressure st))))
            (set! *director-last-ms* (game-elapsed-ms st))
            (if (>= (abs (- m (game-pace-multiplier st))) *director-pace-epsilon*)
                (with-event (game-with st pace-multiplier: m) (paced m))
                st))
          st))

    ;; One frame of the live match. The order is the discipline: events
    ;; first (a key press lands *before* the gravity of the frame it
    ;; happened in) — and the state the events produced is SAVED, or the
    ;; player's keys would land in a discarded world — then the AI's one
    ;; step, then gravity, then the draw. A frame draws only when something
    ;; happened — and `*repaint-needed?*` is read HERE, after the events, on purpose:
    ;; a pause keypress sets it mid-frame, and the veil must paint this
    ;; frame. Held-key repeats arrived in this frame's events, pumped by
    ;; the host on its own clock.
    (define (play-frame st)
      (let* ((dt (tick!))
             (evs (poll-events!)))
        (set! *game* (apply-events! st evs))
        (ai-step!)
        (when *director-enabled?* (set! *game* (direct! *game*)))
        (let-values (((st* time-moved) (step-time-v *game* dt)))
          (set! *game* st*)
          (view-fx-step! dt *game*)
          (let* ((anything (or *repaint-needed?* time-moved
                               (view-busy? *game*)
                               (not (null? (game-journal *game*))))))
            ;; The drained state is the state: `drain-journal!` answers the
            ;; record with the paper trail cleared, and losing that value
            ;; would re-count every old fact on every frame — the journal
            ;; must actually drain. Drain BEFORE the paint: the drop trail
            ;; copies the cells the LAST paint drew (`*last-*-cells*`),
            ;; which are the dropped piece's — painting first overwrote
            ;; them with the newly spawned piece.
            (if anything
                (begin
                  (set! *game* (drain-journal! *game*))
                  (draw-game! *game*))
                #f)))))

    ;; Gravity is silent by design: a fall journals nothing, or the speaker
    ;; would blip once per tick — so the journal cannot tell the paint gate
    ;; that the world moved while the player idled. Time moved the *visible*
    ;; world when the active piece changed (it fell, or a lock spawned the
    ;; next shape) or the clock crossed a whole second (the ultra's HUD
    ;; counts in them). Everything else time can cause — a lock, a clear, a
    ;; victory — journals, and the journal check upstream catches it.
    ;; Compared field by field: the old `equal?` of two 4-element lists
    ;; allocated two lists every frame just to answer "did it move?".
    (define (piece-changed? p p*)
      (cond ((and (not p) (not p*)) #f)
            ((or (not p) (not p*)) #t)
            (else (or (not (eq? (piece-kind p) (piece-kind p*)))
                      (not (= (piece-x p) (piece-x p*)))
                      (not (= (piece-y p) (piece-y p*)))
                      (not (= (piece-rot p) (piece-rot p*)))))))

    ;; step-time answers a Result; the loop lives below the railway, so this
    ;; little stair takes it down: state, plus whether time changed anything
    ;; the screen could show.
    (define (step-time-v st dt)
      (let ((r (step-time st dt)))
        (if (result-ok? r)
            (let ((st* (ok-value r)))
              (values st*
                      (or (piece-changed? (game-active-piece st) (game-active-piece st*))
                          (not (= (quotient (game-elapsed-ms st) 1000)
                                  (quotient (game-elapsed-ms st*) 1000))))))
            (values st #f))))
    ;; ---------------------------------------------------------------- ;;
    ;;  The loop                                                           ;;
    ;; ---------------------------------------------------------------- ;;

    ;; A terminal match settles itself once: the best is recorded, the
    ;; campaign rung is marked, and the flag keeps the settle from repeating
    ;; every frame the result sits on screen.
    (define *outcome-recorded?* #t)

    ;; A terminal or paused match is a *decision point*, not a frame to
    ;; simulate: pump its keys through `play-key!`, keep the effects
    ;; decaying, and repaint when something changed.
    (define (result-step!)
      (let ((dt (tick!))
            (evs (poll-events!)))
        (view-fx-step! dt *game*)
        ;; One batch, one screen: a key that leaves the match (ESC to
        ;; title) ends the batch — the rest belongs to the next screen's
        ;; frame, not to a match that no longer owns the window.
        (let loop ((rest evs) (screen *current-screen*))
          (if (or (null? rest) (not (eq? *current-screen* screen)))
              #f
              (let ((type (cadr (assq type: (car rest)))))
                (case type
                  ((quit) (quit!))
                  ((key-down)
                   (play-key! (cadr (assq key: (car rest)))))
                  (else #f))
                (loop (cdr rest) screen))))
        (if (eq? *current-screen* 'play)
            ;; Still the match's screen: paint it, and the drain speaks
            ;; for it.
            (if (or *repaint-needed?* (view-busy? *game*) (not (null? (game-journal *game*))))
                (begin
                  ;; Same order as the live path: drain first (the drop
                  ;; trail reads the last paint's cells), then paint the
                  ;; drained state. Dropping the drained value left the
                  ;; terminal fact in the journal forever: the result
                  ;; screen repainted and replayed its sound every frame.
                  (set! *game* (drain-journal! *game*))
                  (draw-game! *game*)
                  (set! *repaint-needed?* #f))
                #f)
            ;; A key LEFT the match this frame (ESC/RETURN to the title):
            ;; the journal still drains — `drain-journal!` is the one place
            ;; facts become sounds and effects, and a fact must not depend
            ;; on which screen comes next — but the PAINT is the new
            ;; screen's job. `*repaint-needed?*` stays set, so the menu paints the
            ;; title on the very next frame. Painting the old match here
            ;; and clearing the flag left the player staring at GAME OVER
            ;; on a screen that believed it was the title.
            (begin
              (set! *game* (drain-journal! *game*))
              #f))))

    (define (play-step!)
      (if (playing? *game*)
          (begin
            (play-frame *game*)
            (set! *repaint-needed?* (quit-requested?)))
          (result-step!))
      ;; Settle once, whatever route the terminal state arrived by: it can
      ;; land inside the frame above, or already sit terminal at frame
      ;; entry (a scripted or restored match) — a route that used to skip
      ;; the settle entirely, so no best was recorded and no rung marked.
      (if (or (over? *game*) (won? *game*))
          (if *outcome-recorded?*
              #f
              (begin
                (set! *outcome-recorded?* #t)
                (set! *repaint-needed?* #t)
                (settle-match! *game*)))
          (set! *outcome-recorded?* #f)))
    (define (menu-step!)
      (let ((dt (tick!))
            (evs (poll-events!)))
        (view-fx-step! dt *game*)
        ;; One batch, one screen (the duel frame's own guard): a RETURN
        ;; that starts a match must not let the same poll's ESC pause
        ;; the brand-new game in its first frame.
        (let loop ((rest evs) (screen *current-screen*))
          (if (or (null? rest) (not (eq? *current-screen* screen)))
              #f
              (let ((type (cadr (assq type: (car rest)))))
                (case type
                  ((quit) (quit!))
                  ((key-down)
                   (dispatch-key! (cadr (assq key: (car rest)))))
                  ((key-repeat)
                   (dispatch-repeat! (cadr (assq key: (car rest)))))
                  (else #f))
                (loop (cdr rest) screen))))
        (if (and *repaint-needed?* (not (eq? *current-screen* 'play)))
            (begin
              (draw-screen!)
              (set! *repaint-needed?* (quit-requested?)))
            ;; A pick started a match this frame: the screen is the match's
            ;; now, and the live path paints it — its `*repaint-needed?*` is still
            ;; set. Painting the menu shape here flashed one frame of
            ;; empty shell between the menus and the board.
            #f)))

    (define (arcade-step!)
      (cond ((eq? *current-screen* 'play) (play-step!))
            ((eq? *current-screen* 'duel) (duel-frame))
            (else (menu-step!))))

    ;; The frame's step ceiling: an honest painted frame costs a few
    ;; thousand interpreter steps, an AI frame a few tens of thousands, and
    ;; an endless loop inside a frame dies with a LispBudgetError instead of
    ;; hanging the game. `call-with-step-budget` swaps in a fresh budget for
    ;; the frame's dynamic extent (the DSL's public door), so the whole
    ;; session — one root evaluation — still runs forever under fresh counts.
    ;; The host's FRAME_STEPS_BUDGET mirrors this number.
    (define frame-steps-budget 5000000)

    ;; One frame under its own step budget. `arcade-main` calls this; the
    ;; tests drive `arcade-step!` directly (the pytest bootstrap sizes their
    ;; budget per suite).
    (define (arcade-frame!)
      (call-with-step-budget frame-steps-budget arcade-step!))

    (define (arcade-main)
      (open-window! window-width window-height "Scheme Tetris — shs DSL")
      (boot!)
      (let loop ()
        (if (quit-requested?)
            (begin (profile-save!) (quit!) #f)
            (begin
              (arcade-frame!)
              (loop))))))

    ;; The host's boot config — the CLI as an alist: `((mode . "sprint")
    ;; (level . 5) (seed . 7) (ai . #t) (autostart . #t) (locale . "mn"))`.
    ;; A mode on the command line starts a free-play match straight away; a
    ;; bare autostart boots into the classic marathon; a locale starts the
    ;; session in that language (the menu setting can change it after).
    ;; `boot-config` is a host primitive the smoke tests drive.
    (define (boot!)
      ;; The memory loads first: the profile restores the session's
      ;; progress. A locale on the command line still wins over the
      ;; saved one — a flag is a wish the player made just now.
      (profile-load!)
      (let ((cfg (boot-config)))
        (define (opt k) (let ((e (assq k cfg))) (if e (cdr e) #f)))
        (let ((seed (opt 'seed))
              (mode (opt 'mode))
              (level (opt 'level))
              (ai (opt 'ai))
              (director (opt 'director))
              (autostart (opt 'autostart))
              (locale (opt 'locale))
              (duel (opt 'duel)))
          (when seed (set! *pending-seed* seed))
          (when ai (set! *ai-enabled?* #t))
          (when director (set! *director-enabled?* #t))
          ;; The lookahead is on by default; the flag carried #f to turn
          ;; it off. assq, not opt: an absent key and a #f value must
          ;; not be the same answer here.
          (let ((entry (assq 'lookahead cfg)))
            (when entry (set! *ai-lookahead* (cdr entry))))
          ;; A bad --locale is refused by name and the session keeps
          ;; English: the flag is a wish, not a reason to fail the boot.
          (when locale
            (guard (e (#t
                       (display "locale refused: ")
                       (display (describe-condition e))
                       (newline)))
              (set-locale! (string->symbol locale))))
          (cond (duel
                 ;; A --duel persona name boots straight into the fight.
                 (let ((p (persona-by-id (string->symbol duel))))
                   (if p
                       (start-duel! p)
                       (begin
                         (display "unknown persona: ")
                         (display duel)
                         (newline)
                         (show-screen! 'title (title-menu))))))
                ((and autostart mode)
                 (set! *free-play-mode* (string->symbol mode))
                 (set! *free-play-level* (or level 1))
                 (start-match! *free-play-mode*
                               (list (list 'starting-level *free-play-level*))
                               'free #f #f #f))
                (autostart
                 ;; A bare --autostart is the classic marathon — but a
                 ;; --level next to it is still a wish the player made,
                 ;; not a flag to drop.
                 (start-match! 'marathon
                               (if level
                                   (list (list 'starting-level level))
                                   '())
                               'free #f #f #f))
                (else
                 (when mode (begin
                       (display "--mode ignored without --autostart: ")
                       (display mode)
                       (newline)))
                 (show-screen! 'title (title-menu)))))))
