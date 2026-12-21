;;; domain/director.scm — (tetris director)
;;;
;;; The decision core of the director: the pure arithmetic that turns a
;;; pressure reading into a pace multiplier. No game state, no clock, no
;;; journal — exactly like (tetris plan) is the AI's pure arithmetic, this
;;; is the director's; the conductor owns the loop around it (when to ask,
;;; how often to speak, which match gets directed).
;;;
;;; The model is proportional with a dead band: while the pressure rides
;;; inside the band around the target, the director holds (pace 1 — the
;;; level's own curve, untouched). Outside the band, the error against the
;;; target moves the pace-multiplier: an empty board heats the pace up (below 1 — the
;;; well falls faster), a stacked board cools it down (above 1 — the well
;;; falls slower), and the pace clamps to a range the player can feel but
;;; not fear. The multiplier is `paced-interval`'s input (tetris gravity).

(define-library (tetris director)
  (import (scheme base) (srfi 89) (tetris contract))
  (export make-director
          director-low-pace
          director-high-pace
          director-pace
          make-leash
          leash-band
          leash-low-throttle
          leash-high-throttle
          duel-gap
          closeness
          leash-throttle
          leash-pace)

  ;; The `define/contract` macro, in this library's own scope.
  (include "../core/contract/macro.scm")

  (begin
    ;; The knobs as a record: the accessors are O(1) field reads (they used
    ;; to be `assq` walks over an alist — five per pace step).
    (define-record-type director-knobs
      (make-director-knobs target band gain low-pace high-pace)
      director-knobs?
      (target director-target)
      (band director-band)
      (gain director-gain)
      (low-pace director-low-pace)
      (high-pace director-high-pace))

    ;; The knobs, as a value: the target pressure to hold, the half-width
    ;; of the hold band around it, how hard the error moves the pace, and
    ;; the pace range the player plays inside. Defaults are the shipped
    ;; feel; a caller can publish its own, per mode or per campaign.
    (define* (make-director (target: target 0.4)
                            (band: band 0.12)
                            (gain: gain 1.2)
                            (low-pace: low 0.5)
                            (high-pace: high 2.0))
      ;; Nonsensical knobs are refused by name here, at the door.
      (unless (and (real? band) (>= band 0))
        (raise (list "director: band must be nonnegative" band)))
      (unless (and (real? gain) (>= gain 0))
        (raise (list "director: gain must be nonnegative" gain)))
      (unless (and (real? low) (real? high) (< low high))
        (raise (list "director: low-pace must be below high-pace" low high)))
      (make-director-knobs target band gain low high))

    ;; The pace range is a hard contract: the director may bend the curve,
    ;; never leave the player's hands.
    (define (pace-clamp director pace)
      (min (director-high-pace director) (max (director-low-pace director) pace)))

    ;; One pace step: the interval multiplier the current pressure earns.
    ;; Inside the band, 1 — hold. Outside, the error against the target
    ;; moves the pace, clamped. Note the sign: pressure BELOW the target
    ;; is a player with room to spare, so the pace drops below 1 and the
    ;; well falls faster; pressure ABOVE it buys relief.
    ;;
    ;; Contracted: the pace holds at 1 or stays inside the knob range — the
    ;; director may bend the curve, never leave the player's hands.
    (define/contract (director-pace director pressure)
      (requires)
      (ensures r (or (= r 1)
                     (and (<= (director-low-pace director) r)
                          (<= r (director-high-pace director)))))
      (let* ((error (- (director-target director) pressure))
             (excess (- (abs error) (director-band director))))
        (if (<= excess 0)
            1
            ;; Only the error PAST the band moves the pace, so the pace
            ;; is continuous at the edge (1 inside, 1 at the boundary)
            ;; instead of jumping by gain*band the moment it steps out.
            (pace-clamp director (- 1 (* (director-gain director)
                                         (if (> error 0) excess (- excess))))))))

    ;; ---------------------------------------------------------------- ;;
    ;;  The duel's leash — the closeness homeostat                        ;;
    ;; ---------------------------------------------------------------- ;;
    ;;
    ;; The solo director regulates one player's pressure. The duel's
    ;; director regulates the GAP between two sides, and its ethical wall
    ;; is absolute: the actuators touch only the AI — its placement
    ;; budget (the throttle) and its gravity (the pace). Never the
    ;; player's garbage, never the player's pieces, never the player's
    ;; gravity. The probe is a closeness differential: a signed gap in
    ;; "lines equivalent" — lines cleared plus four lines' worth of
    ;; board pressure per side — normalized against the scale of a
    ;; blowout. Zero is a knife's edge; one is a blowout. The band
    ;; around zero is the fun zone, and its width is the persona's own
    ;; knob (the roster's leash: tighter band, harder rung).
    ;;
    ;; The same discipline as the solo core: pure arithmetic, no state,
    ;; no clock. The conductor owns the loop — how often to ask, when to
    ;; speak, which match gets bent.

    ;; The knobs, as a value. The band is the hold zone around a knife's
    ;; edge (a fraction of the blowout scale); the gain is how hard the
    ;; error outside the band moves the AI's budget; the pace gain is
    ;; the damped second actuator; the throttles are the range the AI's
    ;; budget may swing in; the scale is how many lines-equivalent a
    ;; full blowout reads.
    (define-record-type leash-knobs
      (make-leash-knobs band gain pace-gain low high scale)
      leash-knobs?
      (band leash-band)
      (gain leash-gain)
      (pace-gain leash-pace-gain)
      (low leash-low-throttle)
      (high leash-high-throttle)
      (scale leash-scale))

    (define* (make-leash (band: band 0.06)
                         (gain: gain 2.0)
                         (pace-gain: pace-gain 0.5)
                         (low-throttle: low 0.6)
                         (high-throttle: high 1.6)
                         (scale: scale 8))
      ;; The knobs the arithmetic divides by: a zero scale or a band of 1
      ;; used to fail as a raw division-by-zero three calls later.
      (unless (and (real? scale) (> scale 0))
        (raise (list "leash: scale must be positive" scale)))
      (unless (and (real? band) (>= band 0) (< band 1))
        (raise (list "leash: band must be below 1" band)))
      (unless (and (real? gain) (>= gain 0))
        (raise (list "leash: gain must be nonnegative" gain)))
      (unless (and (real? pace-gain) (>= pace-gain 0))
        (raise (list "leash: pace-gain must be nonnegative" pace-gain)))
      (unless (and (real? low) (real? high) (< low high))
        (raise (list "leash: low-throttle must be below high-throttle" low high)))
      (make-leash-knobs band gain pace-gain low high scale))

    ;; The probe, raw: a signed gap in lines-equivalent. Positive means
    ;; the LEFT side — the player — is ahead, so the AI is behind and
    ;; will be boosted; negative means the AI is running away and will
    ;; be reeled in. Pressure weighs four lines a side: a full board is
    ;; as urgent as a four-line deficit, because both end the same way.
    (define (duel-gap ll lr pl pr)
      (- (+ ll (* 4 pl)) (+ lr (* 4 pr))))

    ;; The probe, normalized: 0 at a knife's edge, 1 at the blowout
    ;; scale. Every band is a fraction of this.
    (define (closeness leash gap)
      (min 1 (/ (abs gap) (leash-scale leash))))

    ;; One throttle step: inside the band, hold — the AI's own speed
    ;; knob, untouched. Outside, the normalized error past the band
    ;; moves the multiplier in the gap's direction, clamped to the
    ;; leash's range. The error is normalized by the usable span (the
    ;; distance from the band edge to the blowout) so the gain means
    ;; the same thing at any band width.
    ;;
    ;; Contracted: the throttle holds at 1 or stays inside the leash's
    ;; range — the actuator bends the AI's budget, never beyond its knobs.
    (define/contract (leash-throttle leash gap)
      (requires)
      (ensures r (or (= r 1)
                     (and (<= (leash-low-throttle leash) r)
                          (<= r (leash-high-throttle leash)))))
      (let ((closeness-value (closeness leash gap)) (band (leash-band leash)))
        (if (<= closeness-value band)
            1
            (let* ((excess (/ (- closeness-value band) (- 1 band)))
                   (multiplier (if (> gap 0)
                                   (+ 1 (* (leash-gain leash) excess))
                                   (- 1 (* (leash-gain leash) excess)))))
              (min (leash-high-throttle leash)
                   (max (leash-low-throttle leash) multiplier))))))

    ;; The quiet actuator: the same move, damped, on the AI's gravity.
    ;; The budget is how many placements the AI may score a frame; the
    ;; pace is how fast its well falls. Both bend, neither breaks —
    ;; and both bend the AI only.
    (define (leash-pace leash throttle)
      ;; Sign matters: throttle above 1 means the AI is BEHIND and earns
      ;; a bigger budget — its well should fall FASTER, and pace above 1
      ;; lengthens the gravity interval (tetris gravity's paced-interval),
      ;; so the pace actuator bends the other way from the throttle.
      (- 1 (* (leash-pace-gain leash) (- throttle 1)))))
)
