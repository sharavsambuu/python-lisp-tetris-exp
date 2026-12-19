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
        (srfi 158)
        (tetris result)
        (tetris geometry) (tetris board) (tetris bag) (tetris modes) (tetris game)
        (tetris duel) (tetris roster)
        (tetris plan) (tetris telemetry) (tetris director) (tetris campaign) (tetris locale)
        (tetris commands) (tetris gravity) (tetris rules))
  (begin
    ;; ---------------------------------------------------------------- ;;
    ;;  The session — the edge's own state, never inside a match record    ;;
    ;; ---------------------------------------------------------------- ;;

    (define *current-screen* (title-screen))   ;; a screen: title/campaign/mode/level/play/versus/duel
    ;; The current menu — a menu record (make-menu lives in screens.scm; the
    ;; conductor's files share one interaction environment, screens.scm loads
    ;; first).
    (define *current-menu* (make-menu '()))
    (define *free-play-mode* 'marathon) ;; the free-play mode the player picked (a symbol)
    (define *free-play-level* 1)         ;; the free-play level a match starts on
    (define *best-scores* '())       ;; ((label score) ...) — this session's bests
    (define *current-campaign* #f)     ;; the campaign whose levels the screen shows
    (define *current-challenge* #f)    ;; the challenge the live match was built from
    ;; Where a match came from: free play's own scoreboard, or a campaign
    ;; rung's ladder. `settle-match!` reads it to know what a result means.
    (define-variant origin (free-play) (campaign-run))

    (define (free-play-origin? origin)
      (variant-match origin ((free-play) #t) ((campaign-run) #f)))

    (define (campaign-origin? origin)
      (variant-match origin ((free-play) #f) ((campaign-run) #t)))

    (define *match-origin* (free-play))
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
      ;; A refused start lands back on the title; the batch's own abort
      ;; (`'screen-changed`) is not a refusal and must pass through.
      (guard (e ((eq? e 'screen-changed) (raise e))
                (#t
                 ;; The refusal must leave a HEALTHY title: the menu value
                 ;; rebuilt, the flag dirty. Only assigning the symbol here
                 ;; froze whatever screen the player was on — and, on a cold
                 ;; boot with a bad --mode, left the never-built empty menu,
                 ;; whose first RETURN crashed. The message prints first:
                 ;; `show-screen!` aborts the frame's prompt when there is
                 ;; one, and an abort skips the forms after it.
                 (display "match refused: ")
                 (display (describe-condition e))
                 (newline)
                 (show-screen! (title-screen) (title-menu))))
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
          (set! *current-screen* (play-screen))
          (set! *director-last-ms* 0)   ; the cooldown restarts with the match
          (set! *pieces-locked* 0)      ; the AI's piece key is per match
          (reset-ai!)
          (view-reset!)
          (sfx! "start")
          (abort-screen-change!))))

    (define (describe-condition e)
      ;; A raised condition is a list of irritants, or an error object —
      ;; both render as the message the player can act on.
      (cond ((list? e) (join " " (map as-text e)))
            ((error-object? e) (error-object-message e))
            (else (as-text e))))
    ;; A finished match: free play records a best, a campaign level marks
    ;; its rung done. Both are edge state — the match record stays a value.
    (define (settle-match! game)
      (let ((label (mode-label (game-config game))))
        ;; The best is FREE PLAY's scoreboard: a campaign's score is the
        ;; rung's, and recording it here leaked ladder wins (and ladder
        ;; losses) into the mode list the title decorates.
        (when (free-play-origin? *match-origin*) (let ((prev (best-for *best-scores* label)))
              (set! *best-scores* (record-best *best-scores* label (game-score game)))
              ;; A beaten best is worth a moment: the result overlay wears
              ;; its badge, and the speaker has its own little fanfare.
              (if (and (> (game-score game) 0) (> (game-score game) prev))
                  (begin (view-new-best!) (sfx! "record"))
                  #f)))
        (when (and (campaign-origin? *match-origin*)
                 *campaign-level-key*
                 (won? game)) (begin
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
    (define (direct! game)
      (if (>= (- (game-elapsed-ms game) *director-last-ms*) *director-cooldown*)
          (let ((pace (director-pace *director-config* (pressure game))))
            (set! *director-last-ms* (game-elapsed-ms game))
            (if (>= (abs (- pace (game-pace-multiplier game))) *director-pace-epsilon*)
                (with-event (game-with game pace-multiplier: pace) (paced pace))
                game))
          game))

    ;; One frame of the live match. The order is the discipline: events
    ;; first (a key press lands *before* the gravity of the frame it
    ;; happened in) — and the state the events produced is SAVED, or the
    ;; player's keys would land in a discarded world — then the AI's one
    ;; step, then gravity, then the draw. A frame draws only when something
    ;; happened — and `*repaint-needed?*` is read HERE, after the events, on purpose:
    ;; a pause keypress sets it mid-frame, and the veil must paint this
    ;; frame. Held-key repeats arrived in this frame's events, pumped by
    ;; the host on its own clock.
    (define (play-frame game)
      (let* ((dt (tick!))
             (events (bot-events (poll-events!))))
        (set! *game* (apply-events! game events))
        (ai-step!)
        (when *director-enabled?* (set! *game* (direct! *game*)))
        (let-values (((next-game time-moved) (step-time-v *game* dt)))
          (set! *game* next-game)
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
    (define (step-time-v game dt)
      (let ((result (step-time game dt)))
        (if (result-ok? result)
            (let ((next-game (ok-value result)))
              (values next-game
                      (or (piece-changed? (game-active-piece game) (game-active-piece next-game))
                          (not (= (quotient (game-elapsed-ms game) 1000)
                                  (quotient (game-elapsed-ms next-game) 1000))))))
            (values game #f))))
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
            (events (bot-events (poll-events!))))
        (view-fx-step! dt *game*)
        ;; One batch, one screen: a key that leaves the match (ESC to
        ;; title) calls `show-screen!`, which aborts this batch's prompt —
        ;; the rest of the poll belongs to the next screen's frame, not to
        ;; a match that no longer owns the window.
        (with-batch-abort
         (lambda ()
           (let loop ((rest events))
             (unless (null? rest)
               (let ((event-type (cadr (assq type: (car rest)))))
                 (case event-type
                   ((quit) (quit!))
                   ((key-down)
                    (play-key! (cadr (assq key: (car rest)))))
                   (else #f)))
               (loop (cdr rest))))))
        (if (showing? (play-screen))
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
            (events (bot-events (poll-events!))))
        (view-fx-step! dt *game*)
        ;; One batch, one screen: a key that changes the screen (a RETURN
        ;; that opens a ladder or starts a match) aborts this batch's prompt
        ;; — the rest of the poll belongs to the next screen's frame, so a
        ;; RETURN that starts a match cannot let the same poll's ESC pause
        ;; the brand-new game in its first frame.
        (with-batch-abort
         (lambda ()
           (let loop ((rest events))
             (unless (null? rest)
               (let ((event-type (cadr (assq type: (car rest)))))
                 (case event-type
                   ((quit) (quit!))
                   ((key-down)
                    (dispatch-key! (cadr (assq key: (car rest)))))
                   ((key-repeat)
                    (dispatch-repeat! (cadr (assq key: (car rest)))))
                   (else #f)))
               (loop (cdr rest))))))
        (if (and *repaint-needed?* (not (showing? (play-screen))))
            (begin
              (draw-screen!)
              (set! *repaint-needed?* (quit-requested?)))
            ;; A pick started a match this frame: the screen is the match's
            ;; now, and the live path paints it — its `*repaint-needed?*` is still
            ;; set. Painting the menu shape here flashed one frame of
            ;; empty shell between the menus and the board.
            #f)))

    ;; ---------------------------------------------------------------- ;;
    ;;  One batch, one screen                                             ;;
    ;; ---------------------------------------------------------------- ;;
;;
    ;; A poll can carry several events. The first key that changes the
    ;; screen ends the batch: `show-screen!` aborts, so the rest of the poll
    ;; belongs to the next screen's frame — a second RETURN in the same
    ;; poll must not reach the ladder's `choose!` and start a match in the
    ;; very frame the ladder opened.
    ;;
    ;; The abort is a raised sentinel caught by `with-batch-abort` around the
    ;; batch's loop, and `*batch-depth*` is how `abort-screen-change!` knows
    ;; a batch is listening: boot! and the tests' setup calls change the
    ;; screen outside any batch, where there is nothing to abort and nothing
    ;; is raised.
    ;;
    ;; (This was a SRFI 226 prompt — `call-with-continuation-prompt` +
    ;; `abort-current-continuation` — for one session. It reads beautifully
    ;; and it works, but in shslisp 0.3.2 a prompt runs its thunk on a fresh
    ;; Python thread (the cooperative fiber), and SDL requires the window's
    ;; video calls on the thread that created the window: the host's event
    ;; pump and flip then ran on the fiber thread, the main thread never
    ;; pumped its message queue, and Windows marked the game window "Not
    ;; Responding". A raise stays on the main thread and ends the batch just
    ;; the same. See docs/decisions/009-main-thread-frames.md.)
    (define *batch-depth* 0)

    (define (with-batch-abort thunk)
      (guard (e ((eq? e 'screen-changed) 'screen-changed))
        (dynamic-wind
          (lambda () (set! *batch-depth* (+ *batch-depth* 1)))
          thunk
          (lambda () (set! *batch-depth* (- *batch-depth* 1))))))

    (define (abort-screen-change!)
      (when (> *batch-depth* 0)
        (raise 'screen-changed)))

    (define (arcade-step-body!)
      (cond ((showing? (play-screen)) (play-step!))
            ((showing? (duel-screen)) (duel-frame))
            (else (menu-step!))))

    ;; One frame, on the main thread — the host's window and its message
    ;; pump live there, so every host call must too.
    (define (arcade-step!)
      (arcade-step-body!))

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

    ;; The window's size is a mode — the menus and the solo match keep the
    ;; 640 window, the duel opens the 1088 one. `open-window!` recreates the
    ;; display and the clock, so the conductor remembers which mode the
    ;; window is in and asks the host only when the mode changes: the duel
    ;; frame's `dynamic-wind` (duel.scm) then "ensures" the wide window on
    ;; every frame cheaply and restores the solo one when a frame dies
    ;; mid-flight.
    (define *window-mode* #f)   ;; #f (not opened yet) | solo | duel

    (define (ensure-solo-window!)
      (unless (eq? *window-mode* 'solo)
        (set! *window-mode* 'solo)
        (open-window! window-width window-height "Scheme Tetris — shs DSL")))

    (define (ensure-duel-window!)
      (unless (eq? *window-mode* 'duel)
        (set! *window-mode* 'duel)
        (open-window! duel-window-width window-height "Scheme Tetris — duel")))

    ;; ---------------------------------------------------------------- ;;
    ;;  The scripted bot (--play)                                        ;;
    ;; ---------------------------------------------------------------- ;;
    ;;
    ;; A smoke run's player: a cyclic key stream, one key every twelve
    ;; frames, injected into the frame's poll as an ordinary `key-down`
    ;; event — so the bot crosses the same keymap, pipeline, journal and
    ;; speaker a human does. The host only says the bot is wanted (the
    ;; `play` flag in `boot-config`); the rhythm and the keys are the
    ;; conductor's. The stream is a coroutine generator (SRFI 158) — the
    ;; same shape the bag deals its pieces from.
    (define *bot-keys* '("left" "x" "right" "down" "space" "c" "z" "space"))
    (define *bot-every* 12)   ;; frames between the bot's key presses
    (define *bot-on?* #f)
    (define *bot-frames* 0)
    (define *bot-stream* #f)  ;; the cyclic key generator, once the bot is on

    (define (bot-key-stream)
      (make-coroutine-generator
       (lambda (yield)
         (let loop ()
           (for-each yield *bot-keys*)
           (loop)))))

    ;; The bot is wanted: open its stream and start its frame clock.
    (define (bot-on!)
      (set! *bot-on?* #t)
      (set! *bot-stream* (bot-key-stream))
      (set! *bot-frames* 0))

    ;; The frame's events, with the bot's key appended when it is due: an
    ;; event of the host's own shape, so nothing downstream can tell the
    ;; difference between the bot and a player.
    (define (bot-events events)
      (if (not *bot-on?*)
          events
          (begin
            (set! *bot-frames* (+ *bot-frames* 1))
            (if (= 0 (remainder *bot-frames* *bot-every*))
                (append events (list (list (list type: 'key-down)
                                           (list key: (*bot-stream*)))))
                events))))

    (define (arcade-main)
      (ensure-solo-window!)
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
      (let ((config (boot-config)))
        (define (option key) (let ((entry (assq key config))) (if entry (cdr entry) #f)))
        (let ((seed (option 'seed))
              (mode (option 'mode))
              (level (option 'level))
              (ai (option 'ai))
              (director (option 'director))
              (autostart (option 'autostart))
              (locale (option 'locale))
              (duel (option 'duel)))
          (when seed (set! *pending-seed* seed))
          (when ai (set! *ai-enabled?* #t))
          (when director (set! *director-enabled?* #t))
          (when (option 'play) (bot-on!))
          ;; The lookahead is on by default; the flag carried #f to turn
          ;; it off. assq, not opt: an absent key and a #f value must
          ;; not be the same answer here.
          (let ((entry (assq 'lookahead config)))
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
                 (let ((persona (persona-by-id (string->symbol duel))))
                   (if persona
                       (start-duel! persona)
                       (begin
                         (display "unknown persona: ")
                         (display duel)
                         (newline)
                         (show-screen! (title-screen) (title-menu))))))
                ((and autostart mode)
                 (set! *free-play-mode* (string->symbol mode))
                 (set! *free-play-level* (or level 1))
                 (start-match! *free-play-mode*
                               (list (list 'starting-level *free-play-level*))
                               (free-play) #f #f #f))
                (autostart
                 ;; A bare --autostart is the classic marathon — but a
                 ;; --level next to it is still a wish the player made,
                 ;; not a flag to drop.
                 (start-match! 'marathon
                               (if level
                                   (list (list 'starting-level level))
                                   '())
                               (free-play) #f #f #f))
                (else
                 (when mode (begin
                       (display "--mode ignored without --autostart: ")
                       (display mode)
                       (newline)))
                 (show-screen! (title-screen) (title-menu)))))))
