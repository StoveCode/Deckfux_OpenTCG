#!/usr/bin/env python3
"""Live-Lauf des Scans im Android-Emulator: stellt mehrere Testkarten
nacheinander vor die virtuelle Kamera und schreibt mit, was der Scan liest.

Voraussetzungen: Emulator mit -grpc 8570 und einem Wandposter gestartet (siehe
emulator_kamera.py), darin eine Fassung der App mit --dart-define=SCAN_DIAG=true
(schreibt alle zwei Sekunden eine Zeile SCANDIAG ins Geraeteprotokoll), die
Kamera erlaubt und der Scan offen. Die Fotos liegen unter fototest/fotos.

Aufruf: emulator_karten.py <ausgabeordner> p01 p03 ...
Je Karte entsteht ein Bildschirmfoto im Ausgabeordner. Umgebungsvariablen:
DEV (Geraet, Vorgabe emulator-5560), GRPC (Port, Vorgabe 8570), FENSTER
(Sekunden je Karte, Vorgabe 26)."""
import os, re, subprocess, sys, time
ADB = os.environ.get('ADB', os.path.expanduser('~/Library/Android/sdk/platform-tools/adb'))
DEV = os.environ.get('DEV', 'emulator-5560')
HERE = os.path.dirname(os.path.abspath(__file__))
TOOL = os.path.join(HERE, 'emulator_kamera.py')
FOTOS = os.path.join(HERE, '..', 'fototest', 'fotos')
# Kartenrahmen im aufrechten Foto (1512 x 2016), Name, Kennung.
CASES = {
 'p01': ([318, 640, 1072, 1690], 'Kazandu Tuskcaller', '191/248'),
 'p02': ([362, 548, 1215, 1668], 'Goldnacht-Erlöserin', '23/244'),
 'p03': ([400, 600, 1160, 1640], 'Mauer der Omen', '53/248'),
 'p04': ([352, 672, 1095, 1700], 'Grenzlandwaldläufer', '169/244'),
 'p05': ([470, 760, 1225, 1790], 'Ebene', '232/249'),
 'p06': ([455, 730, 1190, 1740], 'Wildherz-Beschwörer', '213/248'),
 'p07': ([420, 625, 1210, 1700], 'Oran-Rief-Einsiedlerspinne', '173/249'),
 'p08': ([310, 650, 1145, 1790], 'Kabira-Scheideweg', '216/249'),
 'p09': ([375, 625, 1140, 1715], 'Makindi-Greif', '36/248'),
 'p10': ([428, 590, 1135, 1700], 'Perfektron-Hydralaufwerk-Drache', 'MAMS-DE028 13203964'),
 'p11': ([440, 650, 1170, 1720], 'Roter Nova-Drache - Brennende Seele', 'MAMS-DE008 65541655'),
 'p12': ([345, 628, 1140, 1740], 'Knochen-Erzunterweltler', 'MAMS-DE077 25784595'),
 'p13': ([300, 720, 1100, 1790], 'Ketten des Rotdrachen-Erzunterweltlers', 'MAMS-DE009 92936364'),
 'p14': ([300, 605, 1170, 1790], 'Dingirsu, the Orcust of the Evening Star', 'MAMS-EN036 93854893'),
 'p15': ([425, 670, 1225, 1800], 'Funny Dark Rabbit', 'MAMS-EN039 45536531'),
 'p16': ([290, 640, 1150, 1790], 'Incredible Ecclesia, the Virtuous', 'MAMS-EN034 55273560'),
}
def adb(*a):
    return subprocess.run([ADB, '-s', DEV, *a], capture_output=True, text=True, errors='replace').stdout
def pose(kind, x, y, z):
    subprocess.run(['python3', TOOL, kind, str(x), str(y), str(z)], capture_output=True)
def diag():
    return [l[l.index('SCANDIAG'):] for l in adb('logcat', '-d', '-s', 'flutter').splitlines() if 'SCANDIAG' in l]
# p01 steht mit dieser Lage aufrecht und mittig im Rahmen (Karte 1050 Punkte hoch).
BASE = (-1.520, -0.03, 4.342); C0 = (695.0, 1165.0); H0 = 1050.0
R = (-0.866, 0.0, 0.5); N = (-0.5, 0.0, -0.866)
out = sys.argv[1]; os.makedirs(out, exist_ok=True)
for foto in sys.argv[2:]:
    rect, name, kennung = CASES[foto]
    cx, cy, hh = (rect[0] + rect[2]) / 2, (rect[1] + rect[3]) / 2, rect[3] - rect[1]
    dx, dy = (cx - C0[0]) / 1000, (cy - C0[1]) / 1000      # 1 Bildpunkt des Fotos = 1 mm an der Wand
    dd = 1.2 * (hh / H0) - 1.2                             # groessere Karte: weiter weg
    p = (BASE[0] + dy * R[0] + dd * N[0], BASE[1] + dx, BASE[2] + dy * R[2] + dd * N[2])
    # Erst weg von der Wand, damit der Scan die alte Karte loslaesst.
    pose('rot', 0, 0, 0); pose('pos', 0, 0, 0)
    adb('emu', 'virtualscene-image', 'wall', os.path.abspath(f'{FOTOS}/{foto}.jpg'))
    time.sleep(3)
    adb('logcat', '-c')
    pose('rot', 0, -150, 90); pose('pos', *p)
    start = time.time(); lines = []; last_new = time.time(); sheet = False
    while time.time() - start < float(os.environ.get("FENSTER", "26")):
        time.sleep(1.5)
        now = diag()
        if len(now) > len(lines):
            lines = now; last_new = time.time()
        elif lines and time.time() - last_new > 9:
            sheet = True; break
    subprocess.run(f'{ADB} -s {DEV} exec-out screencap -p > {out}/{foto}.png', shell=True)
    names = [m.group(1) for l in lines for m in [re.search(r'name=(.*?) nr=', l)] if m]
    ids = [(m.group(1), m.group(2), m.group(3)) for l in lines for m in [re.search(r'nr=(\S+) code=(\S+) set=(\S+)', l)] if m]
    ways = sorted(set(m.group(1) for l in lines for m in [re.search(r'ms (\w+( oben)?) geliefert', l)] if m))
    print(f'{foto} soll "{name}" {kennung} | Messzeilen {len(lines)} | Rueckfrage/Ergebnis {"ja" if sheet else "nein"} | Weg {ways}')
    print('   gelesen:', sorted(set(names)), sorted(set(ids)))
    sys.stdout.flush()
    # "Verwerfen", falls eine Rueckfrage offen ist. An dieser Stelle liegt
    # sonst der Reiter "Scan", der schon gewaehlt ist: Der Tipp schadet nie.
    adb('shell', 'input', 'tap', '150', '2237')
    time.sleep(2)
pose('rot', 0, 0, 0); pose('pos', 0, 0, 0)
