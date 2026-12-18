"""Build Arcveil's original stereo UI sounds offline (Python 3, NumPy and SciPy).

Run from the repository root after editing the score. Only the resulting PCM
files ship. All instruments and room responses are generated here, without
recordings, network access or dependencies in the app's build process.
"""

import math
from pathlib import Path

import numpy as np
from scipy import signal
from scipy.io.wavfile import write

RATE = 48_000
DEST = Path(__file__).resolve().parents[1] / "GameStream/Resources/MenuAudio"
TABS = ("home", "library", "search", "stats", "settings")
LENGTH = {
    "opening": 1.70,
    "change": 0.805,
    "connecting": 0.695,
    "panel": 0.275,
    "back": 0.25,
    "home": 0.365,
    "library": 0.345,
    "search": 0.39,
    "stats": 0.355,
    "settings": 0.32,
}
TAU = math.tau


def hz(note):
    return 440 * 2 ** ((note - 69) / 12)


def time(length):
    return np.arange(round(length * RATE)) / RATE


def band(x, lo, hi):
    sos = signal.butter(2, (lo, hi), btype="bandpass", output="sos", fs=RATE)
    return signal.sosfilt(sos, x, axis=0)


def edge(t, duration):
    return np.sin(np.minimum(t / duration, 1) * np.pi / 2) ** 2


