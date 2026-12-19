;;; content/campaign.scm — (tetris campaign)
;;;
;;; Campaigns, levels and mode presets, as data. Content, not code: a
;;; *current-challenge* is a named match recipe — a mode, the options a menu hands
;;; straight to `new-game`, and a one-line goal. A *current-campaign* is an ordered
;;; ladder over those recipes. The shell (the conductor) walks them; nothing
;;; here knows a key, a screen, or the pipeline — so a new campaign, or a new
;;; "mode" (a challenge preset), is a diff to a list below and nothing else.
;;;
;;; Progress is a pure alist (the done-set of level keys) and the session's
;;; bests are another; both are *values* the conductor threads — `mark-done`
;;; answers a new set the way `board-place` answers a new board. Progress is
;;; edge state, not match state, and never enters the game record. (Any
;;; hash tables live one layer up, in the conductor's edge scope.)

(define-library (tetris campaign)
  (import (scheme base)
          (rename (srfi 1) (map srfi-1:map) (for-each srfi-1:for-each))
          (srfi 28)
          (srfi 152)
          (tetris modes))
  (export challenge
          challenge-id
          challenge-title
          challenge-mode
          challenge-options
          challenge-goal
          challenge-ids
          challenge-by-id
          campaign
          campaign-id
          campaign-title
          campaign-levels
          campaign-by-id
          campaigns
          level-key
          level-key-legacy
          level-done?
          level-done-at?
          mark-done
          best-for
          record-best)

  (begin
    ;; A challenge is `(("id" …) ("title" …) ("mode" …) ("options" …) ("goal" …))`.
    ;; A challenge is a record: the accessors are O(1) field reads (they
    ;; used to be `assq` walks over an alist of string keys).
    (define-record-type challenge-record
      (challenge id title mode options goal)
      challenge?
      (id challenge-id)
      (title challenge-title)
      (mode challenge-mode)
      (options challenge-options)
      (goal challenge-goal))


    ;; One `(key value)` pair of the options alist `new-game` takes.
    (define (mode-opt key value) (list key value))

    ;; The challenges — the presets a campaign (or free play) can hand out.
    (define *challenges*
      (list
       (challenge "first-lines"   "First Lines"    'sprint
                  (list (mode-opt 'target-lines 5))  "Clear 5 lines")
       (challenge "ten-lines"     "Ten Lines"      'sprint
                  (list (mode-opt 'target-lines 10)) "Clear 10 lines")
       (challenge "twenty"        "Twenty"         'sprint
                  (list (mode-opt 'target-lines 20)) "Clear 20 lines")
       (challenge "sprint-40"     "Sprint 40"      'sprint
                  (list (mode-opt 'target-lines 40)) "The classic 40-line race")
       (challenge "one-minute"    "One Minute"     'ultra
                  (list (mode-opt 'time-limit 60))   "Most score in 60 seconds")
       (challenge "thirty-sec"    "Thirty Seconds" 'ultra
                  (list (mode-opt 'time-limit 30))   "Most score in 30 seconds")
       (challenge "cheese-five"   "Dig In"         'cheese
                  (list (mode-opt 'cheese-rows 5))   "Dig through 5 garbage rows")
       (challenge "cheese-ten"    "Deep Dig"       'cheese
                  (list (mode-opt 'cheese-rows 10))  "Dig through 10 garbage rows")
       (challenge "cheese-twenty" "Full Board"     'cheese
                  (list (mode-opt 'cheese-rows 20))  "Dig through 20 garbage rows")))

    (define (challenge-ids) (map challenge-id *challenges*))

    (define (challenge-by-id id)
      ;; The challenge named `id`, or a raised condition naming the set —
      ;; never a silent miss. The conductor's guard turns one into a message.
      (let loop ((challenges *challenges*))
        (cond ((null? challenges)
               (raise (list "no challenge" id
                            (string-append "try one of: "
                                           (string-join (challenge-ids) ", ")))))
              ((string=? (challenge-id (car challenges)) id) (car challenges))
              (else (loop (cdr challenges))))))

    ;; A campaign is a record, where `levels` is a list of challenges (not
    ;; ids: the ladder is already resolved).
    (define-record-type campaign-record
      (campaign id title description levels)
      campaign?
      (id campaign-id)
      (title campaign-title)
      (description campaign-description)
      (levels campaign-levels))

    (define *campaigns*
      (list
       (campaign "ascent" "The Ascent"
                 "From your first line to a full cheese board."
                 (list (challenge-by-id "first-lines")
                       (challenge-by-id "ten-lines")
                       (challenge-by-id "twenty")
                       (challenge-by-id "one-minute")
                       (challenge-by-id "cheese-five")
                       (challenge-by-id "thirty-sec")
                       (challenge-by-id "cheese-ten")
                       (challenge-by-id "sprint-40")))
       (campaign "dig-master" "Dig Master"
                 "Carve through layers of garbage rows under pressure."
                 (list (challenge-by-id "cheese-five")
                       (challenge-by-id "cheese-ten")
                       (challenge-by-id "cheese-twenty")))
       (campaign "speed-demon" "Speed Demon"
                 "Race the clock in sprints and blitzes."
                 (list (challenge-by-id "twenty")
                       (challenge-by-id "thirty-sec")
                       (challenge-by-id "one-minute")
                       (challenge-by-id "sprint-40")))))

    (define (campaigns) *campaigns*)

    (define (campaign-by-id id)
      ;; The campaign named `id`, or #f — the title menu only offers real ones.
      (let loop ((campaigns *campaigns*))
        (cond ((null? campaigns) #f)
              ((string=? (campaign-id (car campaigns)) id) (car campaigns))
              (else (loop (cdr campaigns))))))

    ;; ---------------------------------------------------------------- ;;
    ;;  Progress — a level key, and the won set                            ;;
    ;; ---------------------------------------------------------------- ;;
    ;;
    ;; The done-set and the bests are *alists*, and their updates are pure:
    ;; `mark-done` answers a new set the way `board-place` answers a new
    ;; board. (The hash tables live one layer up, in the conductor's edge
    ;; scope — a library scope is closed, and the hash primitives are edge
    ;; vocabulary.) Progress is edge state, not match state, and never
    ;; enters the game record.

    ;; A level key: campaign id + challenge id. Naming the challenge —
    ;; not its position — keeps checkmarks attached to their rung when
    ;; a challenge is inserted or the ladder is reordered.
    (define (level-key campaign-id challenge-id)
      (format #f "~a:~a" campaign-id challenge-id))

    ;; The pre-id key shape (campaign + 1-based position), still READ
    ;; for saves written before keys named challenges.
    (define (level-key-legacy campaign-id index)
      (format #f "~a:~a" campaign-id index))

    (define (level-done? done key)
      (if (assoc key done) #t #f))

    (define (level-done-at? done campaign-id index challenge-id)
      (or (level-done? done (level-key campaign-id challenge-id))
          (level-done? done (level-key-legacy campaign-id index))))

    (define (mark-done done key)
      ;; Pure and idempotent: raising a stored pass is a no-op, so a frame
      ;; may call it freely.
      (if (level-done? done key)
          done
          (cons (list key #t) done)))

    ;; The session's best score per mode label — free play's scoreboard.
    (define (best-for bests mode-label)
      (let ((entry (assoc mode-label bests)))
        (if entry (cadr entry) 0)))

    (define (record-best bests mode-label score)
      (if (> score (best-for bests mode-label))
          (cons (list mode-label score)
                (filter (lambda (entry) (not (string=? (car entry) mode-label)))
                        bests))
          bests)))
)


