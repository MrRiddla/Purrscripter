"""Purrscripter documents engine: files in; searchable PDF, Markdown, JSON and logs out.

  documents.py run FILE... [--out DIR] [--prefix TEXT] [--join] [--replace on|off] [--replace-corrected yes|no] ...
  documents.py settle RECORD.json ANSWERS.json     apply corrections and captions, rewrite the outputs
  documents.py check FILE... [--out DIR]           list earlier outputs that hold typed corrections
  documents.py set NAME=VALUE...                   change remembered settings (log=off, strict=0.98 ...)
  documents.py redo RECORD.json PAGE ...           do one page again: from the original, or turned, cropped, lightened
  documents.py split RECORD.json PLAN.json         make smaller documents out of a finished one, without reading it again
  documents.py circle RECORD.json... --to DIR      pictures and a prompt for the user's own AI assistant
  documents.py match DIR REPLY.txt                 put that assistant's reply back where it belongs
  documents.py @ARGUMENTS.json                     any of these, with the arguments in a file (how Purrscripter calls it)

Messages on stdout are KIND|text, like worker.py: STATUS, PROGRESS, REVIEW, DONE, ERROR, and for the window
FILE, SAVED, FAILED, SPLIT, CIRCLE and MATCHED, which carry JSON.
Originals are only ever opened for reading.
"""
import argparse, copy, ctypes, datetime, gc, hashlib, json, os, re, shutil, sys, time, uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MODELS = Path(os.environ.get("PURRDOC_MODELS", ROOT / "models"))
os.environ.setdefault("LEGERE_MODELOS", str(MODELS / "legere"))
os.environ.setdefault("LEGERE_DESCARGA", "0")      # never fetch anything by itself
os.environ.setdefault("PYTHONUTF8", "1")
sys.path.insert(0, str(Path(__file__).resolve().parent))
import cv2
import numpy as np
import pikepdf
import pypdfium2
from PIL import Image, ImageFont, ImageOps, ImageSequence, UnidentifiedImageError
import images
import doclog
import handoff
import circleback
import tables

DATA = Path(os.environ.get("PURRDOC_DATA", ROOT / "document_data"))
PICTURES = {".jpg", ".jpeg", ".png", ".tif", ".tiff", ".bmp", ".webp"}
DEFAULTS = dict(log=True, underscores=True, replace=False, pdf=True, markdown=True, json=True,
                strict=0.98, loose=0.80,           # both cutoffs are starting guesses
                second=True, double_check=False,   # second reader on weak pages; on every page with numbers
                spot_checks=2)                     # numbers nobody doubted to show per document
DPI = 300


def say(kind, text=""):
    print(f"{kind}|{str(text).replace(chr(10), ' ')}", flush=True)


