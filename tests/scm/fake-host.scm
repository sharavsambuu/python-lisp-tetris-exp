;;; tests/scm/fake-host.scm — the host, as data.
;;;
;;; The edge modules (presentation/view, the conductor files) speak to
;;; the host primitives. This file DEFINES THEM ALL in Scheme, shadowing the
;;; Python ones the pytest harness installed — with one deliberate
;;; exception: `host-best-placement` is NOT defined here. The Python AI
;;; kernel is the production fast path; leaving it absent keeps the
;;; Scheme coroutine search (the SRFI 190 demo path) the thing these
;;; suites exercise, while the production-wired smoke tests run the
;;; real host. The primitive-name contract test pins exactly this
;;; one-name exception.
;;; in pure Scheme: no pygame, no SDL dummy driver, no seam. Every painter
;;; call is recorded in `*host-log*`, so UI behavior is asserted against a
;;; draw-call log instead of pixels — a layout tweak moves log entries, not
;;; test coordinates.
;;;
;;; The recording fakes answer exactly what the real host answers: poll
;;; events are alists keyed by the `type:`/`key:` keywords (the same shape
;;; pygame_host.py builds), an empty queue is the Scheme empty list, and
;;; `text-width` is the same length×size/2 measure the headless host uses.

(import (scheme base)
        (rename (srfi 1) (map srfi-1:map) (for-each srfi-1:for-each))
        (srfi 88))

;; --------------------------------------------------------------------- ;;
;;  The host's state                                                       ;;
;; --------------------------------------------------------------------- ;;