class Take:
    def __init__(self, cue, seed):
        self.cue = cue
        self.rng = np.random.default_rng(seed)
        self.mix = np.zeros((round(LENGTH[cue] * RATE), 2))

    def add(self, at, wave, gain, pan=0):
        start = round(at * RATE)
        n = min(len(wave), len(self.mix) - start)
        if n <= 0:
            return
        angle = (np.asarray(pan) + 1) * np.pi / 4
        stereo = np.stack([np.cos(angle), np.sin(angle)], axis=-1)
        self.mix[start : start + n] += (wave[:, None] * stereo)[:n] * gain

    def noise(self, t, low, high):
        y = band(self.rng.standard_normal(len(t)), low, high)
        return y / max(np.std(y), 1e-6)

    def air(self, at, length, gain, lo, hi, pan=0, peak=0.4):
        # A moving spectral focus and a separate thin edge give the sweep depth.
        t = time(length)
        u = t / length
        env = np.sin(np.interp(u, [0, peak, 1], [0, np.pi / 2, np.pi])) ** 2
        low = self.noise(t, lo, hi)
        high = self.noise(t, hi * 0.85, min(15500, hi * 3.2))
        self.add(at, (low + high * env * 0.35) * env, gain, pan * (2 * u - 1))

    def grain(self, at, length, gain, center, pan=0):
        t = time(length)
        x = self.noise(t, center * 0.6, center * 1.5)
        self.add(
            at,
            x * edge(t, 0.0007) * np.exp(-5 * t / length) * edge(t[::-1], 0.002),
            gain,
            pan,
        )

    def slide(self, at, start, end, length, gain, pan=0, bend=5, drive=1):
        # Integrate the pitch envelope to keep the oscillator phase continuous.
        t = time(length)
        phase = TAU * (
            end * t + (start - end) * length / bend * (1 - np.exp(-bend * t / length))
        )
        x = np.tanh(
            drive
            * (np.sin(phase) + 0.21 * np.sin(phase * 2) + 0.11 * np.sin(phase * 3))
        )
        self.add(
            at,
            x * edge(t, 0.0012) * np.exp(-3.7 * t / length) * edge(t[::-1], 0.008),
            gain,
            pan,
        )

    def strike(self, at, note, length, gain, kind, pan=0):
        # Ratio, amplitude and relative decay for each resonant mode.
        modes = {
            "glass": [
                (1, 1, 1),
                (2.69, 0.32, 0.55),
                (4.07, 0.15, 0.33),
                (5.44, 0.06, 0.18),
            ],
            "wood": [
                (1, 1, 1),
                (2.97, 0.38, 0.44),
                (4.52, 0.25, 0.35),
                (6.33, 0.12, 0.16),
            ],
            "wire": [
                (1, 0.72, 1),
                (2.002, 0.58, 0.67),
                (3.01, 0.27, 0.43),
                (5.04, 0.12, 0.24),
            ],
            "felt": [
                (1, 1, 1),
                (2.004, 0.24, 0.7),
                (3.02, 0.09, 0.6),
                (4.97, 0.07, 0.35),
            ],
        }[kind]
        t = time(length)
        y = np.zeros_like(t)
        for ratio, strength, sustain in modes:
            phase = TAU * hz(note) * ratio * t
            y += strength * np.sin(phase) * np.exp(-4.7 * t / (length * sustain))
        self.add(at, y * edge(t, 0.002) * edge(t[::-1], 0.008), gain, pan)
        self.grain(at, 0.021, gain * 0.14, 2200, pan)

    def keys(self, at, notes, length, gain, bite=0.8):
        # Tine attack, detuned pickup and a soft, slightly staggered release.
        t = time(length)
        env = edge(t, 0.005) * np.exp(-2.6 * t / length) * edge(t[::-1], length * 0.26)
        for i, note in enumerate(notes):
            p = TAU * hz(note) * t
            fm = bite * np.exp(-10 * t) * np.sin(2.997 * p)
            y = (
                np.sin(p + fm)
                + 0.42 * np.sin(1.002 * p + 0.6 * fm)
                + 0.16 * np.sin(2 * p)
            )
            self.add(
                at + i * 0.003, y * env, gain / math.sqrt(len(notes)), (-1) ** i * 0.24
            )

    def bass(self, at, note, length, gain):
        t = time(length)
        p = TAU * hz(note) * (t + 0.0011 * (1 - np.exp(-85 * t)))
        y = (
            np.sin(p)
            + 0.6 * np.sin(2 * p)
            + (0.28 + 0.28 * np.exp(-32 * t)) * np.sin(3 * p)
        )
        self.add(
            at,
            np.tanh(y * 1.35)
            * edge(t, 0.003)
            * np.exp(-2 * t / length)
            * edge(t[::-1], 0.045),
            gain,
        )

    def impact(self, at, gain, pitch=62):
        self.slide(at, 295, pitch, 0.235, gain, bend=21, drive=1.7)
        self.grain(at, 0.042, 0.14 * gain, 1450)
        self.grain(at + 0.004, 0.08, 0.21 * gain, 340)

    def rim(self, at, gain, pan=0):
        self.grain(at, 0.077, gain * 0.53, 1430, pan)
        self.grain(at + 0.007, 0.082, gain * 0.23, 4700, pan)
        self.slide(at, 560, 338, 0.067, gain, pan)

    def leaf(self, at, gain, pan=0):
        # Individual fluttering edges, followed by the landing of the stack.
        self.air(at, 0.113, 0.11 * gain, 530, 2740, pan)
        for i, dt in enumerate([0, 0.008, 0.021, 0.037, 0.061]):
            self.grain(
                at + dt,
                0.032,
                gain * (0.17 - 0.018 * i),
                4800 - i * 645,
                (i * 0.5 - 1) * pan,
            )
        self.strike(at + 0.066, 55, 0.11, gain * 0.5, "wood", pan * 0.4)

    def drop(self, at, pitch, gain, pan=0):
        self.slide(at, pitch, pitch * 1.88, 0.093, gain, pan, bend=3.2)
        self.grain(at, 0.051, gain * 0.1, 2400, pan)
        self.slide(at + 0.021, pitch * 2.01, pitch * 2.68, 0.061, gain * 0.18, -pan)

    def scratch(self, at, length, gain, pan=0):
        # A short tape acceleration, cut twice against the beat.
        t = time(length)
        u = t / length
        rate = np.interp(u, [0, 0.24, 0.45, 0.68, 1], [1.8, 0.42, 0.86, 1.42, 0.12])
        p = TAU * np.cumsum(rate) * 412 / RATE
        x = (
            np.sin(p + 0.82 * np.sin(2.07 * p))
            + 0.32 * np.sin(3.07 * p)
            + 0.48 * self.noise(t, 650, 3700)
        )
        gate = np.interp(
            u,
            [0, 0.032, 0.28, 0.32, 0.38, 0.42, 0.69, 0.73, 0.78, 0.8, 1],
            [0, 1, 0.88, 0, 0, 0.82, 0.7, 0, 0, 0.43, 0],
        )
        self.add(at, x * gate, gain, pan * (2 * u - 1))

    def choir(self, at, notes, length, gain):
        # Vowel-shaped harmonics and slow, independent beating behind the chimes.
        t = time(length)
        env = edge(t, length * 0.31) * edge(t[::-1], length * 0.59)
        for i, note in enumerate(notes):
            for side in [-1, 1]:
                f = hz(note + 0.06 * side)
                p = TAU * f * t + 0.13 * np.sin(TAU * (4.28 + 0.07 * i) * t + side)
                y = np.zeros_like(t)
                for h in range(1, 14):
                    a = (
                        0.19 / h
                        + 0.33 * np.exp(-(((h * f - 660) / 175) ** 2))
                        + 0.11 * np.exp(-(((h * f - 1180) / 240) ** 2))
                    )
                    y += a * np.sin(h * p + 0.37 * i)
                self.add(at, y * env, gain / math.sqrt(len(notes)), side * 0.61)

    def master(self, space, decay):
        stereo = band(self.mix, 52, 15000)
        # Leave space for the tactile high end on small speakers. A zero-phase
        # shelf keeps each strike aligned with the impact beneath it.
        shelf = signal.butter(1, 1350, btype="highpass", output="sos", fs=RATE)
        stereo += 0.82 * signal.sosfiltfilt(shelf, stereo, axis=0)
        length = len(stereo)
        mono = stereo.mean(axis=1)
        t = time(min(decay, length / RATE))
        for side in range(2):
            # Diffuse stereo tail behind the direct transient. No repeating echo.
            ir = self.noise(t, 290, 5700) * np.exp(-6 * t / decay) * edge(t, 0.036)
            ir /= np.linalg.norm(ir)
            stereo[:, side] += space * signal.fftconvolve(mono, ir)[:length]
        t = np.arange(length) / RATE
        stereo *= (edge(t, 0.001) * edge(t[::-1], min(0.14, t[-1] * 0.22)))[:, None]
        # Balance the busiest 80 ms of each gesture, with extra weight for
        # the mids a phone speaker reproduces. Keep headroom for short overlaps.
        mid = band(stereo, 270, 7200)
        energy = np.mean(stereo**2 + 1.3 * mid**2, axis=1)
        run = np.cumsum(energy)
        size = int(0.080 * RATE)
        level = np.sqrt(np.max(run[size:] - run[:-size]) / size)
        target = {
            "opening": 0.185,
            "change": 0.183,
            "connecting": 0.159,
            "panel": 0.103,
            "back": 0.093,
        }.get(self.cue, 0.131)
        stereo = 0.78 * np.tanh(stereo * (1.52 * target) / (0.78 * level))
        return np.rint(stereo * 32767).astype("<i2")


