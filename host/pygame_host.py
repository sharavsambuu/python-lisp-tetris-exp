"""The pygame edge: window, clock, pixels, speaker — published as primitives.

**Bounded context.** This module knows pygame-ce and the seam
(:func:`shslisp.make_env` / :func:`shslisp.install_primitives`) and nothing else. It
never imports anything from ``scheme/`` — the two sides meet only at the
declared primitive table in ``PygameHost.primitives``, and at the one program
entry point: loading ``scheme/main.scm`` into an environment built here.

The contract with the Scheme side is small, and every name in it is written
down once, in that table:

* ``(open-window! w h title)`` — Scheme decides the window size; Python only
  opens what it is asked for.
* ``(clear-screen! rgb)``, ``(draw-rect! x y w h rgb)``,
  ``(draw-rects! flat dx dy)``, ``(draw-frame! x y w h rgb)``,
  ``(draw-text! x y s size rgb)``, ``(text-width s size)``, ``(present!)``,
  ``(tint! rgb)`` — the painter. Colors travel as ``(r g b)`` lists; a
  cell is a rectangle; there is no game in here.
* ``(tick!)`` — the clock: one call per frame, answers the elapsed
  milliseconds (and holds the frame to ~60 fps).
* ``(poll-events!)`` — the event pump, answered as an *alist per event*:
  ``((type: . quit))`` or ``((type: . key-down) (key: . "left"))``. Data, not
  callbacks: the Scheme side folds over it.
* ``(quit-requested?)``, ``(sfx! name)``, ``(quit!)`` — input state, the
  speaker, the teardown. ``(boot-config)`` answers the CLI flags as an
  alist. ``(host-best-placement ...)`` is the native AI kernel — the one
  place Python computes game, behind the same planner contract the
  Scheme search implements as its fallback.
* ``(read-profile)``, ``(write-profile! doc)`` — the game's memory.
  Python owns the file: JSON at the platform config dir, written
  atomically, versioned. The document crosses as an alist — the same
  move as ``boot-config`` — and Scheme owns its meaning: what it holds,
  when it is written, what a corrupt one costs (a fresh start, never a
  crash).

A headless run is a first-class citizen: ``--frames N`` answers quit after N
frames (that is how the smoke test drives the whole game with SDL's dummy
drivers), and ``--autostart`` tells the Scheme title screen to skip itself.
"""

from __future__ import annotations

import argparse
import os
import sys
from pathlib import Path

import pygame
import shslisp.evaluator

from shslisp import install_primitives, make_env
from shslisp.types import intern_keyword, intern
from host.ai_kernel import host_best_placement

__all__ = ["PygameHost", "make_game_env", "main", "SCHEME_DIR"]

#: The event keys, as the keyword objects the Scheme side assqs on.
K_TYPE = intern_keyword("type")
K_KEY = intern_keyword("key")

#: The event types, as symbols the Scheme side cases on.
T_QUIT = intern("quit")
T_KEY_DOWN = intern("key-down")
T_KEY_UP = intern("key-up")
T_KEY_REPEAT = intern("key-repeat")

#: Keycode -> the name the Scheme side sees. Lowercase words, one spelling
#: each; the keymap in ``scheme/rules/commands.scm`` owns the mapping the
#: other way. Anything unlisted is simply never reported.
KEY_NAMES = {
    pygame.K_LEFT: "left",
    pygame.K_RIGHT: "right",
    pygame.K_DOWN: "down",
    pygame.K_UP: "up",
    pygame.K_SPACE: "space",
    pygame.K_z: "z",
    pygame.K_x: "x",
    pygame.K_c: "c",
    pygame.K_a: "a",
    pygame.K_d: "d",
    pygame.K_g: "g",
    pygame.K_p: "p",
    pygame.K_r: "r",
    pygame.K_q: "q",
    pygame.K_LSHIFT: "shift",
    pygame.K_RSHIFT: "shift",
    pygame.K_RETURN: "return",
    pygame.K_KP_ENTER: "return",
    pygame.K_ESCAPE: "escape",
}

#: Held keys the DAS policy may care about — the same spelling as KEY_NAMES.
HELD_KEYS = ("left", "right", "down")

#: The held-key repeat pump — the same cadence the reference edge uses:
#: how long a hold waits before its first repeat, and how fast it repeats
#: after that. The pump lives here, in the edge, NOT in the game: KEYDOWN
#: starts a key's countdown, KEYUP removes it, and every frame the pump
#: fires ``key-repeat`` events for the keys that are due — exactly periodic
#: in time, immune to frame jitter, and immune to the stale-credit bug a
#: hand-threaded game timer grows.
#:
#: The Scheme side of the feel, for anyone tuning: the conductor's
#: ``repeat-able`` table (``scheme/conductor/input.scm``) decides which
#: keys may repeat at all, and the gravity those repeats race against is
#: ``(tetris gravity)`` (``scheme/policies/gravity.scm``). The three
#: cadences are one conversation — change them together.
REPEAT_DELAY_MS = 150
REPEAT_INTERVAL_MS = 40

