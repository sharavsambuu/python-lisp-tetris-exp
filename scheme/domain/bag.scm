;;; domain/bag.scm — (tetris bag)
;;;
;;; The randomizer as a *value*. Guideline Tetris deals from a 7-bag: shuffle
;;; all seven pieces, deal them out, shuffle again. A bag state is a pair:
;;; the queue of pieces still to deal, and the generator's seed. Every draw
;;; answers a piece and a new state; nothing here mutates, so a game's whole
;;; random future is a value the tests can hold and steer.
;;;
;;; The PRNG is a Lehmer generator, deliberately owned by the domain: seeding
;;; it is how a test says "deal me exactly this match".

(define-library (tetris bag)
  (import (scheme base)
          (rename (srfi 1) (map srfi-1:map) (for-each srfi-1:for-each))
          (srfi 158)
          (tetris contract)
          (tetris geometry))
  (export make-bag
          make-bag-with
          bag-queue
          bag-seed
          bag-next
          bag-peek
          bag-generator
          bag-advance
          next-seed)

  ;; The `define/contract` macro, in this library's own scope.
  (include "../core/contract/macro.scm")

  (begin
    (define modulus 2147483647)          ; 2^31 - 1, a Lehmer-friendly prime
    (define multiplier 48271)            ; the Lehmer generator's multiplier

    ;; One step of the generator. Seed 0 is this generator's fixed
    ;; point (0 × anything mod m is 0 — the same bag forever), so a
    ;; zero step answers 1 and the stream joins the honest orbit.
    (define (next-seed seed)
      (let ((next (modulo (* seed multiplier) modulus)))
        (if (= next 0) 1 next)))

    ;; A shuffle expressed as a fold: walk the list, taking each pick from a
    ;; position drawn off the generator, building the shuffled bag on the way.
    ;; The remaining count travels with the list — `length` per pick was
    ;; the one walk the fold can count down for free — and the pick is
    ;; removed in one pass instead of a `take`/`drop`/`append` trio. The
    ;; deal is unchanged: the same seed draws the same positions.
    (define (shuffle pieces seed)
      (let loop ((remaining pieces) (left (length pieces)) (seed seed) (acc '()))
        (if (null? remaining)
            (values acc seed)
            (let* ((seed* (next-seed seed))
                   (pick-index (modulo seed* left))
                   (picked (list-ref remaining pick-index))
                   (rest (remove-at remaining pick-index)))
              (loop rest (- left 1) seed* (cons picked acc))))))

    ;; The list without its `index`th element, order kept: one walk.
    (define (remove-at items index)
      (let loop ((rest items) (i index) (acc '()))
        (cond ((null? rest) (reverse acc))
              ((= i 0) (append (reverse acc) (cdr rest)))
              (else (loop (cdr rest) (- i 1) (cons (car rest) acc))))))

    ;; A freshly shuffled bag, appended behind whatever is still waiting:
    ;; a refill never jumps the queue the current deal is already in.
    (define (bag-refill-from queue seed)
      (let-values (((fresh seed*) (shuffle piece-names seed)))
        (values (append queue fresh) seed*)))

    ;; A bag state with one full shuffled bag waiting.
    (define (make-bag seed)
      (let-values (((queue seed*) (bag-refill-from '() seed)))
        (cons queue seed*)))

    ;; A bag state from its two halves — the constructor for callers who
    ;; rebuild a state (the aggregate does, at birth) without reaching
    ;; into the pair themselves.
    (define (make-bag-with queue seed)
      (cons queue seed))

    ;; One draw: the head of the queue, and the state with the queue one
    ;; shorter — topped back up to a full bag the moment it runs low, so a
    ;; peek never sees past a shuffle that has not happened yet.
    (define (bag-next bag)
      (let* ((queue (car bag))
             (seed (cdr bag))
             (piece (car queue))
             (rest (cdr queue)))
        (if (>= (length rest) (length piece-names))
            (values piece (cons rest seed))
            (let-values (((rest* seed*) (bag-refill-from rest seed)))
              (values piece (cons rest* seed*))))))

    ;; The next n piece names, without consuming them. A peek into the future.
    ;;
    ;; Contracted: `n` is a nonnegative exact count (the view reads three, a
    ;; test reads a bag's worth) and the answer is no longer than asked — the
    ;; one thing the type cannot say.
    (define/contract (bag-peek bag n)
      (requires (and (exact-integer? n) (>= n 0)))
      (ensures r (<= (length r) n))
      (take (car bag) n))

    ;; The queue as a generator: deals the future without consuming it
    ;; (`bag-next` stays the domain's source of truth). The view reads the
    ;; next queue with `(generator->list (gtake (bag-generator bag) 3))`.
    (define (bag-generator bag)
      (make-coroutine-generator
       (lambda (yield)
         (let loop ((st bag))
           (let-values (((piece next) (bag-next st)))
             (yield piece)
             (loop next))))))

    ;; The seed half of the bag state — the generator's position. A replay
    ;; reads it instead of reaching into the pair: the representation is
    ;; this library's business alone.
    (define (bag-seed bag) (cdr bag))

    ;; Step the generator `n` times without touching the deal. Garbage's
    ;; hole columns spend the same stream the pieces shuffle from — that is
    ;; what keeps a seeded duel replayable: the holes and every shuffle
    ;; after them read one deterministic future.
    (define (bag-advance bag n)
      (let loop ((seed (cdr bag)) (i 0))
        (if (>= i n)
            (cons (car bag) seed)
            (loop (next-seed seed) (+ i 1)))))

    (define (bag-queue bag) (car bag))))
