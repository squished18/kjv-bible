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

On an NVIDIA GPU (onnxruntime-gpu installed), add --device cuda. --max-temp 65 keeps the GPU near
65 °C: before each verse the generator checks the temperature and, when it has reached the limit,
waits until it has cooled a few degrees. --resume skips chapters that are already done, so a long
run can be stopped and started again.
"""
import argparse, os, re, shutil, subprocess, sys, time
import numpy as np
import onnxruntime as ort
import soundfile as sf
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
    def __init__(self, model_dir, lexicon, device="cpu"):
        model, voices = os.path.join(model_dir, "kokoro-v1.0.onnx"), os.path.join(model_dir, "voices-v1.0.bin")
        if device == "cuda":
            if hasattr(ort, "preload_dlls"):
                ort.preload_dlls()   # CUDA and cuDNN from the nvidia-* pip packages
            sess = ort.InferenceSession(model, providers=["CUDAExecutionProvider", "CPUExecutionProvider"])
            if sess.get_providers()[0] != "CUDAExecutionProvider":
                sys.exit("CUDA was requested but onnxruntime could not use it: " + str(sess.get_providers()))
            self.k = Kokoro.from_session(sess, voices)
        else:
            self.k = Kokoro(model, voices)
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
                out.append(self.run_phonemes(run, m.group()))
            out.append(f + ("z" if re.search(r"['’]s$", m.group()) else ""))
            start = m.end()
        if text[start:].strip():
            out.append(self.k.tokenizer.phonemize(text[start:]))
        return " ".join(p for p in out if p)

    def run_phonemes(self, run, following):
        """Phonemes for the text before a fixed word. Read on its own, the run's last word would be
        sentence-final ("a" becomes the letter "AY", "to" becomes "too", "that" gets stressed), so it is
        read with a word after it (the real one, else a stand-in) and that word's phonemes are dropped."""
        ph = self.k.tokenizer.phonemize
        if not re.search(r"[A-Za-zÆæ]\s*$", run):   # ends in punctuation: a pause comes anyway
            return ph(run)
        for word in (following, "thing"):
            whole, alone = ph(run.rstrip() + " " + word).split(" "), ph(word)
            if len(whole) > 1 and whole[-1] == alone:
                return " ".join(whole[:-1])
        return ph(run)

    def say(self, text, voice, speed):
        audio, sr = self.k.create(self.phonemes(text), voice=voice, speed=speed, lang="en-us", is_phonemes=True)
        assert sr == SR
        return audio


class Cooler:
    """Pause between verses while the GPU is at or above max_temp, until it is down to cool_to."""

    def __init__(self, max_temp, cool_to):
        self.max_temp, self.cool_to = max_temp, cool_to
        self.smi = shutil.which("nvidia-smi") or "/usr/lib/wsl/lib/nvidia-smi"
        self.last, self.temp, self.paused = 0.0, None, 0.0

    def read(self):
        r = subprocess.run([self.smi, "--query-gpu=temperature.gpu", "--format=csv,noheader,nounits"],
                           capture_output=True, text=True)
        return int(r.stdout.split()[0])

    def wait(self):
        if not self.max_temp or time.time() - self.last < 2:   # nvidia-smi at most every 2 s
            return
        self.last, self.temp = time.time(), self.read()
        if self.temp < self.max_temp:
            return
        t0 = time.time()
        while self.temp > self.cool_to:
            time.sleep(2)
            self.temp = self.read()
        self.last = time.time()
        self.paused += self.last - t0


def save_timings(path, chapter, rows):
    """Replace one chapter's verse start times in a book's timings.tsv, keeping the other chapters."""
    old = []
    if os.path.exists(path):
        old = [tuple(map(int, l.split("\t"))) for l in open(path) if l.strip() and int(l.split("\t")[0]) != chapter]
    tmp = path + ".tmp"
    with open(tmp, "w", newline="\n") as f:
        f.writelines(f"{c}\t{v}\t{ms}\n" for c, v, ms in sorted(old + rows))
    os.replace(tmp, path)


def done_chapters(path):
    return {int(l.split("\t")[0]) for l in open(path) if l.strip()} if os.path.exists(path) else set()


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
    ap.add_argument("--device", choices=["cpu", "cuda"], default="cpu")
    ap.add_argument("--max-temp", type=int, help="pause when the GPU reaches this many °C")
    ap.add_argument("--cool-to", type=int, help="resume once it is down to this (default max-temp minus 3)")
    ap.add_argument("--resume", action="store_true", help="skip chapters that already have an mp3 and timings")
    args = ap.parse_args()

    chapters = {}
    for line in open(args.tsv, encoding="utf-8"):
        b, c, v, t = line.rstrip("\n").split("\t", 3)
        b, c = int(b), int(c)
        if (args.books and b not in args.books) or (args.chapters and c not in args.chapters):
            continue
        chapters.setdefault((b, c), []).append((int(v), clean(t)))

    sp = Speaker(args.model_dir, load_lexicon(args.lexicon), args.device)
    cooler = Cooler(args.max_temp, args.cool_to if args.cool_to is not None else (args.max_temp or 0) - 3)
    gap = np.zeros(int(args.gap * SR), dtype=np.float32)
    for vs in args.voice:
        voice, speed = vs.split(":")
        speed = float(speed)
        t0, spoken, paused0 = time.time(), 0.0, cooler.paused
        for (b, c), verses in sorted(chapters.items()):
            d = os.path.join(args.out, voice, f"{b:02d}")
            os.makedirs(d, exist_ok=True)
            tpath = os.path.join(d, "timings.tsv")
            if args.resume and os.path.exists(os.path.join(d, f"{c:03d}.mp3")) and c in done_chapters(tpath):
                continue
            heading = f"Psalm {c}." if b == 19 else f"Chapter {c}."
            parts, pos, starts = [], 0, []
            for i, (v, text) in enumerate([(0, heading)] + verses):
                if i:
                    parts.append(gap)
                    pos += len(gap)
                    # Start each verse halfway into the pause before it (verse 1 starts at 0, with the heading).
                    starts.append((v, 0 if v == 1 else int((pos - len(gap) // 2) * 1000 / SR)))
                cooler.wait()
                a = sp.say(text, voice, speed)
                parts.append(a)
                pos += len(a)
            audio = np.concatenate(parts)
            spoken += len(audio) / SR
            wav = os.path.join(d, f"{c:03d}.wav")
            sf.write(wav, audio, SR)
            # Write to a temporary name first, so an interrupted run never leaves a partial mp3 behind.
            subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", wav, "-ac", "1", "-ar", str(SR),
                            "-c:a", "libmp3lame", "-b:a", args.bitrate, "-f", "mp3", wav[:-4] + ".mp3.tmp"], check=True)
            os.replace(wav[:-4] + ".mp3.tmp", wav[:-4] + ".mp3")
            os.remove(wav)
            save_timings(tpath, c, [(c, v, ms) for v, ms in starts])
            temp = f" {cooler.temp}°C" if cooler.temp is not None else ""
            print(f"{voice} {b:02d}:{c:03d} {len(audio) / SR:.1f}s{temp}", flush=True)
        el = time.time() - t0
        wait = cooler.paused - paused0
        print(f"{voice}: {spoken / 60:.1f} min of audio in {el / 60:.1f} min ({spoken / max(el, 1):.1f}x realtime"
              f"{f', {wait / 60:.1f} min of it cooling' if wait else ''})", flush=True)


if __name__ == "__main__":
    sys.exit(main())
