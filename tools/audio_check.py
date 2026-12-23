#!/usr/bin/env python3
"""Listen to chapter recordings and flag words whose sounds don't match how they should be said.

A phoneme recogniser (wav2vec2-lv-60-espeak-cv-ft) writes down the sounds in each verse. Those are
aligned with a reference pronunciation for every word of the verse: the approved fix from
tools/pronunciations.tsv if there is one, else CMUdict, else espeak. Words where the two clearly
disagree (a changed vowel or consonant, a missing or extra sound) are reported, worst first.

    python tools/audio_check.py --audio CH.mp3 --timings timings.tsv --book 12 --chapter 23 --out flags.json
Run in WSL with torch, transformers, phonemizer, cmudict and ffmpeg installed.
"""
import argparse, json, os, re, subprocess, sys
import numpy as np, torch, cmudict
from transformers import Wav2Vec2ForCTC, Wav2Vec2Processor
from phonemizer import phonemize

HERE = os.path.dirname(os.path.abspath(__file__))
SR = 16000
WORD = re.compile(r"[A-Za-zÆæ]+(?:['’][A-Za-z]+)?")
CMU_V = {"AA": "ɑ", "AE": "æ", "AH": "ʌ", "AO": "ɔ", "AW": "aʊ", "AY": "aɪ", "EH": "ɛ", "ER": "ɚ", "EY": "eɪ", "IH": "ɪ",
         "IY": "i", "OW": "oʊ", "OY": "ɔɪ", "UH": "ʊ", "UW": "u"}
CMU_C = {"B": "b", "CH": "tʃ", "D": "d", "DH": "ð", "F": "f", "G": "ɡ", "HH": "h", "JH": "dʒ", "K": "k", "L": "l", "M": "m",
         "N": "n", "NG": "ŋ", "P": "p", "R": "ɹ", "S": "s", "SH": "ʃ", "T": "t", "TH": "θ", "V": "v", "W": "w", "Y": "j", "Z": "z", "ZH": "ʒ"}
UNITS = ["tʃ", "dʒ", "aɪ", "aʊ", "eɪ", "oʊ", "ɔɪ"]
# Accepted pronunciations the dictionary lacks (archaic "shew" rhymes with "show"; "doth" with "both"'s cousin "duth").
EXTRA = {"shew": ["ʃoʊ"], "shewed": ["ʃoʊd"], "shewn": ["ʃoʊn"], "doth": ["dəθ"], "sure": ["ʃoʊɹ"], "surely": ["ʃoʊɹli"], "wast": ["wəst"]}
VOWELS = set("aeiouæɑɐɒɔəɚɛɜɪʊʌᵻ")
# Merge differences that are accent or recogniser noise rather than mispronunciation.
NORM = [("ɛː", "eɪ"), ("ː", ""), ("ˈ", ""), ("ˌ", ""), ("ɐ", "ə"), ("ᵻ", "ɪ"), ("ʌ", "ə"), ("ɝ", "ɚ"), ("ɜ", "ɚ"), ("eə", "eɪ"), ("ɛə", "eɪ"), ("eɪɹ", "ɛɹ"),
        ("ɾ", "t"), ("ʔ", "t"), ("ʁ", "ɹ"), ("r", "ɹ"), ("ɫ", "l"), ("g", "ɡ"), ("ɲ", "nj")]
V_CHARS = "aeiouæɑɐɒɔəɚɛɜɪʊʌᵻ"
# Vowels where a sound substituted for a soft "uh" means a full vowel was said instead (e.g. idolatrous).
FULL = {"æ", "ɛ", "ɑ", "eɪ", "oʊ", "aɪ", "aʊ", "ɔɪ"}


