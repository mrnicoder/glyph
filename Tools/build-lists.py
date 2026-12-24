#!/usr/bin/python3
"""Собирает Data/{ru,en}.words. Источник истины один — проверка орфографии, встроенная в macOS.

  build-lists.py <ru|en> <программа words> <папка Data> <сколько процессов> [тексты…]

Кандидаты: дополнения системы для начал слов, слова из текстов на этом Mac, формы слов по окончаниям.
Каждый кандидат проверяется системным словарём, лишнее отбрасывается.
Строка результата: слово <tab> уровень <tab> место. Чем меньше уровень, тем слово частотнее.
"""
import collections, math, re, subprocess, sys, tempfile, time
LANG, TOOL, DATA, JOBS, TEXTS = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4]), sys.argv[5:]
ABC = "абвгдеёжзийклмнопрстуфхцчшщъыьэюя" if LANG == "ru" else "abcdefghijklmnopqrstuvwxyz"
WORD = re.compile("^[%s]+$" % ABC)
t0 = time.time()
def log(*a): print(f"[{time.time()-t0:4.0f} с] {LANG}:", *a, flush=True)

def ask(mode, items):
    items = list(items); procs = []
    for k in range(JOBS):
        f = tempfile.TemporaryFile("w+", encoding="utf-8"); f.write("\n".join(items[k::JOBS])); f.seek(0)
        o = tempfile.TemporaryFile("w+", encoding="utf-8")
        procs.append((subprocess.Popen(["nice", "-n", "5", TOOL, mode, LANG], stdin=f, stdout=o), o))
    out = []
    for p, o in procs:
        p.wait(); o.seek(0); out += o.read().split("\n")
    return [l for l in out if l]

best = {}
def record(w, d, r):
    w = w.lower().replace("ё", "е")
    if WORD.match(w) and len(w) <= 24 and (w not in best or (d, r) < best[w]): best[w] = (d, r)

checked = set()     # уже проверенные кандидаты
try:
    for l in open(f"{DATA}/{LANG}.words", encoding="utf-8"):
        w, d, r = l.rstrip("\n").split("\t"); record(w, int(d), int(r))
except FileNotFoundError: pass
log("было", len(best))

FAST = "--forms-only" in TEXTS     # только последний шаг: ручной список изменился, остальное уже собрано
if FAST: TEXTS = []

# 1. Дополнения системы. Начала с заглавной дают имена и названия.
full = []           # начала, у которых список оказался полным: слов больше, чем показано
level = [a for a in ABC] + [a + b for a in ABC for b in ABC]
for depth in range(2, 2 if FAST else 8):
    ask_for = level + ([p.capitalize() for p in level] if depth <= 4 else [])
    full = set()
    for l in ask("complete", ask_for):
        p, _, ws = l.partition("\t"); ws = ws.split()
        for r, w in enumerate(ws): record(w, len(p), r)
        if len(ws) >= 18 and len(p) == depth: full.add(p.lower())
    log(f"начала до {depth} букв:", len(ask_for), "запросов, всего слов", len(best))
    heads = collections.Counter(w[:depth+1] for w in best if len(w) > depth)
    level = [p + a for p in full for a in ABC if heads[p + a] or depth < 3]
    if not level: break

# 2. Слова из текстов: частота — по числу вхождений.
count = collections.Counter()
for path in TEXTS:
    for l in open(path, encoding="utf-8"):
        count.update(w.replace("ё", "е") for w in re.findall("[%s]+" % ABC, l.lower()))
total = sum(count.values()) or 1
new = [w for w, n in count.items() if len(w) > 2 and w not in best]
ok = set(ask("check", new)); checked |= set(new)
for w in ok: record(w, 9, 0)
log("из текстов:", len(new), "новых, верных", len(ok))
for w, n in count.items():
    if w in best and n >= 3:
        # 1e-4 от всех слов ≈ уровень 3; тексты интерфейса однобоки, поэтому выше уровня 3 не поднимаем
        d = min(8, max(3, round(3 - math.log(n / total / 1e-4) / math.log(4)))); record(w, d, 0)

# 3. Формы слов: основа, у которой уже есть несколько окончаний, плюс все частые окончания.
for step in range(1 if FAST else 2):
    ends = collections.Counter(); stems = collections.defaultdict(set)
    for w in best:
        for n in range(0, 6):
            if len(w) - n >= 3: stems[w[:len(w)-n]].add(w[len(w)-n:])
    for s, e in stems.items():
        if len(e) >= 4: ends.update(e)
    top = [e for e, _ in ends.most_common((90 if step == 0 else 60) if LANG == "ru" else 40)]
    if FAST: break
    cand = {w[:n] for w in best for n in range(3, len(w))}
    for s in sorted((s for s, e in stems.items() if len(e) >= 3 and "" not in e or len(e) >= 4), key=lambda s: -len(stems[s])):
        if len(cand) > (1500000 if LANG == "ru" else 500000): break
        cand.update(s + e for e in top)
    if LANG == "en" and step == 0: cand.update(l.strip().lower() for l in open("/usr/share/dict/words"))
    cand = [c for c in cand if c not in best and c not in checked and len(c) > 2 and WORD.match(c)]
    checked.update(cand)
    ok = ask("check", cand)
    for w in ok: record(w, 9, 0)
    log("форм проверено", len(cand), "верных", len(ok), "всего", len(best))

# 4. Все формы самых ходовых слов — тех, что в ручном списке.
hand = {w for l in open(f"{DATA}/{LANG}.common", encoding="utf-8") if l[0] not in "#=" for w in l.lower().replace("ё", "е").split() if WORD.match(w)}
cand = {w for w in hand if len(w) > 2} | {w[:len(w)-n] + e for w in hand for n in range(0, 4) if len(w) - n >= 4 for e in top}
cand = [c for c in cand if c not in best and c not in checked]
ok = ask("check", cand)
for w in ok: record(w, 8 if w in hand else 9, 0)
log("форм ходовых слов проверено", len(cand), "верных", len(ok), "всего", len(best))

if LANG == "en":
    # Римские числа словарь считает словами: «livx», «mmcd».
    real = {l.strip().lower() for l in open("/usr/share/dict/words")}
    for w in [w for w in best if len(w) >= 4 and re.fullmatch("[ivxlcdm]+", w) and w not in real]: del best[w]
with open(f"{DATA}/{LANG}.words", "w", encoding="utf-8") as f:
    for w, (d, r) in sorted(best.items()): f.write(f"{w}\t{d}\t{r}\n")
