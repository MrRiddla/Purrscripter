"""LightOnOCR as a helper process: reads one picture path per input line, answers with one JSON line. Runs in its own Python."""
import json, os, sys, time
os.environ["HF_HUB_OFFLINE"] = os.environ["TRANSFORMERS_OFFLINE"] = "1"       # never goes online
import torch
from PIL import Image
from transformers import LightOnOcrForConditionalGeneration, LightOnOcrProcessor, StoppingCriteria


class Stop(StoppingCriteria):
    """End a page early when it repeats itself, and every page at the time limit."""
    def __init__(self, start, count, limit, pad): self.start, self.end, self.pad, self.why, self.n = start, time.time() + limit, pad, [None] * count, 0

    def __call__(self, ids, scores, **k):
        self.n += 1
        if time.time() > self.end: self.why = [w or ("time limit" if ids[i, -1] != self.pad else None) for i, w in enumerate(self.why)]
        elif self.n > 300 and self.n % 25 == 0:
            for i, t in enumerate(ids[:, self.start:]):
                tail = t[-240:]
                if self.why[i] is None and t[-1] != self.pad and any(bool((tail[p:] == tail[:-p]).all()) for p in range(1, 61)): self.why[i] = "repeating itself"
        over = time.time() > self.end
        return torch.tensor([over or w is not None for w in self.why], device=ids.device)


def read(proc, model, paths, limit):
    """Several pages at once: a step costs the same for three pages as for one."""
    ims = []
    for p in paths:
        im = Image.open(p).convert("RGB")
        im.thumbnail((1540, 1540), Image.LANCZOS)
        ims.append(im)
    x = proc.apply_chat_template([[{"role": "user", "content": [{"type": "image", "image": i}]}] for i in ims], add_generation_prompt=True,
                                 tokenize=True, return_dict=True, return_tensors="pt", padding=True)
    x = {k: (v.to("cuda", torch.bfloat16) if v.is_floating_point() else v.to("cuda")) for k, v in x.items()}
    n, pad = x["input_ids"].shape[1], proc.tokenizer.pad_token_id
    stop = Stop(n, len(ims), limit, pad)
    with torch.inference_mode(): g = model.generate(**x, max_new_tokens=4000, do_sample=False, stopping_criteria=[stop], pad_token_id=pad)
    out = []
    for row, why in zip(g[:, n:], stop.why):
        count = int((row != pad).sum())
        out.append(dict(text=proc.decode(row, skip_special_tokens=True), cut=why or ("length limit" if count >= 4000 else None), tokens=count))
    return out


def main():
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stdin.reconfigure(encoding="utf-8")
    say = lambda **k: print("@" + json.dumps(k, ensure_ascii=False), flush=True)
    if not torch.cuda.is_available(): return say(fatal="no NVIDIA graphics card available")
    try:
        proc = LightOnOcrProcessor.from_pretrained(sys.argv[1])
        proc.tokenizer.padding_side = "left"
        model = LightOnOcrForConditionalGeneration.from_pretrained(sys.argv[1], dtype=torch.bfloat16).to("cuda").eval()
    except Exception as e:
        return say(fatal=f"{type(e).__name__}: {e}")
    say(ready=True)
    for line in sys.stdin:
        t, paths, answers = time.time(), json.loads(line), None
        try: answers = read(proc, model, paths, float(sys.argv[2]))
        except Exception as e: problem = e
        if answers is None:                             # not enough graphics memory, or one bad picture: one at a time
            answers = []
            for p in paths:
                torch.cuda.empty_cache()
                try: answers += [read(proc, model, [p], float(sys.argv[2]))[0]] if len(paths) > 1 else [dict(error=f"{type(problem).__name__}: {str(problem)[:200]}")]
                except Exception as e: answers.append(dict(error=f"{type(e).__name__}: {str(e)[:200]}"))
        torch.cuda.empty_cache()                        # hand memory back between groups, the card is small
        say(pages=answers, seconds=round(time.time() - t, 1))


main()
