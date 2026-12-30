"""Lay the second reading beside the first, character by character, and say what it has where each word stands.

The two readers put a page in different order, so each line looks for its own place in the second reading.
When a line could belong in several places and its neighbors cannot settle it, the answer is "not found", never a guess.
"""
import html, re
import numpy as np
import tables

SAME = str.maketrans({"\u2013": "-", "\u2014": "-", "\u2010": "-", "\u2212": "-", "\u2018": "'", "\u2019": "'", "\u201c": '"', "\u201d": '"', "_": " ",
                      "\u25a1": "\u2610", "\u2611": "\u2612", "\u2714": "\u2612", "\u2713": "\u2612"})
EMPTY, MARKED = "\u2610", "\u2612"


BAR = re.compile(r"(?<=\d)\|(?=[ \t]?[A-Z]{2}|[ \t]*$)", re.M)


def tidy(md):
    """Plain text of the second reader's Markdown/HTML."""
    t = re.sub(r"<br\s*/?>|</?(?:tr|td|th|table|thead|tbody|p|div)[^>]*>", " \n ", md)
    t = re.sub(r"</?[a-zA-Z][^>]*>", "", t)                   # <<<< in the text itself stays
    t = re.sub(r"!\[[^\]]*\]\([^)]*\)", " ", html.unescape(t))
    t = re.sub(r"\$?\^\{?\\?(?:text|mathrm)?\{?(\w+)\}*\$?", r"\1", t)
    t = re.sub(r"(?m)^\s*(?:#+ |-{3,}\s*$|[-*] (?=\S))", " ", t)
    return boxes(re.sub(r"\*\*|\*(?=\S)|(?<=\S)\*|`|\||\\(?=[\W_])", lambda m: " " if m[0] == "|" else "", BAR.sub("\u00a6", t)).replace("\u00a6", "|"))


def boxes(t): return re.sub(r"\[[xX]\]", MARKED, re.sub(r"\[ ?\]", EMPTY, t)).translate(SAME)


def plain(t):
    """For deciding whether two readings of a word are the same: letters, digits, box marks and the signs inside numbers."""
    t = boxes(t).casefold()
    t = re.sub(r"\$\s*-\s*(?=\d)", "-$", t)                  # $-5.00 and -$5.00 are the same amount
    t = re.sub(r"(?<=\d)[.,](?=\d)|(?<=\d)-(?=\d)", lambda m: {".": "\u0001", ",": "\u0002", "-": "\u0003"}[m[0]], t)
    t = re.sub(r"-(?=\$?\d)|(?<=\$)-", "\u0003", t)            # a minus sign matters
    return "".join(c for c in t if c.isalnum() or c in "$%\u0001\u0002\u0003" + EMPTY + MARKED)


class Stream:
    def __init__(self, md):
        self.text = tidy(md)
        self.at = [i for i, c in enumerate(self.text) if not c.isspace()]
        self.key = np.array([ord(self.text[i].casefold()[0]) for i in self.at], np.int32)

    def align(self, q):
        """Best place for q. Returns cost per end position and the full table for walking back."""
        n, D = len(self.key), np.zeros((len(q) + 1, len(self.key) + 1), np.int16)
        ramp = np.arange(n + 1, dtype=np.int16)
        for i, c in enumerate(q, 1):
            row = np.minimum(D[i - 1, 1:] + 1, D[i - 1, :-1] + (self.key != ord(c.casefold()[0])))
            row = np.concatenate(([i], row)).astype(np.int16)
            D[i] = np.minimum.accumulate(row - ramp) + ramp   # allow extra characters in the second reading
        return D

    def walk(self, D, q, end):
        """For each character of q, the position it met in the stream, or None."""
        i, j, met = len(q), end, [None] * len(q)
        while i > 0:
            if j > 0 and D[i, j] == D[i - 1, j - 1] + (self.key[j - 1] != ord(q[i - 1].casefold()[0])):
                met[i - 1] = j - 1
                i, j = i - 1, j - 1
            elif D[i, j] == D[i - 1, j] + 1: i -= 1
            else: j -= 1
        return met

    def places(self, D, length):
        """Separate good ends, best first: [(cost, end)]."""
        last, out = D[length].astype(int), []
        best = int(last.min())
        for e in np.argsort(last, kind="stable")[:400]:
            if last[e] > best + max(1, length * .1): break
            if all(abs(int(e) - o[1]) > max(2, length * .5) for o in out): out.append((int(last[e]), int(e)))
        return out

    def between(self, met, a, b):
        """What the second reading has for characters a..b, including extra characters stuck to them."""
        got = [m for m in met[a:b] if m is not None]
        if not got: return ""
        lo, hi = min(got), max(got)
        before = max((m for m in met[:a] if m is not None), default=-1)
        after = min((m for m in met[b:] if m is not None), default=len(self.at))
        while lo - 1 > before and (self.at[lo] - self.at[lo - 1] == 1 or self.text[self.at[lo - 1]] in EMPTY + MARKED): lo -= 1
        while hi + 1 < after and self.at[hi + 1] - self.at[hi] == 1: hi += 1
        return re.sub(r"\s+", " ", self.text[self.at[lo]:self.at[hi] + 1]).replace(EMPTY, "[ ]").replace(MARKED, "[x]").strip()