# Intro title lands at 310 ms and resolves at 710 ms. The theme curtain
# stamps at 135 ms and reveals the destination at 520 ms.
def spider(s):
    if s.cue == "opening":
        s.scratch(0, 0.233, 0.25, 0.78)
        s.air(0.03, 0.312, 0.13, 240, 2020, -0.86, 0.85)
        s.impact(0.305, 1.1, 55)
        s.bass(0.319, 33, 0.34, 0.63)
        s.keys(0.314, [60, 64, 67, 71], 0.29, 0.40, 1.4)
        s.rim(0.482, 0.44, 0.23)
        s.scratch(0.557, 0.135, 0.17, -0.58)
        s.impact(0.702, 0.9, 64)
        s.bass(0.716, 40, 0.51, 0.56)
        s.keys(0.714, [55, 59, 62, 66], 0.87, 0.38, 1.16)
        s.slide(0.73, 171, 855, 0.258, 0.27, 0.34, bend=2.5)
        for i, at in enumerate([0.91, 0.964, 1.09, 1.134, 1.23]):
            s.grain(at, 0.062, 0.117 - i * 0.013, 5650, (-1) ** i * 0.41)
        s.rim(1.098, 0.35, -0.23)
        s.air(0.875, 0.71, 0.036, 250, 1120, 0.76)
    elif s.cue in ("change", "connecting"):
        swap = s.cue == "change"
        hit = 0.131 if swap else 0.064
        s.air(0, hit + 0.074, 0.18, 345, 2880, 0.95, 0.64)
        s.impact(hit, 0.97, 61)
        s.bass(hit + 0.009, 35 if swap else 40, 0.35, 0.46)
        s.scratch(hit + 0.036, 0.187, 0.189, -0.67)
        s.rim(hit + 0.183, 0.45, 0.21)
        s.keys(hit + 0.19, [55, 62, 66], 0.418, 0.34, 1.5)
        s.slide(hit + 0.264, 190, 972, 0.211, 0.25, 0.39, bend=2.6)
        if swap:
            s.impact(0.512, 0.54, 88)
    else:
        # A different cut for each destination, not five transpositions.
        if s.cue in ("panel", "back"):
            forward = s.cue == "panel"
            s.air(0, 0.135, 0.12, 440, 3270, 0.86 if forward else -0.86)
            s.slide(
                0.008,
                736 if forward else 428,
                186 if forward else 121,
                0.123,
                0.43,
                drive=2,
            )
            s.grain(0.049, 0.06, 0.21, 1870)
            if forward:
                s.grain(0.086, 0.03, 0.09, 3680, 0.43)
        else:
            i = TABS.index(s.cue)
            s.slide(
                0.002, 384, [95, 139, 166, 119, 98][i], 0.159, 0.75, bend=13, drive=2
            )
            s.grain(0.003, 0.034, 0.18, 1340)
            if i == 0:
                s.scratch(0.023, 0.127, 0.138, 0.52)
            elif i == 1:
                s.leaf(0.005, 0.82, -0.62)
                s.rim(0.094, 0.23, 0.17)
            elif i == 2:
                s.slide(0.018, 211, 1120, 0.16, 0.25, 0.39, bend=2.3)
                s.air(0, 0.18, 0.077, 780, 4250, 0.83)
            elif i == 3:
                for n in range(3):
                    s.grain(
                        0.011 + 0.042 * n,
                        0.051,
                        0.175 - 0.032 * n,
                        2200 + n * 1020,
                        0.36 * n - 0.36,
                    )
            else:
                s.rim(0.018, 0.35)
                s.scratch(0.079, 0.074, 0.11, -0.56)
    return s.master(0.225, 0.395)


