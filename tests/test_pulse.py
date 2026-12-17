"""Idle radios' pulses, the receiver's own clock line, and bursts the threshold alone misses."""
from pathlib import Path
import sys
from types import SimpleNamespace
import unittest

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "p0"))
import channelize    # noqa: E402
import confirmation  # noqa: E402
import detect        # noqa: E402
import phy           # noqa: E402
import pipeline      # noqa: E402
import pulse         # noqa: E402

FS, CENTRE = 6_000_000, 382.5e6


def noise(seconds=0.25, seed=3):
    rng = np.random.default_rng(seed)
    n = int(seconds * FS)
    return (rng.standard_normal(n) + 1j * rng.standard_normal(n)).astype(np.complex64) * 20


def add_tone(iq, channel, at_s, length_s, offset_hz, amplitude):
    f = 380e6 + channel * 25_000.0 + 12_500.0 + offset_hz - CENTRE
    a, n = int(at_s * FS), int(length_s * FS)
    t = np.arange(a, a + n) / FS
    edge = int(0.0003 * FS)
    shape = np.ones(n)
    shape[:edge] = np.sin(np.linspace(0, np.pi / 2, edge)) ** 2
    shape[-edge:] = shape[:edge][::-1]
    iq[a:a + n] += (amplitude * shape * np.exp(2j * np.pi * f * t)).astype(np.complex64)


def grid(iq):
    before = channelize._SESSION_PPM
    channelize.use_calibration(0.0)
    try:
        return channelize.channelise(iq, float(FS), CENTRE)
    finally:
        channelize._SESSION_PPM = before


class PulseTests(unittest.TestCase):
    def find(self, *tones, residual=0.0):
        iq = noise()
        for tone in tones:
            add_tone(iq, *tone)
        return pulse.find(iq, grid(iq), FS, CENTRE, residual)

    def row(self):
        iq = noise(0.05)
        return int(grid(iq).tetra_ch[100])

    def test_a_pulse_is_found_on_its_channel(self):
        ch = self.row()
        found = self.find((ch, 0.1, 0.0022, -2250.0, 12.0))
        self.assertEqual([p["tetra_channel"] for p in found], [ch])
        self.assertAlmostEqual(found[0]["start_s"], 0.1, delta=0.003)

    def test_the_wrong_length_place_or_number_of_channels_is_refused(self):
        ch = self.row()
        self.assertEqual(self.find((ch, 0.1, 0.0060, -2250.0, 12.0)), [])
        self.assertEqual(self.find((ch, 0.1, 0.0022, 2250.0, 12.0)), [])
        self.assertEqual(self.find(*[(ch + k, 0.1, 0.0022, -2250.0, 12.0) for k in range(-40, 41, 8)]), [])

    def test_the_session_s_own_offset_is_allowed_for(self):
        ch = self.row()
        self.assertEqual(self.find((ch, 0.1, 0.0022, -3250.0, 12.0)), [])
        self.assertEqual(len(self.find((ch, 0.1, 0.0022, -3250.0, 12.0), residual=-1000.0)), 1)

    def test_nothing_is_reported_before_the_frequency_is_known(self):
        self.assertIsNone(pipeline.known_residual_hz(SimpleNamespace()))
        self.assertIsNone(pipeline.known_residual_hz(SimpleNamespace(correction_source="none")))
        self.assertEqual(pipeline.known_residual_hz(SimpleNamespace(correction_source="learned")), 0.0)
        learner = SimpleNamespace(estimate=lambda: {"residual_hz": -420.0})
        self.assertEqual(pipeline.known_residual_hz(SimpleNamespace(autocal=learner)), -420.0)

    def test_a_match_far_off_its_channel_is_refused(self):
        hit = {"matched_burst": {"residual_offset_hz": 3800.0}}
        self.assertTrue(pipeline.off_channel(hit, 0.0))
        self.assertFalse(pipeline.off_channel(hit, None))
        self.assertFalse(pipeline.off_channel({"matched_burst": {"residual_offset_hz": -300.0}}, 0.0))


class OwnershipTests(unittest.TestCase):
    def test_a_proposal_counts_once_and_only_in_the_window_its_burst_starts_in(self):
        ctx = SimpleNamespace(own_s=(0.0015, 0.2515))

        def hit(start, proposed=True):
            return {"tetra_channel": 7, "proposed": proposed, "matched_burst": {"start_s": start}}
        self.assertFalse(pipeline.owned_match(hit(0.253), ctx, 0.0))     # the next window's
        self.assertTrue(pipeline.owned_match(hit(0.251, False), ctx, 0.0))
        self.assertFalse(pipeline.owned_match(hit(0.002), ctx, 0.25))    # that same burst again
        self.assertTrue(pipeline.owned_match(hit(0.060), ctx, 0.25))


class ClockLineTests(unittest.TestCase):
    def test_the_line_leaves_its_two_channels_as_quiet_as_the_rest(self):
        iq = noise()
        clean = grid(iq).noise_floor()
        t = np.arange(len(iq)) / FS
        ch = grid(iq + (3.0 * np.exp(2j * np.pi * (channelize.SPUR_LINE_HZ - CENTRE) * t)).astype(np.complex64))
        self.assertLess(10 * np.log10((ch.noise_floor() / clean).max()), 3.0)


class SecondLookTests(unittest.TestCase):
    def test_lengths_tried_for_a_burst_cut_short(self):
        fs, bb = 72_000, np.ones(2_000, np.complex64) * 0.01
        bb[800:1100] = 1.0
        tried = phy.second_look(bb, fs, [(800, 1100)])
        self.assertIn((800, 800 + int(5.8e-3 * fs)), tried)
        self.assertLessEqual(len(tried), phy.RETRY_MAX)
        self.assertEqual(phy.second_look(bb, fs, [(100, 400)]), [])

    def test_proposals_find_a_long_weak_stretch_and_stay_few(self):
        rng = np.random.default_rng(1)
        power = rng.gamma(10, 0.1, (60, 250))
        power[30, 100:106] += np.array([3.0, 3.0, 0.2, 3.0, 3.0, 3.0])
        ch = SimpleNamespace(power=power, frame_s=0.001, noise_floor=lambda: np.percentile(power, 25, axis=1))
        found = detect.proposals(ch)
        self.assertEqual(found[0][0], 30)
        self.assertLessEqual(len(found), detect.PROPOSE)

    def test_the_strongest_burst_is_always_examined(self):
        starts = [0.01 * k for k in range(1, 20)]
        hit = {"burst_intervals_s": [[s, s + 0.006] for s in starts],
               "burst_peaks_db": [30.0 if k == 10 else 10.0 for k in range(19)]}
        self.assertEqual(max(confirmation.peaks(hit).items(), key=lambda x: x[1])[0], starts[10])
        pairs = confirmation.burst_pairs(hit)
        self.assertIn(starts[10], [a for a, _ in pairs])


if __name__ == "__main__":
    unittest.main()
