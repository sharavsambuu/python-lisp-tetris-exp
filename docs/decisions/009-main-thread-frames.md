# 009 — Frames stay on the main thread (SRFI 226 prompt → raised sentinel)

**What happened.** An earlier version wrapped each frame in a SRFI 226 prompt
(`call-with-continuation-prompt` / `abort-current-continuation`) so a key
that changes the screen could end the rest of the event batch. It worked —
every test was green — and it made the game window **unresponsive**: Windows
showed *"Not Responding"* a few seconds after launch, every time.

**Why.** In shslisp 0.3.2 a prompt runs its thunk on a fresh Python thread
(the cooperative fiber, `shslisp/srfi226.py`). SDL requires the window's
video calls on the thread that created the window — the main thread. So the
host's `poll-events!` (which pumps the SDL message queue) and `present!`
(`flip`) ran on the fiber thread; the main thread sat blocked inside the
fiber's `step()`, never pumped its own message queue, and Windows marked the
window hung. Headless runs could not see it: the dummy video driver has no
message queue to starve.

**The fix.** The batch abort is a raised sentinel again:

```scheme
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
```

`arcade-step!` is `arcade-step-body!` — no prompt, no barrier, no fiber
thread; a frame runs where the loop runs, on the main thread. `guard` +
`dynamic-wind` unwinds the batch exactly as the prompt did, and
`*batch-depth*` is how `abort-screen-change!` knows a batch is listening
(boot! and the tests' setup calls change the screen outside any batch: there
is nothing to abort, and nothing is raised).

**Fence.** `tests/test_menu_transitions.py::test_frames_stay_on_the_main_thread`
replaces `poll-events!` with a spy and asserts the frame's call runs on
`threading.main_thread()`; the window probe (Win32 `IsHungAppWindow` +
`SendMessageTimeout`) is what found the bug (the probe is a local script, not
a test).

**Rule of thumb.** SRFI 226 prompts and SRFI 18 fibers are edge tools only
(decision 004) — and at this edge, where SDL owns the window, a fiber is a
*different thread*: host calls must stay on the main one. The AI search's
coroutine generator (SRFI 190) never touches the host, so it is unaffected.