def units(ipa):
    s = ipa.replace(" ", "")   # the recogniser spaces its phones; merges below must see them joined
    for a, b in NORM:
        s = s.replace(a, b)
    s = re.sub(f"[ɚə]ɹ(?![{V_CHARS}])", "ɚ", s)   # "er" (but not "the r-ule", where r starts the next word)
    # The recogniser is non-rhotic and hears "or" as "oh": drop r after a vowel on both sides.
    s = s.replace("ɔɹ", "oʊ").replace("ɔɪ", "OI").replace("æɹ", "ɛɹ")   # marry/merry merge
    s = s.replace("ɛɹ", "eɪɹ")   # "stairs", "swear unto": the recogniser writes this vowel as eɪ or ɛ
    s = re.sub(f"([{V_CHARS}])ɹ(?![{V_CHARS}])", r"\1", s).replace("ɚ", "ə")   # only before a consonant or the end
    s = s.replace("ɛə", "eɪ")   # "swear" heard as swɛɚ
    # "all"/"walk" (ɔ) is heard anywhere from ɑ to oʊ; O matches both. "oi" is O + ɪ so "loʊɪnz" fits too.
    s = s.replace("ɔ", "O").replace("ɒ", "ɑ").replace("OI", "Oɪ")
    s = re.sub(r"\be\b|e(?!ɪ)", "eɪ", s)
    s = re.sub(r"o(?!ʊ)", "O", s)   # a bare o (British "all", "walk") sits between ɑ and oʊ
    s = s.replace("i", "ɪ").replace("u", "ʊ")   # tense/lax pairs are recogniser noise here
    out, i = [], 0
    while i < len(s):
        two = s[i:i + 2]
        u = two if two in UNITS else s[i]
        i += len(u)
        if not (out and out[-1] == u and u[0] in VOWELS):   # "being" bɪɪŋ said as bɪŋ
            out.append(u)
    return out


def cmu_ipa(pr):
    out = []
    for x in pr:
        if x[-1].isdigit():
            v = CMU_V[x[:-1]]
            out.append("ə" if x == "AH0" else ("ɪ" if x == "IH0" else v))
        else:
            out.append(CMU_C[x])
    return "".join(out)


def load_lexicon(path):
    lex = {}
    for l in open(path, encoding="utf-8"):
        if l.strip() and not l.startswith("#"):
            p = l.rstrip("\n").split("\t")
            if len(p) >= 4 and p[3] == "approved":
                lex[p[0]] = p[1]
    return ({w: ph for w, ph in lex.items() if w.isupper() and len(w) > 1},
            {w.lower(): ph for w, ph in lex.items() if not (w.isupper() and len(w) > 1)})


SAME = {("ə", "ɪ"), ("ɪ", "ə"),   # weak vowels: "images" as -ɪz or -əz are both fine
        ("O", "ɑ"), ("ɑ", "O"), ("O", "oʊ"), ("oʊ", "O")}


def cost(a, b):
    return 0 if a == b or (a, b) in SAME else 1


def align(ref, hyp):
    """Levenshtein alignment; returns list of (ref_index or None, hyp_unit or None)."""
    n, m = len(ref), len(hyp)
    d = np.zeros((n + 1, m + 1), dtype=np.int32)
    d[:, 0] = np.arange(n + 1); d[0, :] = np.arange(m + 1)
    for i in range(1, n + 1):
        for j in range(1, m + 1):
            d[i, j] = min(d[i - 1, j] + 1, d[i, j - 1] + 1, d[i - 1, j - 1] + cost(ref[i - 1], hyp[j - 1]))
    i, j, out = n, m, []
    while i > 0 or j > 0:
        if i > 0 and j > 0 and d[i, j] == d[i - 1, j - 1] + cost(ref[i - 1], hyp[j - 1]):
            out.append((i - 1, hyp[j - 1])); i -= 1; j -= 1
        elif i > 0 and d[i, j] == d[i - 1, j] + 1:
            out.append((i - 1, None)); i -= 1
        else:
            out.append((None, hyp[j - 1])); j -= 1
    return out[::-1]


def word_errors(ref, heard):
    e = {"err": 0.0, "vowel": False, "full": False}
    for ri, h in align(ref, heard):
        if ri is None or (h is None and ref[ri] == "ə" and ri + 1 == len(ref)):
            e["err"] += 0.5
        elif cost(ref[ri], h):
            e["err"] += 1
            if ref[ri][0] in VOWELS or (h and h[0] in VOWELS):
                e["vowel"] = True
            if ref[ri] == "ə" and h in FULL:
                e["full"] = True
    return e