def write_atomic(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(path.name + f".{uuid.uuid4().hex[:6]}.tmp")
    tmp.write_bytes(data if isinstance(data, bytes) else data.encode("utf-8"))
    os.replace(tmp, path)


def settings():
    f = DATA / "settings.json"
    return {**DEFAULTS, **(json.loads(f.read_text("utf-8")) if f.exists() else {})}


# ---------------------------------------------------------------- opening files

def open_pages(path):
    """Yield (page number, picture, size in points or None, extra) one at a time.
    extra is the PDF's path for a typed page, "image" for a PDF page that contains a picture, else None."""
    if path.suffix.lower() == ".pdf":
        pdf = pypdfium2.PdfDocument(str(path))
        try:
            pdf.init_forms()                       # so filled-in form fields are drawn
            for i in range(len(pdf)):
                page = pdf[i]
                W, H = page.get_size()
                text = page.get_textpage().get_text_bounded().strip()
                cover = 0
                for o in page.get_objects(max_depth=4):
                    if o.type == pypdfium2.raw.FPDF_PAGEOBJ_IMAGE:
                        a, b, c, d = o.get_bounds()
                        cover = max(cover, (min(c, W) - max(a, 0)) * (min(d, H) - max(b, 0)) / (W * H))
                if len(text) > 20 and cover < .5:  # typed PDF page: keep it exactly, use its own text
                    yield i + 1, None, (W, H), path
                    continue
                scale = min(DPI / 72, 6000 / max(W, H))
                yield i + 1, page.render(scale=scale, may_draw_forms=True).to_numpy()[:, :, :3].copy(), (W, H), "image" if cover > .01 else None
        finally:
            pdf.close()
    else:
        with Image.open(path) as im:
            for i, frame in enumerate(ImageSequence.Iterator(im)):
                f = ImageOps.exif_transpose(frame)
                if f.mode in ("RGBA", "LA", "P"):
                    f = f.convert("RGBA")
                    f = Image.alpha_composite(Image.new("RGBA", f.size, "white"), f)
                a = np.asarray(f.convert("RGB"))[:, :, ::-1].copy()
                if max(a.shape) > 6000:
                    s = 6000 / max(a.shape)
                    a = cv2.resize(a, None, fx=s, fy=s, interpolation=cv2.INTER_AREA)
                yield i + 1, a, None, None


# ---------------------------------------------------------------- reading and flags

MONTH = r"(?:jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*\.?"
KINDS = [
    ("date", re.compile(rf"\b{MONTH}\s*\d{{1,2}}(?:st|nd|rd|th)?\b(?:,?\s*\d{{2,4}})?|\b\d{{1,2}}(?:st|nd|rd|th)?\s+(?:day\s+of\s+)?{MONTH},?\s*(?:\d{{2,4}})?"
                        r"|\b\d{1,4}[/.-]\d{1,2}[/.-]\d{1,4}\b|\b(?:19|20)\d\d\b(?!\s*-\s*\d)", re.I)),
    ("case number", re.compile(r"\b(?:[A-Z]{1,3}-?)?(?:19|20)\d\d\s*-\s*\d{3,}\b|\b[A-Z]{1,3}-\d{4,}\b", re.I)),
    ("amount", re.compile(r"[-(]?\$\s*-?[\d,.]*\d\)?|\b\d{1,3}(?:,\d{3})+(?:\.\d\d)?\b|\b\d+\.\d\d\b")),
]


def word_spans(line):
    """Where each word sits inside its line's text."""
    at, spans = 0, []
    for w in line.palabras or []:
        i = line.texto.find(w.texto, at) if w.texto else -1
        if i < 0:
            spans.append(None)
        else:
            spans.append((i, i + len(w.texto)))
            at = i + len(w.texto)
    return spans


def word_kind(text, a, b):
    for kind, rx in KINDS:
        if any(m.start() < b and m.end() > a for m in rx.finditer(text)):
            return kind
    return "number" if any(c.isdigit() for c in text[a:b]) else "word"


def find_flags(lines, cut):
    """Weak words, with weak neighbors of the same kind on one line joined into one flag."""
    flags = []
    for n, line in enumerate(lines):
        words, spans, last = line.palabras or [], word_spans(line), None
        if not words or None in spans:             # no usable word positions: judge the line as a whole
            kind = word_kind(line.texto, 0, len(line.texto))
            if any(c.isalnum() for c in line.texto) and line.confianza < (cut["loose"] if kind == "word" else cut["strict"]):
                flags.append(dict(line=n, span=[0, len(line.texto)], kind=kind, score=line.confianza, box=list(line.caja)))
            continue
        for i, (w, (a, b)) in enumerate(zip(words, spans)):
            kind = word_kind(line.texto, a, b)
            if not any(c.isalnum() for c in w.texto) or w.confianza >= (cut["loose"] if kind == "word" else cut["strict"]):
                continue
            x = list(w.caja)
            if last and last[0] == i - 1 and last[1]["kind"] == kind:
                f = last[1]
                f["span"][1], f["score"] = b, min(f["score"], w.confianza)
                f["box"] = [min(f["box"][0], x[0]), min(f["box"][1], x[1]), max(f["box"][2], x[2]), max(f["box"][3], x[3])]
                last = (i, f)
            else:
                f = dict(line=n, span=[a, b], kind=kind, score=w.confianza, box=x)
                flags.append(f)
                last = (i, f)
    return flags


def put_checkboxes(page):
    """The reader finds box marks separately; write them into the text as [x] or [ ] beside the word they belong to."""
    boxes = page.diagnostico.get("casillas") or []
    for c in boxes:
        x0, y0, x1, y1 = c["caja"]
        side, mark, best = x1 - x0, "[ ]" if c["estado"] == "vacia" else "[x]", None
        for l in page.lineas:
            for w, s in zip(l.palabras or [], word_spans(l)):
                a, b, d, e = w.caja
                if s is None or min(y1, e) - max(y0, b) < .4 * min(side, e - b): continue
                over = min(x1, d) - max(x0, a)
                gap = -1 if over > .5 * side else a - x1 if a >= x1 - .5 * side else 1e9
                if gap < 1.2 * side and (best is None or gap < best[0]): best = (gap, l, w, s)
        if not best: continue
        gap, l, w, (a, b) = best
        if re.match(r"\[[x ]\]", w.texto): continue
        rest = w.texto
        if gap < 0:                                # the word swallowed the box, drop its misread outline
            rest = re.sub(r"^[^A-Za-z]+", "", w.texto)
            if len(rest) < 2: rest, w.confianza = "", c["confianza"]
        new = (mark + " " + rest).strip()
        l.texto, w.texto = l.texto[:a] + new + l.texto[b:], new
    return len(boxes)


PUA = 0xE000                                       # private characters that hold a flag's place in the Markdown


def markdown_template(page, flags):
    """The reader's own Markdown with a placeholder for every flag, so later corrections need no re-reading."""
    from legereocr import relaciones
    from legereocr.salidas.markdown import OpcionesMd, markdown_pagina
    plain = OpcionesMd(sin_campos=True)            # its label guessing scrambles sentences on forms
    p = copy.deepcopy(page)
    for l in p.lineas:
        l.texto = re.sub("[\ue000-\uf8ff]", "\ufffd", l.texto)
        for w in l.palabras or []: w.texto = re.sub("[\ue000-\uf8ff]", "\ufffd", w.texto)
    for i in sorted(range(len(flags)), key=lambda i: (flags[i]["line"], -flags[i]["span"][0])):
        f, l = flags[i], p.lineas[flags[i]["line"]]
        a, b = f["span"]
        spans = word_spans(page.lineas[f["line"]])
        l.texto = l.texto[:a] + chr(PUA + i) * (b - a) + l.texto[b:]
        for w, s in zip(l.palabras or [], spans):
            if s and s[0] >= a and s[1] <= b: w.texto = chr(PUA + i) * len(w.texto)
    def prose(lines):
        if not lines: return ""
        q = copy.copy(p)
        q.lineas, q.bloques, q.campos = lines, [], []
        relaciones.extraer_pagina(q)
        return re.sub(r"<!--.*?-->\s*", "", markdown_pagina(q, plain), flags=re.S).strip().replace("\\[x]", "[x]").replace("\\[ ]", "[ ]")

    parts, rest = [], list(p.lineas)
    for rows, _, grid in tables.find(p.lineas):
        inside = {id(l) for row in rows for l in row}
        top = min(l.caja[1] for row in rows for l in row)
        above = [l for l in rest if id(l) not in inside and (l.caja[1] + l.caja[3]) / 2 < top]
        parts += [prose(above), tables.render(grid)]
        gone = inside | {id(l) for l in above}
        rest = [l for l in rest if id(l) not in gone]
    md = "\n\n".join(x for x in [*parts, prose(rest)] if x)
    lost = sorted({flags[i]["line"] for i in range(len(flags)) if chr(PUA + i) not in md})
    return md, lost, {n: p.lineas[n].texto for n in lost}


class Reader:
    def __init__(self): self.o = None

    def read(self, path, pages=None):
        if self.o is None:
            say("STATUS", "Loading the reader")
            from legereocr import Legere
            self.o = Legere(checkboxes=True, stamps=True)
            pool = getattr(self.o, "_pool", None)  # it pauses 30 s when memory is low, to let other pages finish; we only run one
            if hasattr(pool, "espera_ram_max_s"): pool.espera_ram_max_s = 1.0
        doc = self.o.analyze(str(path), pages) if pages else self.o.analyze(str(path))
        if not doc.paginas: raise RuntimeError("the reader returned no page")
        p = doc.paginas[0]
        if p.diagnostico.get("error"): raise RuntimeError(p.diagnostico["error"])
        return p

    def close(self):
        if self.o: self.o.cerrar()


def page_count(path):
    try:
        if path.suffix.lower() == ".pdf":
            pdf = pypdfium2.PdfDocument(str(path))
            try: return len(pdf)
            finally: pdf.close()
        with Image.open(path) as im: return getattr(im, "n_frames", 1)
    except Exception: return 0                     # opening it for real will say what is wrong


def opens(path):
    if path.suffix.lower() == ".pdf": return page_count(path) > 0
    try:
        with Image.open(path) as im: im.load()
        return True
    except Exception: return False


def paper(w, h):
    """Letter or Legal, whichever is nearer in shape; sideways pages stay sideways."""
    long, short = max(w, h), max(1, min(w, h))
    size = (612, 1008) if long / short > 1.47 else (612, 792)
    return size if h >= w else size[::-1]


def do_page(reader, folder, number, source, src_page, img, size, native, opt, cut):
    """Clean, read and store one page. Returns its part of the record, and the reader's own page."""
    t = time.time()
    pg = dict(page=number, source=source.name, source_path=str(source), source_page=src_page, notes=[], caption=None,
              options={k: opt[k] for k in ("clean", "flatten", "deskew", "photo")})
    back, wide = None, None                        # set when a crooked page is kept crooked
    if isinstance(native, Path):
        r = reader.read(native, slice(src_page - 1, src_page))
        with pikepdf.open(native) as src, pikepdf.Pdf.new() as one:
            one.pages.append(src.pages[src_page - 1])
            one.save(folder / f"p{number:04}.pdf")
        pg.update(kind="typed PDF page", paper=list(size), offset=[0, 0], scale=size[0] / r.ancho, sharpness=None, shadow=None, white=None)
        flags = []
    else:
        m = images.measure(img)
        photo = {"auto": m["white"] < .2 and size is None or m["white"] < .05, "yes": True, "no": False}[opt["photo"]]
        pg.update(kind="photo" if photo else "scan", sharpness=m["sharpness"], white=m["white"])
        if photo and opt["flatten"]:
            flat, note = images.flatten(img)
            pg["notes"].append(note)
            if flat is not None: img = flat
        plain, shadow = img, 0
        if opt["clean"]:
            img, shadow = images.clean(img)
            after = images.measure(img)
            if after["midtone"] >= .2:             # mostly picture: whitening would spoil it
                img = plain
                pg["picture"] = True
        pg["shadow"] = shadow
        tmp = folder / "reading.png"
        tmp.write_bytes(cv2.imencode(".png", img, [cv2.IMWRITE_PNG_COMPRESSION, 1])[1].tobytes())
        try:
            r = reader.read(tmp)
        finally:
            tmp.unlink(missing_ok=True)
        tr = r.transformacion
        good = sum(1 for l in r.lineas for x in l.palabras or [] if x.confianza >= .9 and len(re.sub(r"\W", "", x.texto)) > 2)
        # truly empty only if there is no ink at all: a faint page must never be called blank
        pg["blank"] = not r.lineas and float((img.min(2) < 225).mean()) < .0005
        if pg["blank"] and native == "image":      # the PDF holds a picture that would not draw
            pg["blank"] = False
            pg["notes"].append("this page contains a picture that came out empty; the PDF may be damaged")
        pg["unreadable"] = good < 5 and not pg["blank"] and not pg.get("picture")
        if pg["unreadable"]:
            pg["notes"].append("very little could be read; check this page by eye")
            r.ancho, r.alto = (r.alto, r.ancho) if tr.rotacion % 180 else (r.ancho, r.alto)
            r.lineas = []                          # guesses on a page like this would only mislead
        elif tr.invertible:
            img = images.turn(img, tr.rotacion, tr.deskew_grados if opt["deskew"] else 0)
            if tr.deskew_grados and not opt["deskew"] and abs(tr.deskew_grados) >= .01:
                back = images.unturn(img.shape[1], img.shape[0], tr.deskew_grados)
                wide = images.turned_width(img.shape[1], img.shape[0], tr.deskew_grados)
            if tr.rotacion or tr.deskew_grados and opt["deskew"]:
                pg["notes"].append("turned upright" if tr.rotacion else "straightened")
        else:
            pg["notes"].append("text positions are approximate on this page")
        h, w = img.shape[:2]
        if size:
            W, H = size if (size[0] < size[1]) == (w < h) else size[::-1]
        else:
            W, H = paper(w, h)
        s = min(W / w, H / h)
        pg.update(paper=[W, H], offset=[(W - w * s) / 2, 0], scale=s * (wide or w) / r.ancho, image=[w, h, s])
        (folder / f"p{number:04}.jpg").write_bytes(images.jpeg(img))
        pg["checkboxes"] = put_checkboxes(r)
        flags = find_flags(r.lineas, cut)
        if pg.get("picture") and good < 40:
            pg["needs_caption"], flags = True, []  # stray words inside a picture are not text to verify
    if len(flags) > 6000: flags = flags[:6000]
    md, lost, lost_text = markdown_template(r, flags)
    stray = {n for n in lost if len(re.sub(r"\s", "", r.lineas[n].texto)) <= 3}
    if stray:                                      # specks and box outlines: counted, kept in the JSON lines, not asked about
        flags = [f for f in flags if f["line"] not in stray]
        md, lost, lost_text = markdown_template(r, flags)
        pg["notes"].append(f"{len(stray)} stray marks not treated as text")
    k = pg["scale"]
    if back:
        px = (wide or 1) / r.ancho
        level, back = back, lambda b: [v / px for v in level([v * px for v in b])]
    else: back = list
    pt = lambda c: (lambda b: [round(b[0] * k + pg["offset"][0], 1), round(b[1] * k + pg["offset"][1], 1), round(b[2] * k + pg["offset"][0], 1), round(b[3] * k + pg["offset"][1], 1)])(back(c))
    pg["lines"] = [dict(text=l.texto, score=round(l.confianza, 3), box=pt(l.caja),
                        words=[[x.texto, round(x.confianza, 3), pt(x.caja)] for x in l.palabras or []]) for l in r.lineas]
    pg["flags"] = [dict(id=f"p{number}-{i + 1}", line=f["line"], span=f["span"], kind=f["kind"], score=round(f["score"], 4), box=pt(f["box"]),
                        first=r.lineas[f["line"]].texto[f["span"][0]:f["span"][1]], second=None, final=None, how=None, reason="low score")
                   for i, f in enumerate(flags)]
    pg["template"], pg["lost"] = md, [lost_text[n] for n in lost]
    pg["seconds"] = round(time.time() - t, 1)
    return pg, r


def add_flags(pg, raw, new):
    """Put new flags among the old ones, in page order, and rebuild the Markdown template around them."""
    pg["flags"] = sorted(pg["flags"] + [dict(id=None, final=None, how=None, **f) for f in new], key=lambda f: (f["line"], f["span"][0]))
    for i, f in enumerate(pg["flags"], 1): f["id"] = f"p{pg['page']}-{i}"
    pg["template"], _, lost = markdown_template(raw, pg["flags"])
    pg["lost"] = list(lost.values())


def second_pass(work, opt, st, only=None):
    """Hand weak pages to the second reader, compare, flag, and rewrite the outputs. The first outputs stay if anything fails."""
    pages = [(rec, folder, raws, p) for rec, folder, raws in work for p in rec["pages"] if opt["second"] and only in (None, p["page"]) and handoff.wanted(p, opt["double_check"])]
    pages.sort(key=lambda x: sum(len(l["text"]) for l in x[3]["lines"]))     # pages of like length finish together
    left = {rec["id"]: sum(x[0] is rec for x in pages) for rec, _, _ in work}
    count, read, helper = len(pages), 0, None

    def finish(rec, folder, raws):
        picked = {}
        for p, f in handoff.spot_checks(rec["pages"], 0 if only else int(st["spot_checks"]), word_kind): picked.setdefault(p["page"], (p, []))[1].append(f)
        for n, (p, new) in picked.items(): add_flags(p, raws[n], new)
        if not picked and not any(p.get("second") for p in rec["pages"]):
            say("CHECKED", json.dumps(dict(files=rec["sources"]), ensure_ascii=False))
            return
        save_record(folder, rec)
        try: rewrite(rec, folder)
        except (OSError, RuntimeError) as e: say("ERROR", f"{Path(rec['sources'][0]).name}: the second readings are saved, but the output files could not be updated ({e})")
        save_record(folder, rec)
        say("CHECKED", json.dumps(dict(files=rec["sources"]), ensure_ascii=False))

    try:
        for rec, folder, raws in work:
            if not left[rec["id"]]: finish(rec, folder, raws)
        if count:
            if handoff.installed():
                say("STATUS", f"Second reading: {count} weak page{'s' * (count != 1)}")
                try: helper = handoff.Second()
                except (RuntimeError, OSError) as e: say("STATUS", f"The second reader could not start ({e}). Weak spots keep one reading.")
            else: say("STATUS", "The second reader is not installed. Weak spots keep one reading.")
        for i in range(0, count, handoff.TOGETHER):
            group = pages[i:i + handoff.TOGETHER]
            answers = [None] * len(group)
            if helper:
                say("STATUS", f"Second reading: pages {i + 1} to {i + len(group)} of {count}")
                for rec in {x[0]["id"]: x[0] for x in group}.values():
                    say("REREAD", json.dumps(dict(files=rec["sources"], done=sum(x[0] is rec for x in pages) - left[rec["id"]], total=sum(x[0] is rec for x in pages)), ensure_ascii=False))
                try: answers = helper.read([folder / f"p{p['page']:04}.jpg" for _, folder, _, p in group])
                except RuntimeError as e:
                    say("STATUS", f"{e}. The remaining weak spots keep one reading.")
                    helper.close()
                    helper = None
            for (rec, folder, raws, p), a in zip(group, answers):
                if a and a.get("error"): p["notes"].append(f"second reading failed: {a['error']}")
                elif a:
                    read += 1
                    add_flags(p, raws[p["page"]], handoff.settle_page(p, a, word_kind))
                    save_record(folder, rec)
                left[rec["id"]] -= 1
                if not left[rec["id"]]: finish(rec, folder, raws)
    finally:
        if helper: helper.close()
    return read


# ---------------------------------------------------------------- outputs

def is_open(f):
    """Still unverified? A spot check is a number nobody doubted, so it never marks the text."""
    return f["how"] == "circle back" or f["final"] is None and f.get("reason") != "spot check"


def shown(flag, page, for_pdf=False):
    if flag["final"] is not None and flag["how"] != "circle back": return flag["final"]
    if for_pdf or not is_open(flag): return flag["first"]
    readings = " or ".join(dict.fromkeys(x for x in (flag["first"], flag["second"]) if x))
    return f"[unverified, p. {page}: {readings}]"


def line_text(pg, n, for_pdf=False):
    t = pg["lines"][n]["text"]
    for f in sorted((f for f in pg["flags"] if f["line"] == n), key=lambda f: -f["span"][0]):
        t = t[:f["span"][0]] + shown(f, pg["page"], for_pdf) + t[f["span"][1]:]
    return t


def page_markdown(pg):
    fill = lambda s: re.sub("([\ue000-\uf8ff])\\1*", lambda m: shown(pg["flags"][ord(m[1]) - PUA], pg["page"])
                            if ord(m[1]) - PUA < len(pg["flags"]) else m[0], s)
    out = []
    if pg.get("needs_caption") or pg["caption"]:
        c = pg["caption"]
        out.append(f"[Picture, p. {pg['page']}. Caption by {c['by']}: {c['text']}]" if c else f"[Picture, p. {pg['page']}: no caption yet]")
        if pg.get("needs_caption"):
            seen = " ".join(w[0] for l in pg["lines"] for w in l["words"] if w[1] >= .9 and len(re.sub(r"\W", "", w[0])) > 2)
            if seen: out.append(f"Words visible in the picture (unverified): {seen}")
            return "\n\n".join(out)
    if pg.get("blank"): return "[Blank page]"
    if pg.get("unreadable"): return (f"[Page {pg['page']} is too faint or unclear to read reliably. Check it by eye.]")
    if pg.get("checkboxes"): out.append("[This page has checkboxes. `[x]` is marked and `[ ]` is empty; a choice with neither was not detected.]")
    if pg["template"]: out.append(fill(pg["template"]))
    if pg["lost"]: out.append("Other text on this page, position uncertain:\n\n" + "\n".join("- " + fill(t) for t in pg["lost"]))
    return "\n\n".join(out)


def open_flags(rec):
    return [f for p in rec["pages"] for f in p["flags"] if is_open(f)]


def make_markdown(rec):
    n, captions = len(open_flags(rec)), [p["page"] for p in rec["pages"] if p.get("needs_caption") and not p["caption"]]
    head = ["---", f"source: {json.dumps([Path(s).name for s in rec['sources']], ensure_ascii=False)}", f"pages: {len(rec['pages'])}",
            f"read_on: {rec['created'][:10]}", f"unverified_spots: {n}", f"pictures_without_caption: {captions}", "---"]
    ai = sum(f["how"] == "LLM" for p in rec["pages"] for f in p["flags"])
    if ai: head.insert(-1, f"spots_settled_by_an_llm: {ai}")
    if n:
        head += ["", "> Text marked `[unverified, p. N: ...]` was read with low confidence, or two readers disagreed (`first or second`). Do not rely on it without checking the page."]
    return "\n".join(head) + "\n\n" + "\n\n".join(f"**[Page {p['page']} of {len(rec['pages'])}]**\n\n{page_markdown(p)}" for p in rec["pages"]) + "\n"


def make_json(rec):
    pages = []
    for p in rec["pages"]:
        q = {k: p.get(k) for k in ("page", "source", "source_page", "kind", "sharpness", "shadow", "notes", "caption")}
        q.update(paper_points=p["paper"], needs_caption=bool(p.get("needs_caption") and not p["caption"]), unreadable=bool(p.get("unreadable")), blank=bool(p.get("blank")),
                 text=page_markdown(p),
                 lines=[dict(text=line_text(p, i, True), score=l["score"], box=l["box"], unverified=[f["id"] for f in p["flags"] if f["line"] == i and is_open(f)])
                        for i, l in enumerate(p["lines"])],
                 flags=[{k: f[k] for k in ("id", "line", "kind", "score", "box", "first", "second", "final", "how", "reason")} for f in p["flags"]])
        if p.get("second"): q["second_reading"] = {k: p["second"][k] for k in ("used", "cut", "text")}
        pages.append(q)
    return json.dumps(dict(format="purrscripter-document-1", note="Boxes are [left, top, right, bottom] in points from the top left of the PDF page. Scores run 0 to 1. A flag with no final text is unverified, except a spot check, which is a number that scored well and was picked at random. first is LegereOCR's reading and second is LightOnOCR's. second_reading is LightOnOCR's whole page: it can contain invented text, so use it only as a hint.",
                           sources=[Path(s).name for s in rec["sources"]], created=rec["created"], cutoffs=rec["cutoffs"], unverified=len(open_flags(rec)), pages=pages), ensure_ascii=False, indent=1)


_font = None


def make_pdf(rec, folder, target):
    global _font
    _font = _font or ImageFont.truetype("C:/Windows/Fonts/arial.ttf", 1000)
    from pikepdf import Name, Dictionary, Stream
    with pikepdf.Pdf.new() as pdf:
        font = pdf.make_indirect(Dictionary(Type=Name.Font, Subtype=Name.Type1, BaseFont=Name.Helvetica, Encoding=Name.WinAnsiEncoding))
        for p in rec["pages"]:
            if p["kind"] == "typed PDF page":
                with pikepdf.open(folder / f"p{p['page']:04}.pdf") as one: pdf.pages.append(one.pages[0])
                continue
            (W, H), (w, h, s) = p["paper"], p["image"]
            x = Stream(pdf, (folder / f"p{p['page']:04}.jpg").read_bytes(), Type=Name.XObject, Subtype=Name.Image, Width=w, Height=h,
                       ColorSpace=Name.DeviceRGB, BitsPerComponent=8, Filter=Name.DCTDecode)
            c = [f"q {w * s:.3f} 0 0 {h * s:.3f} {p['offset'][0]:.3f} {H - h * s:.3f} cm /Im0 Do Q BT 3 Tr"]

            def put(text, b):
                raw = text.encode("cp1252", "replace")
                size = max((b[3] - b[1]) * .8, 1)
                wide = _font.getlength(raw.decode("cp1252", "replace")) * size / 1000 or 1
                c.append(f"/F0 {size:.2f} Tf {max(1, 100 * (b[2] - b[0]) / wide):.1f} Tz 1 0 0 1 {b[0]:.2f} {H - (b[1] + b[3]) / 2 - size * .36:.2f} Tm <{raw.hex()}> Tj")
            for i, l in enumerate(p["lines"]):
                put(line_text(p, i, True), l["box"])
            c.append("ET")
            pdf.add_blank_page(page_size=(W, H))
            page = pdf.pages[-1]
            page.Resources = Dictionary(Font=Dictionary(F0=font), XObject=Dictionary(Im0=x))
            page.Contents = Stream(pdf, "\n".join(c).encode())
        pdf.save(target)


def digest(path): return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def recycle(path):
    """Send to the Recycle Bin. True only if the file is gone afterwards."""
    class Op(ctypes.Structure):
        _fields_ = [("hwnd", ctypes.c_void_p), ("func", ctypes.c_uint), ("src", ctypes.c_wchar_p), ("dst", ctypes.c_wchar_p),
                    ("flags", ctypes.c_ushort), ("aborted", ctypes.c_int), ("map", ctypes.c_void_p), ("title", ctypes.c_wchar_p)]
    buf = ctypes.create_unicode_buffer(str(Path(path).resolve()) + "\0")
    op = Op(None, 3, ctypes.cast(buf, ctypes.c_wchar_p), None, 0x40 | 0x10 | 0x4 | 0x400 | 0x4000)   # undo, no prompt, silent, no error box, never destroy quietly
    code = ctypes.windll.shell32.SHFileOperationW(ctypes.byref(op))
    return code == 0 and not op.aborted and not Path(path).exists()


# ---------------------------------------------------------------- names and earlier outputs

def records():
    for f in (DATA / "records").glob("*/record.json"):
        try: yield f, json.loads(f.read_text("utf-8"))
        except (OSError, ValueError): continue


def owners():
    """Output path -> (record file, record) for everything this program wrote."""
    own = {}
    for f, r in sorted(records(), key=lambda x: x[1]["created"]):
        for o in r["outputs"].values(): own[o["path"].lower()] = (f, r)
    return own


def has_hand_work(rec):
    if any(f["how"] in ("typed", "second", "LLM", "circle back") for p in rec["pages"] for f in p["flags"]) or any(p["caption"] for p in rec["pages"]): return True
    return any(Path(o["path"]).exists() and digest(o["path"]) != o["sha256"] for o in rec["outputs"].values())   # edited outside the app


def base_name(sources, opt):
    prefix = re.sub(r'[<>:"/\\|?*\x00-\x1f]', "_", opt["prefix"])
    if opt.get("number") is not None: prefix = prefix.replace("{n}", str(opt["number"]))
    if opt.get("replace_name") and prefix.strip(" _-."): return prefix[:150].strip(" ").rstrip(" _-.")
    stem = sources[0].stem + (f" and {len(sources) - 1} more" if len(sources) > 1 else "")
    if opt["underscores"]: stem = re.sub(r"[^\w]+", "_", stem).strip("_") or "document"
    return (prefix + stem)[:150].rstrip(" .")


def out_folder(sources, opt):
    return Path(opt["out"]) if opt["out"] else sources[0].with_name(f"{sources[0].stem}_documents")


def formats(opt): return [e for e, k in (("pdf", "pdf"), ("md", "markdown"), ("json", "json")) if opt[k]]


def earlier(sources, opt, own):
    """Records whose outputs sit exactly where this job would write."""
    d, b = out_folder(sources, opt), base_name(sources, opt)
    return [own[k] for e in formats(opt) if (k := str((d / f"{b}.{e}").resolve()).lower()) in own]


def choose_targets(sources, opt, all_sources, used):
    d, b = out_folder(sources, opt).resolve(), base_name(sources, opt)
    own, n, swap = owners(), 1, []
    while True:
        t = {e: d / f"{b}{'' if n == 1 else f'_{n}'}.{e}" for e in formats(opt)}
        there = [p for p in t.values() if p.exists()]
        clash = any(str(p).lower() in used or str(p).lower() in all_sources for p in t.values())
        if not clash and not there: return t, swap
        if not clash and n == 1 and opt["replace"] and all(str(p).lower() in own for p in there):
            hand = any(has_hand_work(own[str(p).lower()][1]) for p in there)
            if not hand or opt["replace_corrected"] == "yes": return t, there
            if opt["replace_corrected"] is None:
                say("STATUS", f"{there[0].name} holds typed corrections, so it was kept. New output gets _2. Use --replace-corrected yes to replace it.")
        n += 1


def write_outputs(rec, folder, targets, swap=()):
    """Write everything beside its final place first, then swap it in."""
    ready = {}
    try:
        for e, p in targets.items():
            p.parent.mkdir(parents=True, exist_ok=True)
            tmp = p.with_name(f"{p.stem}.{uuid.uuid4().hex[:6]}.tmp")
            ready[e] = tmp
            if e == "pdf": make_pdf(rec, folder, tmp)
            else: tmp.write_text(make_markdown(rec) if e == "md" else make_json(rec), "utf-8", newline="\n")
        for old in swap:
            if not recycle(old): raise RuntimeError(f"{old.name} could not be moved to the Recycle Bin. Is it open in another program?")
        for e, p in targets.items():
            os.replace(ready[e], p)
            rec["outputs"][e] = dict(path=str(p), sha256=digest(p))
    finally:
        for tmp in ready.values(): tmp.unlink(missing_ok=True)


def rewrite(rec, folder):
    """Write a record's outputs again in place, leaving alone any copy that was edited by hand."""
    targets = {}
    for e, o in rec["outputs"].items():
        p = Path(o["path"])
        if p.exists() and digest(p) != o["sha256"]:     # changed outside the app: leave that copy alone
            n = 2
            while (q := p.with_name(f"{p.stem}_{n}{p.suffix}")).exists(): n += 1
            say("STATUS", f"{p.name} was edited by hand, so it was kept. New output: {q.name}")
            p = q
        targets[e] = p
    write_outputs(rec, folder, targets)


def save_record(folder, rec):
    write_atomic(folder / "record.json", json.dumps(rec, ensure_ascii=False, indent=1))
    write_atomic(folder / "review.json", json.dumps(make_review(folder, rec), ensure_ascii=False))


def make_review(folder, rec):
    """The part of a record the windows need, small enough to open quickly."""
    items, pages = [], []
    for p in rec["pages"]:
        picture = folder / f"p{p['page']:04}.jpg"
        pages.append(dict(page=p["page"], picture=str(picture) if picture.exists() else None, image=p.get("image"), offset=p["offset"], kind=p["kind"],
                          source=p.get("source_path") or p["source"], source_page=p["source_page"], notes=p["notes"], options=p.get("options") or {},
                          needs_caption=bool(p.get("needs_caption")), caption=p["caption"], circle=bool(p.get("circle_back")), unreadable=bool(p.get("unreadable")),
                          hand=sum(f["how"] in ("typed", "second", "LLM") for f in p["flags"]) + bool(p["caption"])))
        for f in p["flags"]:
            if is_open(f) or f["final"] is None:
                items.append({**{k: f.get(k) for k in ("id", "kind", "score", "box", "first", "second", "how", "reason", "circle")}, "page": p["page"], "line": p["lines"][f["line"]]["box"],
                              "row": f["line"] + 1, "rows": len(p["lines"]), "reads": p["lines"][f["line"]]["text"]})
    return dict(id=rec["id"], created=rec["created"], sources=rec["sources"], title=rec.get("title"), outputs={e: o["path"] for e, o in rec["outputs"].items()},
                open=len(open_flags(rec)), spot_checks=sum(i["reason"] == "spot check" for i in items), circle=sum(f["how"] == "circle back" or bool(f.get("circle")) for p in rec["pages"] for f in p["flags"]) + sum(p["circle"] for p in pages),
                captions=sum(p["needs_caption"] and not p["caption"] for p in pages), unreadable=[p["page"] for p in pages if p["unreadable"]], pages=pages, items=items)


# ---------------------------------------------------------------- commands

def grouped(files, good, opt):
    """Which files make one document together. groups holds numbers into files; join puts everything into one."""
    if not opt["groups"]: return [good] if opt["join"] and good else [[f] for f in good]
    keep, jobs = set(good), []
    for g in json.loads(opt["groups"]):
        g = [f for i in g if (f := Path(files[i]).resolve()) in keep]
        keep -= set(g)
        if g: jobs.append(g)
    return jobs


def run(files, opt):
    st = settings()
    cut = dict(strict=st["strict"], loose=st["loose"])
    jobs, all_sources, used = [], {str(Path(f).resolve()).lower() for f in files}, set()
    good = []
    for f in dict.fromkeys(Path(f).resolve() for f in files):
        if not f.is_file(): say("ERROR", f"{f.name}: file not found")
        elif f.suffix.lower() not in PICTURES | {".pdf"}: say("ERROR", f"{f.name}: not a PDF or a supported picture")
        else: good.append(f)
    jobs = grouped(files, good, opt)
    for f in files:
        if Path(f).resolve() not in good: say("FAILED", json.dumps(dict(files=[str(f)], why="not found, or not a PDF or picture this can read"), ensure_ascii=False))
    sweep()
    reader, done, failed, began = Reader(), 0, len(set(files)) - len(good), time.time()
    totals = dict(pages=0, words=0, flags=0, cleared=0)
    work = []
    try:
        for n, sources in enumerate(jobs, 1):
            rid = datetime.datetime.now().strftime("%Y%m%d_%H%M%S_") + uuid.uuid4().hex[:6]
            if len(sources) > 1:                       # one bad picture must not cost the others their document
                fine = [s for s in sources if opens(s)]
                for s in sources:
                    if s in fine: continue
                    failed += 1
                    say("FAILED", json.dumps(dict(files=[str(s)], why="this file is damaged or cannot be opened, so it was left out"), ensure_ascii=False))
                    say("ERROR", f"{s.name}: damaged or cannot be opened, so it was left out")
                sources = fine
                if not sources: continue
            folder = DATA / "records" / rid
            folder.mkdir(parents=True)
            try:
                rec = dict(id=rid, created=datetime.datetime.now().isoformat(timespec="seconds"), sources=[str(s) for s in sources], cutoffs=cut, outputs={}, pages=[])
                raws = {}
                say("FILE", json.dumps(dict(files=rec["sources"], pages=sum(page_count(s) for s in sources)), ensure_ascii=False))
                for s in sources:
                    for src_page, img, size, native in open_pages(s):
                        number = len(rec["pages"]) + 1
                        say("STATUS", f"{s.name}: page {src_page} ({n} of {len(jobs)})")
                        try:
                            pg, raws[number] = do_page(reader, folder, number, s, src_page, img, size, native, opt, cut)
                            rec["pages"].append(pg)
                        except Exception as e:
                            raise RuntimeError(f"page {src_page}: {e}") from e
                        say("PROGRESS", number)
                if not rec["pages"]: raise RuntimeError("no pages found")
                targets, swap = choose_targets(sources, opt, all_sources, used)
                write_outputs(rec, folder, targets, swap)
                used |= {str(p).lower() for p in targets.values()}
                save_record(folder, rec)
                number = opt.get("number")
                if number is not None: opt["number"] = number + 1     # only a saved document uses one up
            except Exception as e:
                failed += 1
                if "password" in str(e).lower(): e = "this PDF is locked with a password"
                elif isinstance(e, (UnidentifiedImageError, pypdfium2.PdfiumError)): e = "this file is damaged or cannot be opened"
                shutil.rmtree(folder, ignore_errors=True)      # only this run's own unfinished record
                say("FAILED", json.dumps(dict(files=[str(s) for s in sources], why=str(e)), ensure_ascii=False))
                say("ERROR", f"{sources[0].name}: {e}")
                continue
            done += 1
            work.append((rec, folder, raws))
            for o in rec["outputs"].values(): say("STATUS", "Saved " + o["path"])
            say("SAVED", json.dumps(dict(files=rec["sources"], record=str(folder / "record.json"), pages=len(rec["pages"]), outputs={e: o["path"] for e, o in rec["outputs"].items()}, number=number), ensure_ascii=False))
    finally:
        reader.close()
    del reader
    gc.collect()                                   # give the memory back before the second reader starts
    totals["second_pages"] = second_pass(work, opt, st)
    for rec, folder, _ in work:
        flags, every = open_flags(rec), [f for p in rec["pages"] for f in p["flags"]]
        totals["pages"] += len(rec["pages"])
        totals["words"] += sum(len(l["words"]) for p in rec["pages"] for l in p["lines"])
        totals["flags"] += len(flags)
        totals["cleared"] += sum(f["how"] == "readers agree" for f in every)
        pics = [p["page"] for p in rec["pages"] if p.get("needs_caption")]
        bad = [p["page"] for p in rec["pages"] if p.get("unreadable")]
        spot = sum(f["reason"] == "spot check" for f in every)
        if flags or pics or bad or spot:
            say("REVIEW", json.dumps(dict(record=str(folder / "record.json"), flags=len(flags), captions=pics, unreadable=bad, spot_checks=spot), ensure_ascii=False))
    if st["log"] and totals["pages"]:
        doclog.batch(DATA, st, dict(files=done, failed=failed, seconds=round(time.time() - began), **totals))
    say("DONE", f"{done} finished, {failed} failed, {totals['flags']} to verify")
    return 1 if failed else 0


def settle(record_file, answers):
    """answers: {"flags": {"p1-2": {"how": "typed"|"first"|"second"|"circle back", "text": "..."}}, "captions": {"4": {"text": "...", "by": "user"|"LLM"}}}
    "how" can also be "LLM" with its text. A caption can be {"how": "circle back"} instead."""
    st, folder = settings(), Path(record_file).resolve().parent
    rec = json.loads(Path(record_file).read_text("utf-8"))
    by_id = {f["id"]: (p, f) for p in rec["pages"] for f in p["flags"]}
    pages = {str(p["page"]): p for p in rec["pages"]}
    settled = []
    for i, a in answers.get("flags", {}).items():      # check everything before changing anything
        if i not in by_id: raise ValueError(f"no flag {i}")
        if a.get("how") not in ("typed", "LLM", "first", "second", "circle back"): raise ValueError(f"{i}: unknown answer {a.get('how')}")
        if a["how"] in ("typed", "LLM") and not isinstance(a.get("text"), str): raise ValueError(f"{i}: typed answer has no text")
        if a["how"] == "second" and not by_id[i][1]["second"]: raise ValueError(f"{i}: there is no second reading")
    for n, c in answers.get("captions", {}).items():
        if n not in pages: raise ValueError(f"no page {n}")
        if c.get("how") == "circle back": continue
        if c.get("by") not in ("user", "LLM") or not c.get("text"): raise ValueError(f"page {n}: caption needs text and by")
    for i, a in answers.get("flags", {}).items():
        p, f = by_id[i]
        f["how"] = a["how"]
        # Circle back is in addition to the answer; an answer from the AI closes it
        f["circle"] = a["how"] != "LLM" and bool(a.get("circle") or a["how"] == "circle back")
        f["final"] = {"typed": a.get("text"), "LLM": a.get("text"), "first": f["first"], "second": f["second"], "circle back": None}[a["how"]]
        settled.append((p, f))
    for n, c in answers.get("captions", {}).items():
        pages[n]["circle_back"] = c.get("how") == "circle back"
        if not pages[n]["circle_back"]:
            pages[n]["caption"] = dict(text=c["text"], by=c["by"])
            pages[n]["circle_back"] = bool(c.get("circle"))
    save_record(folder, rec)                            # the corrections are safe even if an output is open elsewhere
    skipped = [by_id[i] for i in answers.get("skipped", {}) if i in by_id]
    if st["log"]: doclog.settled(DATA, st, rec, settled, skipped)
    if settled or answers.get("captions"):              # skips alone change no file
        rewrite(rec, folder)
        save_record(folder, rec)
    say("DONE", f"{len(settled)} settled, {len(open_flags(rec))} left")


def second_opinion(record_file, readings):
    """The AI's reading of spots the user had already answered. The user's answer stays; returns the ids where the two differ."""
    st, folder = settings(), Path(record_file).resolve().parent
    rec = json.loads(Path(record_file).read_text("utf-8"))
    seen, differed = [], []
    for p in rec["pages"]:
        for f in p["flags"]:
            if f["id"] not in readings: continue
            f["ai"], f["circle"] = readings[f["id"]], False
            same = f["ai"].strip() == (f["final"] or "").strip()
            seen.append((p, f, same))
            if not same: differed.append(f["id"])
    save_record(folder, rec)
    if st["log"]: doclog.checked(DATA, st, rec, seen)
    return differed


def sweep():
    """Pages of a run that was cut off never became a record. Yesterday's and older go; a run going on now is left alone."""
    for d in (DATA / "records").glob("*/"):
        if not (d / "record.json").exists() and time.time() - d.stat().st_mtime > 86400: shutil.rmtree(d, ignore_errors=True)


def redo(record_file, number, opt):
    """Do one page again. With --original it goes back to the source file; otherwise the page as it is now is turned, cropped or lightened."""
    st, folder = settings(), Path(record_file).resolve().parent
    rec = json.loads(Path(record_file).read_text("utf-8"))
    at = next((i for i, p in enumerate(rec["pages"]) if p["page"] == number), None)
    if at is None: raise ValueError(f"no page {number}")
    old = rec["pages"][at]
    source = Path(old.get("source_path") or next((s for s in rec["sources"] if Path(s).name == old["source"]), old["source"]))
    picture, held = folder / f"p{number:04}.jpg", folder / f"p{number:04}.jpg.old"
    if opt["original"]:
        if not source.is_file(): raise ValueError(f"the original is no longer at {source}")
        found = next(((img, size, native) for n, img, size, native in open_pages(source) if n == old["source_page"]), None)
        if not found: raise ValueError(f"{source.name} no longer has page {old['source_page']}")
        img, size, native = found
        if isinstance(native, Path): raise ValueError("this page is typed text already, so there is no picture to clean")
    else:
        if not picture.exists(): raise ValueError("this page is typed text already, so there is no picture to change")
        img, size, native = cv2.imdecode(np.frombuffer(picture.read_bytes(), np.uint8), cv2.IMREAD_COLOR), None, None
        opt.update(clean=False, flatten=False, photo="no")
        if not opt["rotate"] % 360 and not opt["crop"]: size = tuple(old["paper"])
    crop = [float(v) for v in opt["crop"].split(",")] if opt["crop"] else None
    img = images.adjust(img, opt["rotate"], crop, opt["bright"], opt["contrast"])
    if opt["rotate"] % 360 or opt["hold"]:         # the user chose which way is up, so the reader may not turn it
        import legereocr.api
        legereocr.api.decidir_orientacion = lambda *a, **k: (0, {})
    say("STATUS", f"Reading page {number} again")
    if picture.exists(): shutil.copyfile(picture, held)
    reader = Reader()
    try:
        try: pg, raw = do_page(reader, folder, number, source, old["source_page"], img, size, native, opt, rec["cutoffs"])
        finally: reader.close()
        pg["options"] = {**(old.get("options") or {}), **({k: opt[k] for k in ("clean", "flatten", "deskew", "photo")} if opt["original"] else {})}
        pg["caption"], pg["circle_back"] = old["caption"], old.get("circle_back", False)
        if pg["kind"] == "scan" and not opt["original"]: pg["kind"] = old["kind"]
        done = [w for w, on in (("turned", opt["rotate"] % 360), ("cropped", crop), ("lightness changed", opt["bright"] or opt["contrast"])) if on]
        pg["notes"] = ([] if opt["original"] else [n for n in old["notes"] if n not in pg["notes"] and "stray" not in n and "second reading" not in n and "very little" not in n]) + pg["notes"]
        if done: pg["notes"].append("by hand: " + ", ".join(done))
        rec["pages"][at] = pg
        rewrite(rec, folder)
        save_record(folder, rec)
    except BaseException:
        if held.exists(): os.replace(held, picture)
        raise
    held.unlink(missing_ok=True)
    del reader
    gc.collect()
    second_pass([(rec, folder, {number: raw})], opt, st, only=number)
    say("DONE", f"page {number} read again")


def split(record_file, plan):
    """plan: [{"name": "...", "pages": [1, 2]}, ...]. Every part becomes a document of its own; the one it came from is kept."""
    folder = Path(record_file).resolve().parent
    rec = json.loads(Path(record_file).read_text("utf-8"))
    pages, made = {p["page"]: p for p in rec["pages"]}, []
    if not plan or any(not part.get("pages") for part in plan): raise ValueError("every new document needs at least one page")
    for part in plan:
        for n in part["pages"]:
            if n not in pages: raise ValueError(f"no page {n}")
    first = Path(next(iter(rec["outputs"].values()))["path"])
    for i, part in enumerate(plan, 1):
        rid = datetime.datetime.now().strftime("%Y%m%d_%H%M%S_") + uuid.uuid4().hex[:6]
        new, out = DATA / "records" / rid, []
        new.mkdir(parents=True)
        try:
            for n, was in enumerate(part["pages"], 1):
                p = copy.deepcopy(pages[was])
                for e in ("jpg", "pdf"):
                    if (folder / f"p{was:04}.{e}").exists(): shutil.copyfile(folder / f"p{was:04}.{e}", new / f"p{n:04}.{e}")
                p["page"] = n
                for k, f in enumerate(p["flags"], 1): f["id"] = f"p{n}-{k}"
                out.append(p)
            used = [s for s in rec["sources"] if any((p.get("source_path") or "") == s or p["source"] == Path(s).name for p in out)]
            name = re.sub(r'[<>:"/\\|?*\x00-\x1f]', "_", str(part.get("name") or "")).strip(" .")[:150] or f"{first.stem}_part_{i}"
            r = dict(rec, id=rid, created=datetime.datetime.now().isoformat(timespec="seconds"), sources=used or rec["sources"], outputs={}, pages=out, title=name, split_from=rec["id"])
            k = 1
            while True:
                targets = {e: first.with_name(f"{name}{'' if k == 1 else f'_{k}'}.{e}") for e in rec["outputs"]}
                if not any(t.exists() for t in targets.values()): break
                k += 1
            write_outputs(r, new, targets)
            save_record(new, r)
        except BaseException:
            shutil.rmtree(new, ignore_errors=True)     # only this part's own unfinished record
            raise
        made.append(dict(record=str(new / "record.json"), name=name, pages=len(out), files=r["sources"], outputs={e: o["path"] for e, o in r["outputs"].items()}))
        say("SPLIT", json.dumps(made[-1], ensure_ascii=False))
    say("DONE", f"{len(made)} documents made")


def change_settings(pairs):
    old = settings()
    new = dict(old)
    for p in pairs:
        k, _, v = p.partition("=")
        if k not in DEFAULTS: raise ValueError(f"unknown setting {k}")
        if isinstance(DEFAULTS[k], bool):
            if v not in ("on", "off"): raise ValueError(f"{k} takes on or off")
            new[k] = v == "on"
        else:
            new[k] = int(v) if k == "spot_checks" else float(v)
            if k == "spot_checks":
                if not 0 <= new[k] <= 20: raise ValueError(f"{k} takes 0 to 20")
            elif not 0 <= new[k] <= 1: raise ValueError(f"{k} takes 0 to 1")
    write_atomic(DATA / "settings.json", json.dumps(new, indent=1))
    if new["log"]:
        for k in ("strict", "loose"):
            if new[k] != old[k]: doclog.cutoff(DATA, new, k, old[k], new[k])
    say("DONE", json.dumps(new))


def main():
    sys.stdout.reconfigure(encoding="utf-8")
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    for name in ("run", "check"):
        r = sub.add_parser(name)
        r.add_argument("files", nargs="+")
        r.add_argument("--out")
        r.add_argument("--prefix", default=datetime.date.today().strftime("%Y_%m_%d_"))
        r.add_argument("--number", type=int, help="replaces {n} in the prefix, counting up with each document")
        r.add_argument("--replace-name", action="store_true", dest="replace_name", help="name files with the prefix alone")
        r.add_argument("--groups", help="which FILES go together, as JSON: [[0,1],[2]]")
        r.add_argument("--join", action="store_true", help="put all the files into one document")
        for k in ("underscores", "replace", "pdf", "markdown", "json", "second", "double-check"): r.add_argument(f"--{k}", choices=("on", "off"))
        r.add_argument("--replace-corrected", choices=("yes", "no"), dest="replace_corrected")
        r.add_argument("--photo", choices=("auto", "yes", "no"), default="auto")
        r.add_argument("--clean", choices=("on", "off"), default="on")
        r.add_argument("--flatten", choices=("on", "off"), default="on")
        r.add_argument("--deskew", choices=("on", "off"), default="on", help="straighten crooked pages")
    r = sub.add_parser("redo"); r.add_argument("record"); r.add_argument("page", type=int)
    r.add_argument("--original", action="store_true")
    r.add_argument("--hold", action="store_true", help="keep the page the way up it is")
    r.add_argument("--rotate", type=int, choices=(0, 90, 180, 270), default=0)
    r.add_argument("--crop", help="left,top,right,bottom as fractions of the turned page")
    r.add_argument("--bright", type=int, default=0); r.add_argument("--contrast", type=int, default=0)
    r.add_argument("--photo", choices=("auto", "yes", "no"), default="auto")
    for k in ("clean", "flatten", "deskew"): r.add_argument(f"--{k}", choices=("on", "off"), default="on")
    for k in ("second", "double-check"): r.add_argument(f"--{k}", choices=("on", "off"))
    s = sub.add_parser("split"); s.add_argument("record"); s.add_argument("plan")
    s = sub.add_parser("circle"); s.add_argument("records", nargs="+"); s.add_argument("--to", required=True)
    s = sub.add_parser("match"); s.add_argument("bundle"); s.add_argument("reply")
    s = sub.add_parser("settle"); s.add_argument("record"); s.add_argument("answers")
    s = sub.add_parser("set"); s.add_argument("pairs", nargs="+")
    argv = sys.argv[1:]
    if len(argv) == 1 and argv[0].startswith("@"):
        f = Path(argv[0][1:])
        argv = json.loads(f.read_text("utf-8-sig"))
        f.unlink(missing_ok=True)                  # written for this one call
    a = ap.parse_args(argv)
    try:
        if a.cmd == "set": return change_settings(a.pairs)
        if a.cmd == "settle": return settle(a.record, json.loads(Path(a.answers).read_text("utf-8-sig")))
        if a.cmd == "split": return split(a.record, json.loads(Path(a.plan).read_text("utf-8-sig")))
        if a.cmd == "circle":
            say("CIRCLE", json.dumps(circleback.bundle([Path(r) for r in a.records], Path(a.to), is_open), ensure_ascii=False))
            return say("DONE")
        if a.cmd == "match": return circleback.match(Path(a.bundle), Path(a.reply).read_text("utf-8-sig"), settle, say, second_opinion)
        opt, st = vars(a), settings()
        if a.cmd == "redo":
            for k in ("second", "double_check"): opt[k] = st[k] if opt[k] is None else opt[k] == "on"
            for k in ("clean", "flatten", "deskew"): opt[k] = opt[k] == "on"
            return redo(a.record, a.page, opt)
        for k in ("underscores", "replace", "pdf", "markdown", "json", "second", "double_check"): opt[k] = st[k] if opt[k] is None else opt[k] == "on"
        for k in ("clean", "flatten", "deskew"): opt[k] = opt[k] == "on"
        if opt["replace_name"]: opt["replace"] = False   # different documents share the name, so none may replace another
        if not formats(opt): raise ValueError("choose at least one of PDF, Markdown or JSON")
        if a.cmd == "check":
            files, own = [Path(f).resolve() for f in a.files], owners()
            for k, job in enumerate(grouped(a.files, files, opt)):
                if a.number is not None: opt["number"] = a.number + k
                for _, r in {id(x[1]): x for x in earlier(job, opt, own)}.values():
                    if has_hand_work(r): say("CORRECTED", job[0])
            return say("DONE")
        return run(a.files, opt)
    except (ValueError, OSError, RuntimeError) as e:
        say("ERROR", e)
        return 1


if __name__ == "__main__":
    if os.environ.get("PURRDOC_LOG"): sys.stderr = open(os.environ["PURRDOC_LOG"], "a", encoding="utf-8", buffering=1)
    sys.exit(main())