BULLET = re.compile(r"^\s*[-\u2022](?=\s?(?:[^\W\d_]|\d{4}\s+[^\W\d_]))")


class Line:
    """A line as the matcher sees it: characters without spaces, and where each came from."""
    def __init__(self, text, box):
        self.texto, self.caja = text, box
        t = re.sub(r"\[([ x])\]", lambda m: (EMPTY if m[1] == " " else MARKED) + "  ", text).translate(SAME)   # same length
        b = BULLET.match(t)
        self.bullet = b.end() if b else 0                      # left out of the matching, put back on the answer
        self.pos = [i for i, c in enumerate(t) if not c.isspace() and i >= self.bullet]
        self.q = "".join(t[i] for i in self.pos)


def compare(lines, md):
    """lines: [(text, box)]. Returns (function(line, start, end) -> second reading or None, share of clear words confirmed)."""
    s = Stream(md)
    L = [Line(t, b) for t, b in lines]
    found, unclear = {}, {}                                    # line -> met positions
    if not len(s.key): return lambda n, a, b: None
    order = tables._rows([l for l in L if l.q])
    index = {id(l): n for n, l in enumerate(L)}
    for row in order:
        q = "".join(l.q for l in row)
        if len(row) > 1 and len(q) <= 400:
            D = s.align(q)
            p = s.places(D, len(q))
            if len(p) == 1 and p[0][0] <= .25 * len(q):
                met, at = s.walk(D, q, p[0][1]), 0
                for l in row:
                    found[index[id(l)]] = met[at:at + len(l.q)]
                    at += len(l.q)
                continue
        for l in row:
            D = s.align(l.q)
            p = s.places(D, len(l.q))
            if not p or p[0][0] > (.55 if len(l.q) >= 40 else .4 if len(l.q) >= 25 else .3) * len(l.q): continue
            if len(p) == 1 and len(l.q) >= 4: found[index[id(l)]] = s.walk(D, l.q, p[0][1])
            else: unclear[index[id(l)]] = (D, p)
    # A repeated or tiny line is accepted only where its settled neighbors above and below leave exactly one place for it
    flat = [index[id(l)] for row in order for l in row]
    settled = dict(found)
    for k, n in enumerate(flat):
        if n not in unclear: continue
        D, p = unclear[n]
        up = next((max(m for m in settled[x] if m is not None) for x in reversed(flat[max(0, k - 4):k]) if x in settled and any(m is not None for m in settled[x])), None)
        down = next((min(m for m in settled[x] if m is not None) for x in flat[k + 1:k + 5] if x in settled and any(m is not None for m in settled[x])), None)
        if up is None or down is None or not up < down <= up + 400: continue
        ends = [e for _, e in p if up < e - 1 < down and e - len(L[n].q) >= up - 1]
        if len(ends) == 1: found[n] = s.walk(D, L[n].q, ends[0])

    several = {n: [s.walk(D, L[n].q, e) for _, e in p] for n, (D, p) in unclear.items() if n not in found and len(L[n].q) >= 6 and len(p) <= 12}

    def second(n, a, b):
        x = said_at(n, a, b)
        cut = L[n].bullet
        if x and a < cut: x = text_of(n)[a:cut] + x.lstrip("-\u2022 ")
        return x

    def text_of(n): return L[n].texto

    def said_at(n, a, b):
        ks = [k for k, i in enumerate(L[n].pos) if a <= i < b]
        if not ks: return None
        if n in found: return s.between(found[n], ks[0], ks[-1] + 1)
        said = [s.between(m, ks[0], ks[-1] + 1) for m in several.get(n, ())]
        return said[0] if said and len({plain(x) for x in said}) == 1 else None      # every possible place says the same
    return second
