"""One linearisation pulse of a TETRA radio, recognised by its own shape.

A radio that is switched on but not talking keeps its transmitter tuned with a short unmodulated burst (ETSI
EN 300 392-2, 9.4.4.2.2 and 23.4.5). It carries no training word, so phy.py cannot recognise it, and at about 2 ms it is
shorter than anything detect.py proposes. On air it is one pure tone, an eighth of the symbol rate (2,250 Hz) below the
channel's centre, about 1.9 ms long at half amplitude, on one channel at a time.

Every pulse is judged alone: level, length, one clean tone, the right place in the channel, and quiet channels beside
it. That place is only known once the receiver's frequency is (autocal.py), so without a correction no pulse is
reported. A pulse says that a TETRA transmitter is switched on nearby. It says nothing about who, how far or whether it
moves, and it is kept apart from a recognised training word: a bar on the meters, never a sound.
"""
import numpy as np

import examine

TONE_HZ = -2250.0               # constant phase step of -45 degrees per symbol at 18,000 symbols/s
TONE_TOL_HZ = 500.0             # 1.3 ppm at 382.5 MHz: the correction's error, the radio's own and Doppler
MIN_DB = 15.0                   # over the channel's quiet level
WIDTH_MS = (1.6, 2.7)           # at half amplitude
MIN_PURITY = 0.80               # share of the burst's energy in the one tone
COLUMNS_S = (0.0012, 0.0040)    # length on the power grid, 6 dB under the peak
SIDE_DB = 10.0                  # it must fall this far just before and just after
MAX_OTHERS = 2                  # channels elsewhere within 12 dB at the same moment; interference lights up many
MAX_CHECKS = 6                  # per window, strongest first
PAD_S = 0.003


def floors(power, own):
    """Quiet level per channel, at most twice the middle of its neighbours': a busy channel has no quiet of its own."""
    wide = np.pad(own, 12, mode="reflect")
    near = np.lib.stride_tricks.sliding_window_view(wide, 25)
    return np.minimum(own, 2.0 * np.median(np.delete(near, 12, axis=1), axis=1))


def candidates(ch, own=None, min_db=MIN_DB):
    """(row, start_s, stop_s, level_db) of short, lone peaks on the power grid, strongest first."""
    p = ch.power
    rows, cols = p.shape
    if cols < 12 or rows < 30:
        return []
    level = p / floors(p, ch.noise_floor())[:, None]
    found = []
    side, near_top = 10 ** (-SIDE_DB / 10), 10 ** (-12 / 10)
    at_r, at_k = np.nonzero(level[:, 4:-4] >= 10 ** (min_db / 10))
    at_k = at_k + 4
    top = level[at_r, at_k]
    # A lone peak: higher than the columns beside it and than both neighbouring channels at that moment.
    lone = ((top >= level[at_r, at_k - 1]) & (top > level[at_r, at_k + 1])
            & (top >= level[np.maximum(at_r - 1, 0), at_k]) & (top >= level[np.minimum(at_r + 1, rows - 1), at_k]))
    for r, k in zip(at_r[lone], at_k[lone]):
        t = k * ch.frame_s
        if own is not None and not own[0] <= t < own[1]:
            continue
        top = level[r, k]
        a = b = int(k)
        while a > 0 and level[r, a - 1] >= top / 4:
            a -= 1
        while b < cols - 1 and level[r, b + 1] >= top / 4:
            b += 1
        if not COLUMNS_S[0] <= (b - a + 1) * ch.frame_s <= COLUMNS_S[1] or a < 3 or b > cols - 4:
            continue
        if max(level[r, a - 3], level[r, b + 3]) > top * side:
            continue
        column = level[:, max(0, k - 1):k + 2].max(axis=1)
        lo, hi = max(0, r - 2), min(rows, r + 3)
        if column[lo:hi].max() > top:
            continue
        if np.count_nonzero(column > top * near_top) - np.count_nonzero(column[lo:hi] > top * near_top) > MAX_OTHERS:
            continue
        found.append((int(r), a * ch.frame_s, (b + 1) * ch.frame_s, float(10 * np.log10(top))))
    return sorted(found, key=lambda c: -c[3])


def measure(bb, fs):
    """(length in ms at half amplitude, tone in Hz, share of energy in the tone) of the strongest burst in bb."""
    taps = max(1, int(round(0.0002 * fs)))
    power = np.convolve(np.abs(bb) ** 2, np.ones(taps) / taps, "same")
    on = np.flatnonzero(power >= power.max() / 4)
    n = int(on[-1] - on[0] + 1)
    z = bb[on[0] + n // 8:on[-1] + 1 - n // 8]
    if len(z) < 40:
        return None
    size = 4096
    spectrum = np.abs(np.fft.fft(z * np.hanning(len(z)), size)) ** 2
    k, half = int(spectrum.argmax()), max(2, int(size * 2.2 / len(z)))
    total = float(spectrum.sum())
    if not np.isfinite(total) or total <= 0:
        return None
    share = float(spectrum[np.arange(k - half, k + half + 1) % size].sum()) / total
    return n / fs * 1e3, float(np.fft.fftfreq(size, 1 / fs)[k]), share


def find(iq, ch, fs, centre_hz, residual_hz=0.0, own=None, max_checks=MAX_CHECKS):
    """The pulses in one window: a list of dicts with channel, time, level and the measured shape.

    `residual_hz` is how far signals sit from where the session's correction puts them (autocal's own estimate)."""
    found = []
    pair = getattr(iq, "is_stick_pair", False)
    for row, start, stop, level in candidates(ch, own)[:max_checks]:
        f_hz = float(ch.channel_hz[row])
        target = f_hz + ch.cal_offset_hz(f_hz)
        channel = int(ch.tetra_ch[row])
        source, rate, centre = (iq.source({"tetra_channel": channel, "frequency_hz": f_hz, "tuning_hz": target}) if pair
                                else (iq, fs, centre_hz))
        lo, hi = max(0, int((start - PAD_S) * rate)), min(len(source), int((stop + PAD_S) * rate))
        tune = getattr(source, "tune", None) or examine.tune
        bb, out = tune(source[lo:hi], rate, centre, target)
        shape = measure(bb, out)
        if shape is None:
            continue
        width, tone, purity = shape
        if (WIDTH_MS[0] <= width <= WIDTH_MS[1] and purity >= MIN_PURITY
                and abs(tone - TONE_HZ - residual_hz) <= TONE_TOL_HZ):
            found.append({"tetra_channel": channel, "frequency_hz": f_hz, "start_s": float(start), "stop_s": float(stop),
                          "level_db": round(level, 1), "width_ms": round(width, 3), "tone_hz": round(tone, 1),
                          "purity": round(purity, 3)})
    return found
