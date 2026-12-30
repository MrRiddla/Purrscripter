"""Find tables from where the text sits on the page, so every value stays on its own row."""
import re, statistics


def _rows(lines):
    """Lines grouped into visual rows, top to bottom, each left to right."""
    if not lines: return []
    tall = statistics.median(l.caja[3] - l.caja[1] for l in lines) or 1
    rows = []
    for l in sorted(lines, key=lambda l: l.caja[1] + l.caja[3]):
        y = (l.caja[1] + l.caja[3]) / 2
        if rows and y - rows[-1][0] / len(rows[-1][1]) < .5 * tall:
            rows[-1][0] += y
            rows[-1][1].append(l)
        else:
            rows.append([y, [l]])
    return [sorted(r[1], key=lambda l: l.caja[0]) for r in rows]


def _columns(rows):
    """Column ranges: stretches of the page width that are separated by gaps nearly every row leaves empty."""
    cells = [l for r in rows for l in r]
    left, right = min(l.caja[0] for l in cells), max(l.caja[2] for l in cells)
    n = 600
    k = n / max(right - left, 1)
    cover = [0] * (n + 2)
    for l in cells:
        for i in range(int((l.caja[0] - left) * k), int((l.caja[2] - left) * k) + 1): cover[i] += 1
    need, cols, start = max(1, .08 * len(rows)), [], None
    for i, c in enumerate(cover):
        if c > need and start is None: start = i
        elif c <= need and start is not None:
            cols.append([start / k + left, i / k + left])
            start = None
    return cols


def _place(rows, cols):
    grid = []
    for r in rows:
        out = [[] for _ in cols]
        for l in r:
            best = max(range(len(cols)), key=lambda i: (min(l.caja[2], cols[i][1]) - max(l.caja[0], cols[i][0]), -abs(l.caja[0] - cols[i][0])))
            out[best].append(l)
        grid.append(out)
    return grid


def find(lines):
    """List of (rows, columns) for each stretch of at least 4 rows that really lines up in 3 or more columns."""
    rows, found, run = _rows([l for l in lines if l.texto.strip()]), [], []

    def close():
        while run and len(run[-1]) < 3: run.pop()          # do not end on a lone line
        if len(run) >= 4:
            cols = _columns(run)
            if len(cols) >= 3:
                grid = _place(run, cols)
                sizes = []
                for i in range(len(cols)):
                    texts = [len(" ".join(l.texto for l in g[i])) for g in grid if g[i]]
                    sizes.append(statistics.median(texts) if len(texts) >= .4 * len(grid) else None)
                if sum(s is not None and s <= 14 for s in sizes) >= 2 and sum(s is not None for s in sizes) >= 3:   # columns of prose are not a table
                    found.append((list(run), cols, grid))
        run.clear()

    thin = 0
    for r in rows:
        if len(r) >= 3:
            run.append(r)
            thin = 0
        elif run and thin < 1:                              # allow one short row in between
            run.append(r)
            thin += 1
        else:
            close()
            thin = 0
    close()
    return found


def render(grid):
    text = lambda c: re.sub(r"\s+", " ", " ".join(l.texto for l in c)).replace("|", "\\|").strip()
    rows = [[text(c) for c in r] for r in grid]
    digits = lambda r: sum(any(ch.isdigit() or 0xE000 <= ord(ch) <= 0xF8FF for ch in c) for c in r)
    head = rows.pop(0) if digits(rows[0]) == 0 and sum(map(bool, rows[0])) >= 2 and sum(map(digits, rows[1:])) else [""] * len(rows[0])
    return "\n".join("| " + " | ".join(r) + " |" for r in [head, ["---"] * len(head), *rows])