#: The per-frame step ceiling, in interpreter steps. `tick!` resets the
#: root evaluation's step counter once per frame (see
#: :meth:`PygameHost.tick`), so this bounds ONE frame — an honest painted
#: frame costs a few thousand steps, an AI frame a few tens of thousands —
#: and an endless loop inside a frame dies with a ``LispBudgetError``
#: instead of hanging the game. It is deliberately NOT a session-length
#: bound: a session is millions of honest steps across frames.
FRAME_STEPS_BUDGET = 5_000_000

#: name -> keycode, for the scripted-input mode (``--play``): a tiny bot that
#: lives at the edge and types at the game so a headless smoke test crosses
#: the whole input path — keymap, pipeline, journal, speaker.
KEY_CODES = {name: code for code, name in KEY_NAMES.items()}

#: name -> (frequency Hz, seconds, volume) — the whole soundtrack. A beep is
#: synthesized into a small buffer on first use and cached. The closed set is
#: the audio vocabulary: a kind says *what the blip is*, never *when* — the
#: sound policy lives in the conductor.
BEEP_SPECS = {
    "move": (220, 0.03, 0.35),
    "rotate": (330, 0.04, 0.35),
    "lock": (150, 0.06, 0.5),
    "clear": (520, 0.12, 0.5),
    "tetris": (660, 0.2, 0.6),
    "combo-2": (590, 0.10, 0.5),
    "combo-3": (660, 0.11, 0.5),
    "combo-4": (740, 0.12, 0.55),
    "combo-5": (830, 0.14, 0.6),
    "garbage-warn": (98, 0.18, 0.5),
    "thud": (70, 0.1, 0.6),
    "drop": (110, 0.08, 0.5),
    "hold": (392, 0.05, 0.4),
    "soft-drop": (260, 0.025, 0.3),
    "denied": (90, 0.09, 0.5),
    "start": (440, 0.15, 0.5),
    "over": (70, 0.4, 0.6),
    "victory": (523, 0.25, 0.55),
    "level-up": (587, 0.18, 0.5),
    "record": (698, 0.22, 0.6),
    "b2b": (392, 0.16, 0.55),
    "pause": (196, 0.07, 0.4),
    "menu-move": (300, 0.03, 0.3),
    "menu-select": (460, 0.08, 0.45),
}

#: The display font, bundled with the game: Fixedsys Excelsior — its
#: Cyrillic coverage (Ө and Ү included) is what makes the Mongolian locale
#: drawable. A missing file is not fatal; the built-in default takes over.
FONT_PATH = Path(__file__).resolve().parent / "assets" / "fsex2p00_public.ttf"

def _reset_frame_budget() -> None:
    """Zero the interpreter's step counter: one frame, one budget.

    The DSL's step budget is a hang detector with a blind spot for exactly
    this shape of program: the budget is *per root evaluation*, and the
    whole game session is one root evaluation (``arcade-main``'s loop), so
    the counter would only ever climb — which is why the host used to raise
    it to a session-length 2e9 and lost the detector. Resetting it here
    turns the same budget into a per-frame ceiling (``FRAME_STEPS_BUDGET``).

    ``tick!`` is the one place this can live: the conductor calls it exactly
    once per frame on every screen path (live match, result screen, menus),
    so every frame starts with a fresh count no matter which path drew it.

    ``_local``/``.budget`` are the pinned DSL's internals — there is no
    public handle yet; if you own the DSL, a public ``reset_steps()`` (or a
    per-frame budget hook) would let this drop the underscore. The getattr
    chain degrades to "no reset" — the old session-length semantics —
    rather than crashing, if the internals ever move.
    """
    local = getattr(shslisp.evaluator, "_local", None)
    budget = getattr(local, "budget", None) if local is not None else None
    if budget is not None:
        budget.steps = 0


def _check_frame_budget_reset(env=None) -> None:
    """Fail fast if the DSL internals this host resets have moved.

    ``_reset_frame_budget`` degrades silently by design (a missing
    handle meant session-length semantics, not a crash) — but silent
    degradation surfaces minutes into a session as a ``LispBudgetError``
    with nothing pointing at the cause. The env builders run this
    sentinel at startup instead: poke the counter, reset it, and make
    sure it actually zeroed, naming the drift if it did not. The budget
    object is created by the first evaluation on the thread, so a
    fresh process forces one trivial evaluation first.
    """
    local = getattr(shslisp.evaluator, "_local", None)
    budget = getattr(local, "budget", None) if local is not None else None
    if budget is None and env is not None:
        try:
            shslisp.run("(+ 1 1)", env=env)
        except Exception:
            pass
        budget = getattr(local, "budget", None) if local is not None else None
    if budget is None:
        raise RuntimeError(
            "host: shslisp evaluator internals (_local.budget) not found — "
            "the pinned DSL drifted and the per-frame step-budget reset "
            "is unavailable; pin or update shslisp"
        )
    budget.steps = 12345
    _reset_frame_budget()
    if budget.steps != 0:
        raise RuntimeError(
            "host: per-frame step-budget reset did not zero the counter — "
            "the pinned DSL drifted; pin or update shslisp"
        )