def reload(s):
    if s.cue == "opening":
        s.drop(0, 403, 0.45, -0.22)
        s.drop(0.122, 621, 0.145, 0.46)
        s.air(0.033, 0.54, 0.086, 228, 1640, 0.76, 0.48)
        s.keys(0.302, [50, 57, 60, 65, 76], 0.568, 0.57, 0.82)
        s.impact(0.306, 0.62, 73)
        s.strike(0.542, 76, 0.65, 0.22, "glass", 0.38)
        s.bass(0.702, 36, 0.75, 0.53)
        s.keys(0.71, [55, 62, 64, 71, 74], 0.943, 0.52, 0.43)
        s.strike(0.714, 79, 0.9, 0.27, "glass", -0.3)
        s.drop(0.973, 580, 0.108, 0.46)
        s.air(0.773, 0.804, 0.029, 930, 3920, -0.51)
    elif s.cue in ("change", "connecting"):
        hit = 0.135 if s.cue == "change" else 0.065
        s.air(0, 0.37, 0.112, 210, 2070, -0.83, 0.4)
        s.impact(hit, 0.57, 83)
        s.drop(hit, 305, 0.41, -0.18)
        s.drop(hit + 0.084, 518, 0.14, 0.32)
        s.keys(hit + 0.14, [55, 64, 71, 74], 0.49, 0.39)
        s.strike(hit + 0.252, 81, 0.38, 0.15, "glass", 0.27)
    else:
        i = (*TABS, "panel", "back").index(s.cue)
        note = [64, 67, 74, 71, 62, 69, 59][i]
        s.strike(0.001, note, 0.255, 0.6, "felt")
        s.air(0, 0.112, 0.065, 620, 3500, 0.67 if i != 6 else -0.65, 0.29)
        if i < 5:
            s.drop(0.006, hz(note) * 0.87, 0.35, (i - 2) * 0.14)
            if i in (1, 2, 3):
                s.strike(0.049, [0, 76, 81, 79][i], 0.206, 0.114, "glass", -0.3)
        else:
            s.slide(0.018, 338 if i == 5 else 572, 670 if i == 5 else 216, 0.092, 0.22)
    return s.master(0.345, 0.73)


