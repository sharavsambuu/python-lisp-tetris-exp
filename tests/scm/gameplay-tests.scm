;;; tests/scm/gameplay-tests.scm — gameplay behavior, whole matches at a time.
;;;
;;; These run the REAL conductor loop (`arcade-step!`) against the fake
;;; host: keys are queued as events, frames advance a fake clock, and the
;;; assertions are about the match record and the shell's state — not about
;;; pixels. What is covered here is the *behavior* a player would notice:
;;; the input repeat's rhythm, a scoring chain, a sprint win steered by the
;;; built-in AI, the campaign ladder advancing on a win, and the way out
;;; after a game over.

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
(load "content/locale")
(load "conductor/profile")
(load "presentation/fx")
(load "presentation/view")
(load "conductor/effects")
(load "conductor/screens")
(load "conductor/input")
(load "conductor/duel")
(load "conductor/ai")
(load "conductor/arcade")

(load "testkit")   ; resolved through the pytest search paths
(load "fake-host")

;; The kit's sugar, local to this suite — define-syntax does not cross a
;; file boundary in this loader. `tk-check` is `test-equal`-backed (the
;; failure diff is the runner's); `tk-assert` is `test-assert`-backed.
(define-syntax tk-check
  (syntax-rules ()
    ((_ label expr expected)
     (tk-check-equal! label (lambda () expr) expected))))
(define-syntax tk-assert
  (syntax-rules ()
    ((_ label expr)
     (tk-assert-true! label (lambda () expr)))))

(import (scheme base)
        (rename (srfi 1) (map srfi-1:map) (for-each srfi-1:for-each))
        (srfi 26)
        (srfi 88)
        (tetris result)
        (tetris geometry) (tetris board) (tetris bag) (tetris modes) (tetris plan)
        (tetris game) (tetris duel) (tetris roster) (tetris director)
        (tetris commands) (tetris kicks) (tetris scoring) (tetris gravity)
        (tetris rules)
        (tetris campaign))

(tk-reset!)

;; --------------------------------------------------------------------- ;;
;;  helpers                                                                 ;;
;; --------------------------------------------------------------------- ;;

(define (screen) (tag-of *current-screen*))
(define (phase) (tag-of (game-phase *game*)))

;; A fresh shell with the window open — the same ritual arcade-main does.
;; The deal is pinned: these checks play whole matches, and a match dealt
;; from the wall clock (`new-seed` reads `current-jiffy`) is a different
;; suite on every run — the seedless-randomness check below clears the
;; wish itself when it wants the clock back.
(define (boot-fresh!)
  (host-reset!)
  (set! *pending-seed* 7)
  (open-window! window-width window-height "test")
  (boot!))

;; Boot the shell fresh and start a free-play match of one mode.
(define (boot-into! mode-name options)
  (boot-fresh!)
  (start-match! mode-name options (free-play) #f #f #f))

;; --------------------------------------------------------------------- ;;
;;  the input repeat — DAS/ARR as a player feels it                          ;;
;; --------------------------------------------------------------------- ;;

(tk-section "input repeat")

(boot-into! 'marathon '())
(tk-assert "a match is live" (playing? *game*))

;; One tap of left is one column — no repeat sneaks in.
(let ((x0 (piece-x (game-active-piece *game*))))
  (host-type! "left")
  (tk-check "a tap moves one column"
            (piece-x (game-active-piece *game*)) (- x0 1)))

;; Holding left, from a fresh match so the repeat clock starts at zero.
;; The press frame fires one move and starts the clock; the pump lives in
;; the HOST (the reference edge's design): the delay is 150ms and the
;; interval 40ms. So: 8 frames (128ms) — one move, nothing more — then 4
;; more frames (192ms on the clock) — repeats fire. That is the whole DAS
;; contract, and it holds no matter which piece spawned (a wall would clamp
;; a naive "n columns" claim).
(boot-into! 'marathon '())
(let* ((x0 (piece-x (game-active-piece *game*))))
  (host-press! "left")            ; the press is this frame's event
  (host-clock! 16 8)              ; 8 frames = 128ms, inside the delay
  (host-run-frames! 8)
  (let ((held-x (piece-x (game-active-piece *game*))))
    (tk-check "the press moved one column, and no repeat has fired"
              (- x0 held-x) 1)
    (host-clock! 16 4)            ; 4 more frames = 192ms on the clock
    (host-run-frames! 4)
    (tk-check "past the delay, the repeat fires"
              (< (piece-x (game-active-piece *game*)) held-x) #t)
    (host-release! "left")
    (host-run-frames! 1)          ; the release takes its own frame
    (tk-assert "the piece is still on the board" (game-active-piece *game*))))

;; Soft drop rides the same pump as steering (the reference feel): a held
;; down-key repeats once the delay burns. Fourteen frames are 224ms —
;; gravity at level 1 would not have moved the piece at all, so several
;; rows of fall is the pump working.
(boot-into! 'marathon '())
(let* ((y0 (piece-y (game-active-piece *game*))))
  (host-press! "down")
  (host-clock! 16 14)             ; 224ms of holding
  (host-run-frames! 14)
  (let ((moved (- (piece-y (game-active-piece *game*)) y0)))
    (tk-assert "held soft drop fell faster than gravity" (>= moved 2))
    (tk-assert "soft drop did not teleport" (<= moved 5))
    (host-release! "down")
    (host-run-frames! 1)))

;; The speaker hears moments, not ticks. A press says its blip; the pump's
;; repetitions say nothing (0.03s of tone every 0.04s is a buzz, not
;; feedback). And the player's descent has a blip of its own now — chapter
;; 16's `"soft-drop"` orphan, wired to the fact that earns it.
(boot-into! 'marathon '())
(set! *ai-enabled?* #f)
(host-press! "down")
(host-clock! 16 20)               ; 320ms: the delay burns, then repeats
(host-run-frames! 20)
(host-release! "down")
(host-run-frames! 1)
(tk-check "a soft drop says its own quiet blip, once"
          (count (lambda (n) (string=? n "soft-drop")) (host-sfx-names))
          1)
(tk-check "and a held drop never machine-guns the move blip"
          (count (lambda (n) (string=? n "move")) (host-sfx-names))
          0)

;; The same rule for a held slide: one blip for the press, silence for the
;; glide — and the glide still happens (a silent move is not a frozen piece).
(boot-into! 'marathon '())
(set! *ai-enabled?* #f)
(let ((x0 (piece-x (game-active-piece *game*))))
  (host-press! "left")
  (host-clock! 16 20)
  (host-run-frames! 20)
  (host-release! "left")
  (host-run-frames! 1)
  (tk-check "a held slide says its blip once"
            (count (lambda (n) (string=? n "move")) (host-sfx-names))
            1)
  (tk-assert "and the glide still moved the piece"
             (< (piece-x (game-active-piece *game*)) x0)))

;; The AI's hand is the machine's: it glides silently and slams audibly — a
;; watcher who pressed `a` should hear it decide, not hear it glide.
(boot-into! 'marathon '())
(set! *ai-enabled?* #t)
(reset-ai!)
(host-clock! 16 200)
(host-run-frames! 200)
(tk-assert "the AI played on" (> *pieces-locked* 0))
(tk-check "the AI's slides are silent"
          (count (lambda (n) (string=? n "move")) (host-sfx-names))
          0)

;; Gravity is the clock's work, not a player's move: an idle match falls
;; silent. Level 1 pulls a row every 900ms, so 1.92s of idle time is two
;; rows — enough to prove the descent happened, and that it said nothing.
(boot-into! 'marathon '())
(set! *ai-enabled?* #f)                    ; idle means idle: the AI's hand stays off
(let ((y0 (piece-y (game-active-piece *game*))))
  (host-clock! 16 120)            ; 120 frames = 1.92s: two level-1 ticks
  (host-run-frames! 120)
  (tk-assert "gravity did move the piece"
             (> (piece-y (game-active-piece *game*)) y0))
  (tk-assert "an idle match is silent"
             (not (member "move" (host-sfx-names)))))

;; Shift swaps: the held piece takes the piece's place and a new piece
;; spawns; a second shift is refused (one swap per piece) and changes
;; nothing.
(boot-into! 'marathon '())
(let* ((first (piece-kind (game-active-piece *game*))))
  (host-type! "shift")
  (host-run-frames! 1)
  (tk-check "the swap kept the piece" (game-hold *game*) first)
  (tk-assert "a fresh piece spawned" (game-active-piece *game*))
  (tk-assert "the swap is spent" (not (game-hold-available? *game*)))
  (host-type! "shift")
  (host-run-frames! 1)
  (tk-check "the second shift was refused" (game-hold *game*) first))

;; A spent hold is a refusal — and a refusal is data, but the player still
;; deserves an answer. A refused command changes nothing in the world, so it
;; journals nothing: the edge voices the reason itself (effects.scm's
;; `refusal-sfx!`), which is where the refusal is in hand.
(boot-into! 'marathon '())
(set! *ai-enabled?* #f)
(host-type! "shift")
(host-run-frames! 1)
(tk-assert "the swap said hold" (member "hold" (host-sfx-names)))
(host-type! "shift")
(host-run-frames! 1)
(tk-assert "the spent hold says denied" (member "denied" (host-sfx-names)))
(tk-assert "and the match is untouched" (playing? *game*))

;; The piece the hold slot answers with is a spawn like any other: a well with
;; no room tops the match out. The spawn used to be unchecked, so the piece
;; stood INSIDE the stack and the lock that followed wrote over settled cells
;; — a phantom placement that could clear rows for free.
(boot-into! 'marathon '())
(set! *ai-enabled?* #f)
(let ((packed (let loop ((bd (make-board)) (y 0))
                (if (>= y matrix-height)
                    bd
                    (loop (board-place bd 'i
                                       (map (lambda (x) (cons x y))
                                            (list 3 4 5 6)))
                          (+ y 1))))))
  (set! *game* (game-with *game* board: packed hold: 't hold-available?: #t))
  (host-type! "shift")
  (host-run-frames! 1))
(tk-assert "the impossible hold ends the match" (over? *game*))
(tk-assert "the top-out is announced" (member "over" (host-sfx-names)))

;; A re-press starts a FRESH repeat clock. The stale milliseconds of the
;; last hold must not buy instant repeats on the next press — before the
;; fix, a second hold after 320ms of holding fired its repeats at once, and
;; the piece lurched several cells. Steering right on the re-press (the
;; piece sits at the left wall after the first hold, so one move is
;; guaranteed): the press plus the whole 144ms delay window must move the
;; piece exactly one column in total.
(boot-into! 'marathon '())
(let* ((x0 (piece-x (game-active-piece *game*))))
  (host-press! "left")
  (host-clock! 16 20)             ; 320ms: delay burned, repeats flowing
  (host-run-frames! 20)
  (host-release! "left")
  (host-run-frames! 1)
  (tk-assert "the piece sits left of centre after the hold"
             (< (piece-x (game-active-piece *game*)) x0))
  (let ((x1 (piece-x (game-active-piece *game*))))   ; before the re-press lands
    (host-press! "right")
    (host-clock! 16 9)              ; the press frame + 8 frames = 144ms
    (host-run-frames! 9)
    (tk-check "a re-press moves exactly one column through the delay"
              (- (piece-x (game-active-piece *game*)) x1) 1)
    (host-release! "right")
    (host-run-frames! 1)))

;; --------------------------------------------------------------------- ;;
;;  the drop trail — anchored to the piece that fell                        ;;
;; --------------------------------------------------------------------- ;;

(tk-section "drop trail")

;; A hard drop's trail paints the column the piece FELL THROUGH — the
;; cells the last paint drew (the dropped piece), not the newly spawned
;; piece the frame's paint replaced them with. The frame used to paint
;; before draining the journal, so `view-drop-trail!` copied the new
;; piece's cells and the trail hung off the wrong shape.
(boot-into! 'marathon '())
(set! *ai-enabled?* #f)
(host-clock! 16 2)
(host-run-frames! 2)
(let ((before (active-cells *game*)))
  (host-press! "space")
  (host-clock! 16 1)
  (host-run-frames! 1)
  (tk-check "the drop trail marks the dropped piece"
            (rail-drop-trail-cells (side-rail (left-side))) before)
  (tk-assert "the trail has its distance" (> (rail-drop-trail-rows (side-rail (left-side))) 0))
  (tk-assert "a new piece is falling"
             (not (equal? (active-cells *game*) before))))

;; --------------------------------------------------------------------- ;;
;;  a scoring chain — a crafted double, applied through the pipeline         ;;
;; --------------------------------------------------------------------- ;;

(tk-section "scoring chain")

(boot-into! 'marathon '())
;; Craft the well: two rows ready to clear, with one hole each in column
;; two — and inject an I piece, vertical, so the test is deterministic.
;; A hard drop down column two completes both rows at once.
(let* ((hole 2)
       (b (let loop ((bd (game-board *game*)) (ys '(18 19)))
            (if (null? ys)
                bd
                (loop (board-place bd 'i
                                   (map (lambda (x) (cons x (car ys)))
                                        (filter (lambda (x) (not (= x hole)))
                                                (iota matrix-width))))
                      (cdr ys))))))
  (set! *game* (game-with *game*
                        board: b
                        active-piece: (make-piece 'i 3 0 1))))
(tk-assert "the crafted rows are not full yet"
           (null? (full-rows (game-board *game*))))

;; Steer the injected piece into column two and slam.
(let drive ((i 0))
  (let* ((p (game-active-piece *game*))
         (done (and (= (piece-x p) 0) (= (piece-rot p) 1))))
    (cond (done
           (set! *game* (result-unwrap-or (apply-command *game* (hard-drop)) *game*)))
          ((> i 8) (error "could not steer the crafted piece"))
          (else
           (if (not (= (piece-rot p) 1))
               (set! *game* (result-unwrap-or (apply-command *game* (rotate-cw)) *game*))
               (set! *game* (result-unwrap-or (apply-command *game* (left)) *game*)))
           (drive (+ i 1))))))

(tk-check "the double cleared both rows"
          (game-lines *game*) 2)
(tk-check "the double paid a real score" (> (game-score *game*) 0) #t)
;; This clear was applied directly, not through a painted frame, so the
;; journal still holds it.
(tk-assert "the journal announced the clear"
           (memq 'cleared (map tag-of (game-journal *game*))))

;; --------------------------------------------------------------------- ;;
;;  the scoring flavors — every mode pays its own way                       ;;
;; --------------------------------------------------------------------- ;;

;; One principle crosses all four modes: **gravity never pays.** The
;; regression the player felt: an idled piece used to bank a soft-drop
;; point a row, so a match idled to the floor quietly out-scored a
;; careful one.
(tk-section "scoring flavors")

(boot-into! 'marathon '())
(set! *ai-enabled?* #f)
(let ((before (game-score *game*)))
  (host-clock! 16 70)                  ; ~1.1s idle: level 1 drops at 900ms
  (host-run-frames! 70)
  (tk-check "idle gravity paid nothing" (game-score *game*) before)
  (tk-assert "the piece fell anyway"
             (> (piece-y (game-active-piece *game*)) 0))
  ;; The player's soft drop is the wage gravity doesn't earn: exactly one
  ;; point a row in the classic mode.
  (set! *game* (result-unwrap-or (apply-command *game* (down)) *game*))
  (tk-check "a soft drop paid one point" (game-score *game*) (+ before 1)))

;; A race pays for speed, not for falling: drops are free, and a clear is
;; worth double. The same crafted double that paid 300 in the classic
;; pays 600 here.
(boot-into! 'sprint '((target-lines 2)))
(set! *game* (result-unwrap-or (apply-command *game* (down)) *game*))
(set! *game* (result-unwrap-or (apply-command *game* (down)) *game*))
(tk-check "a sprint's soft drop is free" (game-score *game*) 0)
(let* ((hole 2)
       (b (let loop ((bd (game-board *game*)) (ys '(18 19)))
            (if (null? ys)
                bd
                (loop (board-place bd 'i
                                   (map (lambda (x) (cons x (car ys)))
                                        (filter (lambda (x) (not (= x hole)))
                                                (iota matrix-width))))
                      (cdr ys))))))
  (set! *game* (game-with *game*
                        board: b
                        active-piece: (make-piece 'i 3 0 1))))
(let drive ((i 0))
  (let* ((p (game-active-piece *game*))
         (done (and (= (piece-x p) 0) (= (piece-rot p) 1))))
    (cond (done
           (set! *game* (result-unwrap-or (apply-command *game* (hard-drop)) *game*)))
          ((> i 8) (error "could not steer the crafted piece"))
          (else
           (if (not (= (piece-rot p) 1))
               (set! *game* (result-unwrap-or (apply-command *game* (rotate-cw)) *game*))
               (set! *game* (result-unwrap-or (apply-command *game* (left)) *game*)))
           (drive (+ i 1))))))
(tk-check "the race's double paid double" (game-score *game*) 600)
(tk-check "the race's hard drop was free" (game-score *game*) 600)

;; The score attack: every drop still pays its classic wage.
(boot-into! 'ultra '((time-limit 60)))
(set! *game* (game-with *game* active-piece: (make-piece 'o 4 0 0)))
(set! *game* (result-unwrap-or (apply-command *game* (hard-drop)) *game*))
;; An O piece falls 18 rows on an empty well: 18 x 2.
(tk-check "ultra's hard drop paid two a row" (game-score *game*) 36)

;; The dig: the harvest pays. Two full garbage rows lifted at once pay
;; the clear plus 200 a garbage row — and emptying the board wins.
(boot-into! 'cheese '((cheese-rows 2)))
(let ((b (let loop ((bd (make-board)) (ys '(18 19)))
           (if (null? ys)
               bd
               (loop (board-place bd 'g
                                  (map (lambda (x) (cons x (car ys)))
                                       (iota matrix-width)))
                     (cdr ys))))))
  (set! *game* (game-with *game* board: b active-piece: (make-piece 'i 3 17 0))))
(set! *game* (result-unwrap-or (apply-command *game* (hard-drop)) *game*))
;; 300 for the double, 400 for the two garbage rows it lifted.
(tk-check "the dig paid its harvest" (game-score *game*) 700)
(tk-check "a dug-clean board is a win" (won? *game*) #t)

;; And the policy table itself, one row per mode — a fifth way to play
;; edits this table and nothing else.
(tk-check "marathon is the classic"
          (list (policy-soft-row (scoring-policy-for (marathon)))
                (policy-hard-row (scoring-policy-for (marathon)))
                (policy-clear-mult (scoring-policy-for (marathon)))
                (policy-combo-mult (scoring-policy-for (marathon)))
                (policy-garbage-row (scoring-policy-for (marathon))))
          '(1 2 1 1 0))
(tk-check "sprint falls free and clears double"
          (list (policy-soft-row (scoring-policy-for (sprint)))
                (policy-clear-mult (scoring-policy-for (sprint))))
          '(0 2))
(tk-check "ultra's chains pay double"
          (list (policy-combo-mult (scoring-policy-for (ultra)))
                (policy-b2b-halves (scoring-policy-for (ultra))))
          '(2 4))
(tk-check "cheese pays the dig"
          (policy-garbage-row (scoring-policy-for (cheese))) 200)

;; --------------------------------------------------------------------- ;;
;;  the combo run — announced from the second link                          ;;
;; --------------------------------------------------------------------- ;;

;; A combo is a RUN: the first clear of a chain pays nothing and says
;; nothing; the second journals (combo 2), the third (combo 3) — the facts
;; the speaker's pitch and the popup's size read.
(tk-section "combo run")

(boot-into! 'marathon '())
(set! *ai-enabled?* #f)

;; One crafted single: row 19 with a hole in column two, a vertical I
;; dropped into the hole — on a clean board, so runs compose.
(define (craft-single!)
  (let* ((hole 2)
         (b (let loop ((bd (make-board)) (ys '(19)))
              (if (null? ys)
                  bd
                  (loop (board-place bd 'i
                                     (map (lambda (x) (cons x (car ys)))
                                          (filter (lambda (x) (not (= x hole)))
                                                  (iota matrix-width))))
                        (cdr ys))))))
    (set! *game* (game-with *game* board: b active-piece: (make-piece 'i 3 0 1))))
  (let drive ((i 0))
    (let* ((p (game-active-piece *game*))
           (done (and (= (piece-x p) 0) (= (piece-rot p) 1))))
      (cond (done
             (set! *game* (result-unwrap-or (apply-command *game* (hard-drop)) *game*)))
            ((> i 8) (error "could not steer the crafted piece"))
            (else
             (if (not (= (piece-rot p) 1))
                 (set! *game* (result-unwrap-or (apply-command *game* (rotate-cw)) *game*))
                 (set! *game* (result-unwrap-or (apply-command *game* (left)) *game*)))
             (drive (+ i 1)))))))

(craft-single!)
(tk-assert "the first link announces no combo"
           (not (memq 'combo (map tag-of (game-journal *game*)))))
(craft-single!)
(tk-assert "the second link announces the run"
           (memq 'combo (map tag-of (game-journal *game*))))
(tk-check "the run's depth is two"
          (variant-match (find (lambda (e) (eq? (tag-of e) 'combo))
                               (game-journal *game*))
            ((combo n) n)
            (else #f))
          2)

;; --------------------------------------------------------------------- ;;
;;  the b2b chain — opened with a flourish, continued in silence            ;;
;; --------------------------------------------------------------------- ;;

;; A back-to-back Tetris pays half again, but only the chain's OPENING is
;; a moment: the fact fires once, the linked Tetrises pay in silence.
(tk-section "b2b chain")

(boot-into! 'marathon '())
(set! *ai-enabled?* #f)

(define (craft-tetris!)
  (let* ((hole 2)
         (b (let loop ((bd (make-board)) (ys '(16 17 18 19)))
              (if (null? ys)
                  bd
                  (loop (board-place bd 'i
                                     (map (lambda (x) (cons x (car ys)))
                                          (filter (lambda (x) (not (= x hole)))
                                                  (iota matrix-width))))
                        (cdr ys))))))
    (set! *game* (game-with *game* board: b active-piece: (make-piece 'i 3 0 1))))
  (let drive ((i 0))
    (let* ((p (game-active-piece *game*))
           (done (and (= (piece-x p) 0) (= (piece-rot p) 1))))
      (cond (done
             (set! *game* (result-unwrap-or (apply-command *game* (hard-drop)) *game*)))
            ((> i 8) (error "could not steer the crafted piece"))
            (else
             (if (not (= (piece-rot p) 1))
                 (set! *game* (result-unwrap-or (apply-command *game* (rotate-cw)) *game*))
                 (set! *game* (result-unwrap-or (apply-command *game* (left)) *game*)))
             (drive (+ i 1)))))))

(craft-tetris!)
(tk-assert "the chain's opening is announced"
           (memq 'b2b (map tag-of (game-journal *game*))))
(let ((s-after-first (game-score *game*)))
  (craft-tetris!)
  ;; The linked Tetris's frame: 32 for its hard drop, 1200 at three
  ;; halves for the b2b clear, and 50 — the run's second link now pays
  ;; its combo.
  (tk-check "the linked tetris paid three halves"
            (game-score *game*) (+ s-after-first 1282))
  (tk-assert "a continued chain says nothing new"
             (= (length (filter (lambda (e) (eq? (tag-of e) 'b2b))
                                (game-journal *game*)))
                1))
  ;; The clear fact carries the chain's state: the linked Tetris's
  ;; `cleared` says back-to-back, which is what the duel prices. The
  ;; journal is newest-first, so the FIRST cleared fact is this drop's.
  (tk-assert "the linked tetris's clear carries the b2b flag"
             (let loop ((facts (game-journal *game*)))
               (cond ((null? facts) #f)
                     ((eq? (tag-of (car facts)) 'cleared)
                      (variant-match (car facts)
                        ((cleared rows b2b?) (and (= (length rows) 4) b2b?))
                        (else #f)))
                     (else (loop (cdr facts)))))))

;; --------------------------------------------------------------------- ;;
;;  a single is not a chain — the half-again belongs to a Tetris on a Tetris ;;
;; --------------------------------------------------------------------- ;;

;; `(game-back-to-back? s)` is the PREVIOUS clear's verdict; the award belongs to a chain
;; that is still alive, and a one-line clear breaks it. The pipeline used to
;; read the flag alone, so a single on a Tetris's heels paid 150 instead of 100.
(tk-section "b2b does not discount a single")
(boot-into! 'marathon '())
(set! *ai-enabled?* #f)
(let* ((hole 5)
       (b (board-place (make-board) 'i
                       (map (lambda (x) (cons x (- matrix-height 1)))
                            (filter (lambda (x) (not (= x hole)))
                                    (iota matrix-width))))))
  (set! *game* (game-with *game*
                        board: b
                        active-piece: (make-piece 'i 3 0 1)   ; vertical, column 5
                        back-to-back?: #t
                        combo: 0
                        score: 0))
  (set! *game* (result-unwrap-or (apply-command *game* (hard-drop)) *game*)))
(tk-check "one row cleared" (game-lines *game*) 1)
;; 32 for the sixteen-row slam, 100 for the single — no half again.
(tk-check "the single paid its own price" (game-score *game*) 132)
(tk-assert "the single broke the chain" (not (game-back-to-back? *game*)))

;; --------------------------------------------------------------------- ;;
;;  a sprint win, steered by the built-in AI, through the real loop          ;;
;; --------------------------------------------------------------------- ;;

(tk-section "sprint win by the AI")

(boot-into! 'sprint '((target-lines 2)))
(tk-check "the recipe took" (config-target-lines (game-config *game*)) 2)
(set! *ai-enabled?* #t)
(reset-ai!)

;; The planner steers every piece; gravity (16ms frames) brings them down.
;; A two-line sprint should fall well inside 2400 frames.
(host-run-while-playing! 2400)
(tk-check "the AI finished the sprint" (phase) 'won)
(tk-check "the target was reached" (game-lines *game*) 2)
;; The journal is drained frame by frame (that is the effects rail), so the
;; victory is heard, not read: the speaker got its cue.
(tk-assert "the victory was announced"
           (member "victory" (host-sfx-names)))

;; RETURN at a win walks the ladder — but a free-play win has no ladder,
;; so it goes back to the title instead of anywhere strange.
(host-type! "return")
(tk-check "a free-play win returns to the title" (screen) 'title-screen)

;; --------------------------------------------------------------------- ;;
;;  the seed expires with its match                                        ;;
;; --------------------------------------------------------------------- ;;

;; --seed steers the FIRST match of a session — and then expires. A
;; pinned seed is a test's handle and a replay wish, never a
;; session-long sentence: without the expiry, every match after the
;; first re-dealt the same opening forever.
(tk-section "the seed expires with its match")

(boot-fresh!)
(set! *pending-seed* 7)
(start-match! 'marathon '() (free-play) #f #f #f)
(let ((dealt (bag-queue (game-bag *game*))))
  ;; The wish replays: the same seed, the same deal.
  (set! *pending-seed* 7)
  (start-match! 'marathon '() (free-play) #f #f #f)
  (tk-check "a set seed steers the deal"
            (bag-queue (game-bag *game*)) dealt)
  ;; The seed is spent: the next match — the same command, no new
  ;; --seed — deals from a fresh clock.
  (start-match! 'marathon '() (free-play) #f #f #f)
  (tk-assert "the spent seed did not deal the same bag again"
             (not (equal? (bag-queue (game-bag *game*)) dealt)))
  (tk-assert "the spent seed did not linger" (not *pending-seed*)))

;; Two seedless matches, two different shuffles — the randomness a
;; player actually feels.
(let ((dealt (begin
               (start-match! 'marathon '() (free-play) #f #f #f)
               (bag-queue (game-bag *game*)))))
  (start-match! 'marathon '() (free-play) #f #f #f)
  (tk-assert "seedless matches do not repeat"
             (not (equal? (bag-queue (game-bag *game*)) dealt))))

;; --------------------------------------------------------------------- ;;
;;  the AI's steering discipline                                           ;;
;; --------------------------------------------------------------------- ;;

;; The rotation takes the shorter way around: three steps of CW is one
;; step of CCW, and the hand knows it.
(tk-section "the AI's steering discipline")

(boot-into! 'marathon '())
(set! *ai-enabled?* #f)
(let ((p (game-active-piece *game*)))
  (set! *game* (steer-toward *game* (piece-x p) 3))
  (tk-check "a three-step turn went the short way"
            (piece-rot (game-active-piece *game*)) 3))

;; A refused steering step kills the PLAN, never the piece. The old
;; steering hard-dropped here instead — the planner's right answer
;; executed as a buried hole whenever gravity slid a ledge under the
;; traverse. The wall below blocks the leftward path at the piece's
;; height; the plan asks for the far side; the AI must re-plan, and the
;; piece must still be airborne.
(boot-into! 'marathon '())
(set! *ai-enabled?* #f)
(let* ((wall (let loop ((bd (game-board *game*)) (ys '(8 9 10 11 12 13 14 15 16 17 18 19)))
               (if (null? ys)
                   bd
                   (loop (board-place bd 'g (list (cons 6 (car ys))))
                         (cdr ys))))))
  (set! *game* (game-with *game*
                        board: wall
                        active-piece: (make-piece 'o 7 15 0))))
(best-placement *game* *ai-weights* 40 *pieces-locked*)  ; the search opens for this piece
(set! *plan-key* (list *pieces-locked* 'o))
(set! *plan-board* (game-board *game*))
(set! *plan-x* 0)
(set! *plan-rot* 0)
(set! *plan-ready* #t)
(let ((piece (game-active-piece *game*)))
  (set! *game* (ai-step-match! *game* *ai-weights* 6 *pieces-locked*))
  (tk-assert "a blocked plan did not slam the piece"
             (and (game-active-piece *game*)
                  (= (piece-y (game-active-piece *game*)) (piece-y piece))))
  (tk-assert "the dead target was marked"
             (vector-ref *search-unreachable* 0))
  (tk-assert "the plan re-opened" (not *plan-ready*)))

;; The --no-lookahead path: the same sprint, planned one piece at a
;; time, still wins — the flag is an honest off switch, not a wish.
(boot-into! 'sprint '((target-lines 2)))
(set! *ai-lookahead* #f)
(set! *ai-enabled?* #t)
(reset-ai!)
(host-run-while-playing! 2400)
(tk-check "the one-ply AI finished the sprint too" (phase) 'won)
(set! *ai-lookahead* #t)

;; --------------------------------------------------------------------- ;;
;;  the profile — the settle was a save, and a fresh boot reads it back   ;;
;; --------------------------------------------------------------------- ;;

;; The sprint win above settled, and the settle is the save point: the
;; best is on the fake host's disk. No second match is played here —
;; this section reads what that win already wrote.
(tk-section "the profile")
(tk-assert "the settled match wrote the profile"
           (not (null? (host-ops 'write-profile!))))
(tk-assert "the document is versioned"
           (equal? (profile-ref *host-profile* "version") 1))
(tk-assert "the win's best is on the disk"
           (assoc "sprint" (profile-ref *host-profile* "bests" default: '())))

;; A restart, honestly simulated: the disk survives, the session does
;; not. The same document, a fresh boot — and the best is back.
(let ((disk *host-profile*)
      (score (best-for *best-scores* "sprint")))
  (tk-assert "the session had a best to lose" (> score 0))
  (host-reset!)
  (set! *host-profile* disk)       ; the same disk, a fresh session
  (open-window! window-width window-height "test")
  (boot!)
  (tk-assert "the boot read the disk" (not (null? (host-ops 'read-profile))))
  (tk-check "the best survived the restart"
            (best-for *best-scores* "sprint") score)
  (tk-assert "the won-set came back too" (null? *campaign-levels-won*)))

;; --------------------------------------------------------------------- ;;
;;  the campaign ladder — a win unlocks and starts the next level            ;;
;; --------------------------------------------------------------------- ;;

(tk-section "campaign ladder")

(boot-fresh!)
(host-type! "return")             ; title -> the campaign screen
(tk-check "enter opens the ladder" (screen) 'campaign-screen)
(host-type! "return")             ; first challenge -> play
(tk-check "the level starts" (screen) 'play-screen)
(tk-check "the match is live" (phase) 'playing)
(tk-check "the first level's recipe" (config-target-lines (game-config *game*)) 5)
(tk-check "the level key is the ladder's first rung" *campaign-level-key* "ascent:first-lines")

(set! *ai-enabled?* #t)
(reset-ai!)
(host-run-while-playing! 2400)
(tk-check "the AI cleared the challenge" (phase) 'won)
(host-type! "return")
(tk-check "the win starts the next rung" (screen) 'play-screen)
(tk-check "the next recipe" (config-target-lines (game-config *game*)) 10)
(tk-check "the next level key" *campaign-level-key* "ascent:ten-lines")

;; --------------------------------------------------------------------- ;;
;;  the way out — top out, then leave                                        ;;
;; --------------------------------------------------------------------- ;;

(tk-section "game over")

(boot-into! 'marathon '())
(set! *ai-enabled?* #f)
(reset-ai!)
;; Slam every piece without steering: a fat clock (1s per frame) drops a
;; row a frame, so the well fills in well under the budget.
(host-clock! 1000 2000)
(host-run-while-playing! 2000)
(tk-check "slamming tops the match out" (phase) 'over)
(tk-assert "the game over was announced"
           (member "over" (host-sfx-names)))

;; At a game over, RETURN goes back to the title (a loss ends the ladder).
(host-type! "return")
(tk-check "a game over returns to the title" (screen) 'title-screen)

;; And ESC on the title closes the door: the loop asks to quit.
(host-type! "escape")
(tk-assert "escape on the title asks to quit" *host-quit?*)

;; --------------------------------------------------------------------- ;;
;;  a paused restart speaks once                                            ;;
;; --------------------------------------------------------------------- ;;

;; The restart's own `(restarted)` fact is the sound. The paused screen's key
;; handler used to ask for a "start" of its own as well, so one press rang
;; twice — the journal is the one voice, on every screen.
(tk-section "a paused restart speaks once")
(boot-into! 'marathon '())
(set! *ai-enabled?* #f)
(host-type! "escape")              ; a live match pauses rather than leaves
(tk-check "escape paused the match" (phase) 'paused)
(host-type! "r")                   ; the replay key at a decision point
(host-run-frames! 2)
(tk-check "the replay spoke exactly once"
          (count (lambda (n) (string=? n "start")) (host-sfx-names))
          2)                       ; the match's own start, and the replay's

;; --------------------------------------------------------------------- ;;
;;  the director                                                            ;;
;; --------------------------------------------------------------------- ;;

;; D toggles the director mid-match, like A toggles the AI.
;; No mid-suite reset: failures from every earlier section still count
;; toward the one report at the end (a reset here used to erase them).
(boot-into! 'marathon '())
(tk-assert "the director starts off" (not *director-enabled?*))
(host-tap! "d")
(tk-assert "D toggles the director on" *director-enabled?*)

;; An empty board is pressure below the band: once the cooldown has run,
;; the director heats the pace, and the paced match keeps playing.
(set! *director-cooldown* 100)   ;; a short fuse for the test's clock
(host-clock! 16 40)
(host-run-frames! 40)
(tk-assert "the director heats an empty board" (< (game-pace-multiplier *game*) 1))
(tk-assert "the paced match is still live" (playing? *game*))

;; And D toggles it back off; the pace the match plays under stays.
(host-tap! "d")
(tk-assert "D toggles the director back off" (not *director-enabled?*))

;; --------------------------------------------------------------------- ;;
;;  the profile's failure posture                                          ;;
;; --------------------------------------------------------------------- ;;

;; The disk's bad days are values the session runs on, never crashes:
;; a foreign document boots fresh and stays writable (it was noise; a
;; fresh file is an improvement), a NEWER document boots fresh but is
;; never overwritten — losing progress is honest, clobbering a file
;; this build cannot read is not.
(tk-section "the profile's failure posture")

(host-reset!)
(set! *host-profile* 42)           ; not an alist: not ours
(open-window! window-width window-height "test")
(boot!)
(tk-check "a foreign document boots fresh" *profile* (fresh-profile))
(tk-assert "a foreign document stays writable" (not *profile-readonly*))

(host-reset!)
(set! *host-profile* (list (cons "version" 2) (cons "bests" '())))
(open-window! window-width window-height "test")
(boot!)
(tk-assert "a newer document plays without saving" *profile-readonly*)
(profile-save!)
(tk-check "the newer document was not touched"
          *host-profile*
          (list (cons "version" 2) (cons "bests" '())))

;; --------------------------------------------------------------------- ;;
;;  the duel — the human's side and a persona's, through the real loop     ;;
;; --------------------------------------------------------------------- ;;

(tk-section "the duel")

(boot-fresh!)
(show-screen! (versus-screen) (versus-menu))
(tk-check "the versus screen is on" (screen) 'versus-screen)
(tk-check "the persona menu lists the roster"
          (menu-count *current-menu*) (length (persona-ids)))
(start-duel! (persona-by-id 'wall))
(tk-check "the duel screen is on" (screen) 'duel-screen)
(tk-assert "both sides are live"
           (and (playing? (duel-left *current-duel*))
                (playing? (duel-right *current-duel*))))
;; The persona's budget stays exact even when the leash bends its throttle
;; into a fraction: the search's budget checks compare exact integers.
(let ((wall (persona-by-id 'wall)))
  (tk-assert "the duel's AI budget is an exact integer"
             (exact? (duel-ai-budget wall 1.2)))
  (tk-check "a fractional throttle rounds to the nearest placement"
            (duel-ai-budget wall 1.2) 3)
  (tk-check "the budget clamps at one"
            (duel-ai-budget wall 0.1) 1))

;; The persona's AI plays its side: pieces locked, on its own lock
;; counter, while the human's side idles. A duel runs two matches and
;; the exchange every frame — the live walk is short by design; the
;; settle paths below are forced, so the suite never pays for a full
;; AI-vs-idle marathon (measured: the Wall's own gravity ramp, not the
;; idle stack, ends that game first).
(host-run-frames! 400)
(tk-assert "the persona's AI locks pieces on its side" (> *opponent-pieces-locked* 0))
(tk-assert "both sides still in the fight" (not (duel-over? *current-duel*)))

;; A lock the fall produced must reach the rail too. The edge reads the
;; journals before the exchange drains them — but it used to read them
;; before the worlds advanced, so gravity's own locks and clears were born
;; and drained in the same call: no lock sound, no clear beam. The advance
;; is a separate pure step now, and the award sits between it and the
;; exchange.
(start-duel! (persona-by-id 'wall))
(let* ((l (duel-left *current-duel*))
       (p (game-active-piece l))
       (ly (landing-row-at l (piece-x p) (piece-rot p))))
  (set! *current-duel*
        (duel-with-left *current-duel*
          (game-with l
                     level: 13
                     active-piece: (make-piece (piece-kind p)
                                           (piece-x p) ly
                                           (piece-rot p))))))
(let ((before *pieces-locked*))
  ;; The grounded piece locks on lock delay (500ms ≈ eight clamped
  ;; 66ms frames), not on one frame's gravity tick — run the clock
  ;; until the delay lapses, bounded well past it.
  (host-clock! 100 40)
  (host-run-frames! 40)
  (tk-assert "a gravity lock reaches the effects rail"
             (> *pieces-locked* before)))
(close-duel!)

;; A loss: the left side tops out, the record keeps it, the ladder
;; does not move.
(start-duel! (persona-by-id 'wall))
(set! *current-duel*
      (duel-with-left *current-duel*
        (game-with (duel-left *current-duel*) phase: (over))))
(set! *current-duel* (duel-exchange *current-duel*))
(tk-check "the left side's top-out lost the fight" (duel-winner *current-duel*) (right-won))
(host-run-frames! 3)
(tk-check "the loss is on the record"
          (profile-ref (cdr (assoc "wall" (profile-ref *profile* "records" default: '())))
                       "losses" default: 0)
          1)
(tk-check "a loss does not move the ladder"
          (profile-ref *profile* "ladder" default: 0) 0)

;; A win: the right side tops out, the ladder advances.
(start-duel! (persona-by-id 'wall))
(set! *current-duel*
      (duel-with-right *current-duel*
        (game-with (duel-right *current-duel*) phase: (over))))
(set! *current-duel* (duel-exchange *current-duel*))
(tk-check "the right side's top-out lost the fight" (duel-winner *current-duel*) (left-won))
(host-run-frames! 3)
(tk-check "the ladder advanced" (profile-ref *profile* "ladder" default: 0) 1)
(tk-check "the win is on the record"
          (profile-ref (cdr (assoc "wall" (profile-ref *profile* "records" default: '())))
                       "wins" default: 0)
          1)

;; The idle gate: a duel whose rails are quiet must not repaint every frame
;; just because the opponent's score differs from the player's ticker.
;; `view-busy?` compared the left-tracked ticker against whichever side it
;; was asked about, so the right board always read as "behind" — 30 presents
;; in 30 idle frames. Pause the fight (no advances, no heartbeat), wipe the
;; rails, and count the frames that still paint: none.
(start-duel! (persona-by-id 'wall))
(host-clock! 16 60)
(host-run-frames! 60)
(host-tap! "p")
(view-reset!)
(set! *repaint-needed?* #f)
(tk-assert "the idle gate holds the ticker to the tracked side"
           (and (not (view-busy? (duel-right *current-duel*)))
                (not (view-busy? (duel-left *current-duel*)))))
(set! *host-presents* 0)
(host-clock! 16 30)
(host-run-frames! 30)
(tk-check "an idle duel paints no frames" *host-presents* 0)
(close-duel!)

;; --------------------------------------------------------------------- ;;
;;  the leash — the duel director: the gap in, the AI-only throttle out    ;;
;; --------------------------------------------------------------------- ;;

;; Every duel boots leashed: the persona's band unless the profile
;; holds a tuned one, and the AI's side starts at its own knob.
(start-duel! (persona-by-id 'wall))
(tk-assert "the duel boots leashed" (not (not *duel-director*)))
;; The boot reads the shelf the settles tuned — float arithmetic, so
;; the comparison carries a tolerance.
(tk-assert "the band is the persona's own"
           (< (abs (- (leash-band *duel-director*)
                      (persona-band (persona-by-id 'wall))))
              0.000000001))
(tk-check "the throttle starts at the AI's own knob" *opponent-budget-scale* 1)

;; The retune, written by the settles above: the loss loosened the
;; band, the win tightened it — one step each, net zero, but the
;; shelf exists and the next duel reads it.
(tk-assert "the tuned band rode the profile"
           (< (abs (- (cdr (assoc "wall" (profile-ref *profile* "leashes" default: '())))
                      (persona-band (persona-by-id 'wall))))
              0.000000001))
(tk-check "the next duel reads the tuned band"
          (leash-band *duel-director*)
          (cdr (assoc "wall" (profile-ref *profile* "leashes" default: '()))))
(close-duel!)

;; A player running away is an AI behind: past the cooldown, the
;; throttle moves UP — the budget this frame's search spends, never
;; the player's side. The gap is forced (the player's lines), so the
;; test buys its determinism the same way the settle tests do.
(start-duel! (persona-by-id 'wall))
(set! *current-duel*
      (duel-with-left *current-duel*
        (game-with (duel-left *current-duel*) lines: 10)))
(tk-check "the forced gap reads as a blowout"
          (closeness *duel-director*
                     (duel-gap 10 0 0 0))
          1)
(host-run-frames! 130)             ; the 2 s cooldown burns, then it speaks
(tk-assert "a blowout boosts the AI's budget" (> *opponent-budget-scale* 1))
(tk-assert "the boost bends the AI's gravity too" (< *opponent-pace* 1))
(tk-assert "the boost lands on the AI only"
           (equal? (game-pace-multiplier (duel-left *current-duel*)) 1))

;; The mirror image: the AI running away gets reeled in.
(start-duel! (persona-by-id 'wall))
(set! *current-duel*
      (duel-with-right *current-duel*
        (game-with (duel-right *current-duel*) lines: 10)))
(host-run-frames! 130)
(tk-assert "a runaway AI is throttled down" (< *opponent-budget-scale* 1))
(close-duel!)

;; The retune persists: a settled duel writes the band, a reload
;; reads it back — the stage-4 document carrying stage-6's tuning.
(profile-load!)
(tk-assert "the tuned band survives a reload"
           (assoc "wall" (profile-ref *profile* "leashes" default: '())))

;; The ladder's gate: a persona past the next rung refuses, loudly.
(show-screen! (versus-screen) (versus-menu))
(set! *current-menu* (menu-set (versus-menu) 2))   ; The Scholar, two rungs up
(choose!)
(tk-check "a locked persona refuses" (screen) 'versus-screen)
(tk-check "the lock kept the ladder" (profile-ref *profile* "ladder" default: 0) 1)

;; And the next rung accepts: the fight the ladder promised.
(set! *current-menu* (menu-set (versus-menu) 1))   ; Blitz, the new rung
(choose!)
(tk-check "the next rung accepts the challenge" (screen) 'duel-screen)
(tk-check "the opponent is the rung's persona"
          (persona-id *opponent*) 'blitz)
(close-duel!)
(tk-check "leaving the duel lands on the title" (screen) 'title-screen)

;; --------------------------------------------------------------------- ;;
;;  the duel's AI re-reads a board that garbage moved                      ;;
;; --------------------------------------------------------------------- ;;

;; The search cache is keyed by (lock count, piece) — but garbage raises
;; the AI's well under the same airborne piece, so the board's identity
;; belongs in the key too. Without it the planner kept the old column
;; heights and steered into a board that no longer existed.
(start-duel! (persona-by-id 'wall))
(let* ((ws (persona-weights *opponent*))
       (right (duel-right *current-duel*)))
  (best-placement right ws 40 0)
  (let ((before *search-hts*))
    (set! *current-duel*
          (duel-with-right *current-duel*
            (result-unwrap-or (receive-garbage right 3) right)))
    (best-placement (duel-right *current-duel*) ws 40 0)
    (tk-assert "the AI's columns are re-read after garbage"
               (not (eq? *search-hts* before)))))
(close-duel!)

;; --------------------------------------------------------------------- ;;
;;  leaving the duel — the result and the forfeit are decision points       ;;
;; --------------------------------------------------------------------- ;;

;; RETURN on a decided duel closes the fight. The frame must stop there:
;; it used to keep simulating with no duel record and raise.
(start-duel! (persona-by-id 'wall))
(set! *current-duel*
      (duel-with-left *current-duel*
        (game-with (duel-left *current-duel*) phase: (over))))
(set! *current-duel* (duel-exchange *current-duel*))
(host-tap! "return")
(tk-check "return on the duel result reaches the title" (screen) 'title-screen)
(tk-assert "the forced result settled on the way out" *outcome-recorded?*)
(tk-check "leaving the duel restores the window" *host-window*
          (list window-width window-height))

;; A raise inside the duel frame must not leave the wide window behind:
;; the frame's `dynamic-wind` restores the solo window on the way out, the
;; same way `close-duel!` does on a normal exit.
(start-duel! (persona-by-id 'wall))
(tk-check "the duel opened the wide window" *host-window*
          (list duel-window-width window-height))
(let ((real-tick tick!))
  (set! tick! (lambda () (raise 'boom)))
  (guard (e (#t #t)) (arcade-step!))
  (set! tick! real-tick))
(tk-check "a raise inside the duel frame restores the solo window"
          *host-window* (list window-width window-height))
(close-duel!)

;; ESC from a paused duel is the forfeit: a loss, settled once, then out.
(start-duel! (persona-by-id 'wall))
(host-tap! "p")
(tk-assert "p pauses the duel" *duel-paused?*)
(host-tap! "escape")
(tk-check "escape from a paused duel forfeits to the title" (screen) 'title-screen)
(tk-assert "the forfeit settled" *outcome-recorded?*)

;; --------------------------------------------------------------------- ;;
;;  the solo-only keys stay out of the fight                               ;;
;; --------------------------------------------------------------------- ;;

;; The duel routes the player's side through the same `apply-events!` the
;; solo match uses, so the solo toggles used to leak into a live fight:
;; `a` reset the shared AI search the persona was mid-plan on, `d` flipped
;; free play's pacing director, and `r` restarted only the player's half —
;; clearing its board, clock, and lines while the opponent kept playing,
;; and leaving the leash's clock ahead of the fresh match so the duel
;; director stopped correcting. All three are inert now.
(start-duel! (persona-by-id 'wall))
(set! *current-duel*
      (duel-with-left *current-duel*
        (game-with (duel-left *current-duel*) lines: 7)))
(let ((ai *ai-enabled?*) (director *director-enabled?*))
  (host-tap! "a")
  (host-tap! "d")
  (host-tap! "r")
  (tk-check "a does not toggle the AI in a duel" *ai-enabled?* ai)
  (tk-check "d does not toggle the pacing director in a duel"
            *director-enabled?* director)
  (tk-check "r does not restart the player's half"
            (game-lines (duel-left *current-duel*)) 7))
(close-duel!)

;; --------------------------------------------------------------------- ;;
;;  the boot config — every flag branch of boot!                          ;;
;; --------------------------------------------------------------------- ;;

;; boot! is the CLI's only reader, and its branches were exercised only
;; through the stock (empty) config. Pin the matrix: each flag combo
;; lands on the screen it promises.
(define (boot-with! cfg)
  (host-reset!)
  (set! *host-boot-config* cfg)
  (set! *ai-enabled?* #f)
  (set! *director-enabled?* #f)
  (set! *ai-lookahead* #t)
  (set-locale! 'en)
  (open-window! window-width window-height "test")
  (boot!))

(boot-with! '())
(tk-check "a bare boot lands on the title" (screen) 'title-screen)

(boot-with! '((mode . "sprint")))
(tk-check "a mode alone does not start a match" (screen) 'title-screen)

(boot-with! '((autostart . #t)))
(tk-check "bare autostart enters play" (screen) 'play-screen)
(tk-check "bare autostart is the classic marathon"
          (config-mode (game-config *game*)) (marathon))

(boot-with! '((autostart . #t) (mode . "sprint") (level . 5)))
(tk-check "autostart with a mode enters play" (screen) 'play-screen)
(tk-check "the flag mode is the match's mode"
          (config-mode (game-config *game*)) (sprint))
(tk-check "the flag level is honoured" (game-level *game*) 5)

(boot-with! '((autostart . #t) (level . 3)))
(tk-check "bare autostart keeps its level wish" (game-level *game*) 3)

(boot-with! '((duel . "wall")))
(tk-check "a persona flag boots straight into the duel" (screen) 'duel-screen)
(close-duel!)

(boot-with! '((duel . "nobody")))
(tk-check "an unknown persona refuses to the title" (screen) 'title-screen)

(boot-with! '((ai . #t) (director . #t)))
(tk-check "the ai flag flips the toggle" *ai-enabled?* #t)
(tk-check "the director flag flips its toggle" *director-enabled?* #t)

(boot-with! '((lookahead . #f)))
(tk-check "the lookahead flag can turn the future off" *ai-lookahead* #f)

(boot-with! '((locale . "mn")))
(tk-check "the locale flag wins the session language" (current-locale) 'mn)
(set-locale! 'en)

;; A bad locale flag is refused by name and the session keeps English —
;; the flag is a wish, not a reason to fail the boot.
(boot-with! '((locale . "fr")))
(tk-check "an unknown locale flag keeps English" (current-locale) 'en)

(host-reset!)
(open-window! window-width window-height "test")
(boot!)

(tk-report! "gameplay")