def default_profile_path() -> Path:
    """Where the profile lives: the platform's config dir, one subfolder.

    A test passes its own path (``--profile``); a player gets the
    per-user config directory, so one account's progress is one file.
    """
    if os.name == "nt":
        base = Path(os.environ.get("APPDATA", Path.home() / "AppData" / "Roaming"))
    else:
        base = Path(os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config"))
    return base / "scheme-tetris" / "profile.json"


def _doc_to_python(value):
    """A document value, Scheme → Python: an alist is an object.

    The profile document's contract: every list that crosses is an
    alist — a proper list of ``(key . value)`` dotted pairs with string
    keys — and every other value is a JSON scalar (bool, int, float,
    str). Anything else is refused by the caller, not coerced: a
    document this side cannot spell is a document it should not write.

    The interpreter's list representation has two faces this walk must
    both handle: the reader materializes quoted lists as Python lists,
    while ``cons`` builds ``Pair`` cells — so an alist is either a
    Python list of ``Pair`` entries or a ``Pair`` spine whose cars are
    the entries and whose cdr is the rest (a list or another cell).
    """
    from shslisp.types import NIL, Pair

    if value is NIL or value is None:
        return None
    if isinstance(value, list):
        if not value:
            return None
        out = {}
        for entry in value:
            key, val = _doc_entry(entry)
            out[key] = val
        return out
    if isinstance(value, Pair):
        out = {}
        node = value
        while isinstance(node, Pair):
            key, val = _doc_entry(node.car)
            out[key] = val
            node = node.cdr
        if node is NIL or node == [] or (isinstance(node, list) and not node):
            return out
        raise ValueError("improper list in profile document")
    if isinstance(value, bool) or isinstance(value, (int, float, str)):
        return value
    raise ValueError(f"unsupported profile value: {type(value).__name__}")


def _doc_entry(entry):
    """One ``(key . value)`` crossing: the key spells, the value recurs.

    The interpreter folds a cons onto a list into a proper list, so the
    same entry arrives with two faces: ``Pair(key, value)`` for a
    scalar (or dotted) value, and the proper list ``(key <value…>)``
    when the value is itself a list — the key first, the value as the
    rest. Both readings answer the same ``(cdr entry)`` on the Scheme
    side; this side accepts both and refuses everything else.
    """
    from shslisp.types import Pair

    if isinstance(entry, Pair):
        return str(entry.car), _doc_to_python(entry.cdr)
    if isinstance(entry, list) and entry:
        return str(entry[0]), _doc_to_python(entry[1:])
    raise ValueError("profile alists must be (key . value) entries")


def _doc_to_scheme(value):
    """A document value, Python → Scheme: an object is an alist."""
    from shslisp.types import NIL, Pair

    if value is None:
        return NIL
    if isinstance(value, dict):
        out = NIL
        for key in reversed(value):  # JSON order survives the round trip
            out = Pair(Pair(key, _doc_to_scheme(value[key])), out)
        return out
    if isinstance(value, bool) or isinstance(value, (int, float, str)):
        return value
    raise ValueError(f"unsupported profile value: {type(value).__name__}")


class PygameHost:
    """The edge object: one instance, installed into the env as primitives."""

    def __init__(self, *, headless: bool = False, max_frames: int | None = None,
                 autostart: bool = False, play_script: bool = False,
                 mode: str | None = None, level: int | None = None,
                 seed: int | None = None, ai: bool = False,
                 director: bool = False, locale: str | None = None,
                 duel: str | None = None, no_lookahead: bool = False,
                 profile_path: str | None = None) -> None:
        if headless:
            os.environ.setdefault("SDL_VIDEODRIVER", "dummy")
            os.environ.setdefault("SDL_AUDIODRIVER", "dummy")
        self._display_ready = False
        self._sound_ready = False
        self.screen: pygame.Surface | None = None
        self.clock: pygame.time.Clock | None = None
        self.max_frames = max_frames
        self.autostart = autostart
        self.play_script = play_script
        self.mode = mode
        self.level = level
        self.seed = seed
        self.ai = ai
        self.director = director
        self.locale = locale
        self.duel = duel
        self.no_lookahead = no_lookahead
        self._frames = 0
        self._quit_seen = False
        self._sounds: dict[str, pygame.mixer.Sound] = {}
        self._sfx_warned: set[str] = set()
        self._malformed_warned = False
        self._font_fallback_warned = False
        self._last_poll_ms: int | None = None
        # The profile file: the game's memory across restarts. Python
        # owns the bytes (JSON, atomic write); the document's meaning is
        # the Scheme side's. A test passes its own path; a player gets
        # the platform config dir.
        self.profile_path = (Path(profile_path) if profile_path
                             else default_profile_path())
        # The repeat pump's state: keycode -> ms until that key's next
        # repeat (KEYDOWN seeds it with the DAS delay). Plus the last
        # frame's dt, which feeds the pump.
        self._held: dict[int, float] = {}
        self._last_dt = 16.0
        # Font and rendered-text caches: a painted frame draws ~20 strings,
        # and building a freetype Font per call costs real milliseconds —
        # the difference between a 16ms frame and a 40ms one, which the
        # player feels as input lag and bursty DAS. Fonts are cached by
        # size; rendered surfaces by (text, size, color), bounded so the
        # ticker's ever-changing numbers cannot grow it without end.
        self._fonts: dict[int, pygame.font.Font] = {}
        self._text_cache: dict[tuple[str, int, tuple[int, int, int]], pygame.Surface] = {}
        self._init_pygame()

    # ------------------------------------------------------------------ #
    #  setup                                                              #
    # ------------------------------------------------------------------ #

    def _init_pygame(self) -> None:
        pygame.init()
        try:
            pygame.mixer.init(22050, -16, 1, 512)
            self._sound_ready = True
        except pygame.error:
            self._sound_ready = False  # no audio device: the game still runs
        if self._sound_ready:
            # Pre-generate the whole vocabulary now: synthesising a beep
            # mid-frame (up to ~7 ms for the longest) lands exactly where
            # the frame budget can least afford it. Startup absorbs the
            # ~53k samples once instead.
            for _name in BEEP_SPECS:
                self._beep(_name)

    def open_window(self, w: int, h: int, title: str) -> None:
        """The one crossing that creates the display. Scheme asks; Python obeys."""
        self._held.clear()  # a held key must not leak DAS into the new window
        self.screen = pygame.display.set_mode((int(w), int(h)))
        pygame.display.set_caption(str(title))
        self.clock = pygame.time.Clock()
        self._display_ready = True

    def _require_display(self) -> pygame.Surface:
        if not self._display_ready:
            raise RuntimeError(
                "host: the window is not open — call (open-window! w h title) first"
            )
        return self.screen

    # ------------------------------------------------------------------ #
    #  the clock and the event pump                                       #
    # ------------------------------------------------------------------ #

    def tick(self) -> int:
        """One frame: hold ~60 fps, answer the elapsed milliseconds.

        Also the frame boundary for the interpreter's step budget — the
        counter is reset here, once per frame, so ``FRAME_STEPS_BUDGET``
        reads as "steps one frame may spend" and the hang detector still
        detects hangs (see :func:`_reset_frame_budget`).
        """
        if self.clock is None:
            raise RuntimeError(
                "host: tick! before open-window! — the clock does not exist yet"
            )
        _reset_frame_budget()
        dt = self.clock.tick(60)
        # A hitch (GC, OS, a slow first frame) must not hand the conductor a
        # giant dt: gravity would leap rows and the repeat pump would land
        # a burst of moves in one frame — the player sees a skip. The clock
        # is capped at four frames' worth; the loop is already behind, and
        # catch-up beyond that reads as a stutter, not as time.
        dt = int(min(dt, 66))
        self._last_dt = float(dt)
        self._frames += 1
        return dt

    def poll_events(self) -> list:
        """The frame's events, as alists the Scheme side can fold over.

        Each event is ``((type: . kind) [key: …])`` — the keys are the host's
        keyword objects (so ``assq`` matches them), the kinds are symbols the
        conductor ``case``s on, and key names are strings the keymap matches.
        No events is the *Scheme* empty list, so ``(null? evs)`` is honest.

        This is also where held keys repeat: KEYDOWN starts a key's DAS
        countdown, KEYUP removes it, and every poll fires ``key-repeat``
        events for the keys that came due since the last frame — the same
        pump the reference edge runs. The pump is fed this frame's clamped
        dt, so repeats are exactly periodic in time no matter how the frame
        rate wobbles, and the game never tracks held state itself.
        """
        from shslisp.types import NIL

        events: list = []
        if self.max_frames is not None and self._frames >= self.max_frames:
            self._quit_seen = True  # the headless run's way to say "done"
        for raw in pygame.event.get():
            if raw.type == pygame.QUIT:
                self._quit_seen = True
                events.append([[K_TYPE, T_QUIT]])
            elif raw.type == pygame.KEYDOWN:
                name = KEY_NAMES.get(raw.key)
                if name is not None:
                    events.append([[K_TYPE, T_KEY_DOWN], [K_KEY, name]])
                    if not getattr(raw, "repeat", False):  # SDL's own repeat is not ours
                        self._held[raw.key] = REPEAT_DELAY_MS
            elif raw.type == pygame.KEYUP:
                name = KEY_NAMES.get(raw.key)
                if name is not None:
                    events.append([[K_TYPE, T_KEY_UP], [K_KEY, name]])
                self._held.pop(raw.key, None)
            elif raw.type == pygame.WINDOWFOCUSLOST:
                self._held.clear()  # alt-tab must not pump ghosts
        # The pump: every held key counts down by the wall time since the
        # last poll (clamped like tick's dt), not by the last tick's dt —
        # polling twice in a frame must not charge DAS twice. Each time a
        # key lands at zero it fires a repeat and re-arms. When both
        # horizontals are held, the most recently pressed one wins: two
        # live opposites would pump a jittering both-ways slide.
        now = pygame.time.get_ticks()
        if self._last_poll_ms is None:
            dt = self._last_dt
        else:
            dt = float(max(0, min(now - self._last_poll_ms, 66)))
        self._last_poll_ms = now
        horizontal = [k for k in self._held if KEY_NAMES.get(k) in ("left", "right")]
        loser = horizontal[0] if len(horizontal) > 1 else None
        for key, remaining in list(self._held.items()):
            remaining -= dt
            name = KEY_NAMES.get(key)
            while remaining <= 0 and name and key != loser:
                events.append([[K_TYPE, T_KEY_REPEAT], [K_KEY, name]])
                remaining += REPEAT_INTERVAL_MS
            if key == loser:
                while remaining <= 0:
                    remaining += REPEAT_INTERVAL_MS
            self._held[key] = remaining
        if self.play_script and self._frames % 12 == 0:
            # The bot taps a key from the whole vocabulary, cycling — enough
            # to steer, rotate, drop, and hold its way around.
            keys = ["left", "x", "right", "down", "space", "c", "z", "space"]
            name = keys[(self._frames // 12) % len(keys)]
            code = KEY_CODES.get(name, pygame.K_SPACE)
            pygame.event.post(pygame.event.Event(pygame.KEYDOWN, key=code))
            pygame.event.post(pygame.event.Event(pygame.KEYUP, key=code))
        return events if events else NIL

    def quit_seen(self) -> bool:
        return self._quit_seen

    def boot_config(self) -> list:
        """The CLI as the alist Scheme boots from.

        ``((mode . "sprint") (level . 5) (seed . 7) (ai . #t)
        (autostart . #t) (locale . "mn"))`` — only the flags the run
        actually carried, so the Scheme side can ``assq`` its way through
        and treat an absent key as "not asked for".

        Each entry is a true dotted pair and the alist is one flat proper
        list — the same shape the fake host's ``*host-boot-config*``
        spells by hand. (The old build wrote ``make_list([p, out])``,
        which makes the two-element list ``(p out)``, not ``(cons p out)``:
        a second flag buried the first, so ``--mode`` next to
        ``--autostart`` was silently dropped and the AI never enabled.)
        """
        from shslisp.types import NIL, Pair, Symbol, make_list

        def pair(key, value):
            return Pair(Symbol(key), value)

        out = NIL
        pairs = []
        if self.mode is not None:
            pairs.append(pair("mode", self.mode))
        if self.level is not None:
            pairs.append(pair("level", int(self.level)))
        if self.seed is not None:
            pairs.append(pair("seed", int(self.seed)))
        if self.ai:
            pairs.append(pair("ai", True))
        if self.director:
            pairs.append(pair("director", True))
        if self.duel is not None:
            pairs.append(pair("duel", self.duel))
        if self.no_lookahead:
            pairs.append(pair("lookahead", False))
        if self.autostart:
            pairs.append(pair("autostart", True))
        if self.locale is not None:
            pairs.append(pair("locale", self.locale))
        # One flat proper list, first flag first — an alist assq can walk.
        return make_list(pairs) if pairs else NIL

    # ------------------------------------------------------------------ #
    #  the profile: the game's memory                                     #
    # ------------------------------------------------------------------ #

    def read_profile(self) -> list:
        """The saved profile document, as an alist the Scheme side owns.

        A missing file is a first boot: the Scheme empty list, quietly.
        A corrupt or foreign file is also an empty list — but with a
        console note, because a player whose progress vanished deserves
        to know it happened. The bytes are all this side owns: validity
        (the version check, the shape) is the Scheme side's guard.
        """
        import json

        from shslisp.types import NIL

        try:
            text = self.profile_path.read_text(encoding="utf-8")
        except FileNotFoundError:
            return NIL
        except OSError as exc:
            print(f"profile: unreadable ({exc}); starting fresh", flush=True)
            return NIL
        try:
            doc = json.loads(text)
        except (ValueError, UnicodeDecodeError):
            print(f"profile: corrupt ({self.profile_path}); starting fresh",
                  flush=True)
            return NIL
        if not isinstance(doc, dict):
            print(f"profile: not a document ({self.profile_path}); "
                  "starting fresh", flush=True)
            return NIL
        try:
            return _doc_to_scheme(doc)
        except (ValueError, TypeError, RecursionError) as exc:
            print(f"profile: unreadable values ({exc}); starting fresh",
                  flush=True)
            return NIL

    def write_profile(self, doc) -> bool:
        """Persist the document: JSON, atomically, or a note and no harm.

        Atomicity is the whole point of the tmp-then-rename dance: the
        game can die mid-write and the file on disk is either the old
        document or the new one, never half of each. A document this
        side cannot spell (a non-alist, an exotic value) is refused —
        the Scheme side's meaning is not this side's to guess at.
        """
        import json

        try:
            payload = _doc_to_python(doc)
        except (ValueError, TypeError, RecursionError) as exc:
            print(f"profile: not saved ({exc})", flush=True)
            return False
        try:
            self.profile_path.parent.mkdir(parents=True, exist_ok=True)
            # A per-write temp name: a fixed ".tmp" suffix collides when
            # two processes save at once and orphans on a crash.
            import tempfile

            fd, tmp = tempfile.mkstemp(
                dir=self.profile_path.parent, suffix=".tmp")
            try:
                with os.fdopen(fd, "w", encoding="utf-8") as handle:
                    json.dump(payload, handle, indent=2, sort_keys=True)
                    handle.write("\n")
            except BaseException:
                try:
                    os.unlink(tmp)
                except OSError:
                    pass
                raise
            os.replace(tmp, self.profile_path)
            return True
        except OSError as exc:
            print(f"profile: not saved ({exc})", flush=True)
            return False

    # ------------------------------------------------------------------ #
    #  the painter                                                        #
    # ------------------------------------------------------------------ #

    def clear_screen(self, rgb) -> None:
        self._require_display().fill(tuple(int(c) for c in rgb))

    def draw_rect(self, x, y, w, h, rgb) -> None:
        pygame.draw.rect(
            self._require_display(),
            tuple(int(c) for c in rgb),
            pygame.Rect(int(x), int(y), int(w), int(h)),
        )

    def draw_rects(self, flat, dx=0, dy=0) -> None:
        """A batch of rectangles, one seam crossing for all of them.

        ``flat`` is one proper list of numbers — (x y w h r g b) per
        rectangle, flattened. The board is the hot path that earned this
        primitive: measured, 200 settled cells cost ~27ms as 200
        ``draw-rect!`` crossings (the crossing overhead, not the paint —
        pygame itself draws the 200 in under a millisecond), and a
        two-board duel at that rate is an 18fps worst case. Batched, the
        interpreter builds one list and crosses once; the paint loop
        below is plain Python. A malformed list (a length that is not a
        multiple of 7, a non-number) kills the batch, not the frame.

        The optional ``dx``/``dy`` shift every rectangle — the shake, a
        whole-board thud offset, rides the crossing it already pays for
        instead of forcing the script side to rebuild the cached list
        per shake step.
        """
        surface = self._require_display()
        from shslisp.types import NIL
        if flat is NIL or flat is None:
            return  # an empty board crosses as the empty list
        try:
            values = [int(v) for v in flat]
        except TypeError:
            if not self._malformed_warned:
                self._malformed_warned = True
                print("host: draw-rects! batch dropped (non-number value)",
                      file=sys.stderr, flush=True)
            return
        if len(values) % 7 != 0:
            if not self._malformed_warned:
                self._malformed_warned = True
                print("host: draw-rects! batch dropped "
                      f"(length {len(values)} is not a multiple of 7)",
                      file=sys.stderr, flush=True)
            return
        for i in range(0, len(values), 7):
            x, y, w, h, r, g, b = values[i:i + 7]
            pygame.draw.rect(surface, (r, g, b),
                             pygame.Rect(x + int(dx), y + int(dy), w, h))

    def draw_frame(self, x, y, w, h, rgb) -> None:
        pygame.draw.rect(
            self._require_display(),
            tuple(int(c) for c in rgb),
            pygame.Rect(int(x), int(y), int(w), int(h)),
            width=2,
        )

    def _font(self, size: int) -> pygame.font.Font:
        """One Font per size, built once — never per call."""
        size = int(size)
        font = self._fonts.get(size)
        if font is None:
            try:
                font = pygame.font.Font(str(FONT_PATH), size)
            except (pygame.error, FileNotFoundError, OSError):
                if not self._font_fallback_warned:
                    self._font_fallback_warned = True
                    print("host: bundled font unavailable — falling back "
                          "to the built-in font (Mongolian glyphs may "
                          "render blank)", file=sys.stderr, flush=True)
                font = pygame.font.Font(None, size)
            # Missing-glyph insurance: a translation the bundled font
            # cannot draw falls through to the built-in font instead of
            # rendering a blank box. Older pygame without set_fallback
            # simply loses the safety net.
            try:
                font.set_fallback([pygame.font.Font(None, size)])
            except AttributeError:
                pass
            self._fonts[size] = font
        return font

    def draw_text(self, x, y, s, size, rgb) -> None:
        color = tuple(int(c) for c in rgb)
        key = (str(s), int(size), color)
        surface = self._text_cache.get(key)
        if surface is None:
            if len(self._text_cache) > 256:
                # Evict the oldest half (insertion order) — clearing all
                # would throw the hot HUD labels out with the ticker's
                # aged-out numbers and re-render everything next frame.
                for old in list(self._text_cache)[:128]:
                    del self._text_cache[old]
            surface = self._font(size).render(
                str(s), True, color)
            self._text_cache[key] = surface
        self._require_display().blit(surface, (int(x), int(y)))

    def text_width(self, s, size) -> int:
        return self._font(size).size(str(s))[0]

    def present(self) -> None:
        self._require_display()
        pygame.display.flip()

    def tint(self, rgb) -> None:
        """One additive veil over the whole window — a flash that brightens.

        The conductor decides *when*; this is only the paint. An additive
        fill, so the palette underneath stays readable through the veil.
        """
        self._require_display().fill(
            tuple(min(255, int(c)) for c in rgb), special_flags=pygame.BLEND_RGB_ADD
        )

    # ------------------------------------------------------------------ #
    #  input state and the speaker                                        #
    # ------------------------------------------------------------------ #

    def _beep(self, name: str) -> pygame.mixer.Sound:
        if name in self._sounds:
            return self._sounds[name]
        import array
        import math

        freq, seconds, volume = BEEP_SPECS[name]
        rate = 22050
        n = int(rate * seconds)
        samples = array.array("h")
        for i in range(n):
            t = i / rate
            # A soft square: the fundamental with a little 3rd harmonic, so it
            # reads as a blip rather than a buzzer; the decay keeps the tail
            # from clicking.
            wave = math.sin(2 * math.pi * freq * t)
            wave += 0.3 * math.sin(2 * math.pi * 3 * freq * t)
            envelope = 1.0 - (i / n)
            samples.append(int(32767 * volume * 0.5 * envelope * wave / 1.3))
        sound = pygame.mixer.Sound(samples.tobytes())
        self._sounds[name] = sound
        return sound

    def sfx(self, name) -> None:
        name = str(name)
        if name not in BEEP_SPECS:
            if name not in self._sfx_warned:
                self._sfx_warned.add(name)
                print(f"host: unknown sfx {name!r} (dropped)",
                      file=sys.stderr, flush=True)
            return
        if not self._sound_ready:
            return
        self._beep(name).play()

    def quit(self) -> None:
        self._quit_seen = True



    # ------------------------------------------------------------------ #
    #  the seam: the whole crossing, in one declared list                 #
    # ------------------------------------------------------------------ #

    def primitives(self) -> list:
        """The vocabulary this host publishes, as (name, callable) pairs."""
        return [
            ("open-window!", self.open_window),
            ("clear-screen!", self.clear_screen),
            ("draw-rect!", self.draw_rect),
            ("draw-rects!", self.draw_rects),
            ("draw-frame!", self.draw_frame),
            ("draw-text!", self.draw_text),
            ("text-width", self.text_width),
            ("present!", self.present),
            ("tint!", self.tint),
            ("tick!", self.tick),
            ("poll-events!", self.poll_events),
            ("quit-requested?", self.quit_seen),
            ("boot-config", self.boot_config),
            ("read-profile", self.read_profile),
            ("write-profile!", self.write_profile),
            ("sfx!", self.sfx),
            ("quit!", self.quit),
            ("host-best-placement", host_best_placement),
        ]


# --------------------------------------------------------------------------- #
#  wiring                                                                      #
# --------------------------------------------------------------------------- #

SCHEME_DIR = Path(__file__).resolve().parent.parent / "scheme"


def make_game_env(host: PygameHost):
    """The environment the game runs in: DSL profile + this host's primitives.

    Process-wide side effect: sets ``shslisp.evaluator.STEPS_BUDGET``
    (a module global shared by every env in the process) — embedders
    running several envs in one process should snapshot and restore it,
    as ``tests/test_scheme.py``'s fixture does.
    """
    # The step budget is a PER-FRAME hang detector: `tick!` resets the root
    # evaluation's counter once per frame (see `_reset_frame_budget`), so
    # the ceiling here bounds one frame — an honest painted frame costs a
    # few thousand steps, an AI frame a few tens of thousands — and a
    # runaway loop in a frame dies with a LispBudgetError instead of
    # hanging the game. It is not a session-length bound; a session is
    # millions of honest steps spread across millions of fresh counts.
    shslisp.evaluator.STEPS_BUDGET = FRAME_STEPS_BUDGET
    env = make_env(search_paths=[SCHEME_DIR])
    _check_frame_budget_reset(env)
    install_primitives(env, host.primitives(), source="host/pygame_host.py")
    return env


def install(env, *, headless: bool = True, **host_kwargs):
    """Plugin entry point for `shs --plugin host.pygame_host:install`.

    Like :func:`make_game_env`, this sets the process-wide
    ``shslisp.evaluator.STEPS_BUDGET`` and eagerly initialises pygame
    (and the mixer) — a plugin load is a game-process load, not a
    library import.
    """
    shslisp.evaluator.STEPS_BUDGET = FRAME_STEPS_BUDGET
    _check_frame_budget_reset(env)
    loader = getattr(env, "loader", None)
    add_paths = getattr(loader, "add_search_paths", None) if loader is not None else None
    if callable(add_paths):
        add_paths([SCHEME_DIR])
    elif loader is not None and hasattr(loader, "search_paths"):
        if SCHEME_DIR not in loader.search_paths:
            loader.search_paths.append(SCHEME_DIR)
    host = PygameHost(headless=headless, **host_kwargs)
    install_primitives(env, host.primitives(), source="host/pygame_host.py")
    return env


def profile_scheme(source: str, env=None, *, top: int = 20) -> dict:
    """Profile a Scheme expression using `shslisp.evaluator.measure_calls`.

    Caveat: ``counts`` are cumulative, but ``steps`` only describes the
    work since the last ``tick!`` — profiling code that calls ``tick!``
    zeroes the step counter mid-measurement (the per-frame reset). A
    fresh env (no ``env`` argument) also has no host primitives
    installed, so frame-shaped code needs a game env passed in.
    """
    from shslisp import run as _run
    from shslisp.evaluator import measure_calls

    target_env = env if env is not None else make_env(search_paths=[SCHEME_DIR])
    result, steps, counts = measure_calls(lambda: _run(source, env=target_env))
    sorted_counts = dict(
        sorted(counts.items(), key=lambda kv: kv[1], reverse=True)[:top]
    )
    return {"result": result, "steps": steps, "counts": sorted_counts}


def main(argv: list[str] | None = None) -> int:
    """Run the game: build the env, load ``scheme/main.scm``, let Scheme drive."""
    parser = argparse.ArgumentParser(
        prog="python -m host",
        description="Scheme Tetris — the pygame edge. The game itself is Scheme.",
    )
    parser.add_argument("--headless", action="store_true",
                        help="SDL's dummy drivers: no window, no audio device")
    parser.add_argument("--autostart", action="store_true",
                        help="skip the title screen; boot straight into a match")
    parser.add_argument("--play", action="store_true",
                        help="the scripted bot types at the keymap (smoke runs)")
    parser.add_argument("--frames", type=int, default=None, metavar="N",
                        help="quit after N frames — the headless run's cap")
    parser.add_argument("--mode", default=None, metavar="MODE",
                        help="start this mode: marathon, sprint, ultra, "
                             "cheese, survival, zen")
    parser.add_argument("--level", type=int, default=None, metavar="N",
                        help="the starting level")
    parser.add_argument("--seed", type=int, default=None, metavar="N",
                        help="the first match's bag seed: a steerable, "
                             "replayable match — later matches deal fresh")
    parser.add_argument("--locale", default=None, metavar="LOCALE",
                        help="the session's language (e.g. en, mn)")
    parser.add_argument("--profile", default=None, metavar="PATH",
                        help="the profile file (default: the platform "
                             "config dir's scheme-tetris/profile.json)")
    parser.add_argument("--ai", action="store_true",
                        help="the one-ply planner plays")
    parser.add_argument("--no-lookahead", action="store_true",
                        help="the AI skips the next-piece lookahead and "
                             "plans the current piece only")
    parser.add_argument("--director", action="store_true",
                        help="the director paces the match to hold the stack "
                             "in its pressure band")
    parser.add_argument("--duel", default=None, metavar="PERSONA", nargs="?",
                        const="wall",
                        help="boot straight into a duel against this persona "
                             "(default: wall)")
    args = parser.parse_args(argv)

    host = PygameHost(headless=args.headless, max_frames=args.frames,
                      autostart=args.autostart, play_script=args.play,
                      mode=args.mode, level=args.level, seed=args.seed,
                      ai=args.ai, director=args.director, locale=args.locale,
                      duel=args.duel, no_lookahead=args.no_lookahead,
                      profile_path=args.profile)
    env = make_game_env(host)
    from shslisp import load_lisp
    from shslisp.errors import LispError

    try:
        load_lisp(env, SCHEME_DIR / "main.scm")
    except SystemExit as exc:
        # The game asked to leave: propagate its status ((exit 3) is 3,
        # (exit #f) is 1, a bare leave is 0) instead of masking it as a
        # clean 0 for whatever launched us.
        code = exc.code
        return code if isinstance(code, int) else (0 if code is None else 1)
    except LispError as exc:
        print(exc.format_traceback(), file=sys.stderr)
        return 1
    finally:
        pygame.quit()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
