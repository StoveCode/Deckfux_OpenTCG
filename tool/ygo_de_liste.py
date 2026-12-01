"""Schreibt aus den Rohdaten von ygo_de_sammeln.py die Namensliste für die App.

Aufruf: python3 -I tool/ygo_de_sammeln.py roh.json && python3 -I tool/ygo_de_liste.py roh.json assets/daten/ygo_de_yugipedia.json

Regeln:
- Es zählen nur Yugipedia-Seiten mit Medium "TCG" (sonst kommen Namen aus alten
  Videospielen hinein, zum Beispiel "Weißer Drache" statt "Blauäugiger w. Drache").
- Gesucht wird über den Kartencode, ersatzweise über den englischen Namen
  (Karten ohne Kartencode bei Yugipedia, zum Beispiel Skill-Karten).
- Führt Yugipedia unter dem Kartencode eine ANDERE Karte aus den YGOPRODeck-Daten
  (vertauschte Codes), gilt der englische Name: Der deutsche Name geht an die
  Karte, die so heißt.
- HTML-Zeichenfolgen (&#80;) werden in echte Zeichen umgewandelt.
- Nicht in die Liste kommen:
  * Karten, die auf Deutsch wie auf Englisch heißen,
  * Namen, die YGOPRODeck schon unter einer anderen Nummer führt (dieselbe Karte
    mit Nachbarnummer, etwa Dunkler Magier 46986414/46986420): Ein zweiter
    Eintrag würde die Namenssuche der App mehrdeutig machen,
  * Spielmarken, die laut Yugipedia nie als Karte erschienen sind ("Not yet
    released"): Ihre Namen stammen aus Kartentexten und sind uneinheitlich,
  * Karten, die YGOPRODeck als "deutsch = englisch" führt.
"""
import html
import json
import re
import sys
import time
import unicodedata

d = json.load(open(sys.argv[1], encoding="utf-8"))
cards, by_code, by_name = d["cards"], d["by_code"], d["by_name"]
open_ids = [str(i) for i in d["open_ids"]]
by_english = {c["name"]: i for i, c in cards.items()}


def norm(s):
    s = re.sub(r"\s*\((Skill Card|Skill|Skills)\)\s*$", "", s).replace("★", "").replace("☆", "")
    s = "".join(c for c in unicodedata.normalize("NFD", s.lower()) if unicodedata.category(c) != "Mn")
    s = re.sub("[‘’“”„«»'\"`]", "", s)
    s = re.sub(r"[‐-―\-]", " ", s)
    s = re.sub(r"[^a-z0-9 ]", " ", s)
    return re.sub(r"\s+", " ", s).strip()


taken = {}
for i, n in d["ygopro_de"].items():
    taken.setdefault(norm(n), set()).add(i)

log = {"vertauscht": [], "doppelt": [], "spielmarke": [], "gleich": 0}
candidate = {}  # Nummer -> (deutscher Name, TCG-Status)
for i in open_ids:
    for p in by_code.get(i) or by_name.get(i) or []:
        if "TCG" not in p["medium"] or not p["de"]:
            continue
        target = i
        other = by_english.get(p["en"])
        if p["en"] and p["en"] != cards[i]["name"] and other and other != i:
            target = other  # Yugipedia führt unter diesem Code eine andere Karte
            log["vertauscht"].append((i, cards[i]["name"], other, p["en"]))
        if target in open_ids:
            candidate.setdefault(target, (html.unescape(p["de"]).strip(), p["tcg"]))

namen = {}
for i, (name, status) in candidate.items():
    n = norm(name)
    if n == norm(cards[i]["name"]):
        log["gleich"] += 1
    elif taken.get(n, set()) - {i}:
        log["doppelt"].append((i, cards[i]["name"], name))
    elif cards[i]["frame"] == "token" and "Not yet released" in status:
        log["spielmarke"].append((i, name))
    else:
        namen[i] = name

json.dump(
    {
        "stand": time.strftime("%Y-%m-%d"),
        "quelle": "Yugipedia (yugipedia.com), nur Seiten mit Medium TCG; Suche nach Kartencode, ersatzweise nach englischem Namen",
        "namen": {k: namen[k] for k in sorted(namen, key=int)},
        "gefragt": sorted(int(i) for i in open_ids),
    },
    open(sys.argv[2], "w", encoding="utf-8"),
    ensure_ascii=False,
    separators=(",", ":"),
)
print("%d Namen, %d gefragt | gleich %d, doppelt %d, Spielmarken %d, vertauscht %d" % (
    len(namen), len(open_ids), log["gleich"], len(log["doppelt"]), len(log["spielmarke"]), len(log["vertauscht"])))
for k in ("vertauscht", "doppelt"):
    for e in log[k]:
        print("  ", k, e)
