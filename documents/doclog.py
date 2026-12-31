"""The full log (stays on this computer) and the share log made from it (no names, no document text)."""
import csv, datetime, difflib, io, os
from pathlib import Path

COLUMNS = ["when", "what", "file", "page", "spot", "kind", "first_reading", "first_score", "second_reading", "final_text", "how",
           "page_kind", "sharpness", "shadow", "files", "failed", "pages", "words", "flags", "seconds", "cutoff", "old", "new", "strict_cutoff", "loose_cutoff", "reason", "second_pages", "cleared", "resolution", "circle_back"]
SHARED = ["day", "what", "reason", "kind", "first_score", "second_reading", "result", "wrong_characters", "how", "page_kind", "sharpness", "shadow",
          "files", "failed", "pages", "words", "flags", "seconds", "cutoff", "old", "new", "strict_cutoff", "loose_cutoff", "second_pages", "cleared", "resolution", "circle_back"]


def wrong_characters(read, right):
    """Only short slips such as 8 -> 6, so whole words never reach the share log."""
    if read == right: return ""
    out = []
    for op, a, b, c, d in difflib.SequenceMatcher(None, read, right, autojunk=False).get_opcodes():
        if op == "equal": continue
        if b - a > 2 or d - c > 2: return "longer change"
        out.append(f"{read[a:b] or '(nothing)'} -> {right[c:d] or '(nothing)'}")
    return "; ".join(out) if len(out) <= 2 else "several characters"


def _share(data, current):
    st = current
    with open(data / "logs/full_log.csv", encoding="utf-8-sig", newline="") as f: rows = list(csv.DictReader(f))
    s = io.StringIO()
    s.write(f"""# PURRSCRIPTER DOCUMENT LOG, FOR SHARING
# Purrscripter reads scanned pages. Words the first reader (LegereOCR) scored below a cutoff are flagged. Weak pages also go to a
# second reader (LightOnOCR, no scores), and words where the two differ are flagged too. The user settles each flag.
# This file has no file names and no document text. Mistakes that scored above the cutoffs show only through
# reader differences and spot checks.
# Current cutoffs: {st['strict']} for dates, amounts, case numbers and other numbers; {st['loose']} for ordinary words. Scores run 0 to 1.
# WANTED BACK: should either cutoff go up or down, and why? Which kinds of text, characters or page conditions cause the most mistakes?
# Rows: "flag" = one settled or skipped flag, "ai check" = the user's own AI read a spot the user had already answered, "batch" = totals for one run, "cutoff" = a cutoff was changed.
# reason: low score, readers differ, or spot check = a number that scored well, picked at random, to measure mistakes nobody would catch.
# second_pages: pages the second reader read. cleared: weak ordinary words accepted because both readers agreed (never numbers).
# result: right = the first reading was correct, wrong = it was corrected, open = sent to Circle back, not settled yet.
# wrong_characters: as read -> correct. how: typed, first (kept the first reading), second (took the second reader's), LLM (the user's own AI read the picture), circle back.
# resolution: what the user did: corrected, kept as read, nothing there, skipped, or AI answered. circle_back: yes = also sent to the user's AI.
# second_reading: whether the second reader agreed with the first, or none. sharpness: higher is sharper. shadow: 0 to 100, higher is darker.
""")
    w = csv.DictWriter(s, SHARED, extrasaction="ignore", lineterminator="\n")
    w.writeheader()
    for r in rows:
        o = dict(r, day=r["when"][:10])
        if r["what"] == "flag":
            o["second_reading"] = "none" if not r["second_reading"] else "agreed" if r["second_reading"] == r["first_reading"] else "differed"
            o["result"] = "open" if r["how"] in ("circle back", "skipped") else "right" if r["final_text"] == r["first_reading"] else "wrong"
            o["wrong_characters"] = wrong_characters(r["first_reading"], r["final_text"]) if o["result"] == "wrong" else ""
        w.writerow(o)
    tmp = data / "logs/share_log.tmp"
    tmp.write_text(s.getvalue(), "utf-8", newline="\n")
    os.replace(tmp, data / "logs/share_log.csv")


def _add(data, st, rows):
    if not rows: return
    path = Path(data) / "logs/full_log.csv"
    path.parent.mkdir(parents=True, exist_ok=True)
    new = not path.exists()
    if not new:                                   # a log from before a column was added
        with open(path, encoding="utf-8-sig", newline="") as f:
            reader = csv.DictReader(f)
            old = None if reader.fieldnames == COLUMNS else list(reader)
        if old is not None:
            with open(path, "w", encoding="utf-8-sig", newline="") as f:
                w = csv.DictWriter(f, COLUMNS, extrasaction="ignore")
                w.writeheader()
                w.writerows(old)
    now = datetime.datetime.now().isoformat(timespec="seconds")
    with open(path, "a", encoding="utf-8-sig" if new else "utf-8", newline="") as f:
        w = csv.DictWriter(f, COLUMNS)
        if new: w.writeheader()
        for r in rows: w.writerow(dict(when=now, strict_cutoff=st["strict"], loose_cutoff=st["loose"], **r))
    _share(Path(data), st)


def resolution(f):
    if f["how"] == "circle back": return "skipped"
    if f["how"] == "LLM": return "AI answered"
    if f["final"] == "": return "nothing there"
    return "kept as read" if f["final"] == f["first"] else "corrected"


def _row(p, f, **more):
    return dict(dict(what="flag", file=p["source"], page=p["source_page"], spot=f["id"], reason=f.get("reason"), kind=f["kind"], first_reading=f["first"], first_score=f["score"],
                     second_reading=f["second"], final_text=f["final"], how=f["how"], page_kind=p["kind"], sharpness=p["sharpness"], shadow=p["shadow"],
                     circle_back="yes" if f.get("circle") else ""), **more)


def settled(data, st, rec, items, skipped=()):
    st = dict(st, **rec["cutoffs"])      # the cutoffs that raised these flags
    _add(data, st, [_row(p, f, resolution=resolution(f)) for p, f in items]
                   + [_row(p, f, final_text="", how="skipped", resolution="skipped") for p, f in skipped])


def checked(data, st, rec, seen):
    st = dict(st, **rec["cutoffs"])
    _add(data, st, [_row(p, f, what="ai check", resolution="AI agreed" if same else "AI differed") for p, f, same in seen])


def batch(data, st, totals): _add(data, st, [dict(what="batch", **totals)])


def cutoff(data, st, name, old, new): _add(data, st, [dict(what="cutoff", cutoff=name, old=old, new=new)])
