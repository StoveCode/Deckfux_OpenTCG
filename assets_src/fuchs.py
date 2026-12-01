#!/usr/bin/env python3
"""Schreibt die SVG-Quellen für App-Symbol und Startbild: ein kantiger
Fuchskopf aus Dreiecksflächen vor zwei aufgefächerten Karten.
Aufruf aus dem Projektordner: python3 assets_src/fuchs.py && sh assets_src/build_icons.sh"""
import os

P = {
    'LT': (286, 232), 'RT': (738, 232),      # Ohrspitzen
    'LI': (446, 412), 'RI': (578, 412),      # Ohren innen
    'LO': (250, 440), 'RO': (774, 440),      # Ohren außen
    'FC': (512, 478),                        # Stirn
    'LC': (214, 600), 'RC': (810, 600),      # Wangen außen
    'LE': (398, 566), 'RE': (626, 566),      # unter den Augen
    'SB': (512, 648),                        # Nasenrücken
    'LJ': (404, 716), 'RJ': (620, 716),      # Kiefer
    'N': (512, 852),                         # Nasenspitze
    'NL': (468, 792), 'NR': (556, 792),
    'LA': (304, 300), 'LB': (392, 392), 'LD': (290, 400),   # Ohr innen links
    'RA': (720, 300), 'RB': (632, 392), 'RD': (734, 400),   # Ohr innen rechts
}
# Jede Fläche hat ihren eigenen Ton: Licht von links oben, Schatten rechts unten.
FACES = [
    ('LT LI LO', '#EE8530'), ('RT RI RO', '#D2691C'),
    ('LA LB LD', '#3A2216'), ('RA RB RD', '#2B180F'),
    ('LI RI FC', '#FBAA58'),
    ('LO LI LE', '#F28C36'), ('LI FC LE', '#F89C44'),
    ('RI RE FC', '#E67E2C'), ('RI RO RE', '#D97022'),
    ('FC LE SB', '#F08A34'), ('FC SB RE', '#DE7626'),
    ('LO LC LE', '#E57C2A'), ('RO RE RC', '#C55E16'),
    ('LC LE LJ', '#F8F5EC'), ('LE SB LJ', '#FFFDF8'),
    ('LC LJ N', '#E6DFD0'), ('LJ SB N', '#F2EDE1'),
    ('RC RE RJ', '#ECE6D8'), ('RE SB RJ', '#F4EFE4'),
    ('RC RJ N', '#D3CBB9'), ('RJ SB N', '#E3DCCC'),
    ('NL NR N', '#1F1510'),
]


def art():
    out = ['  <g transform="rotate(-14 512 600)"><rect x="312" y="180" width="400" height="559" rx="36" fill="#22705D"/></g>',
           '  <g transform="rotate(12 512 600)"><rect x="312" y="180" width="400" height="559" rx="36" fill="#2A8B74" stroke="url(#foil)" stroke-width="12"/></g>',
           '  <g stroke-linejoin="round" stroke-width="2">']
    for names, color in FACES:
        pts = ' '.join('%d,%d' % P[n] for n in names.split())
        out.append('    <polygon points="%s" fill="%s" stroke="%s"/>' % (pts, color, color))
    out.append('  </g>')
    # Zufrieden geschlossene Augen: zwei kleine Winkel.
    for x in (398, 626):
        out.append('  <path d="M%d 560 L%d 534 L%d 560" fill="none" stroke="#2B180F" stroke-width="15" '
                   'stroke-linecap="round" stroke-linejoin="round"/>' % (x - 34, x, x + 34))
    return '\n'.join(out)


DEFS = '''<defs>
    <radialGradient id="bg" cx="0.5" cy="0.4" r="0.75"><stop offset="0" stop-color="#1B6A57"/><stop offset="1" stop-color="#0A2620"/></radialGradient>
    <linearGradient id="foil" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#6FE3C1"/><stop offset="0.25" stop-color="#6EC3FF"/><stop offset="0.5" stop-color="#B9A6FF"/><stop offset="0.75" stop-color="#FF9EC7"/><stop offset="1" stop-color="#FFD98A"/></linearGradient>
  </defs>'''
HEAD = '<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">\n  '
BG = '  <rect width="1024" height="1024" fill="url(#bg)"/>'
here = os.path.dirname(os.path.abspath(__file__))


def write(name, body):
    with open(os.path.join(here, name), 'w') as f:
        f.write(HEAD + DEFS + '\n' + body + '\n</svg>\n')


write('app_icon.svg', BG + '\n' + art())


def head_only():
    # Nur der Kopf, ohne Grund und Karten, für leere Listen in der App.
    lines = art().split('\n')[2:]
    return ('<svg xmlns="http://www.w3.org/2000/svg" width="660" height="660" viewBox="182 207 660 660">\n'
            + '\n'.join(lines) + '\n</svg>\n')


with open(os.path.join(here, 'fuchs_kopf.svg'), 'w') as f:
    f.write(head_only())
# Android schneidet die Fläche selbst zu: Motiv kleiner, damit nichts wegfällt.
write('app_icon_android.svg', BG + '\n  <g transform="translate(512 512) scale(0.84) translate(-512 -540)">\n' + art() + '\n  </g>')
# Startbild: das Symbol mit runden Ecken auf dem dunklen Grund der App.
write('launch_image.svg', '  <rect width="1024" height="1024" fill="#0F1614"/>\n'
      '  <clipPath id="r"><rect x="0" y="0" width="1024" height="1024" rx="228"/></clipPath>\n'
      '  <g clip-path="url(#r)">\n' + BG + '\n' + art() + '\n  </g>')
