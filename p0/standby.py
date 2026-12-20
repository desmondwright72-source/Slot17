"""Idle radios, followed one by one.

A TETRA radio that is switched on but not talking sends a linearisation pulse (pulse.py) on its cell's channel, and it
comes back on the 4.08 s rhythm of the cell's frame structure: 288 time slots. On the drive of 19 December 2026 the
1,185 pulses of 1.10.0 formed 171 runs of two or more on one channel, a whole number of periods apart to within a few
milliseconds; a radio skips periods often (of the pulses with room, 47 % had a partner exactly one period later). A run
like that is one radio: a train. Two radios on one channel keep their own place in the rhythm and are two trains.

This module keeps the trains of one session, on the session's own sample clock (seconds from its first sample): which
radio a pulse belongs to, how many radios each channel has, how long a radio has been heard, whether it is getting
louder, and when its next pulse is due, so that pulse.follow can look for exactly that one at that moment. Louder is
not closer: a radio sets its power by its own distance to its mast.
"""
from collections import deque

PERIOD_S = 4.08                 # 288 slots of 85/6 ms
MAX_SKIP = 3                    # a radio may skip two pulses and still be the same train
MATCH_S = 0.0025                # how far from the rhythm a pulse may lie and still belong to a train (k periods on)
SAME_S = 0.004                  # one pulse reported twice
TONE_HZ = 300.0                 # its tone within this of the train's last: the radio's own frequency hardly moves in 12 s
FORGET_S = MAX_SKIP * PERIOD_S + 0.6
TREND_DB = 6.0                  # rising or falling: this far from the quietest or loudest of the last TREND_S
TREND_S = 30.0
TREND_MIN = 3                   # pulses within TREND_S needed to say anything about the trend


class Train:
    __slots__ = ("id", "channel", "first_s", "last_s", "tone_hz", "pulses", "followed", "levels", "peak_db")

    def __init__(self, ident, channel, at_s, tone_hz):
        self.id, self.channel, self.first_s, self.last_s, self.tone_hz = ident, channel, at_s, at_s, tone_hz
        self.pulses = self.followed = 0
        self.levels = deque()
        self.peak_db = None

    def take(self, at_s, level_db, tone_hz, followed):
        self.last_s = max(self.last_s, at_s)
        if tone_hz is not None:
            self.tone_hz = tone_hz
        self.pulses += 1
        self.followed += bool(followed)
        if level_db is not None:
            self.levels.append((at_s, float(level_db)))
            self.peak_db = level_db if self.peak_db is None else max(self.peak_db, level_db)
        while self.levels and at_s - self.levels[0][0] > TREND_S:
            self.levels.popleft()

    def trend(self):
        """'rising', 'falling' or 'steady' from the last TREND_S, or None with too few pulses to tell."""
        if len(self.levels) < TREND_MIN:
            return None
        values = [db for _, db in self.levels]
        newest = values[-1]
        if newest - min(values) >= TREND_DB and newest >= max(values) - 1.0:
            return "rising"
        if max(values) - newest >= TREND_DB and newest <= min(values) + 1.0:
            return "falling"
        return "steady"


def _offset(train, at_s):
    """(periods on, distance from the rhythm in seconds) of `at_s` after the train's last pulse."""
    dt = at_s - train.last_s
    k = round(dt / PERIOD_S)
    return k, abs(dt - k * PERIOD_S)


class Tracker:
    def __init__(self):
        self.trains = []
        self.next_id = 1

    def forget(self, now_s):
        self.trains = [t for t in self.trains if now_s - t.last_s <= FORGET_S]

    def add(self, channel, at_s, level_db, tone_hz=None, followed=False):
        """The train this pulse belongs to (a new one if none), after counting it in. `at_s` is the pulse's middle on
        the session's sample clock."""
        self.forget(at_s)
        best = None
        for t in self.trains:
            if t.channel != channel:
                continue
            if abs(at_s - t.last_s) < SAME_S:
                return t                                  # the same pulse again
            k, off = _offset(t, at_s)
            if not 1 <= k <= MAX_SKIP or off > MATCH_S:
                continue
            if tone_hz is not None and t.tone_hz is not None and abs(tone_hz - t.tone_hz) > TONE_HZ:
                continue
            if best is None or off < best[0]:
                best = (off, t)
        if best is None:
            train = Train(self.next_id, channel, at_s, tone_hz)
            self.next_id += 1
            self.trains.append(train)
        else:
            train = best[1]
        train.take(at_s, level_db, tone_hz, followed)
        return train

    def due(self, start_s, stop_s):
        """[(train, at_s)]: the pulses trains are due to send from `start_s` up to `stop_s`."""
        out = []
        for t in self.trains:
            for k in range(1, MAX_SKIP + 1):
                at = t.last_s + k * PERIOD_S
                if start_s <= at < stop_s:
                    out.append((t, at))
                    break
        return out

    def radios(self, channel):
        """Idle radios on the channel: rhythms heard at least twice, or one while only single pulses are live. 41 %
        of the pulses of 19 December (480 of 1,156) never repeated; counting each as a radio told of radios that were not there."""
        live = [t for t in self.trains if t.channel == channel]
        return max(sum(1 for t in live if t.pulses >= 2), 1 if live else 0)

    def describe(self, train, at_s):
        """The fields a pulse event carries about its radio."""
        return {"train": train.id, "train_pulses": train.pulses, "train_s": round(at_s - train.first_s, 2),
                "train_peak_db": None if train.peak_db is None else round(train.peak_db, 1),
                "trend": train.trend(), "radios": self.radios(train.channel)}
