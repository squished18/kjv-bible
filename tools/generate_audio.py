#!/usr/bin/env python3
"""Generate chapter recordings with Kokoro (kokoro-onnx), one verse at a time, from the app's text.

Each chapter is "Chapter N" (or "Psalm N"), then every verse, with a pause between them. Words in
tools/pronunciations.tsv marked "approved" are spoken with their fixed phonemes; everything else
goes through espeak as usual, punctuation included so the phrasing stays natural. Because verses
are synthesized separately, their start times are known exactly and no alignment is needed.

Output, per voice: <out>/<voice>/<BB>/CCC.mp3 and <out>/<voice>/<BB>/timings.tsv
(chapter<TAB>verse<TAB>start_ms), the layout tools/package_audio.py packs.

    python tools/generate_audio.py --model-dir <dir with kokoro-v1.0.onnx> --out <dir> \
        --voice af_bella:0.9 --voice am_eric:0.9 --voice bm_daniel:0.9 --books 1 --chapters 1
"""
import argparse, os, re, subprocess, sys, time
import numpy as np
from kokoro_onnx import Kokoro

HERE = os.path.dirname(os.path.abspath(__file__))
SR = 24000
WORD = re.compile(r"[A-Za-zÆæ]+(?:['’][A-Za-z]+)?")


def load_lexicon(path):
    lex = {}
    for line in open(path, encoding="utf-8"):
        if line.startswith("#") or not line.strip():
            continue
        p = line.rstrip("\n").split("\t")
        if len(p) >= 4 and p[3] == "approved":
            lex[p[0]] = p[1]
    exact = {w: ph for w, ph in lex.items() if w.isupper() and len(w) > 1}   # e.g. GOD, only in capitals
    loose = {w.lower(): ph for w, ph in lex.items() if not (w.isupper() and len(w) > 1)}
    return exact, loose


class Speaker:
    def __init__(self, model_dir, lexicon):
        self.k = Kokoro(os.path.join(model_dir, "kokoro-v1.0.onnx"), os.path.join(model_dir, "voices-v1.0.bin"))
        self.exact, self.loose = lexicon

    def fix(self, word):
        if word in self.exact:
            return self.exact[word]
        return self.loose.get(word.lower())

    def phonemes(self, text):
        """espeak phonemes for the text, with approved fixes swapped in word by word."""
        out, start = [], 0
        for m in WORD.finditer(text):
            f = self.fix(re.sub(r"['’]s$", "", m.group()))
            if f is None:
                continue
            run = text[start:m.start()]
            if run.strip():
                out.append(self.k.tokenizer.phonemize(run))
            out.append(f + ("z" if re.search(r"['’]s$", m.group()) else ""))
            start = m.end()
        if text[start:].strip():
            out.append(self.k.tokenizer.phonemize(text[start:]))
        return " ".join(p for p in out if p)

    def say(self, text, voice, speed):
        audio, sr = self.k.create(self.phonemes(text), voice=voice, speed=speed, lang="en-us", is_phonemes=True)
        assert sr == SR
        return audio


def clean(text):
    return re.sub(r"\s+", " ", text.replace("[", "").replace("]", "").replace("¶", "")).strip()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--tsv", default=os.path.join(HERE, "..", "app", "src", "main", "assets", "kjv.tsv"))
    ap.add_argument("--lexicon", default=os.path.join(HERE, "pronunciations.tsv"))
    ap.add_argument("--model-dir", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--voice", action="append", required=True, help="voice:speed, e.g. af_bella:0.9")
    ap.add_argument("--books", nargs="+", type=int, help="book numbers 1-66 (default all)")
    ap.add_argument("--chapters", nargs="+", type=int, help="only these chapter numbers")
    ap.add_argument("--gap", type=float, default=0.3, help="seconds of silence between verses")
    ap.add_argument("--bitrate", default="32k")
    args = ap.parse_args()

    chapters = {}
    for line in open(args.tsv, encoding="utf-8"):
        b, c, v, t = line.rstrip("\n").split("\t", 3)
        b, c = int(b), int(c)
        if (args.books and b not in args.books) or (args.chapters and c not in args.chapters):
            continue
        chapters.setdefault((b, c), []).append((int(v), clean(t)))

    sp = Speaker(args.model_dir, load_lexicon(args.lexicon))
    gap = np.zeros(int(args.gap * SR), dtype=np.float32)
    for vs in args.voice:
        voice, speed = vs.split(":")
        speed = float(speed)
        t0, spoken = time.time(), 0.0
        timings = {}
        for (b, c), verses in sorted(chapters.items()):
            d = os.path.join(args.out, voice, f"{b:02d}")
            os.makedirs(d, exist_ok=True)
            heading = f"Psalm {c}." if b == 19 else f"Chapter {c}."
            parts, pos, starts = [], 0, []
            for i, (v, text) in enumerate([(0, heading)] + verses):
                if i:
                    parts.append(gap)
                    pos += len(gap)
                    # Start each verse halfway into the pause before it (verse 1 starts at 0, with the heading).
                    starts.append((v, 0 if v == 1 else int((pos - len(gap) // 2) * 1000 / SR)))
                a = sp.say(text, voice, speed)
                parts.append(a)
                pos += len(a)
            audio = np.concatenate(parts)
            spoken += len(audio) / SR
            wav = os.path.join(d, f"{c:03d}.wav")
            import soundfile as sf
            sf.write(wav, audio, SR)
            subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", wav, "-ac", "1", "-ar", str(SR),
                            "-c:a", "libmp3lame", "-b:a", args.bitrate, wav[:-4] + ".mp3"], check=True)
            os.remove(wav)
            timings.setdefault(b, []).extend((c, v, ms) for v, ms in starts)
            print(f"{voice} {b:02d}:{c:03d} {len(audio) / SR:.1f}s", flush=True)
        for b, rows in timings.items():
            path = os.path.join(args.out, voice, f"{b:02d}", "timings.tsv")
            old = []
            if os.path.exists(path):   # keep chapters made earlier
                done = {c for c, _, _ in rows}
                old = [tuple(map(int, l.split("\t"))) for l in open(path) if l.strip() and int(l.split("\t")[0]) not in done]
            with open(path, "w", newline="\n") as f:
                f.writelines(f"{c}\t{v}\t{ms}\n" for c, v, ms in sorted(old + rows))
        el = time.time() - t0
        print(f"{voice}: {spoken / 60:.1f} min of audio in {el / 60:.1f} min ({spoken / max(el, 1):.1f}x realtime)", flush=True)


if __name__ == "__main__":
    sys.exit(main())
