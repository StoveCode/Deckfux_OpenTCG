"""Lückenprüfung Yu-Gi-Oh: Welche Karten haben keinen deutschen Namen und warum?

Schritt 1: YGOPRODeck (alle Karten mit Erscheinungsdaten, deutscher Abzug).
Schritt 2: Yugipedia für alle Karten, die bei YGOPRODeck keinen eigenen deutschen
           Namen haben (fehlend ODER deutsch = englisch), mit Angabe des Mediums,
           damit Seiten zu Videospielen nicht mit der echten Karte verwechselt werden.
Schritt 3: Für Karten, die Yugipedia über den Kartencode nicht kennt: Suche über
           den englischen Namen.
Alles Rohmaterial wird gespeichert, die Auswertung macht auswerten_ygo.py.
"""
import json
import sys
import time
import urllib.parse
import urllib.request

OUT = sys.argv[1]
UA = {"User-Agent": "card-data-prep/1.0", "Accept": "application/json"}


def get(url):
    for attempt in range(5):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=90) as r:
                return json.loads(r.read().decode("utf-8"))
        except Exception as e:  # noqa: BLE001
            if attempt == 4:
                raise
            print("  Wiederholung nach Fehler:", type(e).__name__, str(e)[:80], flush=True)
            time.sleep(6 * (attempt + 1))


def ask(query):
    res = get("https://yugipedia.com/api.php?" + urllib.parse.urlencode({"action": "ask", "format": "json", "query": query}))
    if not isinstance(res, dict) or res.get("error") is not None:
        raise SystemExit("Yugipedia hat die Abfrage abgelehnt: %r | %s" % (res, query[:200]))
    results = res.get("query", {}).get("results") if isinstance(res.get("query"), dict) else None
    return results if isinstance(results, dict) else {}


def flat(values):
    out = []
    for v in values or []:
        out.append(v.get("fulltext", "") if isinstance(v, dict) else str(v))
    return out


def pages(results):
    out = []
    for title, entry in results.items():
        p = entry.get("printouts", {}) if isinstance(entry, dict) else {}
        out.append(
            {
                "seite": title,
                "code": (flat(p.get("Password")) or [""])[0],
                "en": (flat(p.get("English name")) or [""])[0],
                "de": (flat(p.get("German name")) or [""])[0],
                "medium": flat(p.get("Medium")),
                "tcg": flat(p.get("TCG status")),
                "ocg": flat(p.get("OCG status")),
            }
        )
    return out


PRINT = "|?Password|?English name|?German name|?Medium|?TCG status|?OCG status|limit=500"

all_cards = get("https://db.ygoprodeck.com/api/v7/cardinfo.php?misc=yes")["data"]
cards = {}
for c in all_cards:
    m = (c.get("misc_info") or [{}])[0]
    cards[c["id"]] = {
        "name": c["name"],
        "type": c.get("type"),
        "frame": c.get("frameType"),
        "tcg_date": m.get("tcg_date"),
        "ocg_date": m.get("ocg_date"),
        "formats": m.get("formats"),
        "konami_id": m.get("konami_id"),
        "sets": len(c.get("card_sets") or []),
        "set_codes": sorted({s.get("set_code", "").split("-")[0] for s in (c.get("card_sets") or [])})[:6],
    }
print("Karten gesamt:", len(cards), flush=True)
de = get("https://db.ygoprodeck.com/api/v7/cardinfo.php?language=de")["data"]
ygopro_de = {c["id"]: c["name"] for c in de if c.get("name") and c["name"] != c.get("name_en")}
ygopro_same = sorted(c["id"] for c in de if c.get("name") and c["name"] == c.get("name_en"))
open_ids = sorted(i for i in cards if i not in ygopro_de and i not in set(ygopro_same))
print("YGOPRODeck deutsch:", len(ygopro_de), "| deutsch = englisch:", len(ygopro_same), "| fehlend:", len(open_ids), flush=True)

todo = sorted(set(open_ids) | set(ygopro_same))
by_code = {}
for i in range(0, len(todo), 10):
    part = todo[i : i + 10]
    q = "[[Password::%s]][[Medium::+]]%s" % ("||".join("%08d" % p for p in part), PRINT)
    for pg in pages(ask(q)):
        try:
            cid = int(pg["code"])
        except ValueError:
            continue
        if cid in part:
            by_code.setdefault(str(cid), []).append(pg)
    if (i // 10) % 40 == 0:
        print("  Kartencode: %d von %d gefragt, %d mit Seite" % (i + len(part), len(todo), len(by_code)), flush=True)
    time.sleep(1.1)

# Karten ohne Seite über den Kartencode: über den englischen Namen suchen.
no_page = [i for i in todo if str(i) not in by_code]
print("ohne Seite über den Kartencode:", len(no_page), flush=True)
by_name = {}
usable = [i for i in no_page if not any(ch in cards[i]["name"] for ch in "|[]{}<>#") and "::" not in cards[i]["name"]]
for i in range(0, len(usable), 5):
    part = usable[i : i + 5]
    q = "[[English name::%s]][[Medium::+]]%s" % ("||".join(cards[p]["name"] for p in part), PRINT)
    found = pages(ask(q))
    for p in part:
        hits = [pg for pg in found if pg["en"] == cards[p]["name"]]
        if hits:
            by_name[str(p)] = hits
    if (i // 5) % 40 == 0:
        print("  Name: %d von %d gefragt, %d mit Seite" % (i + len(part), len(usable), len(by_name)), flush=True)
    time.sleep(1.1)

with open(OUT, "w", encoding="utf-8") as f:
    json.dump(
        {
            "stand": time.strftime("%Y-%m-%d %H:%M"),
            "cards": {str(k): v for k, v in cards.items()},
            "ygopro_de": {str(k): v for k, v in ygopro_de.items()},
            "ygopro_same": ygopro_same,
            "open_ids": open_ids,
            "by_code": by_code,
            "by_name": by_name,
            "no_page": no_page,
            "not_asked_by_name": [i for i in no_page if i not in usable],
        },
        f,
        ensure_ascii=False,
    )
print("FERTIG: %d über Kartencode, %d über Namen, %d ohne Seite" % (len(by_code), len(by_name), len(no_page) - len(by_name)))
