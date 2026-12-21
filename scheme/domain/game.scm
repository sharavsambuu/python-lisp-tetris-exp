;;; domain/game.scm — (tetris game)
;;;
;;; The aggregate. A game is one record: phase, board, the falling piece, the
;;; hold slot, the bag, the score line — plus the *journal*, the newest-first
;;; list of events this state has produced. The journal is data ("journal as
;;; data"): the conductor reads it to play sounds, the tests read it to assert
;;; what happened, and nothing outside this file invents events.
;;;
;;; Two closed vocabularies live here:
;;;
;;;   phase — title / playing / paused / won / over
;;;   event — everything a transition can announce
;;;
;;; `won` is distinct from `over` on purpose: a sprint finished, an ultra
;;; clocked out, and a cheese dug through are *victories* — the conductor
;;; reads the phase to walk a campaign ladder, and a game over must never
;;; read as a win.

(define-library (tetris game)
  (import (scheme base)
          (rename (srfi 1) (map srfi-1:map) (for-each srfi-1:for-each))
          (srfi 89)
          (tetris result)
          (tetris geometry) (tetris board) (tetris bag) (tetris modes))
  (export make-piece
          piece-kind
          piece-x
          piece-y
          piece-rot
          game-phase
          game-board
          game-active-piece
          game-hold
          game-hold-available?
          game-bag
          game-score
          game-lines
          game-level
          game-gravity-bank
          game-config
          game-combo
          game-back-to-back?
          game-elapsed-ms
          game-pace-multiplier
          game-lock-ms
          game-lock-resets
          game-journal
          game-with
          playing?
          over?
          won?
          paused?
          title?
          title
          playing
          paused
          won
          over
          spawned
          locked
          dropped
          moved
          soft-dropped
          rotated
          hold-swapped
          cleared
          scored
          combo
          b2b
          level-up
          victory
          restarted
          paced
          garbage
          game-over
          with-event
          with-events
          journal-drained
          new-game
          started-game
          spawn-into)

  (begin
    ;; The phases, as one closed set. Every dispatch on phase anywhere in the
    ;; program is a variant-match over exactly these five cases.
    (define-variant phase (title) (playing) (paused) (won) (over))

    ;; Phase questions, answered by dispatch and never by reaching into a
    ;; tag: the library scope sees only its imports, and the matcher is the
    ;; evaluator's own.
    (define (playing? game)
      (variant-match (game-phase game)
        ((playing) #t)
        (else #f)))

    (define (over? game)
      (variant-match (game-phase game)
        ((over) #t)
        (else #f)))

    (define (won? game)
      (variant-match (game-phase game)
        ((won) #t)
        (else #f)))

    (define (paused? game)
      (variant-match (game-phase game)
        ((paused) #t)
        (else #f)))

    (define (title? game)
      (variant-match (game-phase game)
        ((title) #t)
        (else #f)))

    ;; A falling piece: its name, where its box sits, which rotation. Position
    ;; is the box origin, so a piece's cells are geometry's business.
    (define-record-type piece
      (make-piece name x y rot)
      piece?
      (name piece-kind)
      (x piece-x)
      (y piece-y)
      (rot piece-rot))

    ;; The journal's vocabulary — one closed set, named in the docstring.
    ;; `level-up` and `victory` are the progression facts: the speaker and
    ;; the effects read them, the campaign ladder reads the phase they
    ;; accompany.
    ;;
    ;; `moved` and `soft-dropped` are both "the piece moved by a hand", and
    ;; they are two facts because they are two gestures: a *column* (a slide,
    ;; left or right) and a *row* (the soft drop). One fact per gesture is what
    ;; lets the ear tell them apart — a slide's blip and a drop's are different
    ;; sounds — without the edge having to remember which key caused a move.
    ;; Gravity's own pull journals neither: the clock's work is not a gesture.
    (define-variant event (spawned what)
                          (locked what)
                          (dropped distance)
                          (moved)
                          (soft-dropped)
                          (rotated)
                          (hold-swapped)
                          (cleared rows back-to-back?)
                          (scored points)
                          (combo n)
                          (b2b)
                          (level-up n)
                          (victory)
                          (restarted)
                          (paced n)
                          (garbage n)
                          (game-over))

    ;; The aggregate, as one flat record. `config` is the match recipe the
    ;; game plays under; `combo` and `b2b` are the scoring chain's state;
    ;; `clock` is the milliseconds the match has been live (an ultra's fuel
    ;; gauge, and every mode's stopwatch); `pace` is the multiplier the
    ;; director bends the gravity curve by — 1 plays the curve untouched,
    ;; below 1 falls faster, above 1 falls slower. A field of the record on
    ;; purpose: the pacing a match plays under is part of the match's
    ;; value, so a replay replays the director's decisions too.
    (define-record-type game
      (make-game phase board active hold can-hold bag score lines level bank
                 config combo b2b clock pace lock-ms lock-resets journal)
      game?
      (phase game-phase)
      (board game-board)
      (active game-active-piece)
      (hold game-hold)
      (can-hold game-hold-available?)
      (bag game-bag)
      (score game-score)
      (lines game-lines)
      (level game-level)
      (bank game-gravity-bank)
      (config game-config)
      (combo game-combo)
      (b2b game-back-to-back?)
      (clock game-elapsed-ms)
      (pace game-pace-multiplier)
      (lock-ms game-lock-ms)
      (lock-resets game-lock-resets)
      (journal game-journal))

    ;; The updater: every field defaults to the current value. A transition
    ;; says what changed and nothing more. This is the one function that
    ;; reads all eighteen fields, so its locals are named after them.
    (define (game-with game . kvs)
      (if (null? kvs)
          game
          (let ((phase (game-phase game)) (board (game-board game))
                (piece (game-active-piece game))
                (hold (game-hold game)) (hold-available? (game-hold-available? game))
                (bag (game-bag game))
                (score (game-score game)) (lines (game-lines game))
                (level (game-level game))
                (gravity-bank (game-gravity-bank game))
                (config (game-config game)) (combo (game-combo game))
                (back-to-back? (game-back-to-back? game))
                (elapsed-ms (game-elapsed-ms game))
                (pace-multiplier (game-pace-multiplier game))
                (lock-ms (game-lock-ms game)) (lock-resets (game-lock-resets game))
                (journal (game-journal game)))
            (let loop ((rest kvs))
              (cond
                ((null? rest)
                 (make-game phase board piece hold hold-available? bag score lines
                            level gravity-bank config combo back-to-back?
                            elapsed-ms pace-multiplier lock-ms lock-resets journal))
                ((null? (cdr rest))
                 ;; A keyword without a value is a caller typo, named rather
                 ;; than a raw `cadr` crash.
                 (raise (list "game-with: keyword without a value" (car rest))))
                (else
                 (let ((keyword (car rest)) (value (cadr rest)))
                   (case keyword
                     ((elapsed-ms:) (set! elapsed-ms value))
                     ((gravity-bank:) (set! gravity-bank value))
                     ((active-piece:) (set! piece value))
                     ((board:) (set! board value))
                     ((journal:) (set! journal value))
                     ((lock-ms:) (set! lock-ms value))
                     ((lock-resets:) (set! lock-resets value))
                     ((phase:) (set! phase value))
                     ((hold:) (set! hold value))
                     ((hold-available?:) (set! hold-available? value))
                     ((bag:) (set! bag value))
                     ((score:) (set! score value))
                     ((lines:) (set! lines value))
                     ((level:) (set! level value))
                     ((config:) (set! config value))
                     ((combo:) (set! combo value))
                     ((back-to-back?:) (set! back-to-back? value))
                     ((pace-multiplier:) (set! pace-multiplier value))
                     (else (error "game-with: unknown keyword" keyword)))
                   (loop (cddr rest)))))))))

    ;; Journal one event, newest first.
    (define (with-event game event)
      (game-with game journal: (cons event (game-journal game))))

    ;; Journal several, preserving their order.
    (define (with-events game events)
      (game-with game journal: (append (reverse events) (game-journal game))))

    ;; The state as seen after the consumer has read the journal: the paper
    ;; trail is emptied without touching a single other field.
    (define (journal-drained game)
      (game-with game journal: '()))

    ;; A new game under a match recipe. The optional keyword parameters are
    ;; the whole difficulty surface of the game: the seed (a test's handle on
    ;; the future), the starting level, the mode, and the mode's own options
    ;; — `((target-lines 20) …)` — validated by (tetris modes), which will
    ;; raise a named condition on a typo rather than guess.
    ;;
    ;; A cheese match starts differently: its board is seeded with garbage
    ;; rows, from the match's own seed, so a seeded cheese match replays.
    (define* (new-game (seed: seed 20261101)
                       (level: start-level #f)
                       (mode: mode-name 'marathon)
                       (options: options '()))
      (let* ((config (config-from mode-name options))
             (level (if start-level
                        start-level
                        (config-starting-level config))))
        (unless (and (exact? level) (integer? level)
                     (>= level 1) (<= level 999))
          (raise (list "starting level expects an exact integer between 1 and 999"
                       level)))
        ;; The level is a pure function of the line count (scoring's
        ;; `level-for`), so the override has to live in the recipe too: a
        ;; `level:` that only set the field was discarded by the first clear,
        ;; which recomputes the level from `(config-starting-level config)`.
        (let* ((config (if start-level
                           (config-from mode-name
                                        (append options
                                                (list (list 'starting-level start-level))))
                           config))
               (board (if (cheese-config? config)
                          (cheese-board seed (config-cheese-rows config))
                          (make-board))))
          (define-values (queue seed*) (make-bag-into seed))
          (make-game (title)
                     board
                     #f
                     #f
                     #t
                     (make-bag-with queue seed*)
                     0
                     0
                     level
                     0
                     config
                     0
                     #f
                     0
                     1
                     0
                     0
                     '()))))

    ;; The one spawn law: a piece goes into the well only where it fits.
    ;; Folding it in anyway would let the first lock write over settled
    ;; cells. A fit plants the piece (and resets its lock counter — every
    ;; spawn is a new piece's first breath); a miss in zen clears the
    ;; stack and plants it there; a miss anywhere else is the over phase,
    ;; announced like every other death. The boot (started-game) and every
    ;; lock and hold in the rules layer come through here, so top-out has
    ;; exactly one definition.
    (define (spawn-into game name bag)
      (let ((piece (make-piece name (spawn-x-for name) spawn-y 0)))
        (if (cells-fit? (game-board game)
                        (cells-at name 0 (spawn-x-for name) spawn-y))
            (ok (with-event (game-with game active-piece: piece bag: bag
                                       lock-ms: 0 lock-resets: 0)
                            (spawned name)))
            (if (variant-match (config-mode (game-config game))
                  ((zen) #t)
                  (else #f))
                (ok (with-event (game-with game board: (make-board) active-piece: piece bag: bag
                                           lock-ms: 0 lock-resets: 0)
                                (spawned name)))
                (ok (with-event (game-with game active-piece: piece bag: bag phase: (over)
                                           lock-ms: 0 lock-resets: 0)
                                (game-over)))))))

    ;; A game that is already falling: what the conductor boots into, and what
    ;; the tests use to skip the title screen. The boot obeys the one spawn
    ;; law above — a full cheese well boots as a match already lost.
    (define (started-game . args)
      (let ((game (apply new-game args)))
        (let-values (((piece bag) (bag-next (game-bag game))))
          (let ((spawned (result-unwrap-or (spawn-into (game-with game journal: '()) piece bag) game)))
            ;; spawn-into keeps the phase it is handed (in the pipeline
            ;; that is already `playing`); a boot hands it `title`, and a
            ;; boot that fit is a match already falling.
            (if (over? spawned) spawned (game-with spawned phase: (playing)))))))

    ;; make-bag plumbing: the seed in, a queue plus the next seed out.
    (define (make-bag-into seed)
      (let ((bag (make-bag seed)))
        (values (bag-queue bag) (bag-seed bag)))))
)