(define *host-log* '())        ; newest first: (op arg ...)
(define *host-events* '())     ; queued event alists, oldest first
(define *host-ticks* '())      ; queued dt values, oldest first
(define *host-held* '())       ; ((name . #t) ...) — the bot's key state
(define *host-held-clock* '()) ; ((name . ms-remaining) ...) — the repeat pump
(define *host-das* 150)        ; the pump's cadence — the reference edge's
(define *host-arr* 40)
(define *host-quit?* #f)
(define *host-window* #f)      ; (w h) once opened
(define *host-boot-config* '())
(define *host-autostart* #f)
(define *host-presents* 0)
;; The profile "disk": the document a write left behind. `host-reset!`
;; clears it — the disk dies with the host — so a persistence test
;; snapshots the document and replays it to simulate a restart.
(define *host-profile* '())

(define (host-reset!)
  (set! *host-log* '())
  (set! *host-events* '())
  (set! *host-ticks* '())
  (set! *host-held* '())
  (set! *host-held-clock* '())
  (set! *host-quit?* #f)
  (set! *host-window* #f)
  (set! *host-boot-config* '())
  (set! *host-autostart* #f)
  (set! *host-presents* 0)
  (set! *host-profile* '()))

(define (host-log! op . args)
  (set! *host-log* (cons (cons op args) *host-log*)))

;; --------------------------------------------------------------------- ;;
;;  The primitives (host-best-placement deliberately absent — see head)  ;;
;; --------------------------------------------------------------------- ;;

(define (open-window! w h title)
  (set! *host-window* (list w h))
  (host-log! 'window w h title))

(define (clear-screen! rgb) (host-log! 'clear rgb))

(define (draw-rect! x y w h rgb) (host-log! 'rect x y w h rgb))

(define (draw-rects! flat . shake)
  ;; One crossing, many rectangles: the board's hot path. The log
  ;; carries the COUNT — board cells are asserted by count or by
  ;; pixel-sampling against the real host, never one by one. The two
  ;; optional arguments are the shake's (dx dy), which ride the
  ;; crossing instead of invalidating the board's cached list.
  (host-log! 'rects (quotient (length flat) 7)))

(define (draw-frame! x y w h rgb) (host-log! 'frame x y w h rgb))

(define (draw-text! x y s size rgb) (host-log! 'text x y s size rgb))

(define (text-width s size)
  ;; Same honest measure the headless host uses: half the type size per
  ;; glyph. The real painter's font differs; the *fit* invariant does not.
  (* (string-length s) (quotient size 2)))

(define (present!)
  (set! *host-presents* (+ *host-presents* 1))
  (host-log! 'present))

(define (tint! rgb) (host-log! 'tint rgb))

(define (tick!)
  (let ((dt (if (null? *host-ticks*)
                16
                (let ((dt (car *host-ticks*)))
                  (set! *host-ticks* (cdr *host-ticks*))
                  dt))))
    ;; The same clamp the real host runs: a fat test clock must not bill a
    ;; 1000ms frame to the repeat pump — it would fire a burst of catch-up
    ;; repeats that floods the queue ahead of real presses.
    (set! dt (min dt 66))
    ;; The repeat pump: every held key's countdown burns this frame's dt,
    ;; and each one that lands at zero queues a ``key-repeat`` event and
    ;; re-arms — the same pump pygame_host.py runs, so the tests exercise
    ;; the real input shape end to end.
    (set! *host-held-clock*
          (srfi-1:map
           (lambda (entry)
             (let ((name (car entry)))
               ;; Catch-up repeats fire in a loop, as the real pump's
               ;; while does — a fat dt owes several repeats, not one.
               (let loop ((remaining (- (cdr entry) dt)))
                 (if (<= remaining 0)
                     (begin
                       (set! *host-events*
                             (append *host-events*
                                     (list (list (list type: 'key-repeat)
                                                 (list key: name)))))
                       (loop (+ remaining *host-arr*)))
                     (cons name remaining)))))
           *host-held-clock*))
    dt))

(define (poll-events!)
  ;; The whole queue, the way the real pump drains the SDL queue in one
  ;; call: one frame can carry a press AND its release, and the arcade
  ;; folds over the batch (stopping at a screen change).
  (let ((evs *host-events*))
    (set! *host-events* '())
    evs))

(define (quit-requested?) *host-quit?*)

(define (boot-config) *host-boot-config*)

;; The profile primitives: the same shape the real host answers. A
;; read is logged so a test can see the boot touched the disk; a write
;; replaces the document wholesale, the way one atomic rename does.
(define (read-profile)
  (host-log! 'read-profile)
  *host-profile*)

(define (write-profile! doc)
  (host-log! 'write-profile! doc)
  (set! *host-profile* doc)
  #t)

(define (sfx! name) (host-log! 'sfx name))

(define (quit!) (set! *host-quit?* #t))

;; --------------------------------------------------------------------- ;;
;;  Scripting the host                                                     ;;
;; --------------------------------------------------------------------- ;;

;; Queue one key-down: the alist shape the real host builds. A press also
;; seeds the repeat pump's countdown for that key — DAS starts at the press.
(define (host-press! key)
  (set! *host-events*
        (append *host-events*
                (list (list (list type: 'key-down) (list key: key)))))
  (set! *host-held-clock*
        (cons (cons key *host-das*)
              (filter (lambda (e) (not (string=? (car e) key)))
                      *host-held-clock*))))

(define (host-release! key)
  (set! *host-events*
        (append *host-events*
                (list (list (list type: 'key-up) (list key: key)))))
  (set! *host-held-clock*
        (filter (lambda (e) (not (string=? (car e) key)))
                *host-held-clock*)))

(define (host-queue-quit!)
  (set! *host-events*
        (append *host-events* (list (list (list type: 'quit))))))

;; The next n frames advance the clock by dt each (default 16).
(define (host-clock! dt n)
  (set! *host-ticks* (append *host-ticks* (make-list n dt))))

;; Hold a key down the way the bot does — the host's own key state.
(define (host-hold! name)
  (set! *host-held* (cons (cons name #t) *host-held*)))

(define (host-unhold! name)
  (set! *host-held* (filter (lambda (e) (not (eq? (car e) name))) *host-held*)))

;; Run the real loop for n frames.
(define (host-run-frames! n)
  (let loop ((i 0))
    (if (and (< i n) (not *host-quit?*))
        (begin (arcade-step!) (loop (+ i 1)))
        i)))

;; Run until the match leaves the playing phase (a win, a loss) or the
;; frame budget runs out — whichever comes first. A win ends the run at
;; once, so a good AI does not pay for the whole budget.
(define (host-run-while-playing! n)
  (let loop ((i 0))
    (if (and (< i n) (not *host-quit?*) (phase-playing? *st*))
        (begin (arcade-step!) (loop (+ i 1)))
        i)))

;; Press a key and give it one frame of the real loop.
(define (host-type! key)
  (host-press! key)
  (arcade-step!))

;; A quick tap: press, one frame, then the pump's countdown for that key is
;; cleared. A physical key's KEYUP lands between frames, so a tap never
;; reaches the DAS delay and never repeats. The release must NOT queue a
;; key-up event: the game would read a release that never reached the
;; pump's countdown, and the countdown clear below is the tap's whole
;; semantics. (`host-type!` keeps the hold — that is what the DAS tests
;; want; a menu traversal wants taps, or stale entries fire repeat floods
;; for the rest of the run and bury later presses.)
(define (host-tap! key)
  (host-type! key)
  (set! *host-held-clock*
        (filter (lambda (e) (not (string=? (car e) key)))
                *host-held-clock*)))

;; --------------------------------------------------------------------- ;;
;;  Reading the log                                                        ;;
;; --------------------------------------------------------------------- ;;

(define (host-ops op)
  ;; The log entries for one op, oldest first.
  (reverse (filter (lambda (e) (eq? (car e) op)) *host-log*)))

(define (host-texts)
  ;; Every (x y s size rgb) drawn since the last reset, oldest first.
  (map cdr (host-ops 'text)))

(define (host-text-strings)
  (map (lambda (t) (list-ref t 2)) (host-texts)))

(define (host-sfx-names)
  (map cadr (host-ops 'sfx)))

(define (host-frame-count) *host-presents*)

;; A painter call fits the window when its box is inside it. The veil and
;; the background are exactly window-sized, the well frame has a 2px lip —
;; every entry the log records must still land inside the window.
(define (host-fits-window? entry)
  (let* ((w (car *host-window*))
         (h (cadr *host-window*))
         (op (car entry))
         (a (cdr entry)))
    (cond ((eq? op 'text)
           (let ((x (list-ref a 0)) (y (list-ref a 1))
                 (s (list-ref a 2)) (size (list-ref a 3)))
             (and (>= x 0)
                  (>= y 0)
                  (<= (+ x (text-width s size)) w)
                  (<= (+ y size) h))))
          ((memq op '(rect frame))
           (let ((x (list-ref a 0)) (y (list-ref a 1))
                 (bw (list-ref a 2)) (bh (list-ref a 3)))
             (and (>= x 0) (>= y 0)
                  (<= (+ x bw) w) (<= (+ y bh) h))))
          ((eq? op 'clear) #t)
          (else #t))))

