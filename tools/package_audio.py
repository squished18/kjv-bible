#!/usr/bin/env python3
"""Pack chapter recordings into the per-book zips the app downloads.

For each voice and book this writes <out>/<voice>_<BB>.zip (BB = 01..66) holding CCC.mp3 for every
chapter plus timings.tsv (chapter<TAB>verse<TAB>start_ms). MP3s are already compressed, so entries
are stored uncompressed. Every chapter of the book must be there, and every verse must have a start
time, or the book is refused.

Two source layouts are read:

  --audio DIR   tools/generate_audio.py output: DIR/<voice>/<BB>/CCC.mp3 and DIR/<voice>/<BB>/timings.tsv

      python tools/package_audio.py --audio .audio-work/audio-v2 --out .audio-work/zips-v2

  --kokoro DIR --timings DIR   the original Kokoro recordings (DIR/<voice>/<BB>_<Name>/Chapter_N.mp3),
      with timings from tools/align_audio.py (<timings>/<voice>/<BB>.tsv). A chapter whose
      recording runs on well past its last verse (align_audio.py's .ends.tsv) is trimmed.

      python tools/package_audio.py --kokoro C:/Users/David/src/kokoro \
          --timings .audio-work/timings --out .audio-work/zips

Then write the manifest and publish: see tools/audio_manifest.py.
"""
import argparse
import glob
import hashlib
import os
import re
import shutil
import subprocess
import zipfile
from collections import defaultdict

HERE = os.path.dirname(os.path.abspath(__file__))
VOICES = ["af_bella", "am_eric", "bm_daniel"]


def load_verses(tsv):
    """{book: {chapter: set of verse numbers}} from the app's kjv.tsv."""
    verses = defaultdict(lambda: defaultdict(set))
    for line in open(tsv, encoding="utf-8"):
        b, c, v, _ = line.split("\t", 3)
        verses[int(b)][int(c)].add(int(v))
    return verses


def generated_books(args, voice):
    """Books in generate_audio.py's layout: (book, [(chapter, mp3)], timings path, ends)."""
    for book in range(1, 67):
        d = os.path.join(args.audio, voice, f"{book:02d}")
        mp3s = sorted(glob.glob(os.path.join(d, "[0-9][0-9][0-9].mp3")))
        yield book, [(int(os.path.basename(m)[:3]), m) for m in mp3s], os.path.join(d, "timings.tsv"), {}


def kokoro_books(args, voice):
    """Books in the original Kokoro layout, with align_audio.py timings."""
    book_dirs = sorted(glob.glob(os.path.join(args.kokoro, voice, "[0-9][0-9]_*")))
    assert len(book_dirs) == 66, f"{voice}: expected 66 book folders, found {len(book_dirs)}"
    for bd in book_dirs:
        book = int(os.path.basename(bd)[:2])
        timings_path = os.path.join(args.timings, voice, f"{book:02d}.tsv")
        mp3s = glob.glob(os.path.join(bd, "Chapter_*.mp3"))
        chapters = sorted((int(re.search(r"(\d+)\.mp3$", m).group(1)), m) for m in mp3s)
        ends = {}
        ends_path = timings_path[:-4] + ".ends.tsv"
        if os.path.exists(ends_path):
            for l in open(ends_path, encoding="utf-8"):
                c, text_end, audio_end = map(int, l.split())
                ends[c] = (text_end, audio_end)
        yield book, chapters, timings_path, ends


def check_book(voice, book, chapters, timings_path, expected):
    """Refuse a book with a missing chapter, or a verse with no start time."""
    where = f"{voice} book {book:02d}"
    if not os.path.exists(timings_path):
        raise SystemExit(f"{where}: no {timings_path}")
    timed = defaultdict(set)
    for l in open(timings_path, encoding="utf-8"):
        if l.strip():
            c, v, _ = map(int, l.split("\t"))
            timed[c].add(v)
    have = {c for c, _ in chapters}
    want = set(expected)
    if have != want:
        raise SystemExit(f"{where}: missing chapters {sorted(want - have)}, extra {sorted(have - want)}")
    for c in sorted(want):
        if timed[c] != expected[c]:
            raise SystemExit(f"{where} chapter {c}: verses without timings {sorted(expected[c] - timed[c])}, "
                             f"unknown verses {sorted(timed[c] - expected[c])}")


def main():
    ap = argparse.ArgumentParser()
    src = ap.add_mutually_exclusive_group(required=True)
    src.add_argument("--audio", help="generate_audio.py output folder")
    src.add_argument("--kokoro", help="original Kokoro recordings folder (needs --timings)")
    ap.add_argument("--timings", help="align_audio.py timings folder, for --kokoro")
    ap.add_argument("--out", required=True)
    ap.add_argument("--voices", nargs="+", default=VOICES)
    ap.add_argument("--books", nargs="+", type=int)
    ap.add_argument("--tsv", default=os.path.join(HERE, "..", "app", "src", "main", "assets", "kjv.tsv"))
    ap.add_argument("--ffmpeg", default=None)
    args = ap.parse_args()
    if args.kokoro and not args.timings:
        ap.error("--kokoro needs --timings")
    args.ffmpeg = args.ffmpeg or shutil.which("ffmpeg") or (args.kokoro and os.path.join(args.kokoro, "ffmpeg.exe"))
    os.makedirs(args.out, exist_ok=True)
    verses = load_verses(args.tsv)
    books_of = generated_books if args.audio else kokoro_books

    total = 0
    for voice in args.voices:
        for book, chapters, timings_path, ends in books_of(args, voice):
            if args.books and book not in args.books:
                continue
            check_book(voice, book, chapters, timings_path, verses[book])
            out = os.path.join(args.out, f"{voice}_{book:02d}.zip")
            tmp = out + ".part"
            with zipfile.ZipFile(tmp, "w", compression=zipfile.ZIP_STORED) as z:
                for ch, mp3 in chapters:
                    text_end, audio_end = ends.get(ch, (0, 0))
                    if audio_end - text_end > 2000:
                        # Something was read after the last verse (e.g. the Project Gutenberg
                        # licence after Revelation 22); cut it off.
                        cut = os.path.join(args.out, "trimmed.mp3")
                        subprocess.run([args.ffmpeg, "-v", "error", "-y", "-i", mp3, "-t", f"{text_end / 1000:.3f}",
                                        "-c", "copy", cut], check=True)
                        print(f"  {voice} {book:02d}:{ch:03d} trimmed {audio_end / 1000:.0f}s -> {text_end / 1000:.0f}s")
                        z.write(cut, f"{ch:03d}.mp3")
                        os.remove(cut)
                    else:
                        z.write(mp3, f"{ch:03d}.mp3")
                # timings.tsv goes last: the app treats it as the "book complete" marker.
                z.write(timings_path, "timings.tsv")
            os.replace(tmp, out)
            total += os.path.getsize(out)
        print(f"{voice}: done", flush=True)
    print(f"total {total / 1e9:.2f} GB")

    with open(os.path.join(args.out, "SHA256SUMS"), "w", newline="\n") as f:
        for path in sorted(glob.glob(os.path.join(args.out, "*.zip"))):
            h = hashlib.sha256()
            with open(path, "rb") as fh:
                for block in iter(lambda: fh.read(1 << 20), b""):
                    h.update(block)
            f.write(f"{h.hexdigest()}  {os.path.basename(path)}\n")


if __name__ == "__main__":
    main()