def persona5(s):
    if s.cue == "opening":
        s.leaf(0.001, 1, -0.8)
        s.grain(0.184, 0.139, 0.092, 4800, 0.42)
        s.bass(0.162, 41, 0.149, 0.46)
        s.rim(0.286, 0.4, -0.2)
        s.impact(0.313, 0.67, 75)
        s.keys(0.309, [55, 59, 65, 70], 0.227, 0.54, 1.65)
        s.bass(0.322, 43, 0.306, 0.55)
        s.leaf(0.492, 0.62, 0.63)
        s.bass(0.581, 37, 0.124, 0.41)
        s.rim(0.698, 0.63, 0.1)
        s.bass(0.714, 36, 0.619, 0.65)
        s.keys(0.71, [58, 63, 67, 74], 0.76, 0.5, 1.09)
        s.strike(0.873, 67, 0.405, 0.22, "wire", -0.19)
        s.strike(0.97, 70, 0.439, 0.19, "wire", 0.22)
        s.grain(1.124, 0.22, 0.057, 6200, -0.46)
        s.air(1.03, 0.48, 0.032, 770, 3470, 0.54)
    elif s.cue in ("change", "connecting"):
        hit = 0.134 if s.cue == "change" else 0.074
        s.leaf(0.002, 0.82, 0.78)
        s.bass(hit, 43, 0.178, 0.72)
        s.keys(hit, [59, 65, 70], 0.147, 0.49, 1.35)
        s.rim(hit + 0.158, 0.44, 0.34)
        s.bass(hit + 0.166, 36, 0.347, 0.62)
        s.keys(hit + 0.17, [58, 63, 67, 74], 0.352, 0.46)
        s.grain(hit + 0.324, 0.159, 0.09, 5050, -0.48)
    else:
        i = (*TABS, "panel", "back").index(s.cue)
        s.leaf(0.001, 0.66 if i < 5 else 0.9, -0.68 if i in (1, 6) else 0.64)
        if i < 5:
            s.bass(0.002, [43, 46, 51, 48, 41][i], 0.184, 0.56)
            s.strike(
                [0.028, 0.049, 0.01, 0.076, 0.021][i],
                [60, 63, 67, 70, 58][i],
                0.143,
                0.27,
                "wire",
                0.17,
            )
            if i == 3:
                s.grain(0.037, 0.035, 0.137, 4960, -0.31)
        elif i == 5:
            s.rim(0.061, 0.35, -0.12)
        else:
            s.slide(0.01, 288, 123, 0.125, 0.47)
    return s.master(0.188, 0.315)


