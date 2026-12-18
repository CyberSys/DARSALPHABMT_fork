import os
import subprocess
import numpy as np

OUT = r'R:\R@M\Install\ForBeamNG\mods\unpacked\DARSALPHABMT\art\sound\driverArms'
TMP = r'R:\TMP\dars-work\snd'
os.makedirs(TMP, exist_ok=True)
sr = 44100
rng = np.random.default_rng(3)


def noise(n, lo, hi):
    x = rng.standard_normal(n)
    X = np.fft.rfft(x)
    f = np.fft.rfftfreq(n, 1 / sr)
    m = np.clip((f - lo) / max(1.0, (hi - lo)), 0, 1) * np.clip((hi * 3 - f) / max(1.0, hi * 2), 0, 1)
    x = np.fft.irfft(X * m, n)
    return x / (np.abs(x).max() + 1e-9)


def env(n, attack, decay, power=2.0):
    t = np.arange(n) / sr
    a = np.clip(t / max(1e-4, attack), 0, 1)
    d = np.exp(-t / max(1e-4, decay)) ** power
    return a * d


def shot(dur, body_freq, crack_lo, crack_hi, body_decay, tail=0.0):
    n = int(sr * dur)
    n = int(sr * (dur + tail))
    e = env(n, 0.0008, body_decay, 1.4)
    crack = noise(n, crack_lo, crack_hi) * env(n, 0.0002, 0.03, 2.5) * 0.9
    low = np.sin(2 * np.pi * body_freq * np.arange(n) / sr) * env(n, 0.001, body_decay * 0.55, 2.0) * 0.9
    x = crack + low + noise(n, 200, 2200) * e * 0.25
    # a short room tail
    if tail > 0:
        k = int(sr * tail)
        x[-k:] += noise(k, 300, 3000) * np.exp(-np.arange(k) / (sr * tail * 0.35)) * 0.12
    x = np.tanh(x * 2.2)
    x /= (np.abs(x).max() + 1e-9)
    return (x * 0.92).astype(np.float32)


def write(name, x):
    import wave
    p = os.path.join(TMP, name + '.wav')
    with wave.open(p, 'wb') as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(sr)
        w.writeframes((x * 32767).astype('<i2').tobytes())
    subprocess.run(['ffmpeg', '-y', '-loglevel', 'error', '-i', p, '-c:a', 'libvorbis', '-q:a', '6',
                    os.path.join(OUT, name + '.ogg')], check=True)
    print(name, round(len(x) / sr, 3), 's')


for i in range(1, 4):
    write('smg_shot_%d' % i, shot(0.20, 150 + 10 * i, 1200, 7000, 0.05, 0.15))
for i in range(1, 3):
    write('rifle_shot_%d' % i, shot(0.34, 95 + 8 * i, 700, 5200, 0.10, 0.28))
write('sniper_shot', shot(0.55, 70, 500, 9000, 0.16, 0.5))
write('shotgun_shot', shot(0.50, 80, 250, 3500, 0.14, 0.4))