def check_chapter(job, model, proc, dev, cmu, exact, loose, common, tsv, names):
    verses = [re.sub(r"[\[\]]", "", l.rstrip("\n").split("\t", 3)[3]) for l in open(tsv, encoding="utf-8")
              if l.split("\t")[0] == str(job["book"]) and l.split("\t")[1] == str(job["chapter"])]
    starts = [int(l.split("\t")[2]) for l in open(job["timings"]) if l.strip() and int(l.split("\t")[0]) == job["chapter"]]
    raw = subprocess.run(["ffmpeg", "-v", "error", "-i", job["audio"], "-f", "f32le", "-ac", "1", "-ar", str(SR), "-"],
                         check=True, capture_output=True).stdout
    audio = np.frombuffer(raw, dtype=np.float32)

    words_all = [[m.group() for m in WORD.finditer(t)] for t in verses]
    need = sorted({re.sub(r"['’]s$", "", w).lower() for ws in words_all for w in ws})
    esp = dict(zip(need, phonemize(need, language="en-us", backend="espeak", with_stress=True, strip=True)))

    flags, every = [], []
    for v, text in enumerate(verses, 1):
        a = int(starts[v - 1] / 1000 * SR)
        b = int(starts[v] / 1000 * SR) if v < len(starts) else len(audio)
        b = min(b, a + 90 * SR)   # a verse never runs this long; some recordings end in many minutes of silence
        seg = audio[a:b]
        with torch.inference_mode():
            x = proc(seg, sampling_rate=SR, return_tensors="pt").input_values.to(dev, next(model.parameters()).dtype)
            ids = model(x).logits.argmax(-1)
        heard = units(proc.batch_decode(ids)[0])
        ref, owner, refs = [], [], []
        for k, w in enumerate(words_all[v - 1]):
            base = re.sub(r"['’]s$", "", w)
            ph = exact.get(base) or loose.get(base.lower())
            src = "fix"
            alts = []
            if not ph and base.lower() in cmu:
                alts = [cmu_ipa(c) for c in cmu[base.lower()]] + EXTRA.get(base.lower(), [])
                ph, src = alts[0], "dictionary"
            if not ph:
                ph, src = esp[base.lower()], "espeak"
            u = units(ph)
            refs.append((w, ph, src, alts))
            ref += u; owner += [k] * len(u)
        per = {}
        last = 0
        for ri, h in align(ref, heard):
            k = owner[ri] if ri is not None else last
            last = k
            e = per.setdefault(k, {"heard": [], "err": 0.0, "vowel": False, "full": False})
            if h is not None:
                e["heard"].append(h)
            if ri is None or (h is None and ref[ri] == "ə" and (ri + 1 == len(ref) or owner[ri + 1] != owner[ri])):
                e["err"] += 0.5   # an extra sound, or a dropped final "uh" ("anger", "order")
            elif cost(ref[ri], h):
                e["err"] += 1
                if ref[ri][0] in VOWELS or (h and h[0] in VOWELS):
                    e["vowel"] = True
                if ref[ri] == "ə" and h in FULL:
                    e["full"] = True
        for k, (w, ph, src, alts) in enumerate(refs):
            e = per.get(k, {"heard": [], "err": len(units(ph)), "vowel": True, "full": False})
            # The dictionary often lists more than one way to say a word ("houses" with s or z): take the closest.
            for alt in alts[1:]:
                e2 = word_errors(units(alt), e["heard"])
                if e2["err"] < e["err"]:
                    ph, e = alt, dict(e2, heard=e["heard"])
            # A short word heard with no vowel at all was swallowed by its neighbour, not mispronounced.
            if not any(h[0] in VOWELS for h in e["heard"]) and len(units(ph)) <= 5:
                continue
            n = max(1, len(units(ph)))
            score = e["err"] / n
            if e["err"] > 0:
                every.append({"verse": v, "word": w, "ref": "".join(units(ph)), "heard": "".join(e["heard"]), "err": e["err"], "n": n})
            # Words said thousands of times would have been noticed by now; their mismatches are recogniser noise.
            if re.sub(r"['’]s$", "", w).lower() in common:
                continue
            why = None
            if len(w) >= 4 and e["err"] >= 2 and score >= 0.25:
                why = "several sounds differ"
            elif len(w) >= 4 and e["err"] >= 1 and e["vowel"] and n <= 6 and score >= 0.25:
                why = "a vowel differs"
            elif len(w) >= 5 and e["full"]:
                why = "full vowel where a soft one belongs"
            if why:
                flags.append({"verse": v, "word": w, "ref": "".join(units(ph)), "ipa": ph, "heard": "".join(e["heard"]), "source": src,
                              "score": round(score, 2), "why": why,
                              "name": re.sub(r"['’]s$", "", w).lower() in names})
    return flags, every, len(verses)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--audio")
    ap.add_argument("--timings", help="chapter<TAB>verse<TAB>start_ms")
    ap.add_argument("--book", type=int)
    ap.add_argument("--chapter", type=int)
    ap.add_argument("--out")
    ap.add_argument("--jobs", help="JSON list of {audio, timings, book, chapter, out} to check with one model load")
    ap.add_argument("--tsv", default=os.path.join(HERE, "..", "app", "src", "main", "assets", "kjv.tsv"))
    ap.add_argument("--lexicon", default=os.path.join(HERE, "pronunciations.tsv"))
    ap.add_argument("--common", type=int, default=300, help="skip words that occur at least this often in the KJV")
    ap.add_argument("--resume", action="store_true", help="skip jobs whose output already exists")
    ap.add_argument("--debug", help="also write every word with any mismatch to this file")
    args = ap.parse_args()
    jobs = json.load(open(args.jobs)) if args.jobs else [
        {"audio": args.audio, "timings": args.timings, "book": args.book, "chapter": args.chapter, "out": args.out}]

    counts = {}
    for l in open(args.tsv, encoding="utf-8"):
        for m in WORD.finditer(l.rstrip("\n").split("\t", 3)[3]):
            k = re.sub(r"['’]s$", "", m.group()).lower()
            counts[k] = counts.get(k, 0) + 1
    common = {w for w, c in counts.items() if c >= args.common}
    # A name is a word capitalised mid-sentence and never written in lower case.
    mid_cap, lower = set(), set()
    for l in open(args.tsv, encoding="utf-8"):
        prev = "."
        for m in re.finditer(WORD.pattern + r"|[.;:?!]", re.sub(r"[\[\]]", "", l.rstrip("\n").split("\t", 3)[3])):
            w = m.group()
            if w in ".;:?!":
                prev = "."; continue
            k = re.sub(r"['’]s$", "", w).lower()
            t = m.string
            if w[0].islower() and "-" in (t[m.start() - 1:m.start()], t[m.end():m.end() + 1]):
                mid_cap.add(k)    # part of a hyphenated name like Beer-sheba
            elif w[0].islower():
                lower.add(k)
            elif prev != "." and not w.isupper():
                mid_cap.add(k)
            prev = w
    names = mid_cap - lower

    exact, loose = load_lexicon(args.lexicon)
    cmu = cmudict.dict()
    name = "facebook/wav2vec2-lv-60-espeak-cv-ft"
    proc = Wav2Vec2Processor.from_pretrained(name)
    dev = "cuda" if torch.cuda.is_available() else "cpu"
    model = Wav2Vec2ForCTC.from_pretrained(name).to(dev).eval()
    if dev == "cuda":
        model = model.half()   # about twice as fast; the most likely sound rarely changes

    for job in jobs:
        if args.resume and os.path.exists(job["out"]):
            continue
        flags, every, nv = check_chapter(job, model, proc, dev, cmu, exact, loose, common, args.tsv, names)
        if args.debug and len(jobs) == 1:
            json.dump(every, open(args.debug, "w", encoding="utf-8"), ensure_ascii=False, indent=1)
        os.makedirs(os.path.dirname(os.path.abspath(job["out"])), exist_ok=True)
        json.dump(flags, open(job["out"], "w", encoding="utf-8"), ensure_ascii=False, indent=1)
        print(f"{job['out']}: {len(flags)} words flagged in {nv} verses", flush=True)


if __name__ == "__main__":
    sys.exit(main())
