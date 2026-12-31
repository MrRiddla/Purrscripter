"""Circle back for documents: pictures and a prompt for the user's own AI assistant, and matching its reply back in.
Nothing is sent anywhere from here. The user decides where the folder goes."""
import json, os, re
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

PER_SHEET = 8                                      # spots on one picture; assistants limit how many files they take


def _font(size): return ImageFont.truetype("C:/Windows/Fonts/arial.ttf", size)


def _strip(folder, page, flag, line, tag):
    """The flagged line with the spot boxed, under its tag."""
    w, h, s = page["image"]
    ox, oy = page["offset"]
    px = lambda b: [(b[0] - ox) / s, (b[1] - oy) / s, (b[2] - ox) / s, (b[3] - oy) / s]
    spot, l = px(flag["box"]), px(line["box"])
    tall = max(20, l[3] - l[1])
    left, right = max(0, min(l[0], spot[0]) - tall), min(w, max(l[2], spot[2]) + tall)
    if right - left > 26 * tall:                   # a long line: keep to the part around the spot
        mid = (spot[0] + spot[2]) / 2
        half = max(13 * tall, (spot[2] - spot[0]) / 2 + tall)
        left, right = max(0, mid - half), min(w, mid + half)
    top, bottom = max(0, min(l[1], spot[1]) - .9 * tall), min(h, max(l[3], spot[3]) + .9 * tall)
    with Image.open(folder / f"p{page['page']:04}.jpg") as im: part = im.convert("RGB").crop((int(left), int(top), int(right), int(bottom)))
    ImageDraw.Draw(part).rectangle([spot[0] - left - 5, spot[1] - top - 5, spot[2] - left + 5, spot[3] - top + 5], outline=(220, 40, 40), width=4)
    k = min(1500 / part.width, 3)
    part = part.resize((max(1, int(part.width * k)), max(1, int(part.height * k))), Image.LANCZOS)
    out = Image.new("RGB", (1540, part.height + 64), "white")
    ImageDraw.Draw(out).text((20, 14), tag, fill=(0, 0, 0), font=_font(30))
    out.paste(part, (20, 56))
    return out


def bundle(record_files, to, is_open):
    """Everything waiting for the assistant, from any number of documents, numbered D1, D2 ..."""
    if to.exists(): raise ValueError(f"{to} is already there")
    docs, spots, pictures, files = [], [], [], []
    for d, rf in enumerate(record_files, 1):
        rec, folder = json.loads(rf.read_text("utf-8")), rf.parent
        name = rec.get("title") or Path(next(iter(rec["outputs"].values()))["path"]).stem
        docs.append(dict(record=str(rf), name=name))
        for p in rec["pages"]:
            if not (folder / f"p{p['page']:04}.jpg").exists(): continue
            if p.get("circle_back") or p.get("needs_caption") and not p["caption"]:
                pictures.append(dict(tag=f"D{d}-page{p['page']}", doc=d, page=p["page"], file=folder / f"p{p['page']:04}.jpg"))
            for f in p["flags"]:
                if f["how"] == "circle back" or f.get("circle"): spots.append(dict(tag=f"D{d}-{f['id']}", doc=d, page=p["page"], flag=f, rec=p, folder=folder))
    if not spots and not pictures: raise ValueError("nothing here is waiting for Circle back")
    to.mkdir(parents=True)
    for x in pictures:
        x["name"] = f"{x['tag']}.jpg"
        with Image.open(x["file"]) as im:
            im.thumbnail((1800, 1800))
            im.convert("RGB").save(to / x["name"], quality=88)
        files.append(x["name"])
    for i in range(0, len(spots), PER_SHEET):
        strips = [_strip(x["folder"], x["rec"], x["flag"], x["rec"]["lines"][x["flag"]["line"]], x["tag"]) for x in spots[i:i + PER_SHEET]]
        sheet, y = Image.new("RGB", (1540, sum(s.height + 16 for s in strips)), (205, 205, 205)), 0
        for s in strips:
            sheet.paste(s, (0, y))
            y += s.height + 16
        name = f"spots_{i // PER_SHEET + 1}.jpg"
        sheet.save(to / name, quality=90)
        files.append(name)
        for x in spots[i:i + PER_SHEET]: x["name"] = name
    t = ["I am checking documents that were read from scans. Please help with the items below, using the attached pictures.",
         f"Attached: {', '.join(files)}", "", "Documents:"] + [f"- D{i}: {d['name']}" for i, d in enumerate(docs, 1)]
    if spots:
        t += ["", "WORDS TO READ. In each picture the spot is boxed in red under its tag. Copy exactly what is printed or written in the box:",
              "keep spelling, punctuation and capitals, and do not correct or guess. The two readings are what software saw; either or both can be wrong."]
        for x in spots:
            f = x["flag"]
            t.append(f"- [[{x['tag']}]] page {x['page']}, {x['name']}, {f['kind']}. First reading: {f['first']} (score {f['score']:.2f}). " + (f"Second reading: {f['second']}." if f["second"] else "No second reading."))
    if pictures:
        t += ["", "PICTURES TO CAPTION. Say in one to three plain sentences what each picture shows, and copy any words you can read in it.",
              "Describe only what is visible. Do not guess who anyone is or what it means."]
        t += [f"- [[{x['tag']}]] page {x['page']}, {x['name']}" for x in pictures]
    t += ["", "Answer with one line for each item and nothing else, starting with its tag exactly as written, like this:", f"[[{(spots or pictures)[0]['tag']}]] your answer",
          "If you cannot tell, answer: [[tag]] UNSURE"]
    prompt = "\n".join(t)
    (to / "prompt.txt").write_text(prompt, "utf-8")
    items = {x["tag"].lower(): dict(tag=x["tag"], doc=x["doc"], page=x["page"], flag=x["flag"]["id"] if "flag" in x else None, first=x["flag"]["first"] if "flag" in x else None) for x in spots + pictures}
    (to / "bundle.json").write_text(json.dumps(dict(docs=docs, items=items, used=False), ensure_ascii=False, indent=1), "utf-8")
    return dict(folder=str(to), prompt=prompt, files=files, spots=len(spots), pictures=len(pictures))


