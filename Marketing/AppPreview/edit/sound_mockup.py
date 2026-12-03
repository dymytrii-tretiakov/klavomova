#!/usr/bin/env python3
"""Render a 30 s audio mock-up of the App Store cut: the music window plus every
sound effect at its planned time, so the picks in sfx.json can be judged together.

Times follow the scene table in PLAN.md and are placeholders until the driver
log of a real take provides exact keystroke times.

Usage: python3 -I edit/sound_mockup.py  (from Marketing/AppPreview)
Output: assets/renders/sound-mockup-30s.m4a
"""
import json
import random
import re
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SFX = ROOT / "assets" / "sfx"
MUSIC = ROOT / "assets" / "music" / "clean-bar-ending.mp3"
MUSIC_START = 40.125  # track time at 0:00, see PLAN.md "Chosen track"
OUT = ROOT / "assets" / "renders" / "sound-mockup-30s.m4a"

# Target peak in dBFS per role, before the final loudness pass.
PEAK = {
    "key": -10, "space": -9, "word_replaced": -12, "layout_flip": -10,
    "suggestion_open": -11, "suggestion_close": -9, "hotkey": -10,
    "confirm": -11, "mouse_click": -11, "panel_open": -12, "transition": -14,
    "rings_fill": -11, "cleaning_dark": -6.5, "unlock_letter": -10,
    "end_chime": -12, "toggle": -9, "sparkle": -10,
}
MUSIC_GAIN_DB = -8  # music sits as a bed under the effects, see PLAN.md "Audio mix"
SFX_GAIN_DB = -4  # one trim for all effects; -4 keeps them present but soft
TARGET_LUFS = -16


def typing(start, text, rng):
    """Key events with human timing: 70-110 ms apart, a little gain jitter."""
    events, t = [], start
    for ch in text:
        events.append((t, "space" if ch == " " else "key", {"gain": rng.uniform(-2.5, 0.5)}))
        t += rng.uniform(0.07, 0.11) + (0.15 if ch == " " else 0)
    return events, t


def timeline():
    rng = random.Random(7)
    ev = []
    # Scene 1, 0:00-0:06: ghbdsn + Space -> привіт, layout flips to Ukrainian.
    keys, t = typing(0.6, "ghbdsn ", rng); ev += keys
    ev += [(t + 0.05, "word_replaced", {}), (t + 0.22, "layout_flip", {})]
    # Scene 2, 0:06-0:10: руддщ + Space -> hello.
    ev += [(5.85, "transition", {})]
    keys, t = typing(6.5, "руддщ ", rng); ev += keys
    ev += [(t + 0.05, "word_replaced", {}), (t + 0.22, "layout_flip", {})]
    # Scene 3, 0:10-0:16: щл + Space, suggestion, Ctrl-Shift-Cmd-K, Return -> Replace.
    ev += [(9.85, "transition", {})]
    keys, t = typing(10.5, "щл ", rng); ev += keys
    ev += [(t + 0.3, "suggestion_open", {})]
    ev += [(12.5, "hotkey", {}), (12.56, "hotkey", {"gain": -2}), (12.62, "hotkey", {"gain": -3}), (12.78, "hotkey", {})]
    ev += [(12.9, "suggestion_open", {"gain": -3})]
    ev += [(13.9, "key", {}), (13.95, "confirm", {}), (14.1, "word_replaced", {"gain": -3}), (14.15, "suggestion_close", {})]
    # Scene 4, 0:16-0:20: click the menu bar item, the Liquid Glass panel opens.
    ev += [(15.85, "transition", {}), (16.8, "mouse_click", {}), (16.86, "panel_open", {})]
    # Scene 5, 0:20-0:24: Mac Resources, rings fill.
    ev += [(19.85, "transition", {}), (20.5, "mouse_click", {}), (20.6, "rings_fill", {})]
    # Scene 6, 0:24-0:28: Start Cleaning, dark cover, unlock letters, Return.
    ev += [(23.85, "transition", {}), (24.2, "mouse_click", {}), (24.4, "cleaning_dark", {})]
    semis = [0, 2, 4, 5, 7, 9]
    t = 25.3
    for i, _ in enumerate("unlock"):
        ev += [(t, "key", {"gain": -3}), (t + 0.02, "unlock_letter", {"rate": 2 ** (semis[i] / 12)})]
        t += rng.uniform(0.16, 0.22)
    ev += [(t + 0.35, "key", {}), (t + 0.4, "confirm", {})]
    # Scene 7, 0:28-0:30: end card on the music's final hit.
    ev += [(28.0, "end_chime", {})]
    return ev