def nier(s):
    if s.cue == "opening":
        s.grain(0, 0.07, 0.12, 3300, -0.28)
        s.strike(0.006, 81, 1.26, 0.24, "glass", -0.32)
        s.air(0.018, 0.506, 0.038, 380, 2630, 0.55, 0.54)
        s.choir(0.018, [50, 57, 64], 1.61, 0.37)
        s.strike(0.301, 50, 1.17, 0.58, "felt")
        s.strike(0.312, 69, 1.03, 0.31, "wire", 0.29)
        s.bass(0.316, 38, 0.936, 0.29)
        s.strike(0.7, 76, 0.982, 0.25, "glass", -0.16)
        s.strike(0.717, 53, 0.968, 0.36, "felt", 0.18)
        s.strike(0.973, 64, 0.644, 0.16, "wire", -0.36)
        s.grain(1.15, 0.137, 0.028, 4270, 0.4)
    elif s.cue in ("change", "connecting"):
        hit = 0.135 if s.cue == "change" else 0.052
        s.air(0.001, 0.278, 0.069, 650, 2300, -0.72, 0.61)
        s.strike(0.002, 74, 0.442, 0.19, "glass", 0.38)
        s.strike(hit, 50, 0.586, 0.62, "felt")
        s.choir(0.016, [57, 64], 0.66, 0.29)
        s.strike(hit + 0.157, 69, 0.428, 0.18, "wire", -0.44)
        s.grain(hit + 0.171, 0.076, 0.054, 6260, -0.24)
    else:
        i = (*TABS, "panel", "back").index(s.cue)
        note = [62, 57, 69, 64, 53, 62, 50][i]
        # A fine mechanical catch followed by the resonant case.
        s.grain(0.001, 0.037, 0.18, 3140, -0.21)
        s.grain(0.022, 0.023, 0.092, 1540, 0.21)
        s.strike(0.006, note, 0.218, 0.4, "felt")
        s.strike(
            0.018,
            note + 12,
            0.325,
            0.17,
            "glass" if i in (0, 2, 3, 5) else "wire",
            0.23,
        )
        if i in (1, 3, 4):
            s.grain(0.074, 0.028, 0.054, 4600, -0.32)
    return s.master(0.41, 0.995)


def classic(s):
    if s.cue == "opening":
        s.strike(0, 64, 0.64, 0.44, "wood", -0.29)
        s.air(0.05, 0.446, 0.056, 420, 2240, 0.6, 0.59)
        s.strike(0.295, 71, 0.654, 0.31, "felt", 0.27)
        s.keys(0.314, [52, 59, 66], 0.678, 0.4, 0.32)
        s.impact(0.31, 0.4, 83)
        s.bass(0.708, 45, 0.78, 0.42)
        s.keys(0.704, [57, 64, 71, 73], 0.982, 0.51, 0.26)
        s.strike(0.711, 76, 0.81, 0.19, "glass", -0.22)
    elif s.cue in ("change", "connecting"):
        hit = 0.133 if s.cue == "change" else 0.073
        s.air(0, 0.227, 0.076, 460, 2800, 0.67, 0.64)
        s.strike(hit, 57, 0.365, 0.47, "wood")
        s.strike(hit + 0.076, 73, 0.439, 0.2, "felt", -0.22)
        s.keys(hit + 0.112, [64, 71, 76], 0.461, 0.29, 0.28)
    else:
        i = (*TABS, "panel", "back").index(s.cue)
        note = [57, 61, 69, 64, 59, 64, 57][i]
        s.strike(0.001, note, 0.183, 0.5, "wood")
        s.air(0.001, 0.095, 0.059, 370, 2700, -0.62 if i == 6 else 0.62, 0.28)
        if i < 5:
            s.strike(0.024, note + 12, 0.282, 0.197, "felt", 0.18)
    return s.master(0.245, 0.48)


if __name__ == "__main__":
    DEST.mkdir(parents=True, exist_ok=True)
    for theme in (spider, reload, persona5, nier, classic):
        for cue in LENGTH:
            name = f"av-{theme.__name__}-{cue}"
            take = Take(cue, int.from_bytes(name.encode(), "little"))
            write(DEST / f"{name}.wav", RATE, theme(take))