def match(folder, reply, settle, say, second_opinion):
    """Read "[[tag]] answer" lines. Unknown, repeated and UNSURE answers change nothing. A reply is used once per item."""
    b = json.loads((folder / "bundle.json").read_text("utf-8"))
    got, twice = {}, set()
    parts = re.split(r"\[\[\s*(D\d+-(?:p\d+-\d+|page\d+))\s*\]\]", reply, flags=re.I)
    for tag, text in zip(parts[1::2], parts[2::2]):
        tag = tag.lower()
        text = re.split(r"\n\s*\n", text.strip())[0]  # anything after a blank line is the assistant talking
        if "page" not in tag: text = text.split("\n")[0]
        text = re.sub(r"^(?:[\s:*`]+|-\s+)+", "", text)       # a minus sign that belongs to an amount stays
        text = re.sub(r"\s*\n\s*(?:[-*]\s*)?", " ", text).strip().strip("*`").strip()
        if tag in got and got[tag] != text: twice.add(tag)
        got[tag] = text
    unknown = sorted(t for t in got if t not in b["items"])
    answers, unsure, done, differed = {}, [], [], []
    for tag, x in b["items"].items():
        if tag not in got or x.get("done"): continue
        if tag in twice or not got[tag] or re.fullmatch(r"unsure\W*", got[tag], re.I): unsure.append(x["tag"]); continue
        a = answers.setdefault(x["doc"], dict(flags={}, captions={}))
        if x["flag"]: a["flags"][x["flag"]] = dict(how="LLM", text=got[tag])
        else: a["captions"][str(x["page"])] = dict(text=got[tag], by="LLM")
        done.append(tag)
    if not got: raise ValueError("no [[tag]] lines were found in that reply")
    for d, a in answers.items():
        rec = json.loads(Path(b["docs"][d - 1]["record"]).read_text("utf-8"))
        now = {f["id"]: f for p in rec["pages"] for f in p["flags"]}
        # the page may have been read again since the pictures were made; then its tags no longer mean the same spots
        for i in list(a["flags"]):
            tag = f"d{d}-{i}"
            if i not in now or not (now[i]["how"] == "circle back" or now[i].get("circle")) or now[i]["first"] != b["items"][tag]["first"]:
                del a["flags"][i]; done.remove(tag); unknown.append(b["items"][tag]["tag"] + " (changed since)")
        for n in list(a["captions"]):
            p = next((p for p in rec["pages"] if str(p["page"]) == n), None)
            if not p or p["caption"] and p["caption"]["by"] == "user":
                del a["captions"][n]; done.remove(f"d{d}-page{n}"); unknown.append(f"D{d}-page{n} (changed since)")
        # spots the user has answered keep that answer; the AI's reading is only compared
        mine = {i: a["flags"].pop(i)["text"] for i in list(a["flags"]) if now[i]["how"] != "circle back"}
        if a["flags"] or a["captions"]: settle(b["docs"][d - 1]["record"], a)
        if mine: differed += [b["items"][f"d{d}-{i}"]["tag"] for i in second_opinion(b["docs"][d - 1]["record"], mine)]
        for tag in done:
            if b["items"][tag]["doc"] == d: b["items"][tag]["done"] = True
        tmp = folder / "bundle.tmp"
        tmp.write_text(json.dumps(b, ensure_ascii=False, indent=1), "utf-8")
        os.replace(tmp, folder / "bundle.json")
    left = [x["tag"] for x in b["items"].values() if not x.get("done")]
    say("MATCHED", json.dumps(dict(matched=len(done), unsure=unsure, left=left, unknown=unknown, differed=differed), ensure_ascii=False))
    say("DONE")
