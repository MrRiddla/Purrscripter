"""Which pages get a second reading, running the second reader, and turning the comparison into flags."""
import difflib, json, os, queue, random, re, subprocess, sys, threading
from pathlib import Path
import compare

ROOT = Path(__file__).resolve().parent.parent
PYTHON = Path(os.environ.get("PURRDOC_SECOND_PYTHON") or sys.executable)
MODEL = Path(os.environ.get("PURRDOC_SECOND_MODEL") or Path(os.environ.get("PURRDOC_MODELS", ROOT / "models")) / "lighton")
TOGETHER = 3                                       # pages read at once; needs about 4 GB of graphics memory
NUMBERS = ("date", "amount", "case number", "number")


def installed(): return PYTHON.exists() and (MODEL / "config.json").exists()


def wanted(pg, double_check):
    """Weak pages, or every page with dates and amounts when double-checking. Never pages where it could only invent text."""
    if pg["kind"] == "typed PDF page" or any(pg.get(k) for k in ("needs_caption", "blank", "unreadable")): return False
    return bool(pg["flags"]) or double_check and any(c.isdigit() for l in pg["lines"] for c in l["text"])


class Second:
    """The second reader in its own process, so its memory is given back when it closes."""
    def __init__(self, limit=300):
        self.limit, self.lines = limit, queue.Queue()
        self.p = subprocess.Popen([str(PYTHON), str(Path(__file__).with_name("second.py")), str(MODEL), str(limit)], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                  stderr=subprocess.DEVNULL, text=True, encoding="utf-8", errors="replace", env={**os.environ, "PYTHONUTF8": "1"},
                                  creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
        threading.Thread(target=self._listen, daemon=True).start()
        try:
            a = self._answer(180)
            if not a.get("ready"): raise RuntimeError(a.get("fatal", "it did not start"))
        except BaseException:
            self.close()
            raise

    def _listen(self):
        for l in self.p.stdout:
            if l.startswith("@"): self.lines.put(json.loads(l[1:]))
        self.lines.put(dict(fatal="the second reader stopped"))

    def _answer(self, wait):
        try: return self.lines.get(timeout=wait)
        except queue.Empty: raise RuntimeError("the second reader stopped answering") from None

    def read(self, pictures):
        """Read up to TOGETHER pages; returns one answer per page."""
        try:
            self.p.stdin.write(json.dumps([str(Path(p).resolve()) for p in pictures]) + "\n")
            self.p.stdin.flush()
        except OSError: raise RuntimeError("the second reader stopped") from None
        a = self._answer((self.limit + 60) * (len(pictures) + 1))
        if a.get("fatal"): raise RuntimeError(a["fatal"])
        return [dict(p, seconds=round(a["seconds"] / len(pictures), 1)) for p in a["pages"]]

    def close(self):
        try: self.p.stdin.close()
        except OSError: pass
        try: self.p.wait(10)
        except subprocess.TimeoutExpired: self.p.kill()


def alike(a, b):
    a, b = compare.plain(a), compare.plain(b)
    return difflib.SequenceMatcher(None, a, b, autojunk=False).ratio() if a and b else 0


def same_spot(a, b):
    """Two readings of one word, rather than two different words?"""
    if alike(a, b) >= .5: return True
    a, b = compare.plain(a), compare.plain(b)
    return bool(a and b) and a[0] == b[0] and abs(len(a) - len(b)) <= 1 and alike(a, b) >= .4


def spans(line):
    at, out = 0, []
    for w in line["words"]:
        i = line["text"].find(w[0], at) if w[0] else -1
        out.append(None if i < 0 else (i, i + len(w[0])))
        if i >= 0: at = i + len(w[0])
    return out


def bar_read_as_letter(first, second):
    """"1|NAME" read as "1JNAME": the second reader has the bar, and nothing else differs."""
    if not second or "|" not in second: return False
    fixed = re.sub(r"(?<=\d)[JlI!\]\[1](?=\s?[A-Z]{2}|$)", "|", first, count=1)
    return fixed != first and "".join(fixed.split()) == "".join(second.split())


def settle_page(pg, answer, word_kind):
    """Fill in second readings, clear weak ordinary words both readers agree on, and return new flags for disagreements."""
    pg["second"] = dict(seconds=answer["seconds"], text=answer["text"], cut=answer.get("cut"), used=True)
    look = compare.compare([(l["text"], l["box"]) for l in pg["lines"]], answer["text"])
    clear = same = 0                                       # does it describe this page at all?
    for n, l in enumerate(pg["lines"]):
        for w, s in zip(l["words"], spans(l)):
            if s and w[1] >= .95 and len(compare.plain(w[0])) >= 4:
                x = look(n, *s)
                if x is not None:
                    clear += 1
                    same += compare.plain(x) == compare.plain(w[0])
    pg["second"].update(compared=clear, matched=same)
    if clear < 8 or same < .6 * clear:
        pg["second"]["used"] = False
        pg["notes"].append("the second reading could not be matched to this page, so it was not used")
        return []
    if answer.get("cut"): pg["notes"].append(f"the second reading was cut short ({answer['cut']})")
    taken = set()
    for f in pg["flags"]:
        taken |= {(f["line"], i) for i in range(*f["span"])}
        x = look(f["line"], *f["span"])
        box = x is not None and re.search(r"\[[ x]\]", x)
        if x and (box or alike(f["first"], x) >= .4): f["second"] = x
        if bar_read_as_letter(f["first"], f["second"]):
            f["final"], f["how"] = f["second"], "readers agree"
        elif f["kind"] == "word" and f["second"] and compare.plain(f["second"]) == compare.plain(f["first"]) and not re.search(r"\[[ x]\]", f["first"]):
            f["final"], f["how"] = f["first"], "readers agree"   # never for numbers, dates, amounts, case numbers or boxes
    new = []
    for n, l in enumerate(pg["lines"]):
        for w, s in zip(l["words"], spans(l)):
            if not s or (n, s[0]) in taken: continue
            x = look(n, *s)
            if not x or compare.plain(x) == compare.plain(w[0]): continue
            mine, its = re.findall(r"\[[ x]\]", w[0]), re.findall(r"\[[ x]\]", x)
            bare = lambda t: compare.plain(re.sub(r"\[[ x]\]", "", t))
            if bare(x) == bare(w[0]):
                if "[x]" not in its and not mine: continue       # it only adds an empty box
                if mine and its[:len(mine)] == mine and "[x]" not in its[len(mine):]: continue
            elif x.startswith(w[0]) and w[0].endswith("-") or x.endswith("-" + w[0]): continue      # a word split at its hyphen
            elif not same_spot(w[0], x): continue                 # not the same spot
            new.append(dict(line=n, span=list(s), kind=word_kind(l["text"], *s), score=w[1], box=w[2], first=w[0], second=x, reason="readers differ"))
            if bar_read_as_letter(w[0], x): new[-1].update(final=x, how="readers agree")
    return new


def spot_checks(pages, count, word_kind):
    """A few numbers nobody doubted, picked at random, to measure mistakes that scored high."""
    pool = []
    for pg in pages:
        if pg["kind"] == "typed PDF page" or any(pg.get(k) for k in ("needs_caption", "blank", "unreadable")): continue
        taken = {(f["line"], i) for f in pg["flags"] for i in range(*f["span"])}
        for n, l in enumerate(pg["lines"]):
            for w, s in zip(l["words"], spans(l)):
                if s and (n, s[0]) not in taken and sum(c.isdigit() for c in w[0]) >= 2 and word_kind(l["text"], *s) in NUMBERS:
                    pool.append((pg, dict(line=n, span=list(s), kind=word_kind(l["text"], *s), score=w[1], box=w[2], first=w[0], second=None, reason="spot check")))
    return random.sample(pool, min(count, len(pool)))