def max_volume(path):
    err = subprocess.run(["ffmpeg", "-hide_banner", "-nostats", "-i", str(path), "-af", "volumedetect", "-f", "null", "-"],
                         capture_output=True, text=True).stderr
    return float(re.search(r"max_volume: (-?[\d.]+) dB", err).group(1))


def main():
    roles = json.loads((ROOT / "sfx.json").read_text())["roles"]
    events = timeline()
    inputs = ["-ss", str(MUSIC_START), "-t", "30", "-i", str(MUSIC)]
    chains = [f"[0:a]aformat=sample_rates=48000:channel_layouts=stereo,volume={MUSIC_GAIN_DB}dB,afade=t=out:st=29.4:d=0.6[m]"]
    peaks = {}
    for n, (t, role, opt) in enumerate(events, start=1):
        pick = roles[role]["pick"]
        path = SFX / pick["file"]
        if path not in peaks:
            peaks[path] = max_volume(path)
        inputs += ["-i", str(path)]
        rate = pick.get("rate", 1.0) * opt.get("rate", 1.0)
        gain = PEAK[role] - peaks[path] + opt.get("gain", 0) + SFX_GAIN_DB
        trim = f"atrim=start={pick.get('start', 0)}" + (f":duration={pick['length']}" if "length" in pick else "")
        f = [f"[{n}:a]aformat=sample_rates=48000:channel_layouts=stereo", trim, "asetpts=PTS-STARTPTS"]
        if rate != 1.0:
            f += [f"asetrate={48000 * rate:.0f}", "aresample=48000"]
        f += [f"volume={gain:.1f}dB", f"adelay={int(t * 1000)}:all=1"]
        chains.append(",".join(f) + f"[e{n}]")
    mix = "[m]" + "".join(f"[e{n}]" for n in range(1, len(events) + 1))
    chains.append(f"{mix}amix=inputs={len(events) + 1}:normalize=0:duration=first[out]")
    OUT.parent.mkdir(parents=True, exist_ok=True)
    premaster = OUT.with_suffix(".premaster.wav")
    subprocess.run(["ffmpeg", "-v", "error", "-y", *inputs, "-filter_complex", ";".join(chains),
                    "-map", "[out]", "-t", "30", "-c:a", "pcm_f32le", str(premaster)], check=True)
    # Master with one static gain, so the balance set above survives (dynamic loudnorm rides the gain).
    err = subprocess.run(["ffmpeg", "-hide_banner", "-nostats", "-i", str(premaster), "-af", "ebur128", "-f", "null", "-"],
                         capture_output=True, text=True).stderr
    integrated = float(re.findall(r"I:\s+(-?[\d.]+) LUFS", err)[-1])
    gain = TARGET_LUFS - integrated
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", str(premaster),
                    "-af", f"volume={gain:.2f}dB,alimiter=limit=0.84:level=false",
                    "-c:a", "aac", "-b:a", "256k", "-ar", "48000", "-ac", "2", str(OUT)], check=True)
    premaster.unlink()
    print(f"{len(events)} sound events, master gain {gain:+.1f} dB -> {OUT}")


if __name__ == "__main__":
    main()
